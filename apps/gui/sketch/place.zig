const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("../views.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;
const canvas_theme = @import("../canvas/theme.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_make = @import("make.zig");
const sketch_run = @import("run.zig");
const canvas_snap = @import("../canvas/snap.zig");
const figure_tol = layout.model.figure_tolerance;

/// Where a click lands: on the locked point of interest, else at the
/// pointer.
pub fn skClickPoint() ?geom.Point {
    sk_auto_on = null;
    sk_auto_level = null;
    if (doc.sk_lock) |l| return l.at;
    const p = sketch_pick.sk_pointer orelse return null;
    return skAutoPoint(skTypedTarget(skSnap(p)));
}

// Auto constraints (the owner, 2026-11-29: joined and closed paths made
// easier) ------------------------------------------------------------------

/// The auto-constraint modes: a click landing exactly on another
/// element's point is held there (coincident); one placed on a curve is
/// held on it (point on); a line drawn within `level_pct` (its slope, in
/// percent) of horizontal or vertical is made so and held so. Not for
/// composite or macro objects for now, neither made nor landed on. Alt
/// held: none.
pub const SkAuto = struct { coincide: bool = true, on_curve: bool = true, level: bool = true, level_pct: f32 = 5 };

pub var sk_auto: SkAuto = .{};

/// What the last `skClickPoint` put the click on, and the level it made
/// the line (0: horizontal, 90: vertical): given to the click.
pub var sk_auto_on: ?sketch_pick.SkPick = null;

pub var sk_auto_level: ?f64 = null;

/// Whether drawing tool `t` takes auto constraints: not the tools that
/// make composite or macro objects.
fn skAutoTool(t: sketch_tools.SkTool) bool {
    return switch (t) {
        .none, .polygon, .polar_grid, .rect_array, .dial, .tessellate => false,
        else => true,
    };
}

/// Whether geometry `g` may be auto-constrained to: not a member of a
/// composite or macro object (library objects, such as circles and arcs,
/// are basic shapes and may).
fn skAutoTarget(s: *const skl.Sketch, g: skl.GeomId) bool {
    if (g < 3) return true;
    const o = skl.composite.objectOf(s, g) orelse return true;
    const grp = s.groups.get(o) catch return false;
    return grp.kind == .library or grp.kind == .plain;
}

/// Click point `q` (snapped) as the auto-constraint modes take it.
fn skAutoPoint(q0: geom.Point) geom.Point {
    var q = q0;
    if (!skAutoTool(sketch_tools.sk_tool) or canvas_snap.altHeld()) return q;
    const it = sketch_session.skItem() orelse return q;
    const s = it.sketch;
    const typed = sk_step_of.tool == sketch_tools.sk_tool and sk_step_of.n == sketch_run.clicks().len;
    // On a point already there: held to it.
    if (sk_auto.coincide) {
        const eps = 1e-6;
        for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
            .point => |r| if (sketch_pick.skDist(h.at, q) < eps and skAutoTarget(s, r.geom)) {
                sk_auto_on = h.pick;
                return q;
            },
            .crossing => |x| if (sketch_pick.skDist(x.at, q) < eps and skAutoTarget(s, x.a) and skAutoTarget(s, x.b)) {
                sk_auto_on = h.pick;
                return q;
            },
            else => {},
        };
    }
    // A line's second end near level: made level.
    var level_from: ?geom.Point = null;
    if (sk_auto.level and sketch_run.clicks().len > 0 and (sketch_tools.sk_tool == .segment or sketch_tools.sk_tool == .polyline or (sketch_tools.sk_tool == .slot and sketch_run.clicks().len == 1)) and
        !(typed and (sk_step_typed[2] != null or sk_step_typed[3] != null)))
    {
        const b = sketch_run.clicks()[sketch_run.clicks().len - 1];
        const dx = q.x - b.x;
        const dy = q.y - b.y;
        const k = sk_auto.level_pct / 100.0;
        if (@abs(dx) > 1e-9 and @abs(dy) <= k * @abs(dx)) {
            q.y = b.y;
            sk_auto_level = 0;
            level_from = b;
        } else if (@abs(dy) > 1e-9 and @abs(dx) <= k * @abs(dy)) {
            q.x = b.x;
            sk_auto_level = 90;
            level_from = b;
        }
    }
    // Near a curve: placed on it (where a level line meets it, when the
    // line was made level), and held on it.
    // Values typed for the step place it exactly: not moved onto a curve.
    const valued = typed and for (sk_step_typed) |v| {
        if (v != null) break true;
    } else false;
    if (sk_auto.on_curve and !valued) {
        const reach = 6 * dvui.windowNaturalScale() / doc.state.view.ppm;
        for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
            .curve => |cv| {
                if (cv < 3 or cv >= s.geometry.items.len or !skAutoTarget(s, cv)) continue;
                const g = s.geometry.items[cv];
                if (g.removed) continue;
                var on = sketch_pick.skNearestOn(s, g, cv, q) orelse continue;
                if (level_from) |b| {
                    // Alternate between the curve and the level line
                    // until they meet (they cross there).
                    var t = q;
                    for (0..40) |_| {
                        const n = sketch_pick.skNearestOn(s, g, cv, t) orelse break;
                        t = if (sk_auto_level.? == 0) .{ .x = n.x, .y = b.y } else .{ .x = b.x, .y = n.y };
                    }
                    on = sketch_pick.skNearestOn(s, g, cv, t) orelse continue;
                    if (sketch_pick.skDist(on, t) > 1e-7) continue;
                    on = t;
                }
                if (sketch_pick.skDist(on, q) > reach) continue;
                sk_auto_on = .{ .curve = cv };
                return on;
            },
            else => {},
        };
    }
    return q;
}

/// Sketch point `p` (in the sketch's frame) snapped, through the shared
/// snapper (`geom.snap`, as the canvas's drags): onto the sketch's other
/// points (and lined up with them across either axis), segments'
/// midpoints, its infinite lines and their crossings; else the grid of the
/// space the sketch is placed in. Alt held flips grid and object snapping. `moving`: the point
/// being dragged (it and what lies on it are no targets).
pub fn skSnap(p: geom.Point) geom.Point {
    const it = sketch_session.skItem() orelse return p;
    const moving: ?geom.Point = if (sketch_run.held()) |h| (if (h.on == .point) it.sketch.point(h.on.point) catch null else null) else null;
    const s = skSnapper(it, moving);
    const r = s.point(.{ .x = p.x + it.at.x, .y = p.y + it.at.y }, true, true, canvas_snap.snapTol());
    canvas_snap.snap_guide = r;
    return .{ .x = p.x + r.dx, .y = p.y + r.dy };
}

var sk_snap_cache: struct { frame: i128 = -1, s: geom.snap.Snapper = .{} } = .{};

fn skSnapper(it: sketch_session.SkPlace, moving: ?geom.Point) *const geom.snap.Snapper {
    const now_frame = dvui.frameTimeNS();
    if (sk_snap_cache.frame == now_frame) return &sk_snap_cache.s;
    const a = dvui.currentWindow().arena();
    var s: geom.snap.Snapper = .{ .grid = canvas_snap.snapStep() };
    if (canvas_snap.snapObjectsOn() and doc.state.view.ppm > 0) {
        const sk = it.sketch;
        const o = it.at;
        const Add = struct {
            fn pt(sn: *geom.snap.Snapper, al: std.mem.Allocator, q: geom.Point, off: geom.Point, mv: ?geom.Point) void {
                if (mv) |m| if (@abs(m.x - q.x) < 1e-9 and @abs(m.y - q.y) < 1e-9) return;
                sn.addAligned(al, .{ .x = q.x + off.x, .y = q.y + off.y }) catch {};
            }
        };
        for (sk.geometry.items, 0..) |g, gi| {
            if (g.removed) continue;
            const id: skl.GeomId = @intCast(gi);
            const P = struct {
                fn at(skk: *const skl.Sketch, gid: skl.GeomId, role: @FieldType(skl.PointRef, "role")) ?geom.Point {
                    return skk.point(.{ .geom = gid, .role = role }) catch null;
                }
            };
            switch (g.kind) {
                .point, .affine => if (P.at(sk, id, .point)) |q| Add.pt(&s, a, q, o, moving),
                .segment => {
                    const p0 = P.at(sk, id, .start);
                    const p1 = P.at(sk, id, .end);
                    if (p0) |q| Add.pt(&s, a, q, o, moving);
                    if (p1) |q| Add.pt(&s, a, q, o, moving);
                    if (p0 != null and p1 != null) {
                        const mid: geom.Point = .{ .x = (p0.?.x + p1.?.x) / 2, .y = (p0.?.y + p1.?.y) / 2 };
                        if (moving == null or (sketch_pick.skDist(moving.?, p0.?) > 1e-9 and sketch_pick.skDist(moving.?, p1.?) > 1e-9)) s.addPoint(a, .{ .x = mid.x + o.x, .y = mid.y + o.y }) catch {};
                    }
                },
                .circle => if (P.at(sk, id, .centre)) |q| Add.pt(&s, a, q, o, moving),
                .arc => for ([_]@FieldType(skl.PointRef, "role"){ .centre, .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                .ellipse => for ([_]@FieldType(skl.PointRef, "role"){ .centre, .major, .minor, .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                // Its ends snap; its handles do not (they are shape, not
                // place).
                .bezier => for ([_]@FieldType(skl.PointRef, "role"){ .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                .ray => |r| if (P.at(sk, id, .origin)) |q| {
                    Add.pt(&s, a, q, o, moving);
                    const ang = sk.vars.items[r.angle];
                    s.addLine(a, .{ .x = q.x + o.x, .y = q.y + o.y }, .{ .x = @cos(ang), .y = @sin(ang) }) catch {};
                },
                .line => |l| {
                    const th = sk.vars.items[l.theta];
                    const rho = sk.vars.items[l.rho];
                    s.addLine(a, .{ .x = rho * @cos(th) + o.x, .y = rho * @sin(th) + o.y }, .{ .x = -@sin(th), .y = @cos(th) }) catch {};
                },
                // A macro's centre and bind points.
                .polar_grid, .tessellation => {
                    var buf: [sketch_session.sk_points_max]skl.PointRef = undefined;
                    for (sketch_pick.skPointsOf(sk, g, &buf, id)) |r| if (sk.point(r) catch null) |q| Add.pt(&s, a, q, o, moving);
                },
            }
        }
        // Divided paths' marks: a grid along each path.
        for (sk.wires.items) |w| {
            if (w.removed) continue;
            for (skl.wires.marks(sk, a, w) catch continue) |mk| s.addPoint(a, .{ .x = mk.at.x + o.x, .y = mk.at.y + o.y }) catch {};
        }
        s.addCrossings(a) catch {};
    }
    sk_snap_cache = .{ .frame = now_frame, .s = s };
    return &sk_snap_cache.s;
}

/// What the step being placed measures from: the click before (or, for
/// an arc's end, its centre), and which typed values it has.
const SkStepBase = struct { base: ?geom.Point, from_prev: bool, arc_end: bool };

fn skStepBase() SkStepBase {
    const n = sketch_run.clicks().len;
    const arc_end = sketch_tools.sk_tool == .arc_centre and n == 2;
    const from_prev = n > 0 and switch (sketch_tools.sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
    const base: ?geom.Point = if (arc_end) sketch_run.clicks()[0] else if (n > 0) sketch_run.clicks()[n - 1] else null;
    return .{ .base = base, .from_prev = from_prev, .arc_end = arc_end };
}

/// Point `p` as the values typed for the step being placed have it: a
/// typed length or angle (from the click before) wins over a typed x or
/// y; what is not typed follows `p`.
fn skTypedTarget(p: geom.Point) geom.Point {
    if (sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != sketch_run.clicks().len) return p;
    const t = sk_step_typed;
    // A rectangle's width and height, on the pointer's side of its first
    // click.
    if (skStepBoxed() and (t[2] != null or t[3] != null)) {
        const b = sketch_run.clicks()[0];
        const k = skBoxedTimes();
        return .{
            .x = if (t[2]) |w| b.x + std.math.copysign(w / k, p.x - b.x) else t[0] orelse p.x,
            .y = if (t[3]) |h| b.y + std.math.copysign(h / k, p.y - b.y) else t[1] orelse p.y,
        };
    }
    const sb = skStepBase();
    if ((sb.from_prev or sb.arc_end) and (t[2] != null or t[3] != null)) if (sb.base) |b| {
        const r = if (sb.arc_end) sketch_pick.skDist(sketch_run.clicks()[0], sketch_run.clicks()[1]) else t[2] orelse sketch_pick.skDist(b, p);
        const a = if (t[3]) |deg| deg * std.math.pi / 180 else std.math.atan2(p.y - b.y, p.x - b.x);
        return .{ .x = b.x + r * @cos(a), .y = b.y + r * @sin(a) };
    };
    return .{ .x = t[0] orelse p.x, .y = t[1] orelse p.y };
}

// Drawing tools -----------------------------------------------------------------

/// How many typed values the step being placed has (see `skStepFields`).
fn skStepFieldCount() usize {
    const n = sketch_run.clicks().len;
    const arc_end = sketch_tools.sk_tool == .arc_centre and n == 2;
    const from_prev = n > 0 and switch (sketch_tools.sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
    return 2 + @as(usize, if (from_prev) 2 else if (arc_end) 1 else 0);
}

/// The typed values of the step being placed: where it goes (x, y), and,
/// from the point before, how far and at what angle (a circle's or an
/// arc's radius); an arc's end, at what angle from its centre. Shown live
/// from the pointer; Enter in one places the step there.
var sk_step_text: [4][24]u8 = undefined;

/// Values typed for the step being placed: kept, not followed live, until
/// it is placed (or the tool changes).
pub var sk_step_typed = [4]?f64{ null, null, null, null };

pub var sk_step_of: struct { tool: sketch_tools.SkTool, n: usize } = .{ .tool = .none, .n = 0 };

fn skStepFields() void {
    const saved_group = app.pushGroup("sketch.step");
    defer app.popGroup(saved_group);
    const p = skClickPoint() orelse geom.Point{ .x = 0, .y = 0 };
    const n = sketch_run.clicks().len;
    const prev: ?geom.Point = if (n > 0) sketch_run.clicks()[n - 1] else null;
    const arc_end = sketch_tools.sk_tool == .arc_centre and n == 2;
    const from_prev = prev != null and switch (sketch_tools.sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
    const base: geom.Point = if (arc_end) sketch_run.clicks()[0] else prev orelse p;
    const live_len = sketch_pick.skDist(base, p);
    const live_ang = std.math.atan2(p.y - base.y, p.x - base.x) * 180 / std.math.pi;
    const radius_word = sketch_tools.sk_tool == .circle or sketch_tools.sk_tool == .arc_centre;
    // A new step (or tool) forgets what was typed for the last.
    const new_step = sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != n;
    if (new_step) {
        sk_step_typed = .{ null, null, null, null };
        sk_step_of = .{ .tool = sketch_tools.sk_tool, .n = n };
    }
    var vals = [4]f64{ p.x, p.y, live_len, live_ang };
    for (&vals, sk_step_typed) |*v, t| if (t) |x| {
        v.* = x;
    };
    var entered: ?usize = null;
    // Shown and typed in the sketch's units (its space's), kept in mm and
    // degrees.
    const lu = app.lenSymbol();
    const au = app.angSymbol();
    const per = [4]f64{ app.lenPerMm(), app.lenPerMm(), app.lenPerMm(), app.angPerDeg() };
    var lb: [4][40]u8 = undefined;
    const labels = [4][]const u8{
        std.fmt.bufPrint(&lb[0], "x, {s}", .{lu}) catch "x",
        std.fmt.bufPrint(&lb[1], "y, {s}", .{lu}) catch "y",
        std.fmt.bufPrint(&lb[2], "{s}, {s}", .{ if (radius_word) "Radius" else "Length", lu }) catch "Length",
        std.fmt.bufPrint(&lb[3], "{s}, {s}", .{ if (arc_end) "End angle" else "Angle", std.mem.trim(u8, au, " ") }) catch "Angle",
    };
    for (0..4) |k| {
        if (k == 2 and !from_prev) continue;
        if (k == 3 and !from_prev and !arc_end) continue;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = k });
        defer row.deinit();
        app.prop_plain = true;
        app.propName(labels[k]);
        const live = std.fmt.bufPrint(&sk_step_text[k], "{d:.2}", .{vals[k] * per[k]}) catch "";
        // Typed values are drawn bold: they hold until the step is placed.
        var te = dvui.textEntry(@src(), .{}, .{ .expand = .horizontal, .id_extra = 7700 + k, .font = if (sk_step_typed[k] != null) dvui.Font.theme(.body).withWeight(.bold) else null });
        const focused = te.data().id == dvui.focusedWidgetId();
        // A new step shows its live values, the field with the keyboard
        // too (what was typed went to the step placed).
        if ((new_step or !focused) and sk_step_typed[k] == null and !std.mem.eql(u8, te.textGet(), live)) te.textSet(live, new_step and focused);
        if (te.text_changed and focused and !new_step) {
            sk_step_typed[k] = if (std.fmt.parseFloat(f64, std.mem.trim(u8, te.textGet(), " "))) |v| v / per[k] else |_| null;
        }
        if (std.fmt.parseFloat(f64, std.mem.trim(u8, te.textGet(), " "))) |v| vals[k] = v / per[k] else |_| {}
        if (focused and te.enter_pressed) entered = k;
        te.deinit();
    }
    const k = entered orelse return;
    const target: geom.Point = switch (k) {
        0, 1 => .{ .x = vals[0], .y = vals[1] },
        else => blk: {
            const r = if (arc_end) sketch_pick.skDist(sketch_run.clicks()[0], sketch_run.clicks()[1]) else vals[2];
            const a = vals[3] * std.math.pi / 180;
            break :blk .{ .x = base.x + r * @cos(a), .y = base.y + r * @sin(a) };
        },
    };
    sketch_make.skToolClick(target, skGivenNow(false));
}

/// What the step being placed is given now: the values typed for it, and
/// (`locked`: placed by a click) what the pointer is locked onto.
pub fn skGivenNow(locked: bool) sketch_make.SkClickGiven {
    var g: sketch_make.SkClickGiven = .{};
    // Values typed for the step only placed it: none constrains what is
    // made (Mnemopyx 2026-12-22: they set current values).
    if (locked) if (doc.sk_lock) |l| {
        g.on = l.pick;
    };
    // What the auto-constraint modes found (`skAutoPoint`).
    if (locked and g.on == null) {
        g.on = sk_auto_on;
        if (sk_auto_level) |deg| if (g.typed[3] == null) {
            g.typed[3] = deg;
        };
    }
    return g;
}

// The values box beside the pointer or the selection (Mnemopyx 2026-12-22) --

/// The values box: x, y, d (a length or radius) and a (an angle), beside
/// the pointer while drawing, beside a single selected element otherwise.
/// Tab chooses the box as a whole (its border shows it), so the sketch's
/// keys still act; Tab again types its first value, Tab moves on (Shift+Tab
/// back), Enter applies, Escape steps back out (typing, then the box).
/// Typed values only set where things are (Mnemopyx: entering values sets
/// current values); none becomes a constraint.
pub var sk_box_active = false;
pub var sk_typing: ?u2 = null;
pub var sk_typing_buf: [24]u8 = undefined;
pub var sk_typing_len: usize = 0;
/// Values typed for the selected element, applied on Enter.
pub var sk_sel_typed: [4]?f64 = .{ null, null, null, null };
var sk_sel_of: ?sketch_pick.SkPick = null;

pub const SkBox = enum { none, drawing, selection };

/// What the values box is showing now.
pub fn skBox() SkBox {
    if (sketch_run.holding()) return .none;
    if (sketch_tools.sk_tool != .none) return .drawing;
    const it = sketch_session.skItem() orelse return .none;
    return if (skBoxPick(it.sketch) != null) .selection else .none;
}

/// The one element selected that the box shows: a point, a segment, a
/// circle or an arc.
pub fn skBoxPick(s: *const skl.Sketch) ?sketch_pick.SkPick {
    if (doc.sk_sel.items.len != 1) return null;
    const p = doc.sk_sel.items[0];
    switch (p) {
        .point => |r| {
            _ = s.point(r) catch return null;
            return p;
        },
        .curve => |g| {
            if (g >= s.geometry.items.len or s.geometry.items[g].removed) return null;
            return switch (s.geometry.items[g].kind) {
                .segment, .circle, .arc => p,
                else => null,
            };
        },
        else => return null,
    }
}

/// Whether the step being placed measures from the click before (a length
/// and an angle).
pub fn skStepFromPrev() bool {
    const n = sketch_run.clicks().len;
    return n > 0 and switch (sketch_tools.sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
}

/// The distance typed for the parallel being placed, mm.
pub fn skTypedDistance() ?f64 {
    if (sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != sketch_run.clicks().len) return null;
    return sk_step_typed[2];
}

/// Whether the step being placed is a rectangle's or a round-rect's far
/// corner: its values are the width and height, not a length and angle.
pub fn skStepBoxed() bool {
    return sketch_run.clicks().len == 1 and switch (sketch_tools.sk_tool) {
        .rect_corners, .rect_centre, .round_rect_corners, .round_rect_centre => true,
        else => false,
    };
}

/// A rectangle step's size over how far its corner is from the first
/// click: twice as much about its centre.
pub fn skBoxedTimes() f64 {
    return switch (sketch_tools.sk_tool) {
        .rect_centre, .round_rect_centre => 2,
        else => 1,
    };
}

/// The box's values that take typing, in Tab order.
pub fn skTypingOrder(buf: *[4]u2) []const u2 {
    switch (skBox()) {
        .drawing => {
            if (sketch_tools.sk_tool == .offset and sketch_run.clicks().len == 1) {
                buf[0] = 2;
                return buf[0..1];
            }
            if (skStepFromPrev() or skStepBoxed()) {
                buf.* = .{ 2, 3, 0, 1 };
                return buf[0..4];
            }
        },
        .selection => {
            const it = sketch_session.skItem() orelse return buf[0..0];
            switch (skBoxPick(it.sketch).?) {
                .curve => |g| if (it.sketch.geometry.items[g].kind == .segment) {
                    buf.* = .{ 0, 1, 2, 3 };
                    return buf[0..4];
                },
                else => {},
            }
        },
        .none => return buf[0..0],
    }
    buf.* = .{ 0, 1, 0, 0 };
    return buf[0..2];
}

/// A new step, tool or selection forgets what was typed for the last.
pub fn skTypingSync() void {
    const box = skBox();
    if (box == .none) {
        sk_box_active = false;
        sk_typing = null;
        return;
    }
    if (sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != sketch_run.clicks().len) {
        sk_step_typed = .{ null, null, null, null };
        sk_step_of = .{ .tool = sketch_tools.sk_tool, .n = sketch_run.clicks().len };
        if (box == .drawing) sk_typing = null;
    }
    const now: ?sketch_pick.SkPick = if (box == .selection) doc.sk_sel.items[0] else null;
    if (!std.meta.eql(now, sk_sel_of)) {
        sk_sel_typed = .{ null, null, null, null };
        sk_sel_of = now;
        sk_typing = null;
    }
}

/// The values typed for what the box shows.
pub fn skTyped() *[4]?f64 {
    return if (skBox() == .selection) &sk_sel_typed else &sk_step_typed;
}

fn skTypedChar(code: dvui.enums.Key) ?u8 {
    return switch (code) {
        .zero, .kp_0 => '0',
        .one, .kp_1 => '1',
        .two, .kp_2 => '2',
        .three, .kp_3 => '3',
        .four, .kp_4 => '4',
        .five, .kp_5 => '5',
        .six, .kp_6 => '6',
        .seven, .kp_7 => '7',
        .eight, .kp_8 => '8',
        .nine, .kp_9 => '9',
        .minus, .kp_subtract => '-',
        .period, .kp_decimal, .comma => '.',
        else => null,
    };
}

/// A key for the values box: true when it took it.
pub fn skTypingKey(k: dvui.Event.Key) bool {
    if (k.action == .up) return false;
    if (k.mod.control() or k.mod.alt() or k.mod.command()) return false;
    skTypingSync();
    const box = skBox();
    if (box == .none) return false;
    var ob: [4]u2 = undefined;
    const order = skTypingOrder(&ob);
    const typed = skTyped();
    const f = sk_typing orelse {
        // The box chosen, not a value: only Tab, Enter and Escape are its;
        // every other key is the sketch's.
        switch (k.code) {
            .tab => {
                if (!sk_box_active) {
                    sk_box_active = true;
                } else if (order.len > 0) {
                    sk_typing = if (k.mod.shift()) order[order.len - 1] else order[0];
                    sk_typing_len = 0;
                }
                return true;
            },
            .escape => if (sk_box_active) {
                sk_box_active = false;
                return true;
            } else return false,
            .enter, .kp_enter => if (sk_box_active) {
                skBoxApply(box);
                return true;
            } else return false,
            else => return false,
        }
    };
    if (skTypedChar(k.code)) |c| {
        if (sk_typing_len < sk_typing_buf.len) {
            sk_typing_buf[sk_typing_len] = c;
            sk_typing_len += 1;
        }
    } else switch (k.code) {
        .backspace => {
            if (sk_typing_len > 0) sk_typing_len -= 1;
        },
        .tab => {
            const at = std.mem.indexOfScalar(u2, order, f) orelse 0;
            const next = if (k.mod.shift()) (at + order.len - 1) % order.len else (at + 1) % order.len;
            sk_typing = order[next];
            sk_typing_len = 0;
            return true;
        },
        .enter, .kp_enter => {
            sk_typing = null;
            skBoxApply(box);
            return true;
        },
        .escape => {
            sk_typing = null;
            return true;
        },
        // While a value is being typed, keys are its.
        else => return true,
    }
    // What is typed holds as it is typed: in the sketch's units, kept in
    // mm and degrees; emptied, the current value stands again.
    const per = [4]f64{ app.lenPerMm(), app.lenPerMm(), app.lenPerMm(), if (box == .drawing and skStepBoxed()) app.lenPerMm() else app.angPerDeg() };
    const txt = sk_typing_buf[0..sk_typing_len];
    typed[f] = if (std.fmt.parseFloat(f64, txt)) |v| v / per[f] else |_| null;
    return true;
}

/// Enter: the step placed where the values put it, or the selected
/// element moved to them (as a drag would move it: its constraints kept,
/// none added).
fn skBoxApply(box: SkBox) void {
    switch (box) {
        .drawing => {
            const p = skClickPoint() orelse return;
            sketch_make.skToolClick(p, skGivenNow(false));
        },
        .selection => {
            const it = sketch_session.skItem() orelse return;
            const s = it.sketch;
            const v = sk_sel_typed;
            switch (skBoxPick(s) orelse return) {
                .point => |r| {
                    const cur = s.point(r) catch return;
                    if (v[0] != null or v[1] != null)
                        _ = sketch_session.skEdit(.{ .drag = .{ .p = r, .to = .{ .x = v[0] orelse cur.x, .y = v[1] orelse cur.y } } });
                },
                .curve => |g| switch (s.geometry.items[g].kind) {
                    .segment => |sg| {
                        const a = sketch_pick.skVal(s, sg.a);
                        if (v[0] != null or v[1] != null)
                            _ = sketch_session.skEdit(.{ .drag_segment = .{ .g = g, .by = .{ .x = (v[0] orelse a.x) - a.x, .y = (v[1] orelse a.y) - a.y } } });
                        if (v[2] != null or v[3] != null) {
                            const s2 = (sketch_session.skItem() orelse return).sketch;
                            const sg2 = s2.geometry.items[g].kind.segment;
                            const a2 = sketch_pick.skVal(s2, sg2.a);
                            const b2 = sketch_pick.skVal(s2, sg2.b);
                            const len = v[2] orelse sketch_pick.skDist(a2, b2);
                            const ang = if (v[3]) |deg| deg * std.math.pi / 180 else std.math.atan2(b2.y - a2.y, b2.x - a2.x);
                            _ = sketch_session.skEdit(.{ .drag = .{ .p = .{ .geom = g, .role = .end }, .to = .{ .x = a2.x + len * @cos(ang), .y = a2.y + len * @sin(ang) } } });
                        }
                    },
                    .circle => |c| {
                        const cur = sketch_pick.skVal(s, c.c);
                        if (v[0] != null or v[1] != null)
                            _ = sketch_session.skEdit(.{ .drag = .{ .p = .{ .geom = g, .role = .centre }, .to = .{ .x = v[0] orelse cur.x, .y = v[1] orelse cur.y } } });
                    },
                    .arc => |c| {
                        const cur = sketch_pick.skVal(s, c.c);
                        if (v[0] != null or v[1] != null)
                            _ = sketch_session.skEdit(.{ .drag = .{ .p = .{ .geom = g, .role = .centre }, .to = .{ .x = v[0] orelse cur.x, .y = v[1] orelse cur.y } } });
                    },
                    else => {},
                },
                else => {},
            }
            sk_sel_typed = .{ null, null, null, null };
        },
        .none => {},
    }
}

/// H or V with one segment selected: its level constraint toggled (taken
/// off when it has one, else put on), the selection kept.
pub fn skToggleLevel(vertical: bool) bool {
    const it = sketch_session.skItem() orelse return false;
    const s = it.sketch;
    const g = switch (skBoxPick(s) orelse return false) {
        .curve => |g| g,
        else => return false,
    };
    if (s.geometry.items[g].kind != .segment) return false;
    if (skLevelOf(s, g, vertical)) |c| {
        _ = sketch_session.skEdit(.{ .unconstrain = c });
    } else {
        const lin: skl.Linear = .{ .geom = g };
        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = if (vertical) .{ .vertical = lin } else .{ .horizontal = lin } } });
    }
    return true;
}

/// With one segment selected, whether it is held level (or upright);
/// null with anything else selected.
pub fn skLevelOn(vertical: bool) ?bool {
    const it = sketch_session.skItem() orelse return null;
    const s = it.sketch;
    const g = switch (skBoxPick(s) orelse return null) {
        .curve => |g| g,
        else => return null,
    };
    if (s.geometry.items[g].kind != .segment) return null;
    return skLevelOf(s, g, vertical) != null;
}

/// Segment `g`'s horizontal (or vertical) constraint, if it has one.
pub fn skLevelOf(s: *const skl.Sketch, g: skl.GeomId, vertical: bool) ?skl.ConstraintId {
    for (s.constraints.items, 0..) |c, i| {
        const lin = switch (c.kind) {
            .horizontal => |l| if (!vertical) l else continue,
            .vertical => |l| if (vertical) l else continue,
            else => continue,
        };
        const on = switch (lin) {
            .geom => |lg| lg == g,
            .points => |ps| ps[0].geom == g and ps[1].geom == g,
        };
        if (on) return @intCast(i);
    }
    return null;
}
