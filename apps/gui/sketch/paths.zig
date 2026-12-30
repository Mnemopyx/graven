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
const sketch_session = @import("session.zig");
const sketch_constrain = @import("constrain.zig");
const colours = @import("colours.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const sketch_ink = @import("ink.zig");

/// Divide path (Y): the selected curves and pieces of curves, one path
/// end to end, marked in equal parts (`skl.wires`); the marks are then
/// chosen.
pub fn skDividePath() void {
    const it = sketch_session.skItem() orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = sketch_ink.skFound(&buf);
    if (fs.len == 0) return app.tell("Divide path: select a curve, or pieces of curves end to end (Shift+click), first. ");
    if (!skFoundOnePath(it.sketch, fs)) return app.tell("Divide path: the selection is not one path end to end. ");
    if (sketch_session.skEdit(.{ .wire = .{ .found = fs, .count = sk_wire_parts } })) |w| {
        doc.sk_sel.clearRetainingCapacity();
        doc.sk_sel.append(doc.state.gpa, .{ .wire = w }) catch {};
        app.tell("The path is marked in equal parts; set how many in Properties. ");
    }
}

/// The sketch editor's area at its last event (where a value typed for a
/// constraint made from Properties opens).
pub var sk_last_area: dvui.Rect.Physical = .{};

/// Parts a newly divided path is marked in (the last chosen).
pub var sk_wire_parts: u32 = 10;

/// Whether pieces `fs` make one path, end to end (open or closed).
fn skFoundOnePath(s: *const skl.Sketch, fs: []const skl.pieces.Found) bool {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (fs) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return false;
    const rs = skl.Sketch.runs(a, segs.items) catch return false;
    return rs.len == 1;
}

/// The length of the selected curves and pieces, mm (null: none).
pub fn skSelectionLength(s: *const skl.Sketch) ?f64 {
    var buf: [256]skl.pieces.Found = undefined;
    const fs = sketch_ink.skFound(&buf);
    if (fs.len == 0) return null;
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (fs) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return null;
    if (segs.items.len == 0) return null;
    var m = geom.arclength.Measure.init(a, segs.items) catch return null;
    return m.length();
}

/// The divided path chosen (its marks), if one is.
pub fn skSelectedWire(s: *const skl.Sketch) ?u32 {
    for (doc.sk_sel.items) |p| switch (p) {
        .wire => |w| if (skl.wires.get(s, w) != null) return w,
        else => {},
    };
    return null;
}

/// Whether constraint `c` names geometry `g`, a path's length its path's
/// curves among them.
pub fn skTouches(s: *const skl.Sketch, c: skl.Constraint, g: skl.GeomId) bool {
    if (skl.refersTo(c, g)) return true;
    const pl = switch (c.kind) {
        .path_length => |pl| pl,
        else => return false,
    };
    const w = skl.wires.get(s, pl.wire) orelse return false;
    for (w.pieces.items) |p| if (p.geom == g) return true;
    return false;
}

/// The length constraint on wire `w`, if it has one.
pub fn skWireLength(s: *const skl.Sketch, w: u32) ?skl.ConstraintId {
    for (s.constraints.items, 0..) |c, ci| switch (c.kind) {
        .path_length => |pl| if (pl.wire == w) return @intCast(ci),
        else => {},
    };
    return null;
}

/// Holds wire `w`'s path to its length now: the whole (`per_part`
/// off) or a part's times its count of parts; replaces a length held
/// already. The value then opens for typing, as a dimension's does.
pub fn skHoldWireLength(w: u32, per_part: bool) void {
    const it = sketch_session.skItem() orelse return;
    const wire = skl.wires.get(it.sketch, w) orelse return;
    if (per_part and wire.count == 0) return app.tell("Hold part length: the path has no parts; set Parts first. ");
    const ar = dvui.currentWindow().arena();
    const len = skl.wires.length(it.sketch, ar, wire.pieces.items) catch return;
    const v = if (per_part) len / @as(f64, @floatFromInt(wire.count)) else len;
    // Held already: its dimension opens, none is made again.
    if (skWireLength(it.sketch, w)) |old| if (it.sketch.constraints.items[old].kind.path_length.per_part == per_part) return sketch_constrain.skOpenDim(old, sk_last_area);
    if (skWireLength(it.sketch, w)) |old| _ = sketch_session.skEdit(.{ .unconstrain = old });
    if (sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .path_length = .{ .wire = w, .value = v, .per_part = per_part } } } })) |id| {
        doc.sk_sel.clearRetainingCapacity();
        doc.sk_sel.append(doc.state.gpa, .{ .wire = w }) catch {};
        doc.sk_dim = .{ .c = id, .at = sketch_annotate.skDimAnchor(sk_last_area, id) orelse .{ .x = sk_last_area.x + sk_last_area.w / 2, .y = sk_last_area.y + sk_last_area.h / 2 } };
        app.tell(if (per_part) "The path's part length is held; type a new one. " else "The path's length is held; type a new one. ");
    }
}

/// The selected curves and pieces as a path to hold the length of: a
/// divided path chosen, else the selection made a path with no marks
/// (null when it is not one path).
pub fn skPathToHold() ?u32 {
    const it = sketch_session.skItem() orelse return null;
    if (skSelectedWire(it.sketch)) |w| return w;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = sketch_ink.skFound(&buf);
    if (fs.len == 0 or !skFoundOnePath(it.sketch, fs)) return null;
    if (skWireOf(it.sketch, fs)) |w| return w;
    return sketch_session.skEdit(.{ .wire = .{ .found = fs, .count = 0 } });
}

/// The path that `fs`, whole curves, are already.
fn skWireOf(s: *const skl.Sketch, fs: []const skl.pieces.Found) ?u32 {
    for (fs) |f| if (!f.whole()) return null;
    for (s.wires.items, 0..) |w, i| {
        if (w.removed or w.pieces.items.len != fs.len) continue;
        for (w.pieces.items) |p| {
            for (fs) |f| {
                if (f.geom == p.geom and p.whole()) break;
            } else break;
        } else return @intCast(i);
    }
    return null;
}

/// Each divided path's marks: ticks across it (a major one longer), the
/// chosen path's in the selection's colour, its path under them.
pub fn skDrawWires(area: dvui.Rect.Physical, it: sketch_session.SkPlace) void {
    const s = it.sketch;
    if (!it.shows(.constraints)) return;
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    const per_px = px / doc.state.view.ppm;
    for (s.wires.items, 0..) |w, wi| {
        if (w.removed) continue;
        const chosen = sketch_select.skSelected(.{ .wire = @intCast(wi) });
        const colour = if (chosen) colours.now.selected else colours.now.path_mark;
        if (chosen) for (w.pieces.items) |p| {
            var segs: std.ArrayList(geom.Segment) = .empty;
            skl.pieces.appendSegments(s, ar, p, &segs) catch continue;
            for (segs.items) |sg| {
                var pts: std.ArrayList(geom.Point) = .empty;
                pts.append(ar, sg.start()) catch continue;
                app.flatten(ar, &pts, sg, app.curve_px / doc.state.view.ppm) catch continue;
                const phys = ar.alloc(dvui.Point.Physical, pts.items.len) catch continue;
                for (pts.items, phys) |q, *o| o.* = sketch_session.skPx(area, it, q);
                dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 5 * px, .color = .{ .color = colours.now.selected.opacity(0.25) } });
            }
        };
        const ms = skl.wires.marks(s, ar, w) catch continue;
        // Marks closer than 3 px drawn every so often only.
        const part = (skl.wires.partLength(s, ar, w) catch 0) / per_px;
        const step: usize = if (part >= 3) 1 else @intFromFloat(@ceil(3 / @max(part, 1e-3)));
        for (ms) |mk| {
            if (!mk.major and mk.index % step != 0) continue;
            const half: f64 = @as(f64, if (mk.major) 8 else 5) * per_px;
            const n: geom.Point = .{ .x = -mk.dir.y * half, .y = mk.dir.x * half };
            const a = sketch_session.skPx(area, it, .{ .x = mk.at.x - n.x, .y = mk.at.y - n.y });
            const b = sketch_session.skPx(area, it, .{ .x = mk.at.x + n.x, .y = mk.at.y + n.y });
            dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = @as(f32, if (mk.major or chosen) 1.6 else 1.2) * px, .color = .{ .color = colour } });
        }
    }
}
