const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const doc = @import("doc.zig");
const geom = layout.geom;
const strokefont = geom.strokefont;
const SkTool = @import("sketch_tools.zig").SkTool;
const app = @import("main.zig");
const sketch_draw = @import("sketch_draw.zig");
const sketch_mode = @import("sketch_mode.zig");
const canvas_dims = @import("canvas_dims.zig");

/// The corner of box `b` nearest `p`.
fn skNearestCorner(b: geom.Box, p: geom.Point) geom.Point {
    return .{ .x = if (@abs(p.x - b.x0) <= @abs(p.x - b.x1)) b.x0 else b.x1, .y = if (@abs(p.y - b.y0) <= @abs(p.y - b.y1)) b.y0 else b.y1 };
}

/// A round-rect's corner radius as point `p` sets it: `p` is where the
/// corner arc nearest it has its centre, so the radius is how far in
/// from that corner it is (the mean of across and down), from a
/// hundredth of the shorter side to just under half of it.
fn skRoundRectRadius(b: geom.Box, p: geom.Point) f64 {
    const k = skNearestCorner(b, p);
    const d = (@abs(p.x - k.x) + @abs(p.y - k.y)) / 2;
    const short = @min(b.width(), b.height());
    return std.math.clamp(d, short * 0.01, short * 0.499);
}

/// An arc slot's width as a click `d` from its centre gives it, its
/// middle `r` from it: twice how far the click is off that middle, from a
/// hundredth of the radius to just under twice it.
fn skArcSlotWidth(r: f64, d: f64) f64 {
    return std.math.clamp(2 * @abs(d - r), r * 0.01, r * 1.98);
}

pub fn skToolClicks(t: SkTool) usize {
    return switch (t) {
        .none => 0,
        .point => 1,
        .segment, .polyline, .circle, .line, .ray, .rect_array, .polygon, .rect_corners, .rect_centre, .arc_tangent, .circle_2pt, .circle_tangent => 2,
        .arc_centre, .arc_3pt, .circle_3pt, .polar_grid, .dial, .ellipse_centre, .ellipse_axis, .round_rect_centre, .round_rect_corners, .slot => 3,
        .ellipse_arc, .bezier, .arc_slot, .arc_slot_flat => 4,
        .tessellate => 1,
        // A corner, then its size; or two edges, then its size.
        .fillet, .chamfer => if (doc.sk_nclicks > 0 and skCornerByEdges()) 3 else 2,
    };
}

/// Whether a fillet or chamfer is being placed by its two edges (its
/// first click on an edge), not by its corner (on a point where two
/// edges' ends meet).
fn skCornerByEdges() bool {
    const on = doc.sk_given[0].on orelse return false;
    return on == .curve;
}

/// The corner a fillet or chamfer being placed rounds or cuts, from its
/// clicks `c` (each edge keeping the side its click is on).
fn skCornerFrom(s: *const skl.Sketch, c: [4]geom.Point) skl.fillet.Error!skl.fillet.Corner {
    const on0 = doc.sk_given[0].on orelse return error.NotACorner;
    switch (on0) {
        .point => |r| return skl.fillet.cornerAt(s, r),
        .curve => |g0| {
            // Being placed, the second edge is the one under the pointer.
            const hover: ?sketch_mode.SkPick = if (doc.sk_nclicks == 1 and sketch_mode.sk_nhits > 0) sketch_mode.sk_hits[0].pick else null;
            const on1 = (if (doc.sk_nclicks >= 2) doc.sk_given[1].on else hover) orelse return error.NotACorner;
            const g1: skl.GeomId = switch (on1) {
                .curve => |g| g,
                .point => |r| r.geom,
                else => return error.NotACorner,
            };
            return skl.fillet.corner(s, .{ .g = g0, .keep = c[0] }, .{ .g = g1, .keep = c[1] });
        },
        else => return error.NotACorner,
    }
}

/// Why there is no corner to round or cut.
fn skCornerRefusal(err: skl.fillet.Error) []const u8 {
    return switch (err) {
        error.Parallel => "Those edges are parallel: they meet at no corner. ",
        error.NotStraight => "Fillet and Chamfer work on straight edges. ",
        error.TooLarge => "Too large for that corner: an edge would be trimmed away. ",
        else => "Click a corner where two edges meet, or an edge and then the other. ",
    };
}

/// The first click of a fillet or chamfer (`on`, what it picked): a
/// corner, or an edge (a point that is the end of one edge alone is
/// taken as that edge). Refused (told why) when neither.
fn skCornerStart(on: *?sketch_mode.SkPick) bool {
    const it = sketch_mode.skItem() orelse return false;
    const s = it.sketch;
    const first = on.* orelse {
        app.tell("Click a corner where two edges meet, or an edge and then the other. ");
        return false;
    };
    switch (first) {
        .point => |r| {
            _ = skl.fillet.cornerAt(s, r) catch {
                if (r.geom < s.geometry.items.len and s.geometry.items[r.geom].kind == .segment) {
                    on.* = .{ .curve = r.geom };
                    return true;
                }
                app.tell("Click a corner where two edges meet, or an edge and then the other. ");
                return false;
            };
            return true;
        },
        .curve => |g| {
            if (g < s.geometry.items.len and s.geometry.items[g].kind == .segment) return true;
            app.tell("Fillet and Chamfer work on straight edges. ");
            return false;
        },
        else => {
            app.tell("Click a corner where two edges meet, or an edge and then the other. ");
            return false;
        },
    }
}

/// What a drawing tool's click was given beyond where it is: the values
/// typed for it (x, y, length or radius, angle; see `skStepFields`), and
/// what it was locked onto (a point or a curve).
pub const SkClickGiven = struct { typed: [4]?f64 = .{ null, null, null, null }, on: ?sketch_mode.SkPick = null };

/// Each drawing tool's geometry and the constraints its clicks give it
/// are one undo step.
var sk_tool_seq: u64 = 0;

pub var sk_edit_merge: ?u64 = null;

/// A click of the drawing tool at `p`: geometry once it has its clicks.
/// What was typed for a click, or what it was locked onto, constrains the
/// geometry made (`skClickConstraints`).
pub fn skToolClick(p: geom.Point, given: SkClickGiven) void {
    doc.sk_clicks[doc.sk_nclicks] = p;
    doc.sk_given[doc.sk_nclicks] = given;
    // A tangent arc starts on an end, a tangent circle on a curve: the
    // one under the pointer, locked or not.
    if ((sketch_mode.sk_tool == .arc_tangent or sketch_mode.sk_tool == .circle_tangent) and doc.sk_nclicks == 0 and given.on == null and sketch_mode.sk_nhits > 0)
        doc.sk_given[0].on = sketch_mode.sk_hits[0].pick;
    // A fillet or chamfer starts on a corner or an edge, the one under
    // the pointer; by edges, its second click on the other edge.
    if (sketch_mode.sk_tool == .fillet or sketch_mode.sk_tool == .chamfer) {
        if (given.on == null and sketch_mode.sk_nhits > 0 and doc.sk_nclicks < 2) doc.sk_given[doc.sk_nclicks].on = sketch_mode.sk_hits[0].pick;
        if (doc.sk_nclicks == 0 and !skCornerStart(&doc.sk_given[0].on)) return;
        if (doc.sk_nclicks == 1 and skCornerByEdges()) {
            const it = sketch_mode.skItem() orelse return;
            _ = skCornerFrom(it.sketch, doc.sk_clicks) catch |err| {
                app.tell(skCornerRefusal(err));
                return;
            };
        }
    }
    // Nothing to be tangent to: the first click is refused, not taken.
    if (doc.sk_nclicks == 0) {
        if (sketch_mode.sk_tool == .arc_tangent and skTangentFrom(doc.sk_given[0]) == null) {
            app.tell("Start a tangent arc on the end of a line or an arc. ");
            return;
        }
        if (sketch_mode.sk_tool == .circle_tangent and skTangentAt(doc.sk_given[0], p) == null) {
            app.tell("Start a tangent circle on a line, an arc or a circle. ");
            return;
        }
    }
    doc.sk_nclicks += 1;
    // A polar grid's or dial's sweep is followed afresh from its first
    // side (not from a grid drawn before from the same place).
    if ((sketch_mode.sk_tool == .polar_grid or sketch_mode.sk_tool == .dial) and doc.sk_nclicks == 2) doc.sk_grid = .{};
    if (doc.sk_nclicks < skToolClicks(sketch_mode.sk_tool)) return;
    const c = doc.sk_clicks;
    const cons = sketch_mode.sk_construction;
    sk_tool_seq += 1;
    sk_edit_merge = app.mergeKey(.{ "sktool", sk_tool_seq });
    defer sk_edit_merge = null;
    // Each click's part of the geometry made: one of its points, or a
    // point on it.
    var mk: SkMake = .{};
    const done = skToolMake(&mk, c, cons);
    const made = done.made;
    const roles = done.roles;
    if (made) |g| skClickConstraints(g, roles);
    // A polyline goes on from its last point (joined to it); other tools
    // start again.
    if (sketch_mode.sk_tool == .polyline) {
        doc.sk_clicks[0] = c[1];
        doc.sk_given[0] = .{};
        if (made) |g| doc.sk_given[0].on = .{ .point = .{ .geom = g, .role = .end } };
        doc.sk_nclicks = 1;
    } else doc.sk_nclicks = 0;
}

/// Where a drawing tool's edits go (the owner, 2026-11-29: what a tool
/// makes and what its preview shows come from one path): the document
/// (its clicks done), or `sandbox`, a copy of the sketch a preview is made
/// in and dropped. Only the document's is told, chosen or remembered.
pub const SkMake = struct {
    sandbox: ?*skl.Sketch = null,

    fn commits(mk: *const SkMake) bool {
        return mk.sandbox == null;
    }

    fn edit(mk: *const SkMake, e: layout.model.SketchEdit) ?u32 {
        const sb = mk.sandbox orelse return sketch_mode.skEdit(e);
        const ar = dvui.currentWindow().arena();
        return layout.model.Model.applySketchEdit(sb, ar, ar, e) catch null;
    }

    fn say(mk: *const SkMake, text: []const u8) void {
        if (mk.commits()) app.tell(text);
    }

    fn item(mk: *const SkMake) ?sketch_mode.SkPlace {
        return if (mk.commits()) sketch_mode.skItem() else null;
    }

    fn select(mk: *const SkMake, sk: *const skl.Sketch, o: skl.GroupId, toggle: bool, piece: ?sketch_mode.SkPick) void {
        if (mk.commits()) sketch_draw.skSelectObject(sk, o, toggle, piece);
    }
};

/// What drawing tool `sk_tool` makes from clicks `c` (as many as it
/// takes), its geometry construction when `cons`: through `mk`, into the
/// document or a preview's sandbox. The geometry made (for the clicks'
/// constraints) and each click's part of it.
pub fn skToolMake(mk: *const SkMake, c: [4]geom.Point, cons: bool) struct { made: ?u32, roles: [3]SkClickRole } {
    var roles = [3]SkClickRole{ .none, .none, .none };
    var made: ?u32 = null;
    switch (sketch_mode.sk_tool) {
        .none => {},
        .point => {
            made = mk.edit(.{ .point = .{ .at = c[0], .construction = cons } });
            roles[0] = .{ .point = .point };
        },
        .segment, .polyline => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            made = mk.edit(.{ .segment = .{ .a = c[0], .b = c[1], .construction = cons } });
            roles = .{ .{ .point = .start }, .{ .point = .end }, .none };
        },
        // A cubic Bézier curve (the owner, 2026-11-29): where it starts,
        // where it ends, then the start's handle (it leaves toward it),
        // then the end's (it arrives from it).
        .bezier => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            made = mk.edit(.{ .bezier = .{ .p = .{ c[0], c[2], c[3], c[1] }, .construction = cons } });
            roles = .{ .{ .point = .start }, .{ .point = .end }, .none };
        },
        .circle => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            made = mk.edit(.{ .circle = .{ .c = c[0], .r = sketch_mode.skDist(c[0], c[1]), .construction = cons, .object = true } });
            roles = .{ .{ .point = .centre }, .on, .none };
        },
        // Two points: the ends of a diameter (the owner, 2026-11-28).
        .circle_2pt => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            const mid: geom.Point = .{ .x = (c[0].x + c[1].x) / 2, .y = (c[0].y + c[1].y) / 2 };
            made = mk.edit(.{ .circle = .{ .c = mid, .r = sketch_mode.skDist(c[0], c[1]) / 2, .construction = cons, .object = true } });
            roles = .{ .on, .on, .none };
        },
        // Tangent to a curve where the first click touches it, through
        // the second click (the owner, 2026-11-28); kept tangent.
        .circle_tangent => if (skTangentAt(doc.sk_given[0], c[0])) |at| {
            if (skl.library.tangentCircle(at.p, at.n, c[1])) |tc| {
                made = mk.edit(.{ .circle = .{ .c = tc.c, .r = tc.r, .construction = cons, .object = true } });
                if (made) |g| _ = mk.edit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = at.curve, .b = g } } } });
                roles = .{ .none, .on, .none };
                if (mk.commits()) doc.sk_given[0] = .{};
            } else mk.say("That point is on the tangent line: no circle touches there and passes through it. ");
        } else {
            mk.say("Start a tangent circle on a line, an arc or a circle. ");
        },
        .line => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            made = mk.edit(.{ .line = .{ .through = c[0], .angle = std.math.atan2(c[1].y - c[0].y, c[1].x - c[0].x) } });
            roles = .{ .on, .on, .none };
        },
        .ray => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            made = mk.edit(.{ .ray = .{ .o = c[0], .angle = std.math.atan2(c[1].y - c[0].y, c[1].x - c[0].x) } });
            roles = .{ .{ .point = .origin }, .on, .none };
        },
        // An array: its centre then its edge (its first border there), or
        // two corners; its counts from the array tool's.
        // A polar grid, placed in stages (the owner, 2026-11-27): its
        // centre, held; its first angle and radius, held; its second
        // angle and radius (the sweep as the pointer went round). Its
        // counts are the last used, changed after in its properties.
        .polar_grid => if (skPolarGridStaged(c[0], c[1], c[2])) |pg| {
            made = mk.edit(.{ .polar_grid = .{ .c = pg.c, .r = pg.r, .t = pg.t, .cols = app.array_tool.around, .rings = app.array_tool.rings } });
            roles = .{ .{ .point = .centre }, .{ .node = .{ 0, 0 } }, .{ .node = .{ skl.geometry.last, skl.geometry.last } } };
        } else {
            mk.say("A polar grid needs a radius and an angle between its two sides. ");
        },
        // A dial, placed in stages as a polar grid is (the owner,
        // 2026-11-28): its centre, held; its first angle and rim radius,
        // held; turned either way, its last angle. Its ticks' lengths and
        // labels' radius in proportion, its counts a clock's; all changed
        // after (dragged, constrained, in Properties).
        .dial => if (skDialStaged(c[0], c[1], c[2])) |d| {
            made = mk.edit(.{ .dial = .{ .c = d.c, .radii = d.radii, .t = d.t, .large = dial_tool.large, .small = dial_tool.small } });
            roles = .{ .{ .point = .centre }, .{ .node = .{ 0, 0 } }, .none };
            if (made) |g| if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                mk.select(it.sketch, o, false, null);
            };
            mk.say("Dial made: its counts, direction and labels are in Properties. ");
        } else {
            mk.say("A dial needs a radius and an angle between its ends. ");
        },
        .rect_array => if (@abs(c[0].x - c[1].x) > 1e-9 and @abs(c[0].y - c[1].y) > 1e-9) {
            _ = mk.edit(.{ .array = .{ .polar = false, .at = c[0], .to = c[1], .cols = app.array_tool.cols, .rows = app.array_tool.rows } });
        },
        // A round-rect, a library object (the owner, 2026-11-28): its
        // centre (held as a point of it, the object mirrored about it)
        // then a corner; or two opposite corners; then its corners pulled
        // in (below). Its size and corners its parameters.
        // A rectangle (the owner, 2026-11-28): about its centre (held as a
        // point of it, mirrored about it) then a corner; or two opposite
        // corners. Its width and height its parameters.
        .rect_corners, .rect_centre => {
            const variant: skl.library.RoundRectVariant = if (sketch_mode.sk_tool == .rect_centre) .centre else .corners;
            const b = skl.library.roundRectBox(variant, c[0], c[1]);
            if (b.width() > 1e-9 and b.height() > 1e-9) {
                if (mk.edit(.{ .rect = .{ .variant = variant, .b = b, .construction = cons } })) |g| if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                    if (variant == .centre) skClickConstraints(g + skl.library.Rect.centre, .{ .{ .point = .point }, .none, .none });
                    mk.select(it.sketch, o, false, null);
                    mk.say("Rectangle made: drag it to resize; its width and height are in Properties. ");
                };
            } else mk.say("A rectangle needs a width and a height. ");
        },
        // The owner, 2026-11-29: placed as a rectangle first, then a third
        // click pulls its corners in: it is where a corner arc's centre
        // goes, which sets the radius.
        .round_rect_centre, .round_rect_corners => {
            const variant: skl.library.RoundRectVariant = if (sketch_mode.sk_tool == .round_rect_centre) .centre else .corners;
            const b = skl.library.roundRectBox(variant, c[0], c[1]);
            if (b.width() > 1e-9 and b.height() > 1e-9) {
                const r = skRoundRectRadius(b, c[2]);
                if (mk.edit(.{ .round_rect = .{ .variant = variant, .b = b, .r = r, .construction = cons } })) |g| if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                    // A click locked onto something, or typed, holds its
                    // centre there.
                    if (variant == .centre) skClickConstraints(g + skl.library.RoundRect.centre, .{ .{ .point = .point }, .none, .none });
                    mk.select(it.sketch, o, false, null);
                    mk.say("Round-rect made: drag it to resize; its width, height and corner radius are in Properties. ");
                };
            } else mk.say("A round-rect needs a width and a height. ");
        },
        // A slot (the owner, 2026-12-04; FreeCAD's Slot): its ends'
        // centres, then how far out its sides are (its radius). Made
        // level when its second centre was (the auto level, outside the
        // object, removable to turn it).
        .slot => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            const r = skl.library.slotRadius(c[0], c[1], c[2]);
            if (mk.edit(.{ .slot = .{ .c0 = c[0], .c1 = c[1], .r = r, .construction = cons } })) |g| {
                made = g;
                roles = .{ .{ .point = .centre }, .none, .none };
                if (doc.sk_given[1].typed[3]) |deg| {
                    const side = g + skl.library.Slot.side;
                    const m = @mod(deg, 180);
                    if (@abs(m) < 1e-9 or @abs(m - 180) < 1e-9) {
                        _ = mk.edit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = side } } } });
                    } else if (@abs(m - 90) < 1e-9) _ = mk.edit(.{ .constrain = .{ .kind = .{ .vertical = .{ .geom = side } } } });
                }
                if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                    // The second centre held where its click was locked.
                    skClickConstraints(g + skl.library.Slot.second, .{ .none, .{ .point = .centre }, .none });
                    mk.select(it.sketch, o, false, null);
                    mk.say("Slot made: drag it to change it; its length, radius and angle are in Properties. ");
                };
            }
        } else mk.say("A slot needs its two ends' centres apart. "),
        // An arc slot (the owner, 2026-12-04; FreeCAD's Arc slot): its
        // centre, the middle of its start (its radius), its end's angle,
        // then how wide it is; its ends round or flat (the variant).
        .arc_slot, .arc_slot_flat => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            const r = sketch_mode.skDist(c[0], c[1]);
            const t0 = std.math.atan2(c[1].y - c[0].y, c[1].x - c[0].x);
            const sweep = sketch_mode.normAngle(std.math.atan2(c[2].y - c[0].y, c[2].x - c[0].x) - t0);
            const w = skArcSlotWidth(r, sketch_mode.skDist(c[0], c[3]));
            if (sweep > 1e-6) {
                const ends: skl.library.ArcSlotEnds = if (sketch_mode.sk_tool == .arc_slot) .round else .flat;
                if (mk.edit(.{ .arc_slot = .{ .ends = ends, .c = c[0], .r = r, .t0 = t0, .t1 = t0 + sweep, .w = w, .construction = cons } })) |g| {
                    made = g;
                    roles = .{ .{ .point = .centre }, .none, .none };
                    if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                        mk.select(it.sketch, o, false, null);
                        mk.say("Arc slot made: drag it to change it; its radius, width and ends' angles are in Properties. ");
                    };
                }
            } else mk.say("An arc slot needs an angle between its ends. ");
        } else mk.say("An arc slot needs a radius. "),
        // A fillet or chamfer (the owner, 2026-12-04; FreeCAD 1.0's, the
        // corner kept): its corner (or its two edges), then its size, as
        // far from the corner as the pointer (the arc's or line's middle
        // there). The corner stays a construction point on both edges,
        // the constraints that held it moved onto it.
        .fillet, .chamfer => {
            const s: *const skl.Sketch = if (mk.sandbox) |sb| sb else if (sketch_mode.skItem()) |it| it.sketch else return .{ .made = null, .roles = roles };
            const last = skToolClicks(sketch_mode.sk_tool) - 1;
            if (skCornerFrom(s, c)) |cr| {
                const kind: skl.fillet.Kind = if (sketch_mode.sk_tool == .fillet) .fillet else .chamfer;
                const size = cr.sizeThrough(kind, c[last]);
                const far = struct {
                    fn f(k: geom.Point, sd: skl.fillet.Corner.Side) geom.Point {
                        return .{ .x = k.x + sd.u.x * sd.reach, .y = k.y + sd.u.y * sd.reach };
                    }
                }.f;
                if (!(size > 0)) {
                    mk.say("Move away from the corner to give it a size. ");
                } else if (mk.edit(.{ .fillet = .{ .kind = kind, .a = cr.a.g, .keep_a = far(cr.k, cr.a), .b = cr.b.g, .keep_b = far(cr.k, cr.b), .size = size, .construction = cons } })) |g| {
                    made = g;
                    if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                        mk.select(it.sketch, o, false, null);
                        const an = sketch_mode.skAnalysis();
                        if (an != null and an.?.conflicting.len > 0) {
                            mk.say(if (kind == .fillet)
                                "Fillet made, but it conflicts with constraints at the corner: marked in the list; Ctrl+Z takes it back. "
                            else
                                "Chamfer made, but it conflicts with constraints at the corner: marked in the list; Ctrl+Z takes it back. ");
                        } else mk.say(if (kind == .fillet)
                            "Fillet made, the corner kept as a construction point with its constraints; its radius is in Properties. "
                        else
                            "Chamfer made, the corner kept as a construction point with its constraints; its distance is in Properties. ");
                    };
                }
            } else |err| mk.say(skCornerRefusal(err));
        },
        // A regular polygon: its centre, then a corner.
        .polygon => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            _ = mk.edit(.{ .polygon = .{ .c = c[0], .corner = c[1], .sides = sketch_mode.polygon_sides, .construction = cons } });
        },
        // A tessellation (the owner, 2026-11-28): one click inside a
        // closed path fills it, a tile centred there; its spacing, turn,
        // margin and offset are its properties after.
        .tessellate => if (sketch_mode.sk_press_ctrl and sketch_mode.sk_area_tess != null) {
            // Ctrl+click: the area joins the last tessellation made (or
            // comes out of it).
            if (mk.edit(.{ .tessellate_area = .{ .g = sketch_mode.sk_area_tess.?, .at = c[0], .level = sketch_mode.sk_area_level } })) |_| {
                mk.say("Tessellation changed: the area joined to it, or taken out of it. ");
            } else mk.say("That area cannot be joined to the tessellation. ");
        } else if (mk.edit(.{ .tessellate = .{ .at = c[0], .sides = sketch_mode.tess_sides, .whole = sketch_mode.tess_whole, .level = sketch_mode.sk_area_level } })) |g| {
            if (mk.commits()) sketch_mode.sk_area_tess = g;
            if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                mk.select(it.sketch, o, false, null);
            };
            mk.say("Tessellation made: Ctrl+click adds more areas to it; drag its center to move the pattern; its spacing, turn and margin are in Properties. ");
        } else {
            mk.say("No closed path round that place to fill. ");
        },
        .arc_centre => if (sketch_mode.skDist(c[0], c[1]) > 1e-9) {
            made = mk.edit(.{ .arc = .{ .c = c[0], .a = c[1], .b = c[2], .construction = cons, .object = true } });
            roles = .{ .{ .point = .centre }, .{ .point = .start }, .none };
        },
        // A tangent arc (the owner, 2026-11-28): from the end of a line or
        // an arc, leaving it the way it runs, to the second click; joined
        // to it and tangent there (its radius normal to a line's end; to
        // an arc, tangent).
        .arc_tangent => if (skTangentFrom(doc.sk_given[0])) |from| {
            if (skl.library.tangentArc(from.p, from.t, c[1])) |ta| {
                made = mk.edit(.{ .arc = .{ .c = ta.c, .a = ta.a, .b = ta.b, .by = .tangent, .construction = cons, .object = true } });
                if (made) |g| {
                    const at: skl.PointRef = .{ .geom = g, .role = if (ta.from_p) .start else .end };
                    _ = mk.edit(.{ .constrain = .{ .kind = .{ .coincident = .{ at, from.end } } } });
                    _ = if (from.line)
                        mk.edit(.{ .constrain = .{ .kind = .{ .normal = .{ .from = .{ .geom = g, .role = .centre }, .to = at, .line = from.end.geom } } } })
                    else
                        mk.edit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = from.end.geom, .b = g } } } });
                    roles = .{ .none, .{ .point = if (ta.from_p) .end else .start }, .none };
                    if (mk.commits()) doc.sk_given[0] = .{};
                }
            } else mk.say("The end is in line with where the arc leaves: no arc turns there. ");
        } else {
            mk.say("Start a tangent arc on the end of a line or an arc. ");
        },
        // An ellipse (the owner, 2026-11-28): its centre, the end of its
        // first axis, a point it passes through; or both ends of its first
        // axis, then a point it passes through.
        .ellipse_centre, .ellipse_axis => {
            const centre = if (sketch_mode.sk_tool == .ellipse_centre) c[0] else skMid(c[0], c[1]);
            if (ellipseMinor(centre, c[1], c[2])) |b| {
                made = mk.edit(.{ .ellipse = .{ .c = centre, .major = c[1], .b = b, .construction = cons } });
                roles = if (sketch_mode.sk_tool == .ellipse_centre) .{ .{ .point = .centre }, .{ .point = .major }, .on } else .{ .on, .{ .point = .major }, .on };
            } else mk.say("The point is on its axis: no ellipse passes through it there. ");
        },
        // An elliptical arc: its centre, the end of its first axis, where
        // it starts (it passes through), where it ends; counter-clockwise.
        .ellipse_arc => if (ellipseMinor(c[0], c[1], c[2])) |b| {
            const u: geom.Point = .{ .x = c[1].x - c[0].x, .y = c[1].y - c[0].y };
            const l = std.math.hypot(u.x, u.y);
            const v: geom.Point = .{ .x = -u.y / l * b, .y = u.x / l * b };
            const t0 = skl.ellipseParam(c[0], u, v, c[2]);
            const t1 = skl.ellipseParam(c[0], u, v, c[3]);
            made = mk.edit(.{ .ellipse = .{ .c = c[0], .major = c[1], .b = b, .ends = .{ t0, t1 }, .construction = cons } });
            roles = .{ .{ .point = .centre }, .{ .point = .major }, .{ .point = .start } };
            // Its end, locked onto something: held there.
            if (made) |g| if (doc.sk_given[3].on) |on| switch (on) {
                .point => |q| _ = mk.edit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = g, .role = .end }, q } } } }),
                .curve => |cv| _ = mk.edit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = .{ .geom = g, .role = .end }, .on = cv } } } }),
                else => {},
            };
        } else mk.say("The start is on its axis: no ellipse passes through it there. "),
        .circle_3pt => if (circleThrough(c[0], c[1], c[2])) |centre| {
            made = mk.edit(.{ .circle = .{ .c = centre, .r = sketch_mode.skDist(centre, c[0]), .construction = cons, .object = true } });
            roles = .{ .on, .on, .on };
        } else {
            mk.say("The three points are in line: no circle passes through them. ");
        },
        .arc_3pt => if (circleThrough(c[0], c[2], c[1])) |centre| {
            // From the first click to the second, through the third: the
            // way round that passes it, counter-clockwise.
            const a0 = std.math.atan2(c[0].y - centre.y, c[0].x - centre.x);
            const sweep = sketch_mode.normAngle(std.math.atan2(c[1].y - centre.y, c[1].x - centre.x) - a0);
            const through = sketch_mode.normAngle(std.math.atan2(c[2].y - centre.y, c[2].x - centre.x) - a0);
            // A three-point arc it stays (the owner, 2026-12-02): the
            // third click is its point `through`, a handle like its ends.
            if (through < sweep) {
                made = mk.edit(.{ .arc = .{ .c = centre, .a = c[0], .b = c[1], .by = .three_points, .through = c[2], .construction = cons, .object = true } });
                roles = .{ .{ .point = .start }, .{ .point = .end }, .{ .point = .through } };
            } else {
                made = mk.edit(.{ .arc = .{ .c = centre, .a = c[1], .b = c[0], .by = .three_points, .through = c[2], .construction = cons, .object = true } });
                roles = .{ .{ .point = .end }, .{ .point = .start }, .{ .point = .through } };
            }
        } else {
            mk.say("The three points are in line: no arc passes through them. ");
        },
    }
    return .{ .made = made, .roles = roles };
}

/// Where a tangent arc starts (its first click, locked onto the end of a
/// line or an arc): that end, the way the curve leaves it there (unit),
/// and whether it is a line's.
fn skTangentFrom(given: SkClickGiven) ?struct { end: skl.PointRef, p: geom.Point, t: geom.Point, line: bool } {
    const it = sketch_mode.skItem() orelse return null;
    const on = given.on orelse return null;
    const r = switch (on) {
        .point => |q| q,
        else => return null,
    };
    if (r.role != .start and r.role != .end) return null;
    if (r.geom >= it.sketch.geometry.items.len) return null;
    const s = it.sketch;
    const p = s.point(r) catch return null;
    switch (s.geometry.items[r.geom].kind) {
        .segment => |sg| {
            const a = s.val(sg.a);
            const b = s.val(sg.b);
            // Out of its end: on from its end, back from its start.
            const dx = if (r.role == .end) b.x - a.x else a.x - b.x;
            const dy = if (r.role == .end) b.y - a.y else a.y - b.y;
            const l = std.math.hypot(dx, dy);
            if (!(l > 1e-12)) return null;
            return .{ .end = r, .p = p, .t = .{ .x = dx / l, .y = dy / l }, .line = true };
        },
        .arc => |ar| {
            const cc = s.val(ar.c);
            // Counter-clockwise along it at its end; on from its start,
            // the other way.
            const rx = p.x - cc.x;
            const ry = p.y - cc.y;
            const l = std.math.hypot(rx, ry);
            if (!(l > 1e-12)) return null;
            const k: f64 = if (r.role == .end) 1 else -1;
            return .{ .end = r, .p = p, .t = .{ .x = -ry / l * k, .y = rx / l * k }, .line = false };
        },
        else => return null,
    }
}

/// The second semi-axis of the ellipse about `c` whose first runs to
/// `major` and which passes through `p`; null when there is none (on the
/// first axis, or a point at least as far along it as `major`, gives the
/// distance off the axis, if any).
fn ellipseMinor(c: geom.Point, major: geom.Point, p: geom.Point) ?f64 {
    const a = sketch_mode.skDist(c, major);
    if (!(a > 1e-9)) return null;
    const ux = (major.x - c.x) / a;
    const uy = (major.y - c.y) / a;
    const x = (p.x - c.x) * ux + (p.y - c.y) * uy;
    const y = @abs(-(p.x - c.x) * uy + (p.y - c.y) * ux);
    if (!(y > 1e-9)) return null;
    const k = 1 - (x / a) * (x / a);
    return if (k > 1e-6) y / @sqrt(k) else y;
}

/// Where a tangent circle touches (its first click, at `p`, on a curve
/// or on a point of one): the curve, the nearest point on it, and its
/// normal there (unit, either way).
fn skTangentAt(given: SkClickGiven, p: geom.Point) ?struct { curve: skl.GeomId, p: geom.Point, n: geom.Point } {
    const it = sketch_mode.skItem() orelse return null;
    const on = given.on orelse return null;
    const g: skl.GeomId = switch (on) {
        .point => |q| q.geom,
        .curve => |cv| cv,
        else => return null,
    };
    const s = it.sketch;
    if (g >= s.geometry.items.len) return null;
    const unit = struct {
        fn f(x: f64, y: f64) ?geom.Point {
            const l = std.math.hypot(x, y);
            return if (l > 1e-12) .{ .x = x / l, .y = y / l } else null;
        }
    }.f;
    // Straight: the foot of `p` on it, the normal its own.
    const Straight = struct { o: geom.Point, d: geom.Point };
    const straight: ?Straight = switch (s.geometry.items[g].kind) {
        .segment => |sg| blk: {
            const a = s.val(sg.a);
            const b = s.val(sg.b);
            break :blk .{ .o = a, .d = unit(b.x - a.x, b.y - a.y) orelse return null };
        },
        .ray => |r| blk: {
            const t = s.vars.items[r.angle];
            break :blk .{ .o = s.val(r.o), .d = .{ .x = @cos(t), .y = @sin(t) } };
        },
        .line => |l| blk: {
            const th = s.vars.items[l.theta];
            const rho = s.vars.items[l.rho];
            break :blk .{ .o = .{ .x = rho * @cos(th), .y = rho * @sin(th) }, .d = .{ .x = -@sin(th), .y = @cos(th) } };
        },
        else => null,
    };
    if (straight) |st| {
        const k = (p.x - st.o.x) * st.d.x + (p.y - st.o.y) * st.d.y;
        return .{ .curve = g, .p = .{ .x = st.o.x + k * st.d.x, .y = st.o.y + k * st.d.y }, .n = .{ .x = -st.d.y, .y = st.d.x } };
    }
    // Round: the point of it towards `p`, the normal through its centre.
    const cc: geom.Point, const r: f64 = switch (s.geometry.items[g].kind) {
        .circle => |ci| .{ s.val(ci.c), s.vars.items[ci.r] },
        .arc => |ar| .{ s.val(ar.c), sketch_mode.skDist(s.val(ar.c), s.val(ar.a)) },
        else => return null,
    };
    const n = unit(p.x - cc.x, p.y - cc.y) orelse return null;
    return .{ .curve = g, .p = .{ .x = cc.x + n.x * r, .y = cc.y + n.y * r }, .n = n };
}

/// Within this of a polar grid's centre a click's radius is 0 (mm).
fn skGridZero() f64 {
    return app.snapTol();
}

/// Follows the pointer at `p` for the polar grid's sweep (its third step).
fn skGridFollow(p: geom.Point) void {
    if ((sketch_mode.sk_tool != .polar_grid and sketch_mode.sk_tool != .dial) or doc.sk_nclicks != 2) return;
    const c = doc.sk_clicks[0];
    const first = doc.sk_clicks[1];
    if (doc.sk_grid.from == null or sketch_mode.skDist(doc.sk_grid.from.?, first) > 1e-12) {
        doc.sk_grid = .{ .from = first };
        if (sketch_mode.skDist(first, c) > skGridZero()) doc.sk_grid.t0 = std.math.atan2(first.y - c.y, first.x - c.x);
        doc.sk_grid.last = doc.sk_grid.t0;
    }
    // At the centre the angle means nothing: the sweep stays as it was.
    if (sketch_mode.skDist(p, c) <= skGridZero()) return;
    const ang = std.math.atan2(p.y - c.y, p.x - c.x);
    if (doc.sk_grid.t0 == null) {
        doc.sk_grid.t0 = ang;
        doc.sk_grid.last = ang;
        return;
    }
    var d = ang - doc.sk_grid.last.?;
    while (d > std.math.pi) d -= 2 * std.math.pi;
    while (d <= -std.math.pi) d += 2 * std.math.pi;
    doc.sk_grid.sweep = std.math.clamp(doc.sk_grid.sweep + d, -2 * std.math.pi, 2 * std.math.pi);
    doc.sk_grid.last = ang;
}

/// The polar grid the three clicks (or two and the pointer) give: centre
/// `c`, first side at `a` (its angle and radius), second at `b` (its
/// radius, and the sweep followed to it). Null when it has no area: no
/// sweep, or both radii the same.
fn skPolarGridStaged(c: geom.Point, a: geom.Point, b: geom.Point) ?struct { c: geom.Point, r: [2]f64, t: [2]f64 } {
    skGridFollow(b);
    const z = skGridZero();
    const ra = if (sketch_mode.skDist(a, c) <= z) 0 else sketch_mode.skDist(a, c);
    const rb = if (sketch_mode.skDist(b, c) <= z) 0 else sketch_mode.skDist(b, c);
    const t0 = doc.sk_grid.t0 orelse return null;
    var sweep = doc.sk_grid.sweep;
    if (@abs(sweep) > 2 * std.math.pi - std.math.degreesToRadians(4)) sweep = std.math.copysign(@as(f64, 2 * std.math.pi), sweep);
    if (@abs(sweep) < 1e-6 or @abs(ra - rb) < 1e-9) return null;
    return .{ .c = c, .r = .{ ra, rb }, .t = .{ t0, t0 + sweep } };
}

/// The dial tool's counts for the next dial: a clock's, then the last
/// set in a dial's Properties.
pub var dial_tool: struct { large: u32 = 12, small: u32 = 4 } = .{};

/// A dial's radii from its rim's: its large ticks a tenth in, its small
/// ones half that, its labels a quarter in.
pub fn dialRadii(r: f64) [4]f64 {
    return .{ r, 0.9 * r, 0.95 * r, 0.75 * r };
}

/// The dial the three clicks (or two and the pointer) give: centre `c`,
/// first angle and rim radius at `a`, last angle as the pointer went round
/// to `b` (a full turn within a few degrees of one). Null with no radius
/// or no sweep.
fn skDialStaged(c: geom.Point, a: geom.Point, b: geom.Point) ?struct { c: geom.Point, radii: [4]f64, t: [2]f64 } {
    skGridFollow(b);
    const r = sketch_mode.skDist(a, c);
    if (r <= skGridZero()) return null;
    const t0 = doc.sk_grid.t0 orelse return null;
    var sweep = doc.sk_grid.sweep;
    if (@abs(sweep) > 2 * std.math.pi - std.math.degreesToRadians(4)) sweep = std.math.copysign(@as(f64, 2 * std.math.pi), sweep);
    if (@abs(sweep) < 1e-6) return null;
    return .{ .c = c, .radii = dialRadii(r), .t = .{ t0, t0 + sweep } };
}

/// A drawing tool click's part of the geometry it made.
const SkClickRole = union(enum) {
    none,
    /// One of its points.
    point: @FieldType(skl.PointRef, "role"),
    /// One of a macro's bind points (its indices).
    node: [2]u32,
    /// A point on it.
    on,
};

/// The constraints the clicks that made geometry `g` give it (the owner,
/// 2026-11-26: typed values make constraints, not only places):
/// - a click locked onto a point: its point there coincident with it (or
///   the point on it, where the click is a point on it); onto a curve:
///   its point on the curve;
/// - a typed x or y: its point that far across or up from the sketch's
///   origin (on an axis when 0);
/// - a typed length: a segment's length, a circle's or arc's radius;
/// - a typed angle: a segment's, ray's or line's direction (horizontal or
///   vertical when it is one).
fn skClickConstraints(g: skl.GeomId, roles: [3]SkClickRole) void {
    const it = sketch_mode.skItem() orelse return;
    const kind = it.sketch.geometry.items[g].kind;
    const origin: skl.PointRef = .{ .geom = 0, .role = .point };
    const x_axis: skl.GeomId = 1;
    const y_axis: skl.GeomId = 2;
    for (roles, 0..) |role, i| {
        if (i >= skToolClicks(sketch_mode.sk_tool)) break;
        const gv = doc.sk_given[i];
        const own: ?skl.PointRef = switch (role) {
            .point => |r| .{ .geom = g, .role = r },
            .node => |ij| .{ .geom = g, .role = .node, .i = ij[0], .j = ij[1] },
            else => null,
        };
        // Locked onto something: there, whatever was typed.
        if (gv.on) |on| {
            switch (on) {
                .point => |q| if (q.geom != g) {
                    if (own) |r| {
                        _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ r, q } } } });
                    } else if (role == .on) {
                        _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = q, .on = g } } } });
                    }
                },
                .curve => |cv| if (own) |r| if (cv != g) {
                    _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = r, .on = cv } } } });
                },
                .constraint, .piece, .wire => {},
                .crossing => |x| if (own) |r| if (sketch_mode.skEdit(.{ .crossing = x })) |id| {
                    _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ r, .{ .geom = id, .role = .point } } } } });
                },
            }
            continue;
        }
        if (own) |r| {
            if (gv.typed[0]) |x| _ = if (@abs(x) < 1e-9)
                sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = r, .on = y_axis } } } })
            else
                sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .distance_x = .{ .a = origin, .b = r, .value = @abs(x) } } } });
            if (gv.typed[1]) |y| _ = if (@abs(y) < 1e-9)
                sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = r, .on = x_axis } } } })
            else
                sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .distance_y = .{ .a = origin, .b = r, .value = @abs(y) } } } });
        }
        if (i == 0) continue;
        // From the click before: a length (or radius) and an angle.
        if (gv.typed[2]) |len| if (len > 1e-9) switch (kind) {
            .segment => _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = g, .role = .start }, .b = .{ .geom = g, .role = .end }, .value = len } } } }),
            .circle, .arc => if (sketch_mode.sk_tool == .circle or (sketch_mode.sk_tool == .arc_centre and i == 1)) {
                _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .radius = .{ .g = g, .value = len } } } });
            },
            else => {},
        };
        if (gv.typed[3]) |deg| switch (kind) {
            .segment, .ray, .line => {
                const m = @mod(deg, 180);
                if (@abs(m) < 1e-9 or @abs(m - 180) < 1e-9) {
                    _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = g } } } });
                } else if (@abs(m - 90) < 1e-9) {
                    _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .vertical = .{ .geom = g } } } });
                } else {
                    // From the x axis (its direction points left, at
                    // 180°, but an angle holds a half turn either way).
                    _ = sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .angle = .{ .a = x_axis, .b = g, .value = deg * std.math.pi / 180 } } } });
                }
            },
            else => {},
        };
    }
}

/// The centre of the circle through three points; null when they are in
/// line.
pub fn circleThrough(a: geom.Point, b: geom.Point, c: geom.Point) ?geom.Point {
    const d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y));
    if (@abs(d) < 1e-12) return null;
    const a2 = a.x * a.x + a.y * a.y;
    const b2 = b.x * b.x + b.y * b.y;
    const c2 = c.x * c.x + c.y * c.y;
    return .{
        .x = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d,
        .y = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d,
    };
}

// Constraints from the selection --------------------------------------------------

pub const SkKind = enum { coincident, horizontal, vertical, point_on, distance, distance_x, distance_y, radius, diameter, angle, fixed, parallel, perpendicular, tangent, equal, symmetric };

/// Where the selection names a joint: two curves (segments, arcs,
/// Béziers) with an end of each at one place, or (one point chosen) the
/// joint there; for an angle, not two straight ones (those take Angle).
fn skJointFor(s: *const skl.Sketch, p: SkSelParts) ?[2]skl.PointRef {
    const tol = 1e-6;
    const ends = [_]@FieldType(skl.PointRef, "role"){ .start, .end };
    const has = struct {
        fn f(sk: *const skl.Sketch, g: skl.GeomId) bool {
            if (g >= sk.geometry.items.len) return false;
            return switch (sk.geometry.items[g].kind) {
                .segment, .arc, .bezier => true,
                else => false,
            };
        }
    }.f;
    if (p.np == 0 and p.nc == 2) {
        const a = p.curves[0];
        const b = p.curves[1];
        if (a == b or !has(s, a) or !has(s, b)) return null;
        for (ends) |ra| for (ends) |rb| {
            const ea: skl.PointRef = .{ .geom = a, .role = ra };
            const eb: skl.PointRef = .{ .geom = b, .role = rb };
            const qa = s.point(ea) catch continue;
            const qb = s.point(eb) catch continue;
            if (@abs(qa.x - qb.x) < tol and @abs(qa.y - qb.y) < tol) return .{ ea, eb };
        };
        return null;
    }
    // One end chosen: the other curve's end at the same place.
    if (p.np == 1 and p.nc == 0) {
        const r = p.points[0];
        if (r.role != .start and r.role != .end) return null;
        if (!has(s, r.geom)) return null;
        const q = s.point(r) catch return null;
        for (s.geometry.items, 0..) |_, gi| {
            const g: skl.GeomId = @intCast(gi);
            if (g == r.geom or !has(s, g) or s.geometry.items[g].removed) continue;
            for (ends) |rb| {
                const eb: skl.PointRef = .{ .geom = g, .role = rb };
                const qb = s.point(eb) catch continue;
                if (@abs(q.x - qb.x) < tol and @abs(q.y - qb.y) < tol) return .{ r, eb };
            }
        }
    }
    return null;
}

/// The way a curve leaves its end `r` into the curve (unit), as
/// `Local.endDirection` has it.
fn skEndDir(s: *const skl.Sketch, r: skl.PointRef) ?geom.Point {
    if (r.geom >= s.geometry.items.len) return null;
    const q = s.point(r) catch return null;
    const at_start = r.role == .start;
    const d: geom.Point = switch (s.geometry.items[r.geom].kind) {
        .segment, .bezier => blk: {
            const role: @FieldType(skl.PointRef, "role") = switch (s.geometry.items[r.geom].kind) {
                .segment => if (at_start) .end else .start,
                else => if (at_start) .control1 else .control2,
            };
            const o = s.point(.{ .geom = r.geom, .role = role }) catch return null;
            break :blk .{ .x = o.x - q.x, .y = o.y - q.y };
        },
        .arc => blk: {
            const c = s.point(.{ .geom = r.geom, .role = .centre }) catch return null;
            const v: geom.Point = .{ .x = q.x - c.x, .y = q.y - c.y };
            break :blk if (at_start) .{ .x = -v.y, .y = v.x } else .{ .x = v.y, .y = -v.x };
        },
        else => return null,
    };
    const l = @sqrt(d.x * d.x + d.y * d.y);
    if (l < 1e-12) return null;
    return .{ .x = d.x / l, .y = d.y / l };
}

/// Before a joint angle is made: a Bézier's handle at the joint turned
/// to meet it (the second curve's, else the first's), so the handle
/// moves rather than the least change the solve would find moving the
/// rest (the owner, 2026-12-01).
fn skJointHandleFirst(j: anytype) void {
    const it = sketch_mode.skItem() orelse return;
    const s = it.sketch;
    const da = skEndDir(s, j.a) orelse return;
    const db = skEndDir(s, j.b) orelse return;
    const cv = @cos(j.value);
    const sv = @sin(j.value);
    // b's way out: a's way in turned by the value; a's: the reverse.
    const want_b: geom.Point = .{ .x = -(da.x * cv - da.y * sv), .y = -(da.x * sv + da.y * cv) };
    const want_a: geom.Point = .{ .x = -(db.x * cv + db.y * sv), .y = -(-db.x * sv + db.y * cv) };
    for ([_]struct { r: skl.PointRef, d: geom.Point }{ .{ .r = j.b, .d = want_b }, .{ .r = j.a, .d = want_a } }) |e| {
        if (e.r.geom >= s.geometry.items.len or s.geometry.items[e.r.geom].kind != .bezier) continue;
        const h: skl.PointRef = .{ .geom = e.r.geom, .role = if (e.r.role == .start) .control1 else .control2 };
        const q = s.point(e.r) catch return;
        const hp = s.point(h) catch return;
        const len = sketch_mode.skDist(q, hp);
        _ = sketch_mode.skEdit(.{ .drag = .{ .p = h, .to = .{ .x = q.x + e.d.x * len, .y = q.y + e.d.y * len } } });
        return;
    }
}

/// A joint (`skJointFor`) with a curve at it.
fn skCurvedJoint(s: *const skl.Sketch, p: SkSelParts) ?[2]skl.PointRef {
    const j = skJointFor(s, p) orelse return null;
    if (skIsStraight(s, j[0].geom) and skIsStraight(s, j[1].geom)) return null;
    return j;
}

const SkSelParts = struct {
    points: [8]skl.PointRef = undefined,
    np: usize = 0,
    curves: [8]skl.GeomId = undefined,
    nc: usize = 0,
};

fn skParts() SkSelParts {
    var out: SkSelParts = .{};
    for (sketch_draw.skEffective(dvui.currentWindow().arena())) |p| switch (p) {
        .point => |r| if (out.np < 8) {
            out.points[out.np] = r;
            out.np += 1;
        },
        .curve => |g| if (out.nc < 8) {
            out.curves[out.nc] = g;
            out.nc += 1;
        },
        .constraint => {},
        .piece => |f| if (out.nc < 8) {
            out.curves[out.nc] = f.geom;
            out.nc += 1;
        },
        // A stand-in, made a point when the constraint is (`skMakeCrossings`).
        .crossing => |x| if (out.np < 8) {
            out.points[out.np] = skCrossingRef(x);
            out.np += 1;
        },
        .wire => {},
    };
    return out;
}

/// A selected crossing's stand-in point reference, until it is made a
/// point: an ID past any geometry.
fn skCrossingRef(x: skl.pieces.Crossing) skl.PointRef {
    for (doc.sk_sel.items, 0..) |p, i| switch (p) {
        .crossing => |y| if (std.meta.eql(x, y)) return .{ .geom = std.math.maxInt(u32) - @as(u32, @intCast(i)), .role = .point },
        else => {},
    };
    return .{ .geom = std.math.maxInt(u32), .role = .point };
}

/// Where point `r` is: a selected crossing's stand-in, or a point of the
/// sketch.
fn skPartPoint(s: *const skl.Sketch, r: skl.PointRef) ?geom.Point {
    if (r.geom >= std.math.maxInt(u32) - 64) {
        const i = std.math.maxInt(u32) - r.geom;
        if (i < doc.sk_sel.items.len) switch (doc.sk_sel.items[i]) {
            .crossing => |x| return x.at,
            else => {},
        };
        return null;
    }
    return s.point(r) catch null;
}

/// The selected crossings made points (each held on both its curves),
/// put in the selection in their place: what a constraint tool does
/// before it constrains.
fn skMakeCrossings() void {
    for (doc.sk_sel.items) |*p| switch (p.*) {
        .crossing => |x| {
            const id = sketch_mode.skEdit(.{ .crossing = x }) orelse continue;
            p.* = .{ .point = .{ .geom = id, .role = .point } };
        },
        else => {},
    };
}

/// The sketch selection keeps only what the sketch still has: an undo, or
/// an object made again, can take pieces away under it.
pub fn skPruneSelection() void {
    const it = sketch_mode.skItem() orelse return;
    const s = it.sketch;
    var i: usize = doc.sk_sel.items.len;
    while (i > 0) {
        i -= 1;
        const keep = switch (doc.sk_sel.items[i]) {
            .curve => |g| g < s.geometry.items.len and !s.geometry.items[g].removed,
            .point => |r| r.geom < s.geometry.items.len and !s.geometry.items[r.geom].removed,
            .constraint => |c| c < s.constraints.items.len,
            .piece => |f| f.geom < s.geometry.items.len and !s.geometry.items[f.geom].removed,
            .crossing => |x| x.a < s.geometry.items.len and !s.geometry.items[x.a].removed and x.b < s.geometry.items.len and !s.geometry.items[x.b].removed,
            .wire => |w| skl.wires.get(s, w) != null,
        };
        if (!keep) _ = doc.sk_sel.orderedRemove(i);
    }
    if (doc.sk_sel.items.len == 0) doc.sk_clicked.clearRetainingCapacity();
    var k: usize = doc.sk_clicked.items.len;
    while (k > 0) {
        k -= 1;
        const g = switch (doc.sk_clicked.items[k].pick) {
            .curve => |c| c,
            .point => |r| r.geom,
            .constraint, .crossing, .piece, .wire => continue,
        };
        if (g >= s.geometry.items.len or s.geometry.items[g].removed) _ = doc.sk_clicked.orderedRemove(k);
    }
}

fn skIsStraight(s: *const skl.Sketch, g: skl.GeomId) bool {
    return switch (s.geometry.items[g].kind) {
        .segment, .line, .ray => true,
        else => false,
    };
}

fn skIsRound(s: *const skl.Sketch, g: skl.GeomId) bool {
    return switch (s.geometry.items[g].kind) {
        .circle, .arc => true,
        else => false,
    };
}

/// FreeCAD's Horizontal/Vertical (A): horizontal or vertical, whichever
/// the selection (two points, or its first straight curve) is nearer now.
pub fn skHorizontalOrVertical() SkKind {
    const it = sketch_mode.skItem() orelse return .horizontal;
    const s = it.sketch;
    const p = skParts();
    var d: ?struct { x: f64, y: f64 } = null;
    if (p.np == 2 and p.nc == 0) {
        if (skPartPoint(s, p.points[0])) |a| if (skPartPoint(s, p.points[1])) |b| {
            d = .{ .x = b.x - a.x, .y = b.y - a.y };
        };
    } else if (p.np == 0 and p.nc > 0 and skIsStraight(s, p.curves[0])) {
        if (sketch_mode.skLineOf(s, s.geometry.items[p.curves[0]])) |l| d = .{ .x = l.d.x, .y = l.d.y };
    }
    const v = d orelse return .horizontal;
    return if (@abs(v.y) > @abs(v.x)) .vertical else .horizontal;
}

/// FreeCAD's Radius/Diameter (R): a whole circle's diameter, an arc's
/// radius (by the first chosen).
pub fn skRadiusOrDiameter() SkKind {
    const it = sketch_mode.skItem() orelse return .radius;
    const s = it.sketch;
    const p = skParts();
    if (p.nc == 0) return .radius;
    return switch (s.geometry.items[p.curves[0]].kind) {
        .circle => .diameter,
        else => .radius,
    };
}

/// The constraints `kind` makes from the selection: how many (0 when it
/// does not fit), into `out`.
pub fn skConstraintsFor(kind: SkKind, out: []skl.Constraint) usize {
    const it = sketch_mode.skItem() orelse return 0;
    const s = it.sketch;
    const p = skParts();
    var n: usize = 0;
    switch (kind) {
        .coincident => if (p.np == 2 and p.nc == 0) {
            out[0] = .{ .kind = .{ .coincident = .{ p.points[0], p.points[1] } } };
            n = 1;
        },
        .horizontal, .vertical => {
            if (p.np == 2 and p.nc == 0) {
                const lin: skl.Linear = .{ .points = .{ p.points[0], p.points[1] } };
                out[0] = if (kind == .horizontal) .{ .kind = .{ .horizontal = lin } } else .{ .kind = .{ .vertical = lin } };
                n = 1;
            } else if (p.np == 0 and p.nc > 0) {
                for (p.curves[0..p.nc]) |g| {
                    if (!skIsStraight(s, g)) return 0;
                    out[n] = if (kind == .horizontal) .{ .kind = .{ .horizontal = .{ .geom = g } } } else .{ .kind = .{ .vertical = .{ .geom = g } } };
                    n += 1;
                }
            }
        },
        .point_on => if (p.np == 1 and p.nc == 1 and s.geometry.items[p.curves[0]].kind != .point) {
            out[0] = .{ .kind = .{ .point_on = .{ .p = p.points[0], .on = p.curves[0] } } };
            n = 1;
        },
        .distance, .distance_x, .distance_y => {
            var a: skl.PointRef = undefined;
            var b: skl.PointRef = undefined;
            if (p.np == 2 and p.nc == 0) {
                a = p.points[0];
                b = p.points[1];
            } else if (p.np == 0 and p.nc == 1 and s.geometry.items[p.curves[0]].kind == .segment) {
                a = .{ .geom = p.curves[0], .role = .start };
                b = .{ .geom = p.curves[0], .role = .end };
            } else if (kind == .distance and p.np == 0 and p.nc > 0 and skIsRound(s, p.curves[0])) {
                // A circle or arc: its diameter (D across it).
                return skConstraintsFor(.diameter, out);
            } else if (kind == .distance and p.np == 1 and p.nc == 1 and skIsStraight(s, p.curves[0])) {
                const q = skPartPoint(s, p.points[0]) orelse return 0;
                const l = sketch_mode.skLineOf(s, s.geometry.items[p.curves[0]]) orelse return 0;
                const d = @abs((q.x - l.p.x) * l.d.y - (q.y - l.p.y) * l.d.x);
                out[0] = .{ .kind = .{ .line_distance = .{ .p = p.points[0], .line = p.curves[0], .value = d } } };
                return 1;
            } else return 0;
            const pa = skPartPoint(s, a) orelse return 0;
            const pb = skPartPoint(s, b) orelse return 0;
            out[0] = switch (kind) {
                .distance => .{ .kind = .{ .distance = .{ .a = a, .b = b, .value = sketch_mode.skDist(pa, pb) } } },
                .distance_x => .{ .kind = .{ .distance_x = .{ .a = a, .b = b, .value = pb.x - pa.x } } },
                else => .{ .kind = .{ .distance_y = .{ .a = a, .b = b, .value = pb.y - pa.y } } },
            };
            n = 1;
        },
        .radius, .diameter => if (p.np == 0 and p.nc > 0) {
            for (p.curves[0..p.nc]) |g| {
                if (!skIsRound(s, g)) return 0;
                const r = switch (s.geometry.items[g].kind) {
                    .circle => |ci| s.vars.items[ci.r],
                    .arc => |ar| sketch_mode.skDist(sketch_mode.skVal(s, ar.a), sketch_mode.skVal(s, ar.c)),
                    else => unreachable,
                };
                out[n] = if (kind == .diameter) .{ .kind = .{ .diameter = .{ .g = g, .value = 2 * r } } } else .{ .kind = .{ .radius = .{ .g = g, .value = r } } };
                n += 1;
            }
        },
        // Two curves whose ends meet, not both straight: the turn at
        // their joint, as it is now.
        .angle => if (skCurvedJoint(s, p)) |j| {
            var c: skl.Constraint = .{ .kind = .{ .joint_angle = .{ .a = j[0], .b = j[1] } } };
            c.kind.joint_angle.value = s.measure(c) orelse 0;
            out[0] = c;
            n = 1;
        } else if (p.np == 0 and (p.nc == 1 or p.nc == 2)) {
            const ga = if (p.nc == 2) p.curves[0] else skl.h_axis;
            const gb = p.curves[p.nc - 1];
            if (!skIsStraight(s, ga) or !skIsStraight(s, gb)) return 0;
            const la = sketch_mode.skLineOf(s, s.geometry.items[ga]) orelse return 0;
            const lb = sketch_mode.skLineOf(s, s.geometry.items[gb]) orelse return 0;
            const v = std.math.atan2(la.d.x * lb.d.y - la.d.y * lb.d.x, la.d.x * lb.d.x + la.d.y * lb.d.y);
            out[0] = .{ .kind = .{ .angle = .{ .a = ga, .b = gb, .value = v } } };
            n = 1;
        },
        .fixed => if (p.np > 0 and p.nc == 0) {
            for (p.points[0..p.np]) |r| {
                out[n] = .{ .kind = .{ .fixed = .{ .p = r, .at = skPartPoint(s, r) orelse return 0 } } };
                n += 1;
            }
        },
        .parallel, .perpendicular => if (p.np == 0 and p.nc == 2 and skIsStraight(s, p.curves[0]) and skIsStraight(s, p.curves[1])) {
            out[0] = if (kind == .parallel) .{ .kind = .{ .parallel = .{ .a = p.curves[0], .b = p.curves[1] } } } else .{ .kind = .{ .perpendicular = .{ .a = p.curves[0], .b = p.curves[1] } } };
            n = 1;
        },
        // Two curves whose ends meet: a smooth joint, the path going on
        // along one tangent there (the owner, 2026-12-01).
        .tangent => if (skJointFor(s, p)) |j| {
            out[0] = .{ .kind = .{ .joint_angle = .{ .a = j[0], .b = j[1], .value = 0 } } };
            n = 1;
        } else if (p.np == 0 and p.nc == 2) {
            const a = p.curves[0];
            const b = p.curves[1];
            const ok = (skIsRound(s, a) and skIsRound(s, b)) or (skIsRound(s, a) and skIsStraight(s, b)) or (skIsStraight(s, a) and skIsRound(s, b));
            if (ok) {
                out[0] = .{ .kind = .{ .tangent = .{ .a = a, .b = b } } };
                n = 1;
            }
        },
        // The first with each of the others: all segments, or all round.
        .equal => if (p.np == 0 and p.nc >= 2) {
            const round = skIsRound(s, p.curves[0]);
            for (p.curves[0..p.nc]) |g| {
                if (round != skIsRound(s, g)) return 0;
                if (!round and s.geometry.items[g].kind != .segment) return 0;
            }
            for (p.curves[1..p.nc]) |g| {
                out[n] = .{ .kind = .{ .equal = .{ .a = p.curves[0], .b = g } } };
                n += 1;
            }
        },
        // Two points about a straight geometry, or about a third point.
        .symmetric => {
            if (p.np == 2 and p.nc == 1 and skIsStraight(s, p.curves[0])) {
                out[0] = .{ .kind = .{ .symmetric = .{ .p = p.points[0], .q = p.points[1], .line = p.curves[0] } } };
                n = 1;
            } else if (p.np == 3 and p.nc == 0) {
                out[0] = .{ .kind = .{ .symmetric = .{ .p = p.points[0], .q = p.points[1], .point = p.points[2] } } };
                n = 1;
            }
        },
    }
    return n;
}

/// Adds the constraints `kind` makes from the selection; a dimension then
/// opens for its value.
pub fn skConstrain(kind: SkKind, area: dvui.Rect.Physical) void {
    var buf: [8]skl.Constraint = undefined;
    if (skConstraintsFor(kind, &buf) == 0) {
        app.tell("That constraint does not fit what is selected. ");
        return;
    }
    // Crossings chosen become points first, then the constraint names them.
    skMakeCrossings();
    const n = skConstraintsFor(kind, &buf);
    if (n == 0) {
        app.tell("That constraint does not fit what is selected. ");
        return;
    }
    var last: ?u32 = null;
    for (buf[0..n]) |c| {
        if (c.kind == .joint_angle) skJointHandleFirst(c.kind.joint_angle);
        last = sketch_mode.skEdit(.{ .constrain = c });
    }
    doc.sk_sel.clearRetainingCapacity();
    if (last) |id| switch (kind) {
        .distance, .distance_x, .distance_y, .radius, .diameter, .angle => {
            skTurnClearOfOthers(id);
            const at = skDimAnchor(area, id) orelse dvui.Point.Physical{ .x = area.x + area.w / 2, .y = area.y + area.h / 2 };
            doc.sk_dim = .{ .c = id, .at = at };
        },
        else => {},
    };
}

/// D: a distance or diameter as the selection takes one; else, a divided
/// path chosen, or curves making one path (a Bézier, a run of pieces),
/// its length held (the owner, 2026-11-30).
pub fn skDistanceOrPathLength(area: dvui.Rect.Physical) void {
    var buf: [8]skl.Constraint = undefined;
    const it = sketch_mode.skItem() orelse return;
    const wire_chosen = sketch_draw.skSelectedWire(it.sketch) != null;
    if (!wire_chosen and skConstraintsFor(.distance, &buf) > 0) return skConstrain(.distance, area);
    const w = sketch_draw.skPathToHold() orelse return skConstrain(.distance, area);
    sketch_draw.sk_last_area = area;
    sketch_draw.skHoldWireLength(w, false);
}

/// A new radius or diameter on a curve that has one already: turned a
/// quarter turn from it, so the two do not lie on one another.
fn skTurnClearOfOthers(id: skl.ConstraintId) void {
    const it = sketch_mode.skItem() orelse return;
    const s = it.sketch;
    if (id >= s.constraints.items.len) return;
    const c = s.constraints.items[id];
    const m = skRound(s, c) orelse return;
    const g = switch (c.kind) {
        inline .radius, .diameter => |r| r.g,
        else => return,
    };
    var n: f64 = 0;
    for (s.constraints.items, 0..) |o, oi| {
        if (oi == id) continue;
        switch (o.kind) {
            inline .radius, .diameter => |r| if (r.g == g) {
                n += 1;
            },
            else => {},
        }
    }
    if (n == 0) return;
    var pl = c.place;
    pl.angle = m.default_angle - n * std.math.pi / 2.0;
    _ = sketch_mode.skEdit(.{ .place = .{ .c = id, .place = pl } });
}

/// A constraint's value as shown: lengths in the document's units, angles
/// in degrees.
pub fn skShownValue(c: skl.Constraint) ?f64 {
    return switch (c.kind) {
        inline .distance, .distance_x, .distance_y => |d| d.value * app.docUnits().perMm(),
        .line_distance => |d| d.value * app.docUnits().perMm(),
        inline .radius, .diameter => |r| r.value * app.docUnits().perMm(),
        .path_length => |pl| pl.value * app.docUnits().perMm(),
        .angle => |a| a.value * 180 / std.math.pi,
        .joint_angle => |j| j.value * 180 / std.math.pi,
        else => null,
    };
}

/// Where an angle between two segments is marked: inside the corner
/// where their nearest ends meet, a little way towards their middles.
fn skCornerAnchor(s: *const skl.Sketch, a: skl.GeomId, b: skl.GeomId) ?geom.Point {
    if (a >= s.geometry.items.len or b >= s.geometry.items.len) return null;
    const sa = switch (s.geometry.items[a].kind) {
        .segment => |sg| [2]geom.Point{ sketch_mode.skVal(s, sg.a), sketch_mode.skVal(s, sg.b) },
        else => return null,
    };
    const sb = switch (s.geometry.items[b].kind) {
        .segment => |sg| [2]geom.Point{ sketch_mode.skVal(s, sg.a), sketch_mode.skVal(s, sg.b) },
        else => return null,
    };
    var q = skMid(sa[0], sb[0]);
    var bd: f64 = std.math.inf(f64);
    for (sa) |pa| for (sb) |pb| {
        const d = sketch_mode.skDist(pa, pb);
        if (d < bd) {
            bd = d;
            q = skMid(pa, pb);
        }
    };
    const m = skMid(skMid(sa[0], sa[1]), skMid(sb[0], sb[1]));
    return .{ .x = q.x + 0.9 * (m.x - q.x), .y = q.y + 0.9 * (m.y - q.y) };
}

/// Sets of equal sizes and angles in a sketch (the owner, 2026-11-24:
/// where a number of values are equal, one annotation: θ = 108°, s =
/// 10.48): the equal and equal-angle constraints joined into sets by what
/// they share, each set named (s, s′, s″ for lengths; r … for radii; θ …
/// for angles), each member marked with the equal symbol (= for sizes, ≅ for angles; the
/// owner: the user will know what θ and s mean), the value noted once.
pub const EqualSets = struct {
    pub const Member = struct { kind: enum { len, radius, angle }, a: skl.GeomId, b: skl.GeomId = 0 };
    members: std.ArrayList(Member) = .empty,
    parent: std.ArrayList(usize) = .empty,
    /// Each member's set (its root's index into `names`).
    set_of: []usize = &.{},
    names: std.ArrayList([]const u8) = .empty,
    /// Per set: its kind's member, for the value.
    first: std.ArrayList(usize) = .empty,

    fn find(e: *EqualSets, i: usize) usize {
        var x = i;
        while (e.parent.items[x] != x) x = e.parent.items[x];
        return x;
    }

    fn add(e: *EqualSets, ar: std.mem.Allocator, m: Member) usize {
        for (e.members.items, 0..) |x, i| if (std.meta.eql(x, m)) return i;
        e.members.append(ar, m) catch return 0;
        e.parent.append(ar, e.members.items.len - 1) catch {};
        return e.members.items.len - 1;
    }

    pub fn pair(c: skl.Constraint, s: *const skl.Sketch) ?[2]Member {
        return switch (c.kind) {
            .equal => |q| blk: {
                const round = q.a < s.geometry.items.len and s.geometry.items[q.a].kind != .segment;
                const k: @FieldType(Member, "kind") = if (round) .radius else .len;
                break :blk .{ .{ .kind = k, .a = q.a }, .{ .kind = k, .a = q.b } };
            },
            .equal_angle => |q| .{ .{ .kind = .angle, .a = q.a, .b = q.b }, .{ .kind = .angle, .a = q.c, .b = q.d } },
            else => null,
        };
    }

    pub fn build(e: *EqualSets, ar: std.mem.Allocator, s: *const skl.Sketch) void {
        for (s.constraints.items, 0..) |c, ci| {
            if (skConstraintTucked(s, @intCast(ci))) continue;
            const pr = pair(c, s) orelse continue;
            const i = e.add(ar, pr[0]);
            const j = e.add(ar, pr[1]);
            if (i >= e.parent.items.len or j >= e.parent.items.len) continue;
            const ri = e.find(i);
            const rj = e.find(j);
            if (ri != rj) e.parent.items[rj] = ri;
        }
        e.set_of = ar.alloc(usize, e.members.items.len) catch return;
        var roots: std.ArrayList(usize) = .empty;
        var counts = [3]usize{ 0, 0, 0 };
        for (e.members.items, 0..) |m, i| {
            const r = e.find(i);
            const k = for (roots.items, 0..) |x, n| {
                if (x == r) break n;
            } else blk: {
                roots.append(ar, r) catch return;
                const base: []const u8 = switch (m.kind) {
                    .len => "s",
                    .radius => "r",
                    .angle => "θ",
                };
                const n = counts[@backingInt(m.kind)];
                counts[@backingInt(m.kind)] += 1;
                const name = switch (n) {
                    0 => base,
                    1 => std.fmt.allocPrint(ar, "{s}′", .{base}) catch base,
                    2 => std.fmt.allocPrint(ar, "{s}″", .{base}) catch base,
                    else => std.fmt.allocPrint(ar, "{s}{d}", .{ base, n + 1 }) catch base,
                };
                e.names.append(ar, name) catch return;
                e.first.append(ar, i) catch return;
                break :blk roots.items.len - 1;
            };
            e.set_of[i] = k;
        }
    }
};

/// Where a set member is marked, in the sketch's frame.
pub fn skMemberAt(s: *const skl.Sketch, m: EqualSets.Member) ?geom.Point {
    if (m.a >= s.geometry.items.len) return null;
    return switch (m.kind) {
        .angle => skCornerAnchor(s, m.a, m.b),
        .len => switch (s.geometry.items[m.a].kind) {
            .segment => |sg| skMid(sketch_mode.skVal(s, sg.a), sketch_mode.skVal(s, sg.b)),
            else => null,
        },
        .radius => switch (s.geometry.items[m.a].kind) {
            .circle => |ci| blk: {
                const cc = sketch_mode.skVal(s, ci.c);
                const r = s.vars.items[ci.r];
                break :blk .{ .x = cc.x + r * 0.7071, .y = cc.y + r * 0.7071 };
            },
            .arc => |a| skArcMid(sketch_mode.skVal(s, a.c), sketch_mode.skVal(s, a.a), sketch_mode.skVal(s, a.b)),
            else => null,
        },
    };
}

/// A set's value now: a length or radius (document units), or an angle
/// (degrees, 0 to 180).
fn skMemberValue(s: *const skl.Sketch, m: EqualSets.Member) ?f64 {
    if (m.a >= s.geometry.items.len) return null;
    return switch (m.kind) {
        .angle => blk: {
            var v = s.measure(.{ .kind = .{ .angle = .{ .a = m.a, .b = m.b, .value = 0 } } }) orelse return null;
            if (v < 0) v += std.math.pi;
            break :blk v * 180 / std.math.pi;
        },
        .len => switch (s.geometry.items[m.a].kind) {
            .segment => |sg| sketch_mode.skDist(sketch_mode.skVal(s, sg.a), sketch_mode.skVal(s, sg.b)) * app.docUnits().perMm(),
            else => null,
        },
        .radius => switch (s.geometry.items[m.a].kind) {
            .circle => |ci| s.vars.items[ci.r] * app.docUnits().perMm(),
            .arc => |a| sketch_mode.skDist(sketch_mode.skVal(s, a.c), sketch_mode.skVal(s, a.a)) * app.docUnits().perMm(),
            else => null,
        },
    };
}

/// Each equal set's members marked with its name, and its value noted
/// once, at the middle of its members (sets meeting there stacked).
/// An object's own constraints (its shape's contract: a round-rect's
/// perpendicular sides, a polygon's equal sides) are not marked unless
/// the object is being worked inside (a second click into it), or one of
/// them is in trouble (the owner, 2026-11-29: they say nothing while the
/// object is used whole). Its parameters are in Properties.
pub fn skConstraintTucked(s: *const skl.Sketch, ci: skl.ConstraintId) bool {
    if (!skl.composite.sealedConstraint(s, ci)) return false;
    const o = s.groups.objectOf(s.constraints.items[ci].group);
    if (sketch_draw.skInside(s)) |in| if (in == o) return false;
    if (doc.sk_an) |an| {
        for (an.conflicting) |k| if (k == ci) return false;
        for (an.redundant) |k| if (k == ci) return false;
    }
    return true;
}

pub fn skDrawEqualSets(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, e: *const EqualSets) void {
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const colour = app.colors.guide;
    for (e.members.items) |m| {
        const at = skMemberAt(s, m) orelse continue;
        const q = sketch_mode.skPx(area, it, at);
        // The equal constraint's own symbol; the note names the set.
        const mark: []const u8 = if (m.kind == .angle) "≅" else "=";
        canvas_dims.strokeText(mark, .{ .at = .{ .x = q.x, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
    }
    var placed: std.ArrayList(dvui.Point.Physical) = .empty;
    const ar = dvui.currentWindow().arena();
    for (e.names.items, 0..) |name, k| {
        var sum: geom.Point = .{ .x = 0, .y = 0 };
        var n: f64 = 0;
        for (e.members.items, 0..) |m, i| {
            if (e.set_of[i] != k) continue;
            const at = skMemberAt(s, m) orelse continue;
            sum.x += at.x;
            sum.y += at.y;
            n += 1;
        }
        if (n == 0) continue;
        var q = sketch_mode.skPx(area, it, .{ .x = sum.x / n, .y = sum.y / n });
        // Below the middle (a centre point is often there), clear of any
        // note already there.
        q.y += 2 * canvas_dims.dim_cap * px;
        for (placed.items) |o| if (@abs(o.x - q.x) < 40 * px and @abs(o.y - q.y) < 1.8 * canvas_dims.dim_cap * px) {
            q.y = o.y + 1.8 * canvas_dims.dim_cap * px;
        };
        placed.append(ar, q) catch {};
        const m = e.members.items[e.first.items[k]];
        const v = skMemberValue(s, m) orelse continue;
        var buf: [48]u8 = undefined;
        const text = if (m.kind == .angle)
            std.fmt.bufPrint(&buf, "{s} = {d:.1}°", .{ name, v }) catch name
        else
            std.fmt.bufPrint(&buf, "{s} = {d:.2}", .{ name, v }) catch name;
        canvas_dims.strokeText(text, .{ .at = .{ .x = q.x, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
    }
}

/// What equal angles come to now (degrees, 0 to 180): the second
/// angle's reading, as lines (modulo a half turn).
fn skEqualAngle(c: skl.Constraint) ?f64 {
    const e = switch (c.kind) {
        .equal_angle => |x| x,
        else => return null,
    };
    const it = sketch_mode.skItem() orelse return null;
    var v = it.sketch.measure(.{ .kind = .{ .angle = .{ .a = e.c, .b = e.d, .value = 0 } } }) orelse return null;
    if (v < 0) v += std.math.pi;
    return v * 180 / std.math.pi;
}

/// Whether a constraint's value is an angle (shown in degrees, and may
/// be negative).
pub fn skIsAngle(c: skl.Constraint) bool {
    return c.kind == .angle or c.kind == .joint_angle;
}

pub fn skFromShown(c: skl.Constraint, v: f64) f64 {
    return switch (c.kind) {
        .angle, .joint_angle => v * std.math.pi / 180,
        else => v / app.docUnits().perMm(),
    };
}

pub fn skConstraintText(buf: []u8, c: skl.Constraint) []const u8 {
    const unit = app.docUnits().symbol();
    const name: []const u8 = switch (c.kind) {
        .coincident => "Coincident",
        .horizontal => "Horizontal",
        .vertical => "Vertical",
        .point_on => "On object",
        .fixed => "Locked",
        .distance => "Distance",
        .distance_x => "Horizontal distance",
        .distance_y => "Vertical distance",
        .line_distance => "Distance to line",
        .radius => "Radius",
        .diameter => "Diameter",
        .angle => "Angle",
        .parallel => "Parallel",
        .perpendicular => "Perpendicular",
        .tangent => "Tangent",
        .equal => "Equal",
        .symmetric => "Symmetric",
        .normal => "Normal",
        .direction => "Direction",
        .equal_distance => "Equal distance",
        .equal_angle => "Equal angles",
        .path_length => |pl| if (pl.per_part) "Path part length" else "Path length",
        .joint_angle => |j| if (j.value == 0) "Smooth joint" else "Joint angle",
    };
    // Implied: shown, not solved (it follows from the rest).
    if (!c.driving and !c.isDimension()) {
        if (c.kind == .equal_angle) if (skEqualAngle(c)) |v| return std.fmt.bufPrint(buf, "{s}, implied ({d:.3}°)", .{ name, v }) catch name;
        return std.fmt.bufPrint(buf, "{s}, implied", .{name}) catch name;
    }
    // Equal angles: what they come to, followed (in parentheses).
    if (c.kind == .equal_angle) if (skEqualAngle(c)) |v| return std.fmt.bufPrint(buf, "{s} ({d:.3}°)", .{ name, v }) catch name;
    if (skShownValue(c)) |v| {
        const u = if (skIsAngle(c)) "°" else unit;
        // A reference dimension in parentheses; an expression before what
        // it comes to.
        const open: []const u8 = if (c.driving) "" else "(";
        const close: []const u8 = if (c.driving) "" else ")";
        if (c.expr.len > 0) return std.fmt.bufPrint(buf, "{s}{s} = {s}  ({d:.3}{s}){s}", .{ open, name, c.expr, v, u, close }) catch name;
        return std.fmt.bufPrint(buf, "{s}{s} {d:.3}{s}{s}", .{ open, name, v, u, close }) catch name;
    }
    return name;
}

/// Where a constraint's glyph or value is drawn, on the screen.
pub fn skDimAnchor(area: dvui.Rect.Physical, id: skl.ConstraintId) ?dvui.Point.Physical {
    const it = sketch_mode.skItem() orelse return null;
    const p = skAnchor(it.sketch, it.sketch.constraints.items[id]) orelse return null;
    return sketch_mode.skPx(area, it, p);
}

pub fn skMid(a: geom.Point, b: geom.Point) geom.Point {
    return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
}

/// A constraint's anchor in the sketch's frame.
/// A radius's leader: the centre of circle or arc `g` and the point of the
/// curve it passes through (a circle's at 45°, an arc's middle).
fn skRadiusLeader(s: *const skl.Sketch, g: skl.GeomId) ?struct { centre: geom.Point, on: geom.Point } {
    if (g >= s.geometry.items.len) return null;
    switch (s.geometry.items[g].kind) {
        .circle => |ci| {
            const cc = sketch_mode.skVal(s, ci.c);
            const r = s.vars.items[ci.r];
            return .{ .centre = cc, .on = .{ .x = cc.x + r * 0.7071, .y = cc.y + r * 0.7071 } };
        },
        .arc => |ar| {
            const cc = sketch_mode.skVal(s, ar.c);
            return .{ .centre = cc, .on = skArcMid(cc, sketch_mode.skVal(s, ar.a), sketch_mode.skVal(s, ar.b)) };
        },
        else => return null,
    }
}

/// The middle of the arc about `c` from `a` to `b` (anticlockwise).
fn skArcMid(c: geom.Point, a: geom.Point, b: geom.Point) geom.Point {
    const r = sketch_mode.skDist(c, a);
    const t0 = std.math.atan2(a.y - c.y, a.x - c.x);
    var sweep = std.math.atan2(b.y - c.y, b.x - c.x) - t0;
    if (sweep <= 0) sweep += 2 * std.math.pi;
    const t = t0 + sweep / 2;
    return .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
}

pub const cdim = skl.constraint.dimension;

/// What a radius or diameter measures: its circle, and the way its line
/// points by default (a circle's 45°, an arc's middle).
pub fn skRound(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Round {
    const g, const full = switch (c.kind) {
        .radius => |r| .{ r.g, false },
        .diameter => |r| .{ r.g, true },
        else => return null,
    };
    const ld = skRadiusLeader(s, g) orelse return null;
    const r = sketch_mode.skDist(ld.centre, ld.on);
    const sweep: ?[2]f64 = switch (s.geometry.items[g].kind) {
        .arc => |ar| blk: {
            const cc = sketch_mode.skVal(s, ar.c);
            const pa = sketch_mode.skVal(s, ar.a);
            const pb = sketch_mode.skVal(s, ar.b);
            const t0 = std.math.atan2(pa.y - cc.y, pa.x - cc.x);
            var sw = std.math.atan2(pb.y - cc.y, pb.x - cc.x) - t0;
            if (sw <= 0) sw += 2 * std.math.pi;
            break :blk .{ t0, sw };
        },
        else => null,
    };
    return .{ .centre = ld.centre, .r = r, .diameter = full, .default_angle = std.math.atan2(ld.on.y - ld.centre.y, ld.on.x - ld.centre.x), .sweep = sweep };
}

/// Whether a dimension is drawn after drafting practice, and so is placed
/// by dragging it (a distance, radius or diameter).
pub fn skDimPlaceable(s: *const skl.Sketch, c: skl.Constraint) bool {
    return skDimMeasure(s, c) != null or skRound(s, c) != null;
}

/// A dimension's value as drawn: R or ⌀ before a radius or diameter, a
/// reference's in parentheses, an expression before what it comes to.
pub fn skDimLabel(tb: []u8, c: skl.Constraint) []const u8 {
    const v = skShownValue(c) orelse return "";
    const u: []const u8 = if (skIsAngle(c)) "°" else "";
    const pre: []const u8 = switch (c.kind) {
        .radius => "R",
        .diameter => "⌀",
        .distance_x => "↔",
        .distance_y => "↕",
        // Along a path: its whole length, or a part's times its parts.
        .path_length => |pl| if (pl.per_part) "part " else "L ",
        .joint_angle => "∠",
        else => "",
    };
    if (!c.driving) return std.fmt.bufPrint(tb, "({s}{d:.2}{s})", .{ pre, @abs(v), u }) catch "";
    if (c.expr.len > 0) return std.fmt.bufPrint(tb, "{s}{s} = {d:.2}{s}", .{ pre, c.expr, @abs(v), u }) catch "";
    return std.fmt.bufPrint(tb, "{s}{d:.2}{s}", .{ pre, @abs(v), u }) catch "";
}

/// A radius or diameter drawn after drafting practice
/// (`zparades_constraint`'s `radial`), in screen sizes: its line through or
/// from the centre, arrowheads on the curve, the value along it.
pub fn drawRound(area: dvui.Rect.Physical, at: geom.Point, m: cdim.Round, place: cdim.Placement, text: []const u8, colour: dvui.Color, hot: bool) void {
    const it = struct {
        at: geom.Point,
    }{ .at = at };
    const px = dvui.windowNaturalScale();
    const w = strokefont.width(text) * canvas_dims.dim_cap * px;
    const d = cdim.radial(m, place, cdim.Style.screen(doc.state.view.ppm / px, w / px));
    const thin: dvui.ColorOrGradient = .{ .color = colour.opacity(0.7) };
    dvui.Path.stroke(.{ .points = &.{ sketch_mode.skPx(area, it, d.line[0]), sketch_mode.skPx(area, it, d.line[1]) } }, .{ .thickness = if (hot) 2 * px else px, .color = thin });
    // A diameter's centre marked where its line crosses it.
    if (m.diameter) sketch_draw.skRing(sketch_mode.skPx(area, it, m.centre), 1.5 * px, colour, px);
    for (d.arrows) |ao| if (ao) |a| {
        const pts = [_]dvui.Point.Physical{ sketch_mode.skPx(area, it, a.tip), sketch_mode.skPx(area, it, a.wings[0]), sketch_mode.skPx(area, it, a.wings[1]) };
        dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
    };
    const q0 = sketch_mode.skPx(area, it, d.text_at);
    const q1 = sketch_mode.skPx(area, it, .{ .x = d.text_at.x + d.text_dir.x, .y = d.text_at.y + d.text_dir.y });
    var pl = canvas_dims.alongPlace(q0, q1, 0);
    pl.at = .{ .x = q0.x, .y = q0.y };
    canvas_dims.strokeText(text, pl, colour);
}

/// What a sketch distance measures, for drawing it after drafting practice
/// (`zparades_constraint`'s dimensions): a horizontal or vertical distance
/// along its axis, its line placed up or left; an aligned one along the
/// points' join, placed to its left.
pub fn skDimMeasure(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Measure {
    switch (c.kind) {
        inline .distance, .distance_x, .distance_y => |d| {
            const pa = s.point(d.a) catch return null;
            const pb = s.point(d.b) catch return null;
            return switch (c.kind) {
                .distance_x => .{ .p0 = pa, .p1 = pb, .dir = .{ .x = 1, .y = 0 }, .normal = .{ .x = 0, .y = 1 } },
                .distance_y => .{ .p0 = pa, .p1 = pb, .dir = .{ .x = 0, .y = 1 }, .normal = .{ .x = -1, .y = 0 } },
                else => blk: {
                    const len = sketch_mode.skDist(pa, pb);
                    const u: geom.Point = if (len > 1e-12) .{ .x = (pb.x - pa.x) / len, .y = (pb.y - pa.y) / len } else .{ .x = 1, .y = 0 };
                    break :blk .{ .p0 = pa, .p1 = pb, .dir = u, .normal = .{ .x = -u.y, .y = u.x } };
                },
            };
        },
        else => return null,
    }
}

/// A dimension drawn after drafting practice: extension lines, the
/// dimension line, filled arrowheads and its value, in screen sizes.
/// The measure's frame is the workspace's moved by `at` (a sketch's
/// origin; 0 for a layout's).
pub fn drawDimension(area: dvui.Rect.Physical, at: geom.Point, ms: cdim.Measure, place: cdim.Placement, text: []const u8, colour: dvui.Color, hot: bool) void {
    const it = struct {
        at: geom.Point,
    }{ .at = at };
    const px = dvui.windowNaturalScale();
    const w = strokefont.width(text) * canvas_dims.dim_cap * px;
    const d = cdim.linear(ms, place, cdim.Style.screen(doc.state.view.ppm / px, w / px));
    const thin: dvui.ColorOrGradient = .{ .color = colour.opacity(0.7) };
    for (d.ext) |e| if (e) |pts| {
        dvui.Path.stroke(.{ .points = &.{ sketch_mode.skPx(area, it, pts[0]), sketch_mode.skPx(area, it, pts[1]) } }, .{ .thickness = px, .color = thin });
    };
    dvui.Path.stroke(.{ .points = &.{ sketch_mode.skPx(area, it, d.line[0]), sketch_mode.skPx(area, it, d.line[1]) } }, .{ .thickness = if (hot) 2 * px else px, .color = thin });
    if (d.arrows) |arrows| for (arrows) |a| {
        const pts = [_]dvui.Point.Physical{ sketch_mode.skPx(area, it, a.tip), sketch_mode.skPx(area, it, a.wings[0]), sketch_mode.skPx(area, it, a.wings[1]) };
        dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
    };
    // The value on its line, upright, at its place.
    const q0 = sketch_mode.skPx(area, it, d.text_at);
    const q1 = sketch_mode.skPx(area, it, .{ .x = d.text_at.x + d.text_dir.x, .y = d.text_at.y + d.text_dir.y });
    var pl = canvas_dims.alongPlace(q0, q1, 0);
    pl.at = .{ .x = q0.x, .y = q0.y };
    canvas_dims.strokeText(text, pl, colour);
}

pub fn skAnchor(s: *const skl.Sketch, c: skl.Constraint) ?geom.Point {
    const curveMid = struct {
        fn f(sk_: *const skl.Sketch, g: skl.GeomId) ?geom.Point {
            if (g >= sk_.geometry.items.len) return null;
            const geo = sk_.geometry.items[g];
            return switch (geo.kind) {
                .segment => |sg| skMid(sketch_mode.skVal(sk_, sg.a), sketch_mode.skVal(sk_, sg.b)),
                .circle => |ci| blk: {
                    const cc = sketch_mode.skVal(sk_, ci.c);
                    break :blk .{ .x = cc.x + sk_.vars.items[ci.r] * 0.7071, .y = cc.y + sk_.vars.items[ci.r] * 0.7071 };
                },
                .arc => |ar| skArcMid(sketch_mode.skVal(sk_, ar.c), sketch_mode.skVal(sk_, ar.a), sketch_mode.skVal(sk_, ar.b)),
                .ellipse => |e| blk: {
                    const k = sk_.ellipseFrame(e);
                    const t = k.t0 + k.sweep / 2;
                    break :blk .{ .x = k.c.x + k.u.x * @cos(t) + k.v.x * @sin(t), .y = k.c.y + k.u.y * @cos(t) + k.v.y * @sin(t) };
                },
                .bezier => |bz| geom.cubicAt(sk_.bezierPoints(bz), 0.5),
                .ray => |ry| sketch_mode.skVal(sk_, ry.o),
                .line => |ln| blk: {
                    const th = sk_.vars.items[ln.theta];
                    const rho = sk_.vars.items[ln.rho];
                    break :blk .{ .x = rho * @cos(th), .y = rho * @sin(th) };
                },
                .point => |pp| sketch_mode.skVal(sk_, pp),
                .affine => .{ .x = 0, .y = 0 },
                .polar_grid => |pg| sketch_mode.skVal(sk_, pg.c),
                .tessellation => |t| sketch_mode.skVal(sk_, t.c),
            };
        }
    }.f;
    return switch (c.kind) {
        .coincident => |ps| s.point(ps[0]) catch null,
        .horizontal, .vertical => |l| switch (l) {
            .geom => |g| curveMid(s, g),
            .points => |ps| skMid(s.point(ps[0]) catch return null, s.point(ps[1]) catch return null),
        },
        .point_on => |po| s.point(po.p) catch null,
        .fixed => |f| s.point(f.p) catch null,
        .distance, .distance_x, .distance_y => blk: {
            const ms = skDimMeasure(s, c) orelse break :blk null;
            // Where its value sits, as placed (the drafting rules may move a
            // value that does not fit; this is where it is picked).
            const d = cdim.linear(ms, c.place, cdim.Style.screen(doc.state.view.ppm / dvui.windowNaturalScale(), 0));
            break :blk d.text_at;
        },
        .line_distance => |d| s.point(d.p) catch null,
        .radius, .diameter => blk: {
            const m = skRound(s, c) orelse break :blk null;
            var tb: [64]u8 = undefined;
            const w = strokefont.width(skDimLabel(&tb, c)) * canvas_dims.dim_cap;
            break :blk cdim.radial(m, c.place, cdim.Style.screen(doc.state.view.ppm / dvui.windowNaturalScale(), w)).text_at;
        },
        .angle => |a| curveMid(s, a.b),
        inline .parallel, .perpendicular, .tangent, .equal => |a| curveMid(s, a.b),
        // Within the corner of its second angle.
        .equal_angle => |e| skCornerAnchor(s, e.c, e.d),
        .symmetric => |sy| skMid(s.point(sy.p) catch return null, s.point(sy.q) catch return null),
        .normal => |nm| s.point(nm.to) catch null,
        .direction => |d| s.point(d.b) catch null,
        // Beside its joint.
        .joint_angle => |j| blk: {
            const q = s.point(j.a) catch break :blk null;
            const off = 7 * dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
            break :blk .{ .x = q.x + off, .y = q.y + off };
        },
        // Halfway along its path.
        .path_length => |pl| sketch_draw.skWireMiddle(s, pl.wire),
        .equal_distance => |e| switch (e.b) {
            .points, .x, .y => |ps| skMid(s.point(ps[0]) catch return null, s.point(ps[1]) catch return null),
            .to_line => |t| s.point(t.p) catch null,
        },
    };
}

// Events ----------------------------------------------------------------------------
