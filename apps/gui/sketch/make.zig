const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const construction_style = @import("../canvas/construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const sketch_session = @import("session.zig");
const sketch_draw = @import("draw.zig");
const sketch_place = @import("place.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_captions = @import("captions.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const sketch_ink = @import("ink.zig");
const sketch_events = @import("events.zig");
const canvas_snap = @import("../canvas/snap.zig");
const cdim = skl.constraint.dimension;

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

pub fn skToolClicks(t: sketch_tools.SkTool) usize {
    return switch (t) {
        .none => 0,
        .point => 1,
        .segment, .polyline, .circle, .line, .ray, .rect_array, .polygon, .rect_corners, .rect_centre, .arc_tangent, .circle_2pt, .circle_tangent, .offset => 2,
        .arc_centre, .arc_3pt, .circle_3pt, .polar_grid, .dial, .ellipse_centre, .ellipse_axis, .round_rect_centre, .round_rect_corners, .slot => 3,
        .ellipse_arc, .bezier, .arc_slot, .arc_slot_flat => 4,
        .tessellate, .trim, .extend, .mirror, .draw_mirror, .draw_radial, .draw_offset, .text => 1,
        // Its centre, then where it is reflected, when it is.
        .radial => if (sketch_tools.radial_mirrored) 2 else 1,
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
            const hover: ?sketch_pick.SkPick = if (doc.sk_nclicks == 1 and sketch_pick.sk_nhits > 0) sketch_pick.sk_hits[0].pick else null;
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
fn skCornerStart(on: *?sketch_pick.SkPick) bool {
    const it = sketch_session.skItem() orelse return false;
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
pub const SkClickGiven = struct { typed: [4]?f64 = .{ null, null, null, null }, on: ?sketch_pick.SkPick = null };

/// Each drawing tool's geometry and the constraints its clicks give it
/// are one undo step.
var sk_tool_seq: u64 = 0;

pub var sk_edit_merge: ?u64 = null;

/// A click of the drawing tool at `p`: geometry once it has its clicks.
/// What was typed for a click, or what it was locked onto, constrains the
/// geometry made (`skClickConstraints`).
pub fn skToolClick(p: geom.Point, given: SkClickGiven) void {
    if (sketch_tools.sk_tool == .trim or sketch_tools.sk_tool == .extend) return skCutClick();
    if (sketch_tools.sk_tool == .mirror or sketch_tools.sk_tool == .radial) return skCopyClick(p, given);
    if (sketch_tools.sk_tool == .offset) return skOffsetClick(p);
    doc.sk_clicks[doc.sk_nclicks] = p;
    doc.sk_given[doc.sk_nclicks] = given;
    // A tangent arc starts on an end, a tangent circle on a curve: the
    // one under the pointer, locked or not.
    if ((sketch_tools.sk_tool == .arc_tangent or sketch_tools.sk_tool == .circle_tangent) and doc.sk_nclicks == 0 and given.on == null and sketch_pick.sk_nhits > 0)
        doc.sk_given[0].on = sketch_pick.sk_hits[0].pick;
    // A fillet or chamfer starts on a corner or an edge, the one under
    // the pointer; by edges, its second click on the other edge.
    if (sketch_tools.sk_tool == .fillet or sketch_tools.sk_tool == .chamfer) {
        if (given.on == null and sketch_pick.sk_nhits > 0 and doc.sk_nclicks < 2) doc.sk_given[doc.sk_nclicks].on = sketch_pick.sk_hits[0].pick;
        if (doc.sk_nclicks == 0 and !skCornerStart(&doc.sk_given[0].on)) return;
        if (doc.sk_nclicks == 1 and skCornerByEdges()) {
            const it = sketch_session.skItem() orelse return;
            _ = skCornerFrom(it.sketch, doc.sk_clicks) catch |err| {
                app.tell(skCornerRefusal(err));
                return;
            };
        }
    }
    if (sketch_tools.sk_tool == .text) return sketch_captions.skAddText(p, given.on);
    // Nothing to be tangent to: the first click is refused, not taken.
    if (doc.sk_nclicks == 0) {
        if (sketch_tools.sk_tool == .arc_tangent and skTangentFrom(doc.sk_given[0]) == null) {
            app.tell("Start a tangent arc on the end of a line or an arc. ");
            return;
        }
        if (sketch_tools.sk_tool == .circle_tangent and skTangentAt(doc.sk_given[0], p) == null) {
            app.tell("Start a tangent circle on a line, an arc or a circle. ");
            return;
        }
    }
    doc.sk_nclicks += 1;
    // A polar grid's or dial's sweep is followed afresh from its first
    // side (not from a grid drawn before from the same place).
    if ((sketch_tools.sk_tool == .polar_grid or sketch_tools.sk_tool == .dial) and doc.sk_nclicks == 2) doc.sk_grid = .{};
    if (doc.sk_nclicks < skToolClicks(sketch_tools.sk_tool)) return;
    const c = doc.sk_clicks;
    const cons = sketch_tools.sk_construction;
    sk_tool_seq += 1;
    sk_edit_merge = app.mergeKey(.{ "sktool", sk_tool_seq });
    defer sk_edit_merge = null;
    // Each click's part of the geometry made: one of its points, or a
    // point on it.
    var mk: SkMake = .{};
    const n0 = if (sketch_session.skItem()) |it| it.sketch.geometry.items.len else 0;
    const done = skToolMake(&mk, c, cons);
    const made = done.made;
    const roles = done.roles;
    if (made) |g| skClickConstraints(g, roles);
    skAsDrawn(&mk, n0);
    // A polyline goes on from its last point (joined to it); other tools
    // start again.
    if (sketch_tools.sk_tool == .polyline) {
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
        const sb = mk.sandbox orelse return sketch_session.skEdit(e);
        const ar = dvui.currentWindow().arena();
        return layout.model.Model.applySketchEdit(sb, ar, ar, e) catch null;
    }

    fn say(mk: *const SkMake, text: []const u8) void {
        if (mk.commits()) app.tell(text);
    }

    fn item(mk: *const SkMake) ?sketch_session.SkPlace {
        return if (mk.commits()) sketch_session.skItem() else null;
    }

    fn select(mk: *const SkMake, sk: *const skl.Sketch, o: skl.GroupId, toggle: bool, piece: ?sketch_pick.SkPick) void {
        if (mk.commits()) sketch_select.skSelectObject(sk, o, toggle, piece);
    }
};

/// What drawing tool `sk_tool` makes from clicks `c` (as many as it
/// takes), its geometry construction when `cons`: through `mk`, into the
/// document or a preview's sandbox. The geometry made (for the clicks'
/// constraints) and each click's part of it.
pub fn skToolMake(mk: *const SkMake, c: [4]geom.Point, cons: bool) struct { made: ?u32, roles: [3]SkClickRole } {
    var roles = [3]SkClickRole{ .none, .none, .none };
    var made: ?u32 = null;
    switch (sketch_tools.sk_tool) {
        .none, .point, .segment, .polyline, .bezier, .line, .ray => makeLines(mk, c, cons, &made, &roles),
        .circle, .circle_2pt, .circle_3pt, .circle_tangent, .arc_centre, .arc_3pt, .arc_tangent, .ellipse_centre, .ellipse_axis, .ellipse_arc => makeRound(mk, c, cons, &made, &roles),
        .rect_corners, .rect_centre, .round_rect_centre, .round_rect_corners, .slot, .arc_slot, .arc_slot_flat, .polygon => makeShapes(mk, c, cons, &made, &roles),
        .polar_grid, .dial, .rect_array, .tessellate => makeMacros(mk, c, cons, &made, &roles),
        .fillet, .chamfer => makeCorners(mk, c, cons, &made, &roles),
        // They change what is there (`skCutClick`).
        .trim, .extend, .mirror, .radial, .offset, .draw_mirror, .draw_radial, .draw_offset => {},
        // Its track is the space's (`sketch_captions.skAddText`).
        .text => {},
    }
    return .{ .made = made, .roles = roles };
}

/// The linked copies "As you draw" has on, of what the tool just made (the
/// geometry from `n0` on): its parallels, then it and they reflected and
/// turned. By way of `mk`, as the tool's own, so the preview shows them.
fn skAsDrawn(mk: *const SkMake, n0: usize) void {
    const w = &sketch_tools.as_drawn;
    if (!w.any()) return;
    const tool = sketch_tools.sk_tool;
    switch (tool) {
        .polar_grid, .dial, .rect_array, .tessellate => return,
        else => {},
    }
    const s: *const skl.Sketch = mk.sandbox orelse (sketch_session.skItem() orelse return).sketch;
    const ar = dvui.currentWindow().arena();
    const corner = tool == .fillet or tool == .chamfer;
    var gs: std.ArrayList(skl.GeomId) = .empty;
    for (s.geometry.items[@min(n0, s.geometry.items.len)..], n0..) |g, gi| {
        if (g.removed or g.reference or (g.construction and !sketch_tools.sk_construction)) continue;
        if ((g.kind == .point) != (tool == .point)) continue;
        // A corner cut from edges with no copies has none either.
        if (corner and !skJoinsCopied(s, @intCast(gi))) continue;
        gs.append(ar, @intCast(gi)) catch return;
    }
    if (gs.items.len == 0) return;
    const spec = w.symmetry(s);
    if (spec == null and tool == .point) return;
    _ = mk.edit(.{ .as_drawn = .{
        .gs = gs.items,
        .distance = if (!w.offset) 0 else if (w.other_side and !w.both) -w.distance else w.distance,
        .copies = sketch_tools.offset_copies,
        .both = w.both,
        .symmetry = spec,
    } });
    if (!mk.commits() or !w.offset) return;
    const now = sketch_session.skItem() orelse return;
    const tight = skl.offset.tight(now.sketch, ar) catch return;
    for (now.sketch.offsets.items) |y| if (!y.removed) for (y.members.items) |m| {
        if (tight[m.g] and std.mem.indexOfScalar(skl.GeomId, gs.items, m.of) != null)
            return sketch_session.tellKept("Too tight: a parallel, in red, has no room at that turn. Move it, or make the distance less. ");
    };
}

/// Whether curve `g` ends where one with linked copies does.
fn skJoinsCopied(s: *const skl.Sketch, g: skl.GeomId) bool {
    const ends = struct {
        fn f(sk: *const skl.Sketch, x: skl.GeomId) ?[2]geom.Point {
            const a = sk.point(.{ .geom = x, .role = .start }) catch return null;
            const b = sk.point(.{ .geom = x, .role = .end }) catch return null;
            return .{ .{ .x = a.x, .y = a.y }, .{ .x = b.x, .y = b.y } };
        }
    }.f;
    const mine = ends(s, g) orelse return false;
    const meet = struct {
        fn f(sk: *const skl.Sketch, x: skl.GeomId, at: [2]geom.Point) bool {
            const e = ends(sk, x) orelse return false;
            for (e) |p| for (at) |q| if (sketch_pick.skDist(p, q) < 1e-6) return true;
            return false;
        }
    }.f;
    for (s.offsets.items) |y| if (!y.removed) for (y.members.items) |m| if (meet(s, m.of, mine)) return true;
    for (s.symmetries.items) |y| if (!y.removed) for (y.members.items) |m| if (meet(s, m, mine)) return true;
    return false;
}

/// Points, segments and polylines, Béziers, lines and rays.
fn makeLines(mk: *const SkMake, c: [4]geom.Point, cons: bool, made: *?u32, roles: *[3]SkClickRole) void {
    switch (sketch_tools.sk_tool) {
        .none => {},
        .point => {
            made.* = mk.edit(.{ .point = .{ .at = c[0], .construction = cons } });
            roles.*[0] = .{ .point = .point };
        },
        .segment, .polyline => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            made.* = mk.edit(.{ .segment = .{ .a = c[0], .b = c[1], .construction = cons } });
            roles.* = .{ .{ .point = .start }, .{ .point = .end }, .none };
        },
        // A cubic Bézier curve (the owner, 2026-11-29): where it starts,
        // where it ends, then the start's handle (it leaves toward it),
        // then the end's (it arrives from it).
        .bezier => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            made.* = mk.edit(.{ .bezier = .{ .p = .{ c[0], c[2], c[3], c[1] }, .construction = cons } });
            roles.* = .{ .{ .point = .start }, .{ .point = .end }, .none };
        },
        .line => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            made.* = mk.edit(.{ .line = .{ .through = c[0], .angle = std.math.atan2(c[1].y - c[0].y, c[1].x - c[0].x) } });
            roles.* = .{ .on, .on, .none };
        },
        .ray => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            made.* = mk.edit(.{ .ray = .{ .o = c[0], .angle = std.math.atan2(c[1].y - c[0].y, c[1].x - c[0].x) } });
            roles.* = .{ .{ .point = .origin }, .on, .none };
        },
        // An array: its centre then its edge (its first border there), or
        // two corners; its counts from the array tool's.
        // A polar grid, placed in stages (the owner, 2026-11-27): its
        // centre, held; its first angle and radius, held; its second
        // angle and radius (the sweep as the pointer went round). Its
        // counts are the last used, changed after in its properties.
        else => {},
    }
}

/// Circles, arcs and ellipses (by centre, points or tangency).
fn makeRound(mk: *const SkMake, c: [4]geom.Point, cons: bool, made: *?u32, roles: *[3]SkClickRole) void {
    switch (sketch_tools.sk_tool) {
        .circle => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            made.* = mk.edit(.{ .circle = .{ .c = c[0], .r = sketch_pick.skDist(c[0], c[1]), .construction = cons, .object = true } });
            roles.* = .{ .{ .point = .centre }, .on, .none };
        },
        // Two points: the ends of a diameter (the owner, 2026-11-28).
        .circle_2pt => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            const mid: geom.Point = .{ .x = (c[0].x + c[1].x) / 2, .y = (c[0].y + c[1].y) / 2 };
            made.* = mk.edit(.{ .circle = .{ .c = mid, .r = sketch_pick.skDist(c[0], c[1]) / 2, .construction = cons, .object = true } });
            roles.* = .{ .on, .on, .none };
        },
        // Tangent to a curve where the first click touches it, through
        // the second click (the owner, 2026-11-28); kept tangent.
        .circle_tangent => if (skTangentAt(doc.sk_given[0], c[0])) |at| {
            if (skl.library.tangentCircle(at.p, at.n, c[1])) |tc| {
                made.* = mk.edit(.{ .circle = .{ .c = tc.c, .r = tc.r, .construction = cons, .object = true } });
                if (made.*) |g| _ = mk.edit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = at.curve, .b = g } } } });
                roles.* = .{ .none, .on, .none };
                if (mk.commits()) doc.sk_given[0] = .{};
            } else mk.say("That point is on the tangent line: no circle touches there and passes through it. ");
        } else {
            mk.say("Start a tangent circle on a line, an arc or a circle. ");
        },
        .arc_centre => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            made.* = mk.edit(.{ .arc = .{ .c = c[0], .a = c[1], .b = c[2], .construction = cons, .object = true } });
            roles.* = .{ .{ .point = .centre }, .{ .point = .start }, .none };
        },
        // A tangent arc (the owner, 2026-11-28): from the end of a line or
        // an arc, leaving it the way it runs, to the second click; joined
        // to it and tangent there (its radius normal to a line's end; to
        // an arc, tangent).
        .arc_tangent => if (skTangentFrom(doc.sk_given[0])) |from| {
            if (skl.library.tangentArc(from.p, from.t, c[1])) |ta| {
                made.* = mk.edit(.{ .arc = .{ .c = ta.c, .a = ta.a, .b = ta.b, .by = .tangent, .construction = cons, .object = true } });
                if (made.*) |g| {
                    const at: skl.PointRef = .{ .geom = g, .role = if (ta.from_p) .start else .end };
                    _ = mk.edit(.{ .constrain = .{ .kind = .{ .coincident = .{ at, from.end } } } });
                    _ = if (from.line)
                        mk.edit(.{ .constrain = .{ .kind = .{ .normal = .{ .from = .{ .geom = g, .role = .centre }, .to = at, .line = from.end.geom } } } })
                    else
                        mk.edit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = from.end.geom, .b = g } } } });
                    roles.* = .{ .none, .{ .point = if (ta.from_p) .end else .start }, .none };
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
            const centre = if (sketch_tools.sk_tool == .ellipse_centre) c[0] else sketch_annotate.skMid(c[0], c[1]);
            if (ellipseMinor(centre, c[1], c[2])) |b| {
                made.* = mk.edit(.{ .ellipse = .{ .c = centre, .major = c[1], .b = b, .construction = cons } });
                roles.* = if (sketch_tools.sk_tool == .ellipse_centre) .{ .{ .point = .centre }, .{ .point = .major }, .on } else .{ .on, .{ .point = .major }, .on };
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
            made.* = mk.edit(.{ .ellipse = .{ .c = c[0], .major = c[1], .b = b, .ends = .{ t0, t1 }, .construction = cons } });
            roles.* = .{ .{ .point = .centre }, .{ .point = .major }, .{ .point = .start } };
            // Its end, locked onto something: held there.
            if (made.*) |g| if (doc.sk_given[3].on) |on| switch (on) {
                .point => |q| _ = mk.edit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = g, .role = .end }, q } } } }),
                .curve => |cv| _ = mk.edit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = .{ .geom = g, .role = .end }, .on = cv } } } }),
                else => {},
            };
        } else mk.say("The start is on its axis: no ellipse passes through it there. "),
        .circle_3pt => if (circleThrough(c[0], c[1], c[2])) |centre| {
            made.* = mk.edit(.{ .circle = .{ .c = centre, .r = sketch_pick.skDist(centre, c[0]), .construction = cons, .object = true } });
            roles.* = .{ .on, .on, .on };
        } else {
            mk.say("The three points are in line: no circle passes through them. ");
        },
        .arc_3pt => if (circleThrough(c[0], c[2], c[1])) |centre| {
            // From the first click to the second, through the third: the
            // way round that passes it, counter-clockwise.
            const a0 = std.math.atan2(c[0].y - centre.y, c[0].x - centre.x);
            const sweep = sketch_pick.normAngle(std.math.atan2(c[1].y - centre.y, c[1].x - centre.x) - a0);
            const through = sketch_pick.normAngle(std.math.atan2(c[2].y - centre.y, c[2].x - centre.x) - a0);
            // A three-point arc it stays (the owner, 2026-12-02): the
            // third click is its point `through`, a handle like its ends.
            if (through < sweep) {
                made.* = mk.edit(.{ .arc = .{ .c = centre, .a = c[0], .b = c[1], .by = .three_points, .through = c[2], .construction = cons, .object = true } });
                roles.* = .{ .{ .point = .start }, .{ .point = .end }, .{ .point = .through } };
            } else {
                made.* = mk.edit(.{ .arc = .{ .c = centre, .a = c[1], .b = c[0], .by = .three_points, .through = c[2], .construction = cons, .object = true } });
                roles.* = .{ .{ .point = .end }, .{ .point = .start }, .{ .point = .through } };
            }
        } else {
            mk.say("The three points are in line: no arc passes through them. ");
        },
        else => {},
    }
}

/// Rectangles, round-rects, slots, arc slots and polygons: composite objects.
fn makeShapes(mk: *const SkMake, c: [4]geom.Point, cons: bool, made: *?u32, roles: *[3]SkClickRole) void {
    switch (sketch_tools.sk_tool) {
        .rect_corners, .rect_centre => {
            const variant: skl.library.RoundRectVariant = if (sketch_tools.sk_tool == .rect_centre) .centre else .corners;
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
            const variant: skl.library.RoundRectVariant = if (sketch_tools.sk_tool == .round_rect_centre) .centre else .corners;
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
        .slot => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            const r = skl.library.slotRadius(c[0], c[1], c[2]);
            if (mk.edit(.{ .slot = .{ .c0 = c[0], .c1 = c[1], .r = r, .construction = cons } })) |g| {
                made.* = g;
                roles.* = .{ .{ .point = .centre }, .none, .none };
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
        .arc_slot, .arc_slot_flat => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            const r = sketch_pick.skDist(c[0], c[1]);
            const t0 = std.math.atan2(c[1].y - c[0].y, c[1].x - c[0].x);
            const sweep = sketch_pick.normAngle(std.math.atan2(c[2].y - c[0].y, c[2].x - c[0].x) - t0);
            const w = skArcSlotWidth(r, sketch_pick.skDist(c[0], c[3]));
            if (sweep > 1e-6) {
                const ends: skl.library.ArcSlotEnds = if (sketch_tools.sk_tool == .arc_slot) .round else .flat;
                if (mk.edit(.{ .arc_slot = .{ .ends = ends, .c = c[0], .r = r, .t0 = t0, .t1 = t0 + sweep, .w = w, .construction = cons } })) |g| {
                    made.* = g;
                    roles.* = .{ .{ .point = .centre }, .none, .none };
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
        .polygon => if (sketch_pick.skDist(c[0], c[1]) > 1e-9) {
            _ = mk.edit(.{ .polygon = .{ .c = c[0], .corner = c[1], .sides = sketch_tools.polygon_sides, .construction = cons } });
        },
        // A tessellation (the owner, 2026-11-28): one click inside a
        // closed path fills it, a tile centred there; its spacing, turn,
        // margin and offset are its properties after.
        else => {},
    }
}

/// Macros: a polar grid, a dial, a rectangular array, a tessellation.
fn makeMacros(mk: *const SkMake, c: [4]geom.Point, cons: bool, made: *?u32, roles: *[3]SkClickRole) void {
    _ = cons;
    switch (sketch_tools.sk_tool) {
        .polar_grid => if (skPolarGridStaged(c[0], c[1], c[2])) |pg| {
            made.* = mk.edit(.{ .polar_grid = .{ .c = pg.c, .r = pg.r, .t = pg.t, .cols = app.array_tool.around, .rings = app.array_tool.rings } });
            roles.* = .{ .{ .point = .centre }, .{ .node = .{ 0, 0 } }, .{ .node = .{ skl.geometry.last, skl.geometry.last } } };
        } else {
            mk.say("A polar grid needs a radius and an angle between its two sides. ");
        },
        // A dial, placed in stages as a polar grid is (the owner,
        // 2026-11-28): its centre, held; its first angle and rim radius,
        // held; turned either way, its last angle. Its ticks' lengths and
        // labels' radius in proportion, its counts a clock's; all changed
        // after (dragged, constrained, in Properties).
        .dial => if (skDialStaged(c[0], c[1], c[2])) |d| {
            made.* = mk.edit(.{ .dial = .{ .c = d.c, .radii = d.radii, .t = d.t, .large = dial_tool.large, .small = dial_tool.small } });
            roles.* = .{ .{ .point = .centre }, .{ .node = .{ 0, 0 } }, .none };
            if (made.*) |g| if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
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
        .tessellate => if (sketch_events.sk_press_ctrl and sketch_ink.sk_area_tess != null) {
            // Ctrl+click: the area joins the last tessellation made.* (or
            // comes out of it).
            if (mk.edit(.{ .tessellate_area = .{ .g = sketch_ink.sk_area_tess.?, .at = c[0], .level = sketch_ink.sk_area_level } })) |_| {
                mk.say("Tessellation changed: the area joined to it, or taken out of it. ");
            } else mk.say("That area cannot be joined to the tessellation. ");
        } else if (mk.edit(.{ .tessellate = .{ .at = c[0], .sides = sketch_tools.tess_sides, .whole = sketch_tools.tess_whole, .level = sketch_ink.sk_area_level } })) |g| {
            if (mk.commits()) sketch_ink.sk_area_tess = g;
            if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                mk.select(it.sketch, o, false, null);
            };
            mk.say("Tessellation made: Ctrl+click adds more areas to it; drag its center to move the pattern; its spacing, turn and margin are in Properties. ");
        } else {
            mk.say("No closed path round that place to fill. ");
        },
        else => {},
    }
}

/// A fillet or a chamfer at a corner.
fn makeCorners(mk: *const SkMake, c: [4]geom.Point, cons: bool, made: *?u32, roles: *[3]SkClickRole) void {
    _ = roles;
    switch (sketch_tools.sk_tool) {
        .fillet, .chamfer => {
            const s: *const skl.Sketch = if (mk.sandbox) |sb| sb else if (sketch_session.skItem()) |it| it.sketch else return;
            const last = skToolClicks(sketch_tools.sk_tool) - 1;
            if (skCornerFrom(s, c)) |cr| {
                const kind: skl.fillet.Kind = if (sketch_tools.sk_tool == .fillet) .fillet else .chamfer;
                const size = cr.sizeThrough(kind, c[last]);
                const far = struct {
                    fn f(k: geom.Point, sd: skl.fillet.Corner.Side) geom.Point {
                        return .{ .x = k.x + sd.u.x * sd.reach, .y = k.y + sd.u.y * sd.reach };
                    }
                }.f;
                if (!(size > 0)) {
                    mk.say("Move away from the corner to give it a size. ");
                } else if (mk.edit(.{ .fillet = .{ .kind = kind, .a = cr.a.g, .keep_a = far(cr.k, cr.a), .b = cr.b.g, .keep_b = far(cr.k, cr.b), .size = size, .construction = cons } })) |g| {
                    made.* = g;
                    if (mk.item()) |it| if (skl.composite.objectOf(it.sketch, g)) |o| {
                        mk.select(it.sketch, o, false, null);
                        const an = sketch_session.skAnalysis();
                        if (an != null and an.?.conflicting.len > 0) {
                            mk.say(if (kind == .fillet)
                                "Fillet made.*, but it conflicts with constraints at the corner: marked in the list; Ctrl+Z takes it back. "
                            else
                                "Chamfer made.*, but it conflicts with constraints at the corner: marked in the list; Ctrl+Z takes it back. ");
                        } else mk.say(if (kind == .fillet)
                            "Fillet made.*, the corner kept as a construction point with its constraints; its radius is in Properties. "
                        else
                            "Chamfer made.*, the corner kept as a construction point with its constraints; its distance is in Properties. ");
                    };
                }
            } else |err| mk.say(skCornerRefusal(err));
        },
        // A regular polygon: its centre, then a corner.
        else => {},
    }
}

// Trim and extend -----------------------------------------------------------------

/// The curve under the pointer for Trim and Extend, and where on it: the
/// nearest curve within reach, points and marks near it passed over (a
/// piece is often short, its ends in reach too).
fn skCutTarget() ?struct { g: skl.GeomId, at: geom.Point } {
    const raw = sketch_pick.sk_pointer orelse return null;
    for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
        .curve => |g| return .{ .g = g, .at = raw },
        else => {},
    };
    return null;
}

/// Why a curve is not trimmed or extended.
fn skCutRefusal(err: skl.trim.Error) []const u8 {
    return switch (err) {
        error.Locked => "That curve is not this sketch's to cut: an axis, external geometry, or an array's or dial's own lines. ",
        error.NothingAhead => "Nothing ahead of that end to run on to. ",
        error.NotACurve, error.Unbounded => if (sketch_tools.sk_tool == .extend) "Extend works on lines, and on arcs, which have ends to run on. " else "Trim works on lines, arcs, circles, ellipses and curves with ends. ",
        else => "That curve could not be changed. ",
    };
}

/// A click of Trim (the piece under the pointer taken away) or Extend
/// (the nearer end run on). The tool stays on for the next.
fn skCutClick() void {
    const it = sketch_session.skItem() orelse return;
    const trim = sketch_tools.sk_tool == .trim;
    const t = skCutTarget() orelse return sketch_session.tellKept(if (trim) "Click the piece of a curve to take away. " else "Click a line or an arc near the end to run on. ");
    const ar = dvui.currentWindow().arena();
    if (trim) {
        _ = skl.trim.target(it.sketch, ar, t.g, t.at) catch |err| return sketch_session.tellKept(skCutRefusal(err));
    } else {
        _ = skl.trim.reach(it.sketch, ar, t.g, t.at) catch |err| return sketch_session.tellKept(skCutRefusal(err));
    }
    const object = skl.composite.objectOf(it.sketch, skl.symmetry.originalAt(it.sketch, t.g, t.at).g) != null;
    if (sketch_session.skEdit(if (trim) .{ .trim = .{ .g = t.g, .at = t.at } } else .{ .extend = .{ .g = t.g, .at = t.at } }) == null) return;
    // What was chosen may be gone, or be two.
    doc.sk_sel.clearRetainingCapacity();
    sketch_session.tellKept(if (object)
        "The object is now ordinary lines and arcs, its constraints kept; Ctrl+Z takes it back. "
    else if (trim) "Trimmed. " else "Extended. ");
}

/// What a click of Trim or Extend would do, on the curve under the
/// pointer: the piece to go, struck in the warning colour; the run an end
/// would gain, as new geometry.
pub fn skCutPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace, px: f32) void {
    const t = skCutTarget() orelse return;
    const ar = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    if (sketch_tools.sk_tool == .trim) {
        const f = skl.trim.target(it.sketch, ar, t.g, t.at) catch return;
        sketch_draw.skDrawFound(area, it, f, app.colors.overflow, 3.5 * px);
        return;
    }
    const r = skl.trim.reach(it.sketch, ar, t.g, t.at) catch return;
    // Curves run counter-clockwise: from the start back is from what it
    // reaches to the start.
    const ends: [2]geom.Point = if (r.role == .end) .{ r.from, r.to.at } else .{ r.to.at, r.from };
    skl.pieces.runSegments(it.sketch, ar, t.g, ends[0], ends[1], &segs) catch return;
    for (segs.items) |sg| skPreview(area, it, &.{sg});
    sketch_draw.skDot(sketch_session.skPx(area, it, r.to.at), 3 * px, app.colors.select);
}

/// What is chosen that symmetry can copy: curves, points and the
/// geometry of chosen objects.
fn skCopyGeoms(it: sketch_session.SkPlace, ar: std.mem.Allocator) []skl.GeomId {
    var out: std.ArrayList(skl.GeomId) = .empty;
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |g| g,
            .piece => |f| f.geom,
            .point => |r| if (r.role == .point) r.geom else continue,
            else => continue,
        };
        if (!skl.symmetry.canCopy(it.sketch, g) or std.mem.indexOfScalar(skl.GeomId, out.items, g) != null) continue;
        out.append(ar, g) catch break;
    }
    return out.items;
}

/// The hit under the pointer that is a line to reflect across, if one is.
fn skHoverLine(s: *const skl.Sketch) ?skl.GeomId {
    for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
        .curve => |g| if (skl.symmetry.canReflect(s, g)) return g,
        else => {},
    };
    return null;
}

/// The edit Mirror or Radial symmetry would make of `gs` with its last
/// click at `p` (on `on`): what a click makes, and what is shown before
/// it. Null while something is still to be given (`preview`: Radial's
/// second click, shown before then turned but not reflected).
fn skCopyEdit(it: sketch_session.SkPlace, gs: []const skl.GeomId, p: geom.Point, on: ?sketch_pick.SkPick, preview: bool) ?layout.model.SketchEdit {
    if (sketch_tools.sk_tool == .mirror) {
        const l = skHoverLine(it.sketch) orelse return null;
        // The line itself is not copied; nothing else chosen, nothing is.
        const any = for (gs) |g| {
            if (g != l) break true;
        } else false;
        return if (any) .{ .symmetry = .{ .gs = gs, .line = l, .mirrored = true } } else null;
    }
    const first = doc.sk_nclicks == 0;
    const con = if (first) on else doc.sk_given[0].on;
    const c = if (first) p else doc.sk_clicks[0];
    var e: @FieldType(layout.model.SketchEdit, "symmetry") = .{ .gs = gs, .copies = sketch_tools.radial_copies };
    if (con != null and con.? == .point) e.centre = con.?.point else e.at = c;
    if (sketch_tools.radial_mirrored) {
        if (first) return if (preview) .{ .symmetry = e } else null;
        e.mirrored = true;
        // A line under the pointer is the axis, kept to; else the angle.
        if (skHoverLine(it.sketch)) |l| {
            if (std.mem.indexOfScalar(skl.GeomId, gs, l) == null) e.line = l;
        }
        if (e.line == null) {
            if (!(sketch_pick.skDist(c, p) > 1e-9)) return null;
            e.angle = std.math.atan2(p.y - c.y, p.x - c.x);
        }
    }
    return .{ .symmetry = e };
}

/// What Radial's centre or axis click is on: a point under the pointer.
fn skCopyOn(given: ?sketch_pick.SkPick) ?sketch_pick.SkPick {
    if (given) |g| return g;
    if (sketch_pick.sk_nhits > 0 and sketch_pick.sk_hits[0].pick == .point) return sketch_pick.sk_hits[0].pick;
    return null;
}

/// A click of Mirror or Radial symmetry. What is chosen is copied: Mirror
/// across the line clicked, Radial about the point clicked (then, when
/// reflected, across the axis through the second click). With nothing
/// chosen a click chooses, and with Mirror a click on anything but a line
/// adds it.
fn skCopyClick(p: geom.Point, given: SkClickGiven) void {
    const it = sketch_session.skItem() orelse return;
    const ar = dvui.currentWindow().arena();
    const mirror = sketch_tools.sk_tool == .mirror;
    const gs = skCopyGeoms(it, ar);
    const hit: ?sketch_pick.SkPick = if (sketch_pick.sk_nhits > 0) sketch_pick.sk_hits[0].pick else null;
    if (gs.len == 0 or (mirror and skHoverLine(it.sketch) == null)) {
        const h = hit orelse return sketch_session.tellKept(if (gs.len == 0) "Choose what to copy first: click it. " else "Click the line to reflect it across, or more to copy. ");
        const g = switch (h) {
            .curve => |x| x,
            .point => |r| r.geom,
            else => return,
        };
        if (!skl.symmetry.canCopy(it.sketch, g)) return sketch_session.tellKept("That can't be copied: choose points, lines, arcs, circles, ellipses or curves. ");
        if (skl.composite.objectOf(it.sketch, g)) |o| {
            sketch_select.skSelectObject(it.sketch, o, gs.len > 0, null);
        } else {
            const pick: sketch_pick.SkPick = if (it.sketch.geometry.items[g].kind == .point) .{ .point = .{ .geom = g, .role = .point } } else .{ .curve = g };
            if (gs.len == 0) doc.sk_sel.clearRetainingCapacity();
            if (std.mem.indexOfScalar(skl.GeomId, gs, g) == null) doc.sk_sel.append(doc.state.gpa, pick) catch {};
        }
        return sketch_session.tellKept(if (mirror) "Now click the line to reflect it across, or more to copy. " else "Now click the centre to repeat it round. ");
    }
    const on = skCopyOn(given.on);
    if (!mirror and sketch_tools.radial_mirrored and doc.sk_nclicks == 0) {
        doc.sk_clicks[0] = p;
        doc.sk_given[0] = .{ .on = on };
        doc.sk_nclicks = 1;
        return sketch_session.tellKept("Now click where each is reflected: a line, or a point the axis runs through. ");
    }
    const e = skCopyEdit(it, gs, p, on, false) orelse return sketch_session.tellKept("Nothing to copy there: choose geometry other than the line itself. ");
    doc.sk_nclicks = 0;
    const made = sketch_session.skEdit(e) orelse return sketch_session.tellKept("That could not be copied. ");
    const now = sketch_session.skItem() orelse return;
    // Its copies chosen: Properties shows their count.
    sketch_tools.skChooseTool(.none);
    if (skl.composite.objectOf(now.sketch, made)) |o| sketch_select.skSelectObject(now.sketch, o, false, null);
    sketch_session.tellKept("Copied: change any one and all follow. Properties has the count; Explode unlinks them. ");
}

/// What a click of Mirror or Radial would make, shown as new geometry.
pub fn skCopyPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace, p: geom.Point, px: f32) void {
    const ar = dvui.currentWindow().arena();
    const gs = skCopyGeoms(it, ar);
    if (gs.len == 0) return;
    const e = (skCopyEdit(it, gs, p, skCopyOn(null), true) orelse return).symmetry;
    var sb = it.sketch.clone(ar) catch return;
    const n0 = sb.geometry.items.len;
    // Made as the edit makes it, without its solve: nothing moves.
    const centre: ?skl.PointRef = if (e.at) |q| .{ .geom = sb.addPoint(ar, q, true) catch return, .role = .point } else e.centre;
    _ = skl.symmetry.add(&sb, ar, e.gs, .{ .centre = centre, .line = e.line, .angle = e.angle, .copies = e.copies, .mirrored = e.mirrored }) catch return;
    for (sb.geometry.items[n0..]) |g| {
        if (g.removed or g.kind == .point) continue;
        var segs: std.ArrayList(geom.Segment) = .empty;
        sb.appendSegments(ar, g, &segs) catch continue;
        for (segs.items) |sg| skPreview(area, it, &.{sg});
    }
    // The axis through the centre.
    if (e.mirrored and e.line == null and doc.sk_nclicks == 1) sketch_draw.skDashed(&.{ sketch_session.skPx(area, it, doc.sk_clicks[0]), sketch_session.skPx(area, it, p) }, app.colors.construction, px);
}

/// The run the Offset tool works on: from the curve clicked (or, before
/// that, under the pointer), on through what it joins; of what is chosen
/// only, when that curve is.
fn skOffsetRun(it: sketch_session.SkPlace, ar: std.mem.Allocator) ?[]skl.offset.Step {
    const g: skl.GeomId = if (doc.sk_nclicks == 0) (skCutTarget() orelse return null).g else switch (doc.sk_given[0].on orelse return null) {
        .curve => |c| c,
        else => return null,
    };
    var chosen: std.ArrayList(skl.GeomId) = .empty;
    for (doc.sk_sel.items) |p| if (p == .curve) chosen.append(ar, p.curve) catch return null;
    const only = std.mem.indexOfScalar(skl.GeomId, chosen.items, g) != null;
    return skl.offset.run(it.sketch, ar, g, if (only) chosen.items else null) catch null;
}

/// How far to the left of its run a parallel placed at `p` is: through
/// `p`, or as far as was typed on `p`'s side.
pub fn skOffsetDistance(it: sketch_session.SkPlace, p: geom.Point) ?f64 {
    const path = skOffsetRun(it, dvui.currentWindow().arena()) orelse return null;
    const d = skl.offset.reach(it.sketch, path, p);
    return if (sketch_place.skTypedDistance()) |t| std.math.copysign(@abs(t), d) else d;
}

/// A click of Offset: the run, then where its parallel goes.
fn skOffsetClick(p: geom.Point) void {
    const it = sketch_session.skItem() orelse return;
    const ar = dvui.currentWindow().arena();
    if (doc.sk_nclicks == 0) {
        const t = skCutTarget() orelse return sketch_session.tellKept("Click a line, an arc or a circle: what it joins is offset with it. ");
        if (!skl.offset.canOffset(it.sketch, t.g)) return sketch_session.tellKept("Offset works on lines, arcs and circles: ellipses and Bézier curves have no parallel of their own kind. ");
        doc.sk_clicks[0] = p;
        doc.sk_given[0] = .{ .on = .{ .curve = t.g } };
        doc.sk_nclicks = 1;
        return sketch_session.tellKept("Now click where the parallel goes, or Tab to type its distance. ");
    }
    const path = skOffsetRun(it, ar) orelse {
        doc.sk_nclicks = 0;
        return;
    };
    const d = skOffsetDistance(it, p) orelse return;
    if (@abs(d) < 1e-6) return sketch_session.tellKept("Click to one side of it. ");
    const made = sketch_session.skEdit(.{ .offset = .{ .path = path, .distance = d, .copies = sketch_tools.offset_copies } }) orelse return sketch_session.tellKept("Too far: a line or arc of the parallel would vanish. ");
    doc.sk_nclicks = 0;
    const now = sketch_session.skItem() orelse return;
    sketch_tools.skChooseTool(.none);
    if (skl.composite.objectOf(now.sketch, made)) |o| {
        sketch_select.skSelectObject(now.sketch, o, false, null);
        if (skOffsetFell(now.sketch, o, sketch_tools.offset_copies)) return;
    }
    sketch_session.tellKept("Offset: it follows its outline. Drag it, or set its distance in Properties; D holds it. ");
}

var offset_fell_buf: [96]u8 = undefined;

/// Says so when offset `o` has fewer parallels than the `wanted`: no more
/// fit.
pub fn skOffsetFell(s: *const skl.Sketch, o: skl.GroupId, wanted: u32) bool {
    const n = skl.offset.copiesOf(s, o);
    if (n >= wanted) return false;
    sketch_session.tellKept(std.fmt.bufPrint(&offset_fell_buf, "Only {d} of {d} fit: in the next a line or arc would vanish. ", .{ n, wanted }) catch "No more fit. ");
    return true;
}

/// What Offset would take (its run, lit) and make (the parallel through
/// `p`).
pub fn skOffsetPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace, p: geom.Point, px: f32) void {
    const ar = dvui.currentWindow().arena();
    const path = skOffsetRun(it, ar) orelse return;
    for (path) |x| sketch_draw.skDrawGeometry(area, it, it.sketch.geometry.items[x.g], app.colors.select.opacity(0.55), 4 * px, false);
    if (doc.sk_nclicks == 0) return;
    const d = skOffsetDistance(it, p) orelse return;
    var sb = it.sketch.clone(ar) catch return;
    const n0 = sb.geometry.items.len;
    _ = skl.offset.add(&sb, ar, path, d, sketch_tools.offset_copies) catch return;
    for (sb.geometry.items[n0..]) |g| {
        var segs: std.ArrayList(geom.Segment) = .empty;
        sb.appendSegments(ar, g, &segs) catch continue;
        for (segs.items) |sg| skPreview(area, it, &.{sg});
    }
}

/// Where a tangent arc starts (its first click, locked onto the end of a
/// line or an arc): that end, the way the curve leaves it there (unit),
/// and whether it is a line's.
fn skTangentFrom(given: SkClickGiven) ?struct { end: skl.PointRef, p: geom.Point, t: geom.Point, line: bool } {
    const it = sketch_session.skItem() orelse return null;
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
    const a = sketch_pick.skDist(c, major);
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
    const it = sketch_session.skItem() orelse return null;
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
        .arc => |ar| .{ s.val(ar.c), sketch_pick.skDist(s.val(ar.c), s.val(ar.a)) },
        else => return null,
    };
    const n = unit(p.x - cc.x, p.y - cc.y) orelse return null;
    return .{ .curve = g, .p = .{ .x = cc.x + n.x * r, .y = cc.y + n.y * r }, .n = n };
}

/// Within this of a polar grid's centre a click's radius is 0 (mm).
fn skGridZero() f64 {
    return canvas_snap.snapTol();
}

/// Follows the pointer at `p` for the polar grid's sweep (its third step).
fn skGridFollow(p: geom.Point) void {
    if ((sketch_tools.sk_tool != .polar_grid and sketch_tools.sk_tool != .dial) or doc.sk_nclicks != 2) return;
    const c = doc.sk_clicks[0];
    const first = doc.sk_clicks[1];
    if (doc.sk_grid.from == null or sketch_pick.skDist(doc.sk_grid.from.?, first) > 1e-12) {
        doc.sk_grid = .{ .from = first };
        if (sketch_pick.skDist(first, c) > skGridZero()) doc.sk_grid.t0 = std.math.atan2(first.y - c.y, first.x - c.x);
        doc.sk_grid.last = doc.sk_grid.t0;
    }
    // At the centre the angle means nothing: the sweep stays as it was.
    if (sketch_pick.skDist(p, c) <= skGridZero()) return;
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
    const ra = if (sketch_pick.skDist(a, c) <= z) 0 else sketch_pick.skDist(a, c);
    const rb = if (sketch_pick.skDist(b, c) <= z) 0 else sketch_pick.skDist(b, c);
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
    const r = sketch_pick.skDist(a, c);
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
    const it = sketch_session.skItem() orelse return;
    const kind = it.sketch.geometry.items[g].kind;
    const origin: skl.PointRef = .{ .geom = 0, .role = .point };
    const x_axis: skl.GeomId = 1;
    const y_axis: skl.GeomId = 2;
    for (roles, 0..) |role, i| {
        if (i >= skToolClicks(sketch_tools.sk_tool)) break;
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
                        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ r, q } } } });
                    } else if (role == .on) {
                        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = q, .on = g } } } });
                    }
                },
                .curve => |cv| if (own) |r| if (cv != g) {
                    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = r, .on = cv } } } });
                },
                .constraint, .piece, .wire => {},
                .crossing => |x| if (own) |r| if (sketch_session.skEdit(.{ .crossing = x })) |id| {
                    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ r, .{ .geom = id, .role = .point } } } } });
                },
            }
            continue;
        }
        if (own) |r| {
            if (gv.typed[0]) |x| _ = if (@abs(x) < 1e-9)
                sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = r, .on = y_axis } } } })
            else
                sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .distance_x = .{ .a = origin, .b = r, .value = @abs(x) } } } });
            if (gv.typed[1]) |y| _ = if (@abs(y) < 1e-9)
                sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = r, .on = x_axis } } } })
            else
                sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .distance_y = .{ .a = origin, .b = r, .value = @abs(y) } } } });
        }
        if (i == 0) continue;
        // From the click before: a length (or radius) and an angle.
        if (gv.typed[2]) |len| if (len > 1e-9) switch (kind) {
            .segment => _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = g, .role = .start }, .b = .{ .geom = g, .role = .end }, .value = len } } } }),
            .circle, .arc => if (sketch_tools.sk_tool == .circle or (sketch_tools.sk_tool == .arc_centre and i == 1)) {
                _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .radius = .{ .g = g, .value = len } } } });
            },
            else => {},
        };
        if (gv.typed[3]) |deg| switch (kind) {
            .segment, .ray, .line => {
                const m = @mod(deg, 180);
                if (@abs(m) < 1e-9 or @abs(m - 180) < 1e-9) {
                    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = g } } } });
                } else if (@abs(m - 90) < 1e-9) {
                    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .vertical = .{ .geom = g } } } });
                } else {
                    // From the x axis (its direction points left, at
                    // 180°, but an angle holds a half turn either way).
                    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .angle = .{ .a = x_axis, .b = g, .value = deg * std.math.pi / 180 } } } });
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

/// While a tool places: what a click at `p` would make, made by the tool
/// itself (`skToolMake`) in a copy of the sketch and drawn, the copy then
/// dropped (the owner, 2026-11-29: one path for what tools make and what
/// they show, not a drawing per tool). A guide from the last click to
/// where a click puts the next.
pub fn skToolPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace, p: geom.Point, px: f32) void {
    const ar = dvui.currentWindow().arena();
    // A Bézier curve's handles are guides of their own (drawn with the
    // curve below, each from the end it belongs to): no guide from the
    // last click, which is the other end or the other handle.
    if (!(sketch_tools.sk_tool == .bezier and doc.sk_nclicks >= 2)) {
        const last = doc.sk_clicks[doc.sk_nclicks - 1];
        sketch_draw.skDashed(&.{ sketch_session.skPx(area, it, last), sketch_session.skPx(area, it, p) }, app.colors.construction, px);
    }
    // Tessellating finds the area round each click: not done each frame.
    if (sketch_tools.sk_tool == .tessellate) return;
    var sb = it.sketch.clone(ar) catch return;
    const n0 = sb.geometry.items.len;
    const mk: SkMake = .{ .sandbox = &sb };
    _ = skToolMake(&mk, skStageClicks(p), sketch_tools.sk_construction);
    skAsDrawn(&mk, n0);
    const tight = skl.offset.tight(&sb, ar) catch &.{};
    var in_sb = it;
    in_sb.sketch = &sb;
    // What it changes of what was there (a fillet's trimmed edges), as
    // what it makes.
    for (sb.geometry.items[0..@min(n0, sb.geometry.items.len)], 0..) |g, gi| {
        if (g.removed or g.reference) continue;
        var vb: [10]skl.VarId = undefined;
        const changed = for (sb.varsOf(g, &vb)) |v| {
            if (v < it.sketch.vars.items.len and sb.vars.items[v] != it.sketch.vars.items[v]) break true;
        } else false;
        if (!changed) continue;
        var segs: std.ArrayList(geom.Segment) = .empty;
        if (gi < tight.len and tight[gi]) {
            sketch_draw.skDrawGeometry(area, in_sb, g, app.colors.overflow, 2.5 * px, false);
            continue;
        }
        sb.appendSegments(ar, sb.geometry.items[gi], &segs) catch continue;
        for (segs.items) |sg| skPreview(area, it, &.{sg});
    }
    // What it makes as construction (a polygon's circle, construction
    // mode's lines) in the construction style; the rest as the selection.
    for (sb.geometry.items[@min(n0, sb.geometry.items.len)..], n0..) |g, gi| {
        if (g.removed) continue;
        if (gi < tight.len and tight[gi]) {
            sketch_draw.skDrawGeometry(area, in_sb, g, app.colors.overflow, 2.5 * px, false);
            continue;
        }
        if (g.construction) {
            // Drawn from the copy (its unknowns are the copy's).
            sketch_draw.skDrawGeometry(area, in_sb, g, app.colors.construction, px, true);
            continue;
        }
        if (g.kind == .bezier) skBezierHandles(area, it, &sb, g.kind.bezier, px);
        var segs: std.ArrayList(geom.Segment) = .empty;
        switch (g.kind) {
            .point => |q| sketch_draw.skDot(sketch_session.skPx(area, it, .{ .x = sb.vars.items[q.x], .y = sb.vars.items[q.y] }), 2.5 * px, app.colors.select),
            else => sb.appendSegments(ar, g, &segs) catch {},
        }
        for (segs.items) |sg| skPreview(area, it, &.{sg});
    }
    sketch_draw.skDrawTight(area, in_sb, px);
}

/// A Bézier curve's handles: construction lines from its ends to their
/// control points, never output.
pub fn skBezierHandles(area: dvui.Rect.Physical, it: sketch_session.SkPlace, s: anytype, bz: anytype, px: f32) void {
    const q = s.bezierPoints(bz);
    sketch_draw.skDashed(&.{ sketch_session.skPx(area, it, q[0]), sketch_session.skPx(area, it, q[1]) }, app.colors.construction, px);
    sketch_draw.skDashed(&.{ sketch_session.skPx(area, it, q[3]), sketch_session.skPx(area, it, q[2]) }, app.colors.construction, px);
}

/// The clicks a tool's preview is made from: those made, the pointer `p`
/// as the next, and any after it standing in for stages not reached (a
/// full turn for a sweep not yet given, a round-rect's starting radius,
/// an ellipse half as wide as long, a Bézier curve's handles on its ends).
fn skStageClicks(p: geom.Point) [4]geom.Point {
    var c = doc.sk_clicks;
    const n = doc.sk_nclicks;
    const need = skToolClicks(sketch_tools.sk_tool);
    for (n..@max(need, n + 1)) |i| if (i < c.len) {
        c[i] = p;
    };
    const turned = struct {
        fn f(about: geom.Point, q: geom.Point, by: f64) geom.Point {
            const dx = q.x - about.x;
            const dy = q.y - about.y;
            return .{ .x = about.x + dx * @cos(by) - dy * @sin(by), .y = about.y + dx * @sin(by) + dy * @cos(by) };
        }
    }.f;
    switch (sketch_tools.sk_tool) {
        .arc_centre => if (n == 1) {
            c[2] = turned(c[0], p, -1e-3);
        },
        .ellipse_centre, .ellipse_axis, .ellipse_arc => if (n == 1) {
            const centre = if (sketch_tools.sk_tool == .ellipse_axis) sketch_annotate.skMid(c[0], p) else c[0];
            c[2] = .{ .x = centre.x - (p.y - centre.y) / 2, .y = centre.y + (p.x - centre.x) / 2 };
            c[3] = turned(centre, c[2], -1e-3);
        } else if (n == 2 and sketch_tools.sk_tool == .ellipse_arc) {
            c[3] = turned(c[0], p, -1e-3);
        },
        .round_rect_centre, .round_rect_corners => if (n == 1) {
            const b = skl.library.roundRectBox(if (sketch_tools.sk_tool == .round_rect_centre) .centre else .corners, c[0], p);
            const r = skl.library.startRadius(b);
            c[2] = .{ .x = b.x1 - r, .y = b.y1 - r };
        },
        // A slot: its radius a quarter of its length to start with.
        .slot => if (n == 1) {
            const dx = p.x - c[0].x;
            const dy = p.y - c[0].y;
            c[2] = .{ .x = p.x - dy / 4, .y = p.y + dx / 4 };
        },
        // An arc slot: a quarter turn and a fifth of its radius wide to
        // start with.
        .arc_slot, .arc_slot_flat => if (n == 1) {
            c[2] = turned(c[0], p, std.math.pi / 2.0);
            c[3] = .{ .x = c[0].x + (p.x - c[0].x) * 1.1, .y = c[0].y + (p.y - c[0].y) * 1.1 };
        } else if (n == 2) {
            c[3] = .{ .x = c[0].x + (c[1].x - c[0].x) * 1.1, .y = c[0].y + (c[1].y - c[0].y) * 1.1 };
        },
        .bezier => if (n == 1) {
            c[2] = c[0];
            c[3] = p;
        } else if (n == 2) {
            c[3] = c[1];
        },
        else => {},
    }
    return c;
}

/// Geometry being drawn or dragged, in the selection's colour.
fn skPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace, segs: []const geom.Segment) void {
    const a = dvui.currentWindow().arena();
    var pts: std.ArrayList(geom.Point) = .empty;
    pts.append(a, segs[0].start()) catch return;
    for (segs) |seg| app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
    for (pts.items, phys) |p, *o| o.* = sketch_session.skPx(area, it, p);
    dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 1.5 * dvui.windowNaturalScale(), .color = .{ .color = app.colors.select } });
}
