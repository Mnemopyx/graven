//! How a sketch's marks are measured and placed, from the sketch alone: its
//! geometry's points, what a dimension measures, where a constraint touches
//! what it holds, and where a mark dragged somewhere goes. Shared by what
//! draws and picks them (the GUI) and what moves them (`lib/tools`);
//! nothing here knows a view, so sizes that are of the screen are given,
//! in mm.

const std = @import("std");
const geom = @import("graven_geom");
const skl = @import("model.zig").sketch_;
const cdim = skl.constraint.dimension;

/// The most points `pointsOf` gives of one geometry.
pub const most_points = 1024;

pub fn val(s: *const skl.Sketch, p: skl.Pt) geom.Point {
    return .{ .x = s.vars.items[p.x], .y = s.vars.items[p.y] };
}

pub fn dist(a: geom.Point, b: geom.Point) f64 {
    return @sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

/// A straight geometry's point and unit direction.
pub fn lineOf(s: *const skl.Sketch, g: skl.Geometry) ?struct { p: geom.Point, d: geom.Point } {
    switch (g.kind) {
        .segment => |sg| {
            const a = val(s, sg.a);
            const b = val(s, sg.b);
            const l = dist(a, b);
            if (l == 0) return null;
            return .{ .p = a, .d = .{ .x = (b.x - a.x) / l, .y = (b.y - a.y) / l } };
        },
        .line => |ln| {
            const th = s.vars.items[ln.theta];
            const rho = s.vars.items[ln.rho];
            return .{ .p = .{ .x = rho * @cos(th), .y = rho * @sin(th) }, .d = .{ .x = -@sin(th), .y = @cos(th) } };
        },
        .ray => |ry| {
            const an = s.vars.items[ry.angle];
            return .{ .p = val(s, ry.o), .d = .{ .x = @cos(an), .y = @sin(an) } };
        },
        else => return null,
    }
}

/// The points of a geometry, with their roles: a macro's bind points too,
/// the last of each run as `last` (it stays the last as counts change).
pub fn pointsOf(s: *const skl.Sketch, g: skl.Geometry, buf: *[most_points]skl.PointRef, id: skl.GeomId, a: std.mem.Allocator) []skl.PointRef {
    switch (g.kind) {
        // A grid fill's: its centre and its tiles' corners inside its area.
        .tessellation => |t| if (t.grid) {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            const ns = skl.tessellation.nodes(s, a, t) catch &.{};
            for (ns) |x| {
                if (n >= buf.len) break;
                const r = skl.geometry.Tessellation.nodeRef(x.i, x.j, x.k);
                buf[n] = .{ .geom = id, .role = .node, .i = r[0], .j = r[1] };
                n += 1;
            }
            return buf[0..n];
        },
        // A dial's: each large tick's two ends and label place, each
        // small tick's inner end (the last tick as `last`).
        .polar_grid => |pg| if (pg.dial != null) {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            for (0..pg.cols + 1) |i| {
                if (n + 3 > buf.len) break;
                const ii: u32 = if (i == pg.cols) skl.geometry.last else @intCast(i);
                const k: u32 = @intCast(i);
                // A small tick's inner end only: its outer ends crowd the
                // rim (they are still bind points, on its ring's pieces).
                if (pg.large(k)) {
                    buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = 0 };
                    n += 1;
                }
                buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = pg.innerRing(k) };
                n += 1;
                if (pg.large(k)) {
                    buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = skl.geometry.last };
                    n += 1;
                }
            }
            return buf[0..n];
        } else {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            for (0..pg.rings + 1) |j| for (0..pg.cols + 1) |i| {
                if (n >= buf.len) break;
                const ii: u32 = if (i == pg.cols) skl.geometry.last else @intCast(i);
                const jj: u32 = if (j == pg.rings) skl.geometry.last else @intCast(j);
                buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = jj };
                n += 1;
            };
            return buf[0..n];
        },
        else => {},
    }
    const roles: []const @FieldType(skl.PointRef, "role") = switch (g.kind) {
        .point, .affine => &.{.point},
        .segment => &.{ .start, .end },
        .circle => &.{.centre},
        // As it was drawn (the owner, 2026-12-02): a three-point arc by
        // its three points, a tangent arc by its ends; only an arc drawn
        // about its centre offers its centre.
        .arc => |ar| switch (ar.by) {
            .centre => &.{ .centre, .start, .end },
            .three_points => if (ar.through != null) &.{ .start, .through, .end } else &.{ .start, .end },
            .tangent => &.{ .start, .end },
        },
        .ellipse => |e| if (e.ends != null) &.{ .centre, .major, .minor, .start, .end } else &.{ .centre, .major, .minor },
        .bezier => &.{ .start, .control1, .control2, .end },
        .ray => &.{.origin},
        .line, .polar_grid => &.{},
        .tessellation => &.{.centre},
    };
    for (roles, 0..) |r, i| buf[i] = .{ .geom = id, .role = r };
    return buf[0..roles.len];
}

pub fn mid(a: geom.Point, b: geom.Point) geom.Point {
    return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
}

/// The middle of the arc about `c` from `a` to `b` (anticlockwise).
pub fn arcMid(c: geom.Point, a: geom.Point, b: geom.Point) geom.Point {
    const r = dist(c, a);
    const t0 = std.math.atan2(a.y - c.y, a.x - c.x);
    var sweep = std.math.atan2(b.y - c.y, b.x - c.x) - t0;
    if (sweep <= 0) sweep += 2 * std.math.pi;
    const t = t0 + sweep / 2;
    return .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
}

/// A radius's leader: the centre of circle or arc `g` and the point of the
/// curve it passes through (a circle's at 45°, an arc's middle).
pub fn radiusLeader(s: *const skl.Sketch, g: skl.GeomId) ?struct { centre: geom.Point, on: geom.Point } {
    if (g >= s.geometry.items.len) return null;
    switch (s.geometry.items[g].kind) {
        .circle => |ci| {
            const cc = val(s, ci.c);
            const r = s.vars.items[ci.r];
            return .{ .centre = cc, .on = .{ .x = cc.x + r * 0.7071, .y = cc.y + r * 0.7071 } };
        },
        .arc => |ar| {
            const cc = val(s, ar.c);
            return .{ .centre = cc, .on = arcMid(cc, val(s, ar.a), val(s, ar.b)) };
        },
        else => return null,
    }
}

/// Where an angle between two segments is marked: inside the corner
/// where their nearest ends meet, a little way towards their middles.
pub fn cornerAnchor(s: *const skl.Sketch, a: skl.GeomId, b: skl.GeomId) ?geom.Point {
    if (a >= s.geometry.items.len or b >= s.geometry.items.len) return null;
    const sa = switch (s.geometry.items[a].kind) {
        .segment => |sg| [2]geom.Point{ val(s, sg.a), val(s, sg.b) },
        else => return null,
    };
    const sb = switch (s.geometry.items[b].kind) {
        .segment => |sg| [2]geom.Point{ val(s, sg.a), val(s, sg.b) },
        else => return null,
    };
    var q = mid(sa[0], sb[0]);
    var bd: f64 = std.math.inf(f64);
    for (sa) |pa| for (sb) |pb| {
        const d = dist(pa, pb);
        if (d < bd) {
            bd = d;
            q = mid(pa, pb);
        }
    };
    const m = mid(mid(sa[0], sa[1]), mid(sb[0], sb[1]));
    return .{ .x = q.x + 0.9 * (m.x - q.x), .y = q.y + 0.9 * (m.y - q.y) };
}

/// What a radius or diameter measures: its circle, and the way its line
/// points by default (a circle's 45°, an arc's middle).
pub fn round(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Round {
    const g, const full = switch (c.kind) {
        .radius => |r| .{ r.g, false },
        .diameter => |r| .{ r.g, true },
        else => return null,
    };
    const ld = radiusLeader(s, g) orelse return null;
    const r = dist(ld.centre, ld.on);
    const sweep: ?[2]f64 = switch (s.geometry.items[g].kind) {
        .arc => |ar| blk: {
            const cc = val(s, ar.c);
            const pa = val(s, ar.a);
            const pb = val(s, ar.b);
            const t0 = std.math.atan2(pa.y - cc.y, pa.x - cc.x);
            var sw = std.math.atan2(pb.y - cc.y, pb.x - cc.x) - t0;
            if (sw <= 0) sw += 2 * std.math.pi;
            break :blk .{ t0, sw };
        },
        else => null,
    };
    return .{ .centre = ld.centre, .r = r, .diameter = full, .default_angle = std.math.atan2(ld.on.y - ld.centre.y, ld.on.x - ld.centre.x), .sweep = sweep };
}

/// What a sketch distance measures, for drawing it after drafting practice
/// (`zparades_constraint`'s dimensions): a horizontal or vertical distance
/// along its axis, its line placed up or left; an aligned one along the
/// points' join, placed to its left.
pub fn measure(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Measure {
    switch (c.kind) {
        inline .distance, .distance_x, .distance_y => |d| {
            const pa = s.point(d.a) catch return null;
            const pb = s.point(d.b) catch return null;
            return switch (c.kind) {
                .distance_x => .{ .p0 = pa, .p1 = pb, .dir = .{ .x = 1, .y = 0 }, .normal = .{ .x = 0, .y = 1 } },
                .distance_y => .{ .p0 = pa, .p1 = pb, .dir = .{ .x = 0, .y = 1 }, .normal = .{ .x = -1, .y = 0 } },
                else => blk: {
                    const len = dist(pa, pb);
                    const u: geom.Point = if (len > 1e-12) .{ .x = (pb.x - pa.x) / len, .y = (pb.y - pa.y) / len } else .{ .x = 1, .y = 0 };
                    break :blk .{ .p0 = pa, .p1 = pb, .dir = u, .normal = .{ .x = -u.y, .y = u.x } };
                },
            };
        },
        .line_distance => |d| return lineMeasure(s, d.p, d.line),
        else => return null,
    }
}

/// A distance from a point to a line, drawn as a dimension across the
/// line: from the point to its foot on the line. When the point is on a
/// segment parallel to the line (two parallel sides, Mnemopyx 2026-12-21),
/// it measures between the two: placed by default in the middle of where
/// they run side by side, its line moved along them by a drag and kept
/// within that stretch (`clamp`), with no extension lines while it is.
fn lineMeasure(s: *const skl.Sketch, p: skl.PointRef, line: skl.GeomId) ?cdim.Measure {
    if (line >= s.geometry.items.len) return null;
    const l = lineOf(s, s.geometry.items[line]) orelse return null;
    // Along the line (unit), and its extent along it where it ends.
    const u = l.d;
    const ext_b: ?[2]f64 = switch (s.geometry.items[line].kind) {
        .segment => |sg| .{ dot(val(s, sg.a), u), dot(val(s, sg.b), u) },
        else => null,
    };
    var q = s.point(p) catch return null;
    // The point's own segment, when parallel to the line: its extent.
    var ext_a: ?[2]f64 = null;
    if (p.geom < s.geometry.items.len) switch (s.geometry.items[p.geom].kind) {
        .segment => |sg| {
            const a = val(s, sg.a);
            const b = val(s, sg.b);
            const len = dist(a, b);
            if (len > 1e-12 and @abs((b.x - a.x) * u.y - (b.y - a.y) * u.x) / len < 1e-6) {
                ext_a = .{ dot(a, u), dot(b, u) };
                // Its middle where the two run side by side (the whole of
                // it when they do not).
                var lo = @min(ext_a.?[0], ext_a.?[1]);
                var hi = @max(ext_a.?[0], ext_a.?[1]);
                if (ext_b) |r| {
                    const lo2 = @max(lo, @min(r[0], r[1]));
                    const hi2 = @min(hi, @max(r[0], r[1]));
                    if (lo2 <= hi2) {
                        lo = lo2;
                        hi = hi2;
                    }
                }
                const t = (lo + hi) / 2;
                q = .{ .x = q.x + u.x * (t - dot(q, u)), .y = q.y + u.y * (t - dot(q, u)) };
            }
        },
        else => {},
    };
    // Its foot on the line.
    const t = dot(.{ .x = q.x - l.p.x, .y = q.y - l.p.y }, u);
    const foot: geom.Point = .{ .x = l.p.x + u.x * t, .y = l.p.y + u.y * t };
    const len = dist(q, foot);
    const dir: geom.Point = if (len > 1e-12) .{ .x = (foot.x - q.x) / len, .y = (foot.y - q.y) / len } else .{ .x = -u.y, .y = u.x };
    // `normal` is along the line: its extents are measured on it.
    const n: geom.Point = .{ .x = -dir.y, .y = dir.x };
    const sgn: f64 = if (dot(n, u) >= 0) 1 else -1;
    const flip = struct {
        fn f(e: ?[2]f64, k: f64) ?[2]f64 {
            const r = e orelse return null;
            return .{ r[0] * k, r[1] * k };
        }
    }.f;
    return .{ .p0 = q, .p1 = foot, .dir = dir, .normal = n, .extent = .{ flip(ext_a, sgn), flip(ext_b, sgn) } };
}

fn dot(a: geom.Point, b: geom.Point) f64 {
    return a.x * b.x + a.y * b.y;
}

/// A dimension's place kept to what it measures: one between edges
/// (`Measure.extent`) stays where they run side by side (or along the one
/// edge it has), so it is always drawn across them: `raw` (as dragged)
/// moved there, its value kept within reach as `reached` has it; one
/// between points stays `reached`.
pub fn clamp(ms: cdim.Measure, raw: cdim.Placement, reached: cdim.Placement) cdim.Placement {
    var lo: f64 = -std.math.inf(f64);
    var hi: f64 = std.math.inf(f64);
    var any = false;
    for (ms.extent) |e| if (e) |r| {
        lo = @max(lo, @min(r[0], r[1]));
        hi = @min(hi, @max(r[0], r[1]));
        any = true;
    };
    if (!any or lo > hi) return reached;
    const at = dot(.{ .x = (ms.p0.x + ms.p1.x) / 2, .y = (ms.p0.y + ms.p1.y) / 2 }, ms.normal);
    var p = reached;
    p.offset = std.math.clamp(raw.offset, lo - at, hi - at);
    return p;
}

/// Whether a constraint is drawn as a sigil of its own (the GUI's `sigils.zig`): a
/// mark showing a binding (horizontal, vertical, tangent, parallel …),
/// movable, joined to its natural point of contact by a thin line. Not a
/// dimension, a coincidence (a ring on its point) or an equal one of two
/// (its set's members marked). A set's member has its own, where it is
/// (Mnemopyx, 2026-12-24).
pub fn isSigil(c: skl.Constraint) bool {
    return switch (c.kind) {
        .coincident, .equal, .equal_angle => false,
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length, .joint_angle => false,
        else => true,
    };
}

/// Whether a dimension is drawn after drafting practice, and so is placed
/// by dragging it (a distance, radius or diameter).
pub fn placeable(s: *const skl.Sketch, c: skl.Constraint) bool {
    return measure(s, c) != null or round(s, c) != null or isSigil(c);
}

/// Constraint `c`'s placement as drawn: a length (a distance, across or up)
/// not yet placed stands off what it measures by `stand_off` (mm), its
/// extension lines the connectors back to it (Mnemopyx 2026-12-22), on the
/// side its measure's normal points to; placed, where the user put it.
pub fn placeOf(c: skl.Constraint, stand_off: f64) cdim.Placement {
    var pl = c.place;
    switch (c.kind) {
        .distance, .distance_x, .distance_y => if (pl.offset == 0 and pl.text == 0) {
            pl.offset = stand_off;
        },
        else => {},
    }
    return pl;
}

/// Constraint `c`'s placement once its mark is dragged to `to`: a
/// dimension's value slides along its line and the line across with it,
/// within `reach` (mm) of what it measures; a radius's line turns to it; a
/// sigil's centre goes there, kept as its offset from its point of contact
/// (Mnemopyx 2026-12-22). Null when it is not placed by dragging.
pub fn draggedTo(s: *const skl.Sketch, c: skl.Constraint, to: geom.Point, stand_off: f64, reach: f64) ?cdim.Placement {
    if (measure(s, c)) |ms| {
        const raw = cdim.textAt(ms, placeOf(c, stand_off), to);
        return clamp(ms, raw, cdim.withinReach(ms, raw, reach));
    }
    if (round(s, c)) |m| return cdim.radialWithinReach(m, cdim.radialTextAt(m, c.place, to), reach);
    if (!isSigil(c)) return null;
    const touch = contact(s, c) orelse return null;
    var pl = c.place;
    pl.sigil = .{ .x = to.x - touch.x, .y = to.y - touch.y };
    return pl;
}

/// The middle of curve `g`, where a mark of it sits.
pub fn curveMid(s: *const skl.Sketch, g: skl.GeomId) ?geom.Point {
    if (g >= s.geometry.items.len) return null;
    return switch (s.geometry.items[g].kind) {
        .segment => |sg| mid(val(s, sg.a), val(s, sg.b)),
        .circle => |ci| blk: {
            const cc = val(s, ci.c);
            break :blk .{ .x = cc.x + s.vars.items[ci.r] * 0.7071, .y = cc.y + s.vars.items[ci.r] * 0.7071 };
        },
        .arc => |ar| arcMid(val(s, ar.c), val(s, ar.a), val(s, ar.b)),
        .ellipse => |e| blk: {
            const k = s.ellipseFrame(e);
            const t = k.t0 + k.sweep / 2;
            break :blk .{ .x = k.c.x + k.u.x * @cos(t) + k.v.x * @sin(t), .y = k.c.y + k.u.y * @cos(t) + k.v.y * @sin(t) };
        },
        .bezier => |bz| geom.cubicAt(s.bezierPoints(bz), 0.5),
        .ray => |ry| val(s, ry.o),
        .line => |ln| blk: {
            const th = s.vars.items[ln.theta];
            const rho = s.vars.items[ln.rho];
            break :blk .{ .x = rho * @cos(th), .y = rho * @sin(th) };
        },
        .point => |pp| val(s, pp),
        .affine => .{ .x = 0, .y = 0 },
        .polar_grid => |pg| val(s, pg.c),
        .tessellation => |t| val(s, t.c),
    };
}

/// Where constraint `c` touches what it holds: a sigil's place until it is
/// moved, and what it is joined to by a line after. Null for one whose
/// place is of what it is drawn as (a length, a radius, a joint's angle, a
/// path's length).
pub fn contact(s: *const skl.Sketch, c: skl.Constraint) ?geom.Point {
    return switch (c.kind) {
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .joint_angle, .path_length => null,
        .coincident => |ps| s.point(ps[0]) catch null,
        .horizontal, .vertical => |l| switch (l) {
            .geom => |g| curveMid(s, g),
            .points => |ps| between(s, ps[0], ps[1]),
        },
        .point_on => |po| s.point(po.p) catch null,
        .fixed => |f| s.point(f.p) catch null,
        .angle => |a| curveMid(s, a.b),
        // On the second of the two; the first, where that is an axis.
        inline .parallel, .perpendicular, .tangent, .equal => |a| curveMid(s, if (a.b < s.geometry.items.len and s.geometry.items[a.b].reference) a.a else a.b),
        .member => |m| switch (m.who) {
            .geom => |g| curveMid(s, g),
            .angle => |w| cornerAnchor(s, w.a, w.b),
            .span => |sp| switch (sp) {
                .points, .x, .y => |ps| between(s, ps[0], ps[1]),
                .to_line => |t| s.point(t.p) catch null,
            },
        },
        // Within the corner of its second angle.
        .equal_angle => |e| cornerAnchor(s, e.c, e.d),
        .symmetric => |sy| between(s, sy.p, sy.q),
        .normal => |nm| s.point(nm.to) catch null,
        .direction => |d| s.point(d.b) catch null,
        .equal_distance => |e| switch (e.b) {
            .points, .x, .y => |ps| between(s, ps[0], ps[1]),
            .to_line => |t| s.point(t.p) catch null,
        },
    };
}

fn between(s: *const skl.Sketch, p: skl.PointRef, q: skl.PointRef) ?geom.Point {
    return mid(s.point(p) catch return null, s.point(q) catch return null);
}
