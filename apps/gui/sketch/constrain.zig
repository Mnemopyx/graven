const std = @import("std");
const accepted = @import("../fields.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const fitted = @import("../fitted.zig");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const marks = layout.sketch_marks;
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
const sketch_run = @import("run.zig");
const tools = @import("graven_tools");
const sketch_draw = @import("draw.zig");
const sketch_pick = @import("pick.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_sigils = @import("sigils.zig");
const sketch_select = @import("select.zig");
const sketch_paths = @import("paths.zig");
const cdim = skl.constraint.dimension;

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
    const it = sketch_session.skItem() orelse return;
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
        const len = sketch_pick.skDist(q, hp);
        _ = sketch_session.skEdit(.{ .drag = .{ .p = h, .to = .{ .x = q.x + e.d.x * len, .y = q.y + e.d.y * len } } });
        return;
    }
}

/// A joint (`skJointFor`) with a curve at it.
fn skCurvedJoint(s: *const skl.Sketch, p: SkSelParts) ?[2]skl.PointRef {
    const j = skJointFor(s, p) orelse return null;
    if (skIsStraight(s, j[0].geom) and skIsStraight(s, j[1].geom)) return null;
    return j;
}

/// The selection as constraints take it, however much is chosen.
const SkSelParts = struct {
    points: []skl.PointRef = &.{},
    np: usize = 0,
    curves: []skl.GeomId = &.{},
    nc: usize = 0,
};

fn skParts() SkSelParts {
    const a = dvui.currentWindow().arena();
    const sel = sketch_select.skEffective(a);
    var out: SkSelParts = .{
        .points = a.alloc(skl.PointRef, sel.len) catch return .{},
        .curves = a.alloc(skl.GeomId, sel.len) catch return .{},
    };
    for (sel) |p| switch (p) {
        .point => |r| {
            out.points[out.np] = r;
            out.np += 1;
        },
        .curve => |g| {
            out.curves[out.nc] = g;
            out.nc += 1;
        },
        .piece => |f| {
            out.curves[out.nc] = f.geom;
            out.nc += 1;
        },
        // A stand-in, made a point when the constraint is (`skMakeCrossings`).
        .crossing => |x| {
            out.points[out.np] = skCrossingRef(x);
            out.np += 1;
        },
        .constraint, .wire => {},
    };
    // A curve's own points chosen with it (boxed) add nothing to it.
    var n: usize = 0;
    for (out.points[0..out.np]) |r| {
        if (std.mem.indexOfScalar(skl.GeomId, out.curves[0..out.nc], r.geom) != null) continue;
        out.points[n] = r;
        n += 1;
    }
    out.np = n;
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
            const id = sketch_session.skEdit(.{ .crossing = x }) orelse continue;
            p.* = .{ .point = .{ .geom = id, .role = .point } };
        },
        else => {},
    };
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
    // Being drawn: whichever is offered.
    if (sketch_run.offers()[1]) |o| return if (o.what == .across) .horizontal else .vertical;
    const it = sketch_session.skItem() orelse return .horizontal;
    const s = it.sketch;
    const p = skParts();
    var d: ?struct { x: f64, y: f64 } = null;
    if (p.np == 2 and p.nc == 0) {
        if (skPartPoint(s, p.points[0])) |a| if (skPartPoint(s, p.points[1])) |b| {
            d = .{ .x = b.x - a.x, .y = b.y - a.y };
        };
    } else if (p.np == 0 and p.nc > 0 and skIsStraight(s, p.curves[0])) {
        if (marks.lineOf(s, s.geometry.items[p.curves[0]])) |l| d = .{ .x = l.d.x, .y = l.d.y };
    }
    const v = d orelse return .horizontal;
    return if (@abs(v.y) > @abs(v.x)) .vertical else .horizontal;
}

/// FreeCAD's Radius/Diameter (R): a whole circle's diameter, an arc's
/// radius (by the first chosen).
pub fn skRadiusOrDiameter() SkKind {
    const it = sketch_session.skItem() orelse return .radius;
    const s = it.sketch;
    const p = skByCentre(s, skParts());
    if (p.nc == 0) return .radius;
    return switch (s.geometry.items[p.curves[0]].kind) {
        .circle => .diameter,
        else => .radius,
    };
}

/// The constraints `kind` makes from the selection, in the frame's arena:
/// none when it does not fit.
pub fn skConstraintsFor(kind: SkKind) []const skl.Constraint {
    const it = sketch_session.skItem() orelse return &.{};
    const p = skParts();
    const out = dvui.currentWindow().arena().alloc(skl.Constraint, @max(1, p.np + p.nc)) catch return &.{};
    return out[0..skMakes(it.sketch, kind, p, out)];
}

/// `p`, a circle or an arc picked by its centre as itself, for its size
/// (the whole of it is lit): a radius is of no centre alone.
fn skByCentre(s: *const skl.Sketch, p: SkSelParts) SkSelParts {
    if (p.np != 1 or p.nc != 0) return p;
    const r = p.points[0];
    if (r.role != .centre or r.geom >= s.geometry.items.len or !skIsRound(s, r.geom)) return p;
    const g = dvui.currentWindow().arena().dupe(skl.GeomId, &.{r.geom}) catch return p;
    return .{ .curves = g, .nc = 1 };
}

/// The width (`up`: the height) of the rectangle or round-rect that is
/// chosen whole: of the side that has a dimension, if one does.
fn skAcross(s: *const skl.Sketch, p: SkSelParts, up: bool) ?skl.Constraint {
    if (p.np != 0 or p.nc < 3) return null;
    const o = skl.composite.objectOf(s, p.curves[0]) orelse return null;
    for (p.curves[1..p.nc]) |g| if (skl.composite.objectOf(s, g) != o) return null;
    const grp = s.groups.get(o) catch return null;
    const m = for (grp.paramList()) |x| {
        if (std.mem.eql(u8, x.name, if (up) "h" else "w")) break x.measure;
    } else return null;
    if (m.kind != .line_distance) return null;
    const d = m.kind.line_distance;
    // Between two sides; a plain rectangle's is the length of one square to
    // them, as its dimension is made with that side chosen.
    var first: ?skl.Constraint = null;
    for (p.curves[0..p.nc]) |g| {
        if (g == d.line or g == d.p.geom or s.geometry.items[g].kind != .segment) continue;
        const v = sketch_pick.skDist(sketch_pick.skVal(s, s.geometry.items[g].kind.segment.a), sketch_pick.skVal(s, s.geometry.items[g].kind.segment.b));
        if (@abs(v - @abs(s.measure(m) orelse return null)) > 1e-6) continue;
        const c: skl.Constraint = .{ .kind = .{ .distance = .{ .a = .{ .geom = g, .role = .start }, .b = .{ .geom = g, .role = .end }, .value = v } } };
        if (skDimAlready(c, false) != null) return c;
        first = first orelse c;
    }
    if (first) |c| return c;
    var c: skl.Constraint = .{ .kind = m.kind };
    c.kind.line_distance.value = s.measure(m) orelse return null;
    return c;
}

fn skMakes(s: *const skl.Sketch, kind: SkKind, chosen: SkSelParts, out: []skl.Constraint) usize {
    const p = switch (kind) {
        .distance, .radius, .diameter => skByCentre(s, chosen),
        else => chosen,
    };
    var n: usize = 0;
    switch (kind) {
        // The first with each of the others, however many.
        .coincident => if (p.np >= 2 and p.nc == 0) {
            for (p.points[1..p.np]) |q| {
                out[n] = .{ .kind = .{ .coincident = .{ p.points[0], q } } };
                n += 1;
            }
        },
        .horizontal, .vertical => {
            if (p.np >= 2 and p.nc == 0) {
                for (p.points[1..p.np]) |q| {
                    const lin: skl.Linear = .{ .points = .{ p.points[0], q } };
                    out[n] = if (kind == .horizontal) .{ .kind = .{ .horizontal = lin } } else .{ .kind = .{ .vertical = lin } };
                    n += 1;
                }
            } else if (p.np == 0 and p.nc > 0) {
                for (p.curves[0..p.nc]) |g| {
                    if (!skIsStraight(s, g)) return 0;
                    out[n] = if (kind == .horizontal) .{ .kind = .{ .horizontal = .{ .geom = g } } } else .{ .kind = .{ .vertical = .{ .geom = g } } };
                    n += 1;
                }
            }
        },
        .point_on => if (p.np >= 1 and p.nc == 1 and s.geometry.items[p.curves[0]].kind != .point) {
            for (p.points[0..p.np]) |q| {
                out[n] = .{ .kind = .{ .point_on = .{ .p = q, .on = p.curves[0] } } };
                n += 1;
            }
        },
        .distance, .distance_x, .distance_y => {
            if (skAcross(s, p, kind == .distance_y)) |c| {
                out[0] = c;
                return 1;
            }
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
                return skMakes(s, .diameter, p, out);
            } else if (kind == .distance and p.np == 0 and p.nc == 2 and skIsStraight(s, p.curves[0]) and skIsStraight(s, p.curves[1])) {
                // Two parallel lines (FreeCAD's way): the first line's start
                // held at a distance from the second line.
                // The point comes from whichever is a segment.
                const first_seg = s.geometry.items[p.curves[0]].kind == .segment;
                const ga = if (first_seg) p.curves[0] else p.curves[1];
                const gb = if (first_seg) p.curves[1] else p.curves[0];
                if (s.geometry.items[ga].kind != .segment) return 0;
                const la = marks.lineOf(s, s.geometry.items[ga]) orelse return 0;
                const lb = marks.lineOf(s, s.geometry.items[gb]) orelse return 0;
                const na = @sqrt(la.d.x * la.d.x + la.d.y * la.d.y);
                const nb = @sqrt(lb.d.x * lb.d.x + lb.d.y * lb.d.y);
                if (na == 0 or nb == 0) return 0;
                if (@abs(la.d.x * lb.d.y - la.d.y * lb.d.x) / (na * nb) > 1e-6) return 0;
                const q = la.p;
                const d = @abs((q.x - lb.p.x) * lb.d.y - (q.y - lb.p.y) * lb.d.x) / nb;
                out[0] = .{ .kind = .{ .line_distance = .{ .p = .{ .geom = ga, .role = .start }, .line = gb, .value = d } } };
                return 1;
            } else if (kind == .distance and p.np == 1 and p.nc == 1 and skIsStraight(s, p.curves[0])) {
                const q = skPartPoint(s, p.points[0]) orelse return 0;
                const l = marks.lineOf(s, s.geometry.items[p.curves[0]]) orelse return 0;
                const d = @abs((q.x - l.p.x) * l.d.y - (q.y - l.p.y) * l.d.x);
                out[0] = .{ .kind = .{ .line_distance = .{ .p = p.points[0], .line = p.curves[0], .value = d } } };
                return 1;
            } else return 0;
            const pa = skPartPoint(s, a) orelse return 0;
            const pb = skPartPoint(s, b) orelse return 0;
            out[0] = switch (kind) {
                .distance => .{ .kind = .{ .distance = .{ .a = a, .b = b, .value = sketch_pick.skDist(pa, pb) } } },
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
                    .arc => |ar| sketch_pick.skDist(sketch_pick.skVal(s, ar.a), sketch_pick.skVal(s, ar.c)),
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
            const la = marks.lineOf(s, s.geometry.items[ga]) orelse return 0;
            const lb = marks.lineOf(s, s.geometry.items[gb]) orelse return 0;
            const v = std.math.atan2(la.d.x * lb.d.y - la.d.y * lb.d.x, la.d.x * lb.d.x + la.d.y * lb.d.y);
            out[0] = marks.asCorner(s, .{ .kind = .{ .angle = .{ .a = ga, .b = gb, .value = v } } });
            n = 1;
        },
        .fixed => if (p.np > 0 and p.nc == 0) {
            for (p.points[0..p.np]) |r| {
                out[n] = .{ .kind = .{ .fixed = .{ .p = r, .at = skPartPoint(s, r) orelse return 0 } } };
                n += 1;
            }
        },
        // Parallel: the first with each of the others.
        .parallel => if (p.np == 0 and p.nc >= 2) {
            for (p.curves[0..p.nc]) |g| if (!skIsStraight(s, g)) return 0;
            for (p.curves[1..p.nc]) |g| {
                out[n] = .{ .kind = .{ .parallel = .{ .a = p.curves[0], .b = g } } };
                n += 1;
            }
        },
        // Two lines; of more, the one squarest to the rest with each of them.
        .perpendicular => if (p.np == 0 and p.nc >= 2) {
            var lead: usize = 0;
            var least = std.math.inf(f64);
            for (p.curves[0..p.nc]) |g| if (!skIsStraight(s, g)) return 0;
            if (p.nc > 2) for (p.curves[0..p.nc], 0..) |g, i| {
                const u = (marks.lineOf(s, s.geometry.items[g]) orelse return 0).d;
                var off: f64 = 0;
                for (p.curves[0..p.nc], 0..) |h, j| if (i != j) {
                    const v = (marks.lineOf(s, s.geometry.items[h]) orelse return 0).d;
                    off += @abs(u.x * v.x + u.y * v.y) / @max(std.math.hypot(u.x, u.y) * std.math.hypot(v.x, v.y), 1e-12);
                };
                if (off < least - 1e-9) {
                    least = off;
                    lead = i;
                }
            };
            for (p.curves[0..p.nc], 0..) |g, i| if (i != lead) {
                out[n] = .{ .kind = .{ .perpendicular = .{ .a = p.curves[lead], .b = g } } };
                n += 1;
            };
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
        } else if (p.nc == 0 and p.np >= 2) {
            // Corners: their angles.
            const head = (skCorner(s, p.points[0]) orelse return 0).angle;
            for (p.points[1..p.np]) |q| {
                const w = (skCorner(s, q) orelse return 0).angle;
                out[n] = .{ .kind = .{ .equal_angle = .{ .a = head.a, .b = head.b, .c = w.a, .d = w.b } } };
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

/// How constraint kind `kind` stands with the selection: what is still to
/// be made of it, and the constraints that hold it already. Null when it
/// does not fit.
pub const SkFit = struct {
    make: []const skl.Constraint,
    held: []const skl.ConstraintId,
    /// Things held alike: one set is made of them (`skl.sets`).
    alike: ?Alike = null,

    pub const Alike = struct { rel: skl.sets.Relation, whos: []const skl.sets.Who, leader: ?u32 = null };

    /// All of it holds: its button is lit, and takes it off.
    pub fn on(f: SkFit) bool {
        return f.make.len == 0;
    }
};

pub fn skFit(kind: SkKind) ?SkFit {
    const it = sketch_session.skItem() orelse return null;
    const s = it.sketch;
    const want = skConstraintsFor(kind);
    if (want.len == 0) return null;
    const a = dvui.currentWindow().arena();
    var make: std.ArrayList(skl.Constraint) = .empty;
    var held: std.ArrayList(skl.ConstraintId) = .empty;
    const alike = skAlike(a, want) catch return null;
    const f = if (alike != null or kind == .coincident)
        // Parallel to one parallel to another: held whichever say so.
        skFitTogether(a, s, want, alike, &make, &held)
    else
        skFitEach(a, s, kind, want, &make, &held);
    f catch return .{ .make = want, .held = &.{}, .alike = alike };
    return .{ .make = make.items, .held = held.items, .alike = alike };
}

/// `want`, when it holds things alike, as one set: the first of the pairs
/// and each one's second. Two lines square to each other are a pair; more,
/// square to one of them, which leads.
fn skAlike(a: std.mem.Allocator, want: []const skl.Constraint) !?SkFit.Alike {
    const rel: skl.sets.Relation = switch (want[0].kind) {
        .parallel => .parallel,
        .equal => .equal,
        .equal_angle => .angle,
        .perpendicular => if (want.len < 2) return null else .perpendicular,
        else => return null,
    };
    const whos = try a.alloc(skl.sets.Who, want.len + 1);
    whos[0] = skTwo(want[0]).?[0].who;
    for (want, whos[1..]) |w, *x| x.* = skTwo(w).?[1].who;
    return .{ .rel = rel, .whos = whos, .leader = if (rel.needsLeader()) 0 else null };
}

/// The corner at point `r`: the angle, within a half turn, between the two
/// segments whose ends meet there. Null where there are not two.
fn skCorner(s: *const skl.Sketch, r: skl.PointRef) ?skl.sets.Who {
    const at = skPartPoint(s, r) orelse return null;
    const tol = 1e-6;
    var found: [2]struct { g: skl.GeomId, d: geom.Point } = undefined;
    var n: usize = 0;
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed or g.kind != .segment) continue;
        const p = sketch_pick.skVal(s, g.kind.segment.a);
        const q = sketch_pick.skVal(s, g.kind.segment.b);
        const far = if (sketch_pick.skDist(p, at) < tol) q else if (sketch_pick.skDist(q, at) < tol) p else continue;
        if (n == found.len) return null;
        found[n] = .{ .g = @intCast(gi), .d = .{ .x = far.x - at.x, .y = far.y - at.y } };
        n += 1;
    }
    if (n < 2) return null;
    const u = found[0];
    const v = found[1];
    return .{ .angle = if (u.d.x * v.d.y - u.d.y * v.d.x > 0) .{ .a = u.g, .b = v.g } else .{ .a = v.g, .b = u.g } };
}

fn skFitEach(a: std.mem.Allocator, s: *const skl.Sketch, kind: SkKind, want: []const skl.Constraint, make: *std.ArrayList(skl.Constraint), held: *std.ArrayList(skl.ConstraintId)) !void {
    for (want) |w| {
        const has: ?skl.ConstraintId = if (w.isDimension() and w.kind != .joint_angle)
            skDimAlready(w, kind == .distance)
        else for (s.constraints.items, 0..) |c, i| {
            if (c.driving and skSame(w, c)) break @intCast(i);
        } else null;
        if (has) |c| try held.append(a, c) else try make.append(a, w);
    }
}

/// Whether two constraints without a value say the same.
fn skSame(w: skl.Constraint, c: skl.Constraint) bool {
    const eq = std.meta.eql;
    return switch (w.kind) {
        inline .perpendicular, .tangent => |x, tag| if (c.kind == tag) blk: {
            const y = @field(c.kind, @tagName(tag));
            break :blk (x.a == y.a and x.b == y.b) or (x.a == y.b and x.b == y.a);
        } else false,
        inline .horizontal, .vertical => |x, tag| if (c.kind == tag) blk: {
            const y = @field(c.kind, @tagName(tag));
            break :blk switch (x) {
                .geom => |g| switch (y) {
                    .geom => |h| g == h,
                    .points => |q| q[0].geom == g and q[1].geom == g,
                },
                .points => |p| y == .points and ((eq(p[0], y.points[0]) and eq(p[1], y.points[1])) or (eq(p[0], y.points[1]) and eq(p[1], y.points[0]))),
            };
        } else false,
        .joint_angle => |x| if (c.kind == .joint_angle) blk: {
            const y = c.kind.joint_angle;
            break :blk x.value == y.value and ((eq(x.a, y.a) and eq(x.b, y.b)) or (eq(x.a, y.b) and eq(x.b, y.a)));
        } else false,
        .point_on => |x| c.kind == .point_on and eq(x.p, c.kind.point_on.p) and x.on == c.kind.point_on.on,
        .fixed => |x| c.kind == .fixed and eq(x.p, c.kind.fixed.p),
        .symmetric => |x| if (c.kind == .symmetric) blk: {
            const y = c.kind.symmetric;
            break :blk eq(x.line, y.line) and eq(x.point, y.point) and ((eq(x.p, y.p) and eq(x.q, y.q)) or (eq(x.p, y.q) and eq(x.q, y.p)));
        } else false,
        else => false,
    };
}

/// The two a constraint makes one of a kind (joined, parallel, equal); a
/// curve or an angle as a set's member.
fn skTwo(c: skl.Constraint) ?[2]SkThing {
    return switch (c.kind) {
        .coincident => |x| .{ .{ .point = x[0] }, .{ .point = x[1] } },
        inline .parallel, .equal, .perpendicular => |x| .{ .{ .who = .{ .geom = x.a } }, .{ .who = .{ .geom = x.b } } },
        .equal_angle => |x| .{ .{ .who = .{ .angle = .{ .a = x.a, .b = x.b } } }, .{ .who = .{ .angle = .{ .a = x.c, .b = x.d } } } },
        else => null,
    };
}

const SkThing = union(enum) { point: skl.PointRef, who: skl.sets.Who };

fn skFitTogether(a: std.mem.Allocator, s: *const skl.Sketch, want: []const skl.Constraint, alike: ?SkFit.Alike, make: *std.ArrayList(skl.Constraint), held: *std.ArrayList(skl.ConstraintId)) !void {
    // Each of the selection, and which set it is in so far.
    var at: std.AutoHashMapUnmanaged(SkThing, usize) = .empty;
    // The first of the selection in each set there is.
    var first: std.AutoHashMapUnmanaged(u32, usize) = .empty;
    const set = try a.alloc(usize, want.len + 1);
    for (set, 0..) |*x, i| x.* = i;
    try at.put(a, skTwo(want[0]).?[0], 0);
    for (want, 1..) |w, i| try at.put(a, skTwo(w).?[1], i);
    const root = struct {
        fn f(xs: []usize, from: usize) usize {
            var i = from;
            while (xs[i] != i) {
                xs[i] = xs[xs[i]];
                i = xs[i];
            }
            return i;
        }
    }.f;
    for (s.constraints.items, 0..) |c, ci| {
        if (!c.driving) continue;
        if (c.kind == .member) {
            const m = c.kind.member;
            if (alike == null or m.rel != alike.?.rel) continue;
            const i = at.get(.{ .who = m.who }) orelse continue;
            // Square to another leader is not square to this one.
            if (m.rel.needsLeader() and m.leads != (i == 0)) continue;
            const f = try first.getOrPutValue(a, m.set, i);
            set[root(set, i)] = root(set, f.value_ptr.*);
            try held.append(a, @intCast(ci));
            continue;
        }
        if (std.meta.activeTag(c.kind) != std.meta.activeTag(want[0].kind)) continue;
        const two = skTwo(c).?;
        const i = at.get(two[0]) orelse continue;
        const j = at.get(two[1]) orelse continue;
        set[root(set, i)] = root(set, j);
        try held.append(a, @intCast(ci));
    }
    for (want, 1..) |w, i| {
        const x = root(set, 0);
        const y = root(set, i);
        if (x == y) continue;
        set[y] = x;
        try make.append(a, w);
    }
}

/// What constraint kind `kind` is called when it is offered.
pub fn skOffer(kind: SkKind) ?tools.Offer {
    return switch (kind) {
        .coincident => .join,
        .point_on => .lie_on,
        .horizontal => .across,
        .vertical => .upright,
        .parallel => .parallel,
        .perpendicular => .square,
        .tangent => .tangent,
        .equal => .equal,
        else => null,
    };
}

/// Adds the constraints `kind` makes from the selection; a dimension then
/// opens for its value.
pub fn skConstrain(kind: SkKind, area: dvui.Rect.Physical) void {
    // Offered of what is being drawn: accepted.
    if (skOffer(kind)) |w| if (sketch_run.accept(w)) return;
    // H or V on one segment toggles (its key or its ribbon button).
    if ((kind == .horizontal or kind == .vertical) and @import("place.zig").skToggleLevel(kind == .vertical)) return;
    // L with only dimensions chosen: locked or unlocked (Mnemopyx,
    // 2026-12-24); with geometry, a horizontal distance as before.
    if ((kind == .distance_x or kind == .fixed) and skToggleLock()) return;
    // O with only sigils and dimensions chosen: back to their default places (Mnemopyx
    // 2026-12-22); with geometry chosen, On object as before.
    if (kind == .point_on and sketch_annotate.skRestoreSigils()) return;
    if (skConstraintsFor(kind).len == 0) {
        app.tell("That constraint does not fit what is selected. ");
        return;
    }
    // However many it makes or takes off: one undo step.
    const was_merge = sketch_session.sk_edit_merge;
    sketch_session.sk_edit_merge = app.mergeKey(.{ "constrain", platform.monotonicNs() });
    defer sketch_session.sk_edit_merge = was_merge;
    // Crossings chosen become points first, then the constraint names them.
    skMakeCrossings();
    const fit = skFit(kind) orelse {
        app.tell("That constraint does not fit what is selected. ");
        return;
    };
    const sized = switch (kind) {
        .distance, .distance_x, .distance_y, .radius, .diameter, .angle => true,
        else => false,
    };
    if (!sized) {
        // Held already: taken off (Mnemopyx, 2026-12-22, of H and V). What
        // is chosen stays so, for the next constraint on it.
        if (fit.on()) {
            _ = sketch_session.skEdit(.{ .unconstrain_all = fit.held });
        } else if (fit.alike) |x| {
            const locked = skLocked();
            const fought = if (sketch_session.skAnalysis()) |an| an.conflicting.len else 0;
            _ = sketch_session.skEdit(.{ .relate = .{ .rel = x.rel, .whos = x.whos, .leader = x.leader } });
            skTellUnlocked(locked);
            if (sketch_session.skAnalysis()) |an| if (x.rel != .parallel and an.conflicting.len > fought) sketch_session.tellKept("Held alike, but locked at different sizes: unlock one, or make one of them the leader. ");
        } else for (fit.make) |c| {
            if (c.kind == .joint_angle) skJointHandleFirst(c.kind.joint_angle);
            _ = sketch_session.skEdit(.{ .constrain = c });
        }
        return;
    }
    // A dimension: the one it has already opens, no second one is added
    // (Mnemopyx 2026-12-22).
    var last: ?u32 = null;
    var decided: ?Decided = null;
    for (fit.make) |c| {
        if (c.kind == .joint_angle) skJointHandleFirst(c.kind.joint_angle);
        var k = c;
        // One whose size is decided already is informational: it could only
        // repeat what holds, or fight it (Mnemopyx, 2026-12-24).
        const by = if (sketch_session.skItem()) |it| skDecided(it.sketch, c, null) else null;
        k.driving = by == null;
        last = sketch_session.skEdit(.{ .constrain = k }) orelse last;
        if (last) |id| skPlaceNew(id);
        decided = by orelse decided;
    }
    doc.sk_sel.clearRetainingCapacity();
    if (last == null and fit.held.len > 0) {
        // An informational one there already: made constraining, if it can be.
        const id = fit.held[fit.held.len - 1];
        const it = sketch_session.skItem() orelse return;
        if (!it.sketch.constraints.items[id].driving and !skSetConstraining(id, true)) {
            doc.sk_sel.append(doc.state.gpa, .{ .constraint = id }) catch {};
            return;
        }
        last = id;
    }
    if (decided) |by| {
        if (last) |id| doc.sk_sel.append(doc.state.gpa, .{ .constraint = id }) catch {};
        sketch_session.tellKept(by.why());
        return;
    }
    if (last) |id| skOpenDim(id, area);
}

/// Segment `g`, given that length or way by typing it, dimensioned so
/// (Mnemopyx, 2026-12-30), where it is not already.
pub fn skKeep(g: skl.GeomId, len: ?f64, deg: ?f64) void {
    const a: skl.PointRef = .{ .geom = g, .role = .start };
    const b: skl.PointRef = .{ .geom = g, .role = .end };
    for ([_]?skl.Constraint{
        if (len) |v| .{ .kind = .{ .distance = .{ .a = a, .b = b, .value = @abs(v) } } } else null,
        if (deg) |v| .{ .kind = .{ .angle = .{ .a = skl.h_axis, .b = g, .value = v * std.math.pi / 180 } } } else null,
    }) |want| {
        const it = sketch_session.skItem() orelse return;
        var c = want orelse continue;
        if (c.kind == .angle) c = marks.asCorner(it.sketch, c);
        if (skDimAlready(c, false) != null) continue;
        c.driving = skDecided(it.sketch, c, null) == null;
        if (sketch_session.skEdit(.{ .constrain = c })) |id| skPlaceNew(id);
    }
}

/// How many dimensions constrain now.
pub fn skLocked() usize {
    const it = sketch_session.skItem() orelse return 0;
    var n: usize = 0;
    for (it.sketch.constraints.items) |c| n += @intFromBool(c.driving and c.isDimension());
    return n;
}

/// Says so, when fewer constrain than `before`: a follower's own size is its
/// leader's to decide.
pub fn skTellUnlocked(before: usize) void {
    if (skLocked() < before) sketch_session.tellKept("Informational now: the followers' own dimensions, as their leader decides them. ");
}

/// The dimensions chosen, when nothing else is.
pub fn skDimensionsChosen(s: *const skl.Sketch) []const skl.ConstraintId {
    const out = dvui.currentWindow().arena().alloc(skl.ConstraintId, doc.sk_sel.items.len) catch return &.{};
    for (doc.sk_sel.items, out) |p, *o| {
        if (p != .constraint or p.constraint >= s.constraints.items.len or !s.constraints.items[p.constraint].isDimension()) return &.{};
        o.* = p.constraint;
    }
    return out;
}

pub fn skAllLocked(s: *const skl.Sketch, dims: []const skl.ConstraintId) bool {
    for (dims) |c| if (!s.constraints.items[c].driving) return false;
    return true;
}

/// The dimensions chosen locked (constraining), or, all of them being so,
/// unlocked (informational). False when it is not dimensions that are chosen.
pub fn skToggleLock() bool {
    const it = sketch_session.skItem() orelse return false;
    const dims = skDimensionsChosen(it.sketch);
    if (dims.len == 0) return false;
    const on = !skAllLocked(it.sketch, dims);
    const was = sketch_session.sk_edit_merge;
    sketch_session.sk_edit_merge = app.mergeKey(.{ "lock", platform.monotonicNs() });
    defer sketch_session.sk_edit_merge = was;
    for (dims) |c| if (!skSetConstraining(c, on)) break;
    return true;
}

/// What decides a dimension's size before it does.
const Decided = enum {
    leader,
    rest,

    fn why(d: Decided) []const u8 {
        return switch (d) {
            .leader => "Informational: it follows its leader. To set the size, dimension the leader or make this one the leader. ",
            .rest => "Informational: the other constraints already decide this size. ",
        };
    }
};

/// Whether the size dimension `c` measures is decided without it: `id` is
/// the constraint it is already, if it is one.
fn skDecided(s: *const skl.Sketch, c: skl.Constraint, id: ?skl.ConstraintId) ?Decided {
    if (skl.sets.followed(s, c)) return .leader;
    const gpa = doc.state.gpa;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // With it nothing is held that was not before.
    var t = s.clone(a) catch return null;
    const mine = id orelse t.addConstraint(a, c) catch return null;
    t.setDriving(mine, false) catch return null;
    const without = t.analyse(gpa, a) catch return null;
    t.setDriving(mine, true) catch return null;
    const with = t.analyse(gpa, a) catch return null;
    return if (with.dof >= without.dof) .rest else null;
}

/// Dimension `id` made constraining (it holds the size it shows) or
/// informational. False when it can't be: its size is decided already, and
/// what decides it is said.
pub fn skSetConstraining(id: skl.ConstraintId, on: bool) bool {
    const it = sketch_session.skItem() orelse return false;
    const s = it.sketch;
    if (id >= s.constraints.items.len) return false;
    const c = s.constraints.items[id];
    if (!c.isDimension()) return false;
    if (c.driving == on) return true;
    if (on) if (skDecided(s, c, id)) |by| {
        sketch_session.tellKept(by.why());
        return false;
    };
    return sketch_session.skEdit(.{ .reference = .{ .c = id, .on = !on } }) != null;
}

/// The dimension the sketch already has of what `c` would measure: a
/// constraining one before an informational one.
fn skDimAlready(c: skl.Constraint, either_round: bool) ?skl.ConstraintId {
    return skDimOf(c, either_round, true) orelse skDimOf(c, either_round, false);
}

/// `either_round`: a radius stands for a diameter (D takes either).
fn skDimOf(c: skl.Constraint, either_round: bool, constraining: bool) ?skl.ConstraintId {
    const it = sketch_session.skItem() orelse return null;
    const eq = std.meta.eql;
    for (it.sketch.constraints.items, 0..) |o, ci| {
        if (o.driving != constraining) continue;
        const same = switch (c.kind) {
            inline .distance, .distance_x, .distance_y => |d, tag| if (o.kind == tag) blk: {
                const x = @field(o.kind, @tagName(tag));
                break :blk (eq(x.a, d.a) and eq(x.b, d.b)) or (eq(x.a, d.b) and eq(x.b, d.a));
            } else false,
            .line_distance => |d| if (o.kind == .line_distance) eq(o.kind.line_distance.p, d.p) and o.kind.line_distance.line == d.line else false,
            .angle => |d| if (o.kind == .angle) (o.kind.angle.a == d.a and o.kind.angle.b == d.b) or (o.kind.angle.a == d.b and o.kind.angle.b == d.a) else false,
            inline .radius, .diameter => |d, tag| switch (o.kind) {
                inline .radius, .diameter => |x, otag| x.g == d.g and (either_round or tag == otag),
                else => false,
            },
            else => false,
        };
        if (same) return @intCast(ci);
    }
    return null;
}

/// Opens dimension `ci`'s value for editing, beside it.
pub fn skOpenDim(ci: skl.ConstraintId, area: dvui.Rect.Physical) void {
    const at = sketch_annotate.skDimAnchor(area, ci) orelse dvui.Point.Physical{ .x = area.x + area.w / 2, .y = area.y + area.h / 2 };
    doc.sk_dim = .{ .c = ci, .at = at };
}

/// D: a distance or diameter as the selection takes one; else, a divided
/// path chosen, or curves making one path (a Bézier, a run of pieces),
/// its length held (the owner, 2026-11-30).
pub fn skDistanceOrPathLength(area: dvui.Rect.Physical) void {
    const it = sketch_session.skItem() orelse return;
    const wire_chosen = sketch_paths.skSelectedWire(it.sketch) != null;
    if (!wire_chosen and skConstraintsFor(.distance).len > 0) return skConstrain(.distance, area);
    const w = sketch_paths.skPathToHold() orelse return skConstrain(.distance, area);
    sketch_paths.sk_last_area = area;
    sketch_paths.skHoldWireLength(w, false);
}

/// From one length to the next put outside it, pixels.
const dim_step = 20;

/// Where a new dimension first stands: a length outside the shape it is
/// on, and past the lengths there already (`marks.outside`); a radius or
/// diameter on a curve that has one already turned a quarter turn from it,
/// so the two do not lie on one another; an angle in its corner. Where its
/// value would lie on something, the nearest place clear of it: slid along
/// or a row further out, turned, or a longer arc (Mnemopyx, 2026-12-27:
/// it gets crowded inside shapes).
pub fn skPlaceNew(id: skl.ConstraintId) void {
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    if (id >= s.constraints.items.len) return;
    const c = s.constraints.items[id];
    const mm = dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
    var places: [40]cdim.Placement = undefined;
    var n: usize = 0;
    if (marks.measure(s, c)) |ms| {
        const off = sketch_annotate.skStandOff();
        const step = off * dim_step / sketch_annotate.dim_stand_off;
        const side: f64 = if (c.kind != .line_distance and inward(s, ms, off)) -1 else 1;
        for (0..5) |row| {
            var pl = c.place;
            const to = marks.outside(s, id, side, off + @as(f64, @floatFromInt(row)) * step, step) orelse return;
            // Where it stands by itself already.
            if (row > 0 or @abs(to - marks.placeOf(c, off).offset) >= off / 100) pl.offset = to;
            // Its value where it goes by itself, then along the line:
            // between the arrows, or past the other end.
            var k = c;
            k.place = pl;
            const d = sketch_annotate.skLinear(ms, k);
            const middle = marks.mid(d.ends[0], d.ends[1]);
            const by = (d.text_at.x - middle.x) * d.text_dir.x + (d.text_at.y - middle.y) * d.text_dir.y;
            const span = marks.dist(d.ends[0], d.ends[1]);
            const slides: [3]f64 = if (@abs(by) > mm) .{ 0, -by, -by } else .{ 0, span / 4, -span / 4 };
            for (slides[0..if (@abs(by) > mm) 2 else 3]) |x| {
                pl.text = x;
                // Slid, it is placed: its line where it stood by itself.
                if (x != 0) pl.offset = to;
                places[n] = pl;
                n += 1;
            }
        }
    } else if (marks.round(s, c)) |m| {
        const g = switch (c.kind) {
            inline .radius, .diameter => |r| r.g,
            else => return,
        };
        var there: f64 = 0;
        for (s.constraints.items, 0..) |o, oi| {
            if (oi == id) continue;
            switch (o.kind) {
                inline .radius, .diameter => |r| if (r.g == g) {
                    there += 1;
                },
                else => {},
            }
        }
        const from = m.default_angle - there * std.math.pi / 2.0;
        for ([_]f64{ 0, 2, -2, 4, 1, -1, 3, -3 }) |eighth| {
            var pl = c.place;
            const a = from + eighth * std.math.pi / 4.0;
            if (eighth != 0 or there > 0) pl.angle = a;
            // Off an arc's own curve only as its first place.
            if (eighth != 0 and !m.covers(a)) continue;
            places[n] = pl;
            n += 1;
        }
    } else if (marks.corner(s, c)) |m| {
        const d = sketch_annotate.skAngled(s, c) orelse return;
        const out = marks.dist(m.vertex, d.text_at);
        places[0] = c.place;
        n = 1;
        // Further out in the corner, then opposite it.
        for ([_]bool{ m.opposite, !m.opposite }) |across| for (0..5) |row| {
            if (across == m.opposite and row == 0) continue;
            var pl = c.place;
            pl.angle = if (across) std.math.pi else 0;
            pl.text = out + @as(f64, @floatFromInt(row)) * 12 * mm;
            places[n] = pl;
            n += 1;
        };
    } else return;
    const best = sketch_sigils.clearPlace(dvui.currentWindow().arena(), s, id, it.hidden, places[0..n]);
    if (best.eql(c.place)) return;
    _ = sketch_session.skEdit(.{ .place = .{ .c = id, .place = best } });
}

/// Whether `off` mm along its normal from what `ms` measures is into the
/// shape: in a closed area where the other side is not; where neither or
/// both are, towards the middle of the drawing.
fn inward(s: *const skl.Sketch, ms: cdim.Measure, off: f64) bool {
    const n = ms.normal;
    const mid = marks.mid(ms.p0, ms.p1);
    const ar = dvui.currentWindow().arena();
    const areas = skl.pieces.closedAreas(s, ar, skl.enclosed.curves(s, ar) catch return false) catch return false;
    const at = struct {
        fn f(loops: []const skl.pieces.ClosedArea, p: geom.Point) bool {
            for (loops) |c| {
                const l = c.poly;
                var in = false;
                for (l, 0..) |a, i| {
                    const b = l[(i + 1) % l.len];
                    if ((a.y > p.y) != (b.y > p.y) and p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)) in = !in;
                }
                if (in) return true;
            }
            return false;
        }
    }.f;
    // Just off the line, not as far as the value: a thin shape is one too.
    const d = off / 6;
    const to = at(areas, .{ .x = mid.x + n.x * d, .y = mid.y + n.y * d });
    const from = at(areas, .{ .x = mid.x - n.x * d, .y = mid.y - n.y * d });
    if (to != from) return to;
    var lo: geom.Point = .{ .x = std.math.inf(f64), .y = std.math.inf(f64) };
    var hi: geom.Point = .{ .x = -std.math.inf(f64), .y = -std.math.inf(f64) };
    for (s.geometry.items) |g| {
        if (g.removed or g.reference or g.construction or g.kind != .segment) continue;
        for ([2]geom.Point{ sketch_pick.skVal(s, g.kind.segment.a), sketch_pick.skVal(s, g.kind.segment.b) }) |p| {
            lo = .{ .x = @min(lo.x, p.x), .y = @min(lo.y, p.y) };
            hi = .{ .x = @max(hi.x, p.x), .y = @max(hi.y, p.y) };
        }
    }
    if (lo.x > hi.x) return false;
    return ((lo.x + hi.x) / 2 - mid.x) * n.x + ((lo.y + hi.y) / 2 - mid.y) * n.y > off / 6;
}

/// A dimension's value being entered, by the dimension: a field as any
/// other (`fields.accept`): Enter sets it, and so does leaving it; Esc
/// leaves the dimension as it is.
pub fn skDimEntry(area: dvui.Rect.Physical) void {
    const d = &(doc.sk_dim orelse return);
    const it = sketch_session.skItem() orelse return;
    if (d.c >= it.sketch.constraints.items.len) {
        doc.sk_dim = null;
        return;
    }
    const c = it.sketch.constraints.items[d.c];
    const ns = dvui.windowNaturalScale();
    // A plain widget in the canvas, by the dimension: in the main window,
    // so it takes the keyboard as the expression line does.
    var holder = fitted.box(@src(), area, .{ .at = .{ .x = d.at.x + 8 * ns, .y = d.at.y - 22 * ns }, .y = 0, .other_y = d.at.y + 22 * ns }, .{ .background = true, .border = .all(1), .corners = .all(4), .padding = .all(2), .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } });
    defer holder.deinit();
    const angle = sketch_annotate.skIsAngle(c);
    const v0 = sketch_annotate.skShownValue(c) orelse 0;
    var buf: [32]u8 = undefined;
    const shown = if (c.expr.len > 0) c.expr else std.fmt.bufPrint(&buf, "{d:.3}", .{if (angle) v0 else @abs(v0)}) catch "";
    var te = fitted.entry(@src(), .{ .text_initial = shown }, .{ .expand = .horizontal, .font = .theme(.mono), .min_size_content = .{ .w = 122 } });
    defer te.deinit();
    const id = te.data().id;
    sketch_draw.sk_dim_id = id;
    if (d.fresh) {
        te.textSet(shown, true);
        d.fresh = false;
    }
    // Asked for over a few frames: a new entry takes focus once it exists.
    if (d.focus_tries > 0) {
        if (id == dvui.focusedWidgetId()) {
            d.focus_tries = 0;
        } else {
            d.focus_tries -= 1;
            dvui.focusSubwindow(null, null);
            dvui.focusWidget(id, null, null);
            redraw.ask();
            return;
        }
    }
    const offered = accepted.take(Sized, te, shown, SizeText{ .c = c }, SizeText.read);
    const enter = te.enter_pressed;
    // Back as it was, to type again, if the keyboard is still here.
    if (accepted.refused and enter) return;
    const ci = d.c;
    if (offered != null or enter) set: {
        // A size given to an informational dimension is one for it to
        // hold (its own, on Enter alone).
        if (!c.driving and !skSetConstraining(ci, true)) break :set;
        skSetDimension(ci, offered orelse break :set);
    }
    if (enter or id != dvui.focusedWidgetId()) {
        doc.sk_dim = null;
        if (id == dvui.focusedWidgetId() or dvui.focusedWidgetId() == null) if (flow_view.caret.canvas_id) |cid| dvui.focusWidget(cid, null, null);
    }
}

/// What a dimension is given: a size as it is shown, or an expression of
/// the parameters (mm, or degrees), kept with it.
const Sized = union(enum) { value: f64, expr: []const u8 };

/// How a dimension's text is read: a number as every field reads one
/// (`units.read`, a bare one in the space's units), else an expression.
const SizeText = struct {
    c: skl.Constraint,

    fn read(s: SizeText, typed: []const u8) accepted.Reading(Sized) {
        const text = std.mem.trim(u8, typed, " ");
        if (text.len == 0) return .{ .no = accepted.nonEmpty("").? };
        const angle = sketch_annotate.skIsAngle(s.c);
        const unit = if (angle) app.spaceAngle() else app.partLength();
        const v0 = sketch_annotate.skShownValue(s.c) orelse 0;
        // No distance is negative (the owner, 2026-11-24): its side is the
        // constraint's own, and "-1" takes 1 from it.
        // (A product is an expression: "2*m" is of a parameter, not metres.)
        if (std.mem.indexOfScalar(u8, text, '*') == null) if (layout.units.read(text, if (angle) v0 else @abs(v0), unit, angle)) |t| {
            const v = t.v * layout.units.base(t.unit.?) / layout.units.base(unit);
            if (v < 0 and !angle) return .{ .no = "A distance is never negative: the side is kept as drawn. " };
            return .{ .value = .{ .value = v } };
        };
        if (skl.expr.isNumber(text)) return .{ .no = accepted.not_a_number };
        return .{ .value = .{ .expr = text } };
    }
};

fn skSetDimension(ci: skl.ConstraintId, to: Sized) void {
    const c = (sketch_session.skItem() orelse return).sketch.constraints.items[ci];
    const text = switch (to) {
        .value => |v| {
            if (c.expr.len > 0) _ = sketch_session.skEdit(.{ .expr = .{ .c = ci, .text = "" } });
            _ = sketch_session.skEdit(.{ .value = .{ .c = ci, .value = sketch_annotate.skFromShown(c, v) } });
            return;
        },
        .expr => |x| x,
    };
    _ = sketch_session.skEdit(.{ .expr = .{ .c = ci, .text = text } });
    if (sketch_session.skItem()) |it2| if (it2.sketch.exprError(ci)) |err| {
        app.tell(switch (err) {
            error.UnknownName => "That expression names a parameter the sketch does not have. ",
            error.Syntax => "That expression cannot be read. ",
            error.Cycle => "Those parameters refer to each other in a circle. ",
            error.Domain => "That expression has no value (a division by zero, say). ",
        });
    };
}
