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
const sketch_pick = @import("pick.zig");
const sketch_place = @import("place.zig");
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// A Bézier curve being pulled by a point along it (the owner,
/// 2026-11-29): its t there, where that point was and where the press was.
pub var sk_pull: ?struct { g: skl.GeomId, t: f64, at: geom.Point, start: geom.Point, moved: bool, seq: u64 } = null;

/// A selected path dragged as a unit (the owner, 2026-12-01): a press on
/// one of its curves moves every curve chosen.
pub var sk_path_drag: ?struct { g: skl.GeomId, start: geom.Point, moved: bool, seq: u64 } = null;

var sk_path_geoms: [256]skl.GeomId = undefined;

var sk_path_n: usize = 0;

/// A straight segment being dragged (the owner, 2026-11-29: a
/// round-rect's sides dragged out or in): where the pointer was last, and
/// (a side of an object) the normal it moves along, else anywhere.
pub var sk_seg_drag: ?struct { g: skl.GeomId, start: geom.Point, normal: ?geom.Point, moved: bool, seq: u64 } = null;

pub var sk_drag_seq: u64 = 0;

/// A Bézier curve under the press (`target`, a curve), to pull by the
/// point of it nearest `q`: the curve, that point's t, and the point.
/// The drag under way (a point, a straight segment, a Bézier curve
/// pulled): where it started, whether it has moved, what a click on it
/// alone would have chosen.
pub fn skDragMoving() ?struct { start: geom.Point, moved: *bool, pick: sketch_pick.SkPick } {
    if (doc.sk_drag) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .point = d.p } };
    if (sk_seg_drag) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .curve = d.g } };
    if (sk_pull) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .curve = d.g } };
    if (sk_path_drag) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .curve = d.g } };
    return null;
}

/// An offset's parallel dragged by its curve (alone, or the offset
/// whole): its distance, so that it goes through `at`.
fn offsetDragged(s: *const skl.Sketch, at: geom.Point) ?layout.model.SketchEdit {
    const mv = skDragMoving() orelse return null;
    if (mv.pick != .curve or mv.pick.curve >= s.geometry.items.len) return null;
    const o = s.geometry.items[mv.pick.curve].group;
    const y = skl.offset.ofGroup(s, o) orelse return null;
    if (sk_path_drag != null) for (sk_path_geoms[0..sk_path_n]) |g| if (s.geometry.items[g].group != o) return null;
    const path = skl.offset.pathOf(y.*, dvui.currentWindow().arena()) catch return null;
    return .{ .object_prop = .{ .object = o, .name = "to", .value = skl.offset.reach(s, path, at) / @as(f64, @floatFromInt(skl.offset.ringOf(y.*, mv.pick.curve))) } };
}

/// The drag under way as one edit, the pointer at `at` (sketch
/// coordinates): what it makes of sketch `s` as it was at the press. The
/// same edit makes the sandboxes it is drawn from while it goes and the
/// document's change when let go (the owner, 2026-11-29: drawing and
/// moving through one path).
pub fn skDragEdit(s: *const skl.Sketch, at: geom.Point) ?layout.model.SketchEdit {
    if (offsetDragged(s, at)) |e| return e;
    if (doc.sk_drag) |d| {
        // A point whose drag sets its object's parameter (a round-rect's
        // corner centre: its radius).
        if (skl.composite.objectOf(s, d.p.geom)) |o| if (skl.library.dragParam(s, o, d.p, at)) |dp|
            return .{ .param_apply = .{ .object = o, .param = dp.param, .value = dp.value } };
        return .{ .drag = .{ .p = d.p, .to = at } };
    }
    if (sk_seg_drag) |d| {
        var by: geom.Point = .{ .x = at.x - d.start.x, .y = at.y - d.start.y };
        if (d.normal) |n| {
            const k = by.x * n.x + by.y * n.y;
            by = .{ .x = n.x * k, .y = n.y * k };
        }
        return .{ .drag_segment = .{ .g = d.g, .by = by } };
    }
    if (sk_pull) |d| return .{ .bezier_pull = .{ .g = d.g, .t = d.t, .to = .{ .x = d.at.x + at.x - d.start.x, .y = d.at.y + at.y - d.start.y } } };
    if (sk_path_drag) |d| return .{ .drag_geoms = .{ .gs = sk_path_geoms[0..sk_path_n], .by = .{ .x = at.x - d.start.x, .y = at.y - d.start.y } } };
    return null;
}

/// Where the drag under way is taken: the locked point, else the pointer
/// snapped (the pointer itself when snapping is off or Alt is held).
pub fn skDragTo() ?geom.Point {
    if (skDragMoving() == null) return null;
    if (doc.sk_lock) |l| return l.at;
    return sketch_place.skSnap(sketch_pick.sk_pointer orelse return null);
}

/// Sketch `s` with the drag under way made in a copy of it, the pointer at
/// `at`; null when no drag has moved (or it cannot be made).
pub fn skDragSandbox(s: *const skl.Sketch, at: geom.Point) ?*skl.Sketch {
    const d = skDragMoving() orelse return null;
    if (!d.moved.*) return null;
    const ed = skDragEdit(s, at) orelse return null;
    const ar = dvui.currentWindow().arena();
    const sb = ar.create(skl.Sketch) catch return null;
    sb.* = s.clone(ar) catch return null;
    _ = layout.model.Model.applySketchEdit(sb, ar, ar, ed) catch return null;
    return sb;
}

/// A straight segment pressed: dragged. A side of an object moves only
/// across itself (sides dragged out or in, the object's shape kept); a
/// free one anywhere.
pub fn skSegDragTarget(s: *const skl.Sketch, target: anytype) ?struct { g: skl.GeomId, normal: ?geom.Point } {
    const tg = target orelse return null;
    if (tg.pick != .curve) return null;
    const g = tg.pick.curve;
    if (g >= s.geometry.items.len) return null;
    if (s.geometry.items[g].kind != .segment or s.geometry.items[g].reference) return null;
    if (skl.composite.objectOf(s, g) == null) return .{ .g = g, .normal = null };
    const a = s.point(.{ .geom = g, .role = .start }) catch return null;
    const b = s.point(.{ .geom = g, .role = .end }) catch return null;
    const len = @sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
    if (!(len > 0)) return null;
    return .{ .g = g, .normal = .{ .x = -(b.y - a.y) / len, .y = (b.x - a.x) / len } };
}

/// A press on a curve of a selected path (two or more curves or pieces
/// chosen, this one among them): the drag that moves them all. Whether
/// it started.
pub fn skPathDragStart(target: anytype, q: geom.Point) bool {
    const tg = target orelse return false;
    if (tg.pick != .curve) return false;
    const g = tg.pick.curve;
    var n: usize = 0;
    var on = false;
    for (doc.sk_sel.items) |p| {
        const pg: skl.GeomId = switch (p) {
            .curve => |c| c,
            .piece => |f| f.geom,
            else => continue,
        };
        if (pg == g) on = true;
        if (std.mem.indexOfScalar(skl.GeomId, sk_path_geoms[0..n], pg) != null) continue;
        if (n == sk_path_geoms.len) break;
        sk_path_geoms[n] = pg;
        n += 1;
    }
    if (!on or n < 2) return false;
    sk_path_n = n;
    sk_drag_seq += 1;
    sk_path_drag = .{ .g = g, .start = q, .moved = false, .seq = sk_drag_seq };
    return true;
}

pub fn skPullTarget(s: *const skl.Sketch, target: anytype, q: geom.Point) ?struct { g: skl.GeomId, t: f64, at: geom.Point } {
    const tg = target orelse return null;
    if (tg.pick != .curve) return null;
    const g = tg.pick.curve;
    if (g >= s.geometry.items.len) return null;
    const bz = switch (s.geometry.items[g].kind) {
        .bezier => |b| b,
        else => return null,
    };
    const p = s.bezierPoints(bz);
    const t = geom.cubicNearest(p, q);
    return .{ .g = g, .t = t, .at = geom.cubicAt(p, t) };
}
