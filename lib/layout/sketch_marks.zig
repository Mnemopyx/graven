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
/// it measures between the two: at no offset in the middle of where they
/// run side by side, with no extension lines anywhere along them; past
/// their ends (Mnemopyx, 2026-12-27), extension lines carry them out to it.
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

/// What an angle measures, for drawing it after drafting practice: where
/// its two lines meet, and the turn that its value is. Null when they are
/// near enough parallel to meet nowhere.
pub fn corner(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Corner {
    const e = switch (c.kind) {
        .angle => |x| x,
        else => return null,
    };
    if (e.a >= s.geometry.items.len or e.b >= s.geometry.items.len) return null;
    const gs = [2]skl.GeomId{ e.a, e.b };
    const la = lineOf(s, s.geometry.items[e.a]) orelse return null;
    const lb = lineOf(s, s.geometry.items[e.b]) orelse return null;
    const cross = la.d.x * lb.d.y - la.d.y * lb.d.x;
    if (@abs(cross) < 1e-4) return null;
    const t = ((lb.p.x - la.p.x) * lb.d.y - (lb.p.y - la.p.y) * lb.d.x) / cross;
    const vertex: geom.Point = .{ .x = la.p.x + la.d.x * t, .y = la.p.y + la.d.y * t };
    // The value, brought to how the lines lie now (it holds them as lines,
    // whichever way each was drawn).
    const now = std.math.atan2(cross, dot(la.d, lb.d)) - e.value;
    const turn = @rem(e.value, 2 * std.math.pi) + (now - std.math.pi * @round(now / std.math.pi));
    if (@abs(turn) < 1e-3) return null;
    const a = std.math.atan2(la.d.y, la.d.x);
    // Anticlockwise from the first to the second.
    const from = if (turn > 0) a else a + turn;
    const order = if (turn > 0) gs else [2]skl.GeomId{ gs[1], gs[0] };
    var out: cdim.Corner = .{ .vertex = vertex, .from = from, .sweep = @abs(turn), .runs = undefined };
    var side: f64 = 0;
    for (&out.runs, order, [2]f64{ from, from + @abs(turn) }) |*r, g, way| {
        const l = lineOf(s, s.geometry.items[g]).?;
        const u: geom.Point = .{ .x = @cos(way), .y = @sin(way) };
        const p0 = dot(.{ .x = l.p.x - vertex.x, .y = l.p.y - vertex.y }, u);
        const with = dot(l.d, u);
        const inf = std.math.inf(f64);
        r.* = switch (s.geometry.items[g].kind) {
            .segment => |sg| blk: {
                const p1 = p0 + with * dist(val(s, sg.a), val(s, sg.b));
                break :blk .{ @min(p0, p1), @max(p0, p1) };
            },
            .ray => if (with > 0) .{ p0, inf } else .{ -inf, p0 },
            else => .{ -inf, inf },
        };
        // A line that crosses at the corner is mostly on one side of it.
        if (std.math.isFinite(r[0]) and std.math.isFinite(r[1])) side += std.math.sign(r[0] + r[1]) else if (std.math.isFinite(r[0])) side += 1 else if (std.math.isFinite(r[1])) side -= 1;
    }
    out.opposite = side < 0;
    return out;
}

/// Angle `c` as the one its two lines make where they meet: between them,
/// whichever way each was drawn (Mnemopyx, 2026-12-27: a corner of 135°
/// read 45°, the turn from one side to the next), and more than 0. It
/// holds the same lines the same way.
pub fn asCorner(s: *const skl.Sketch, c: skl.Constraint) skl.Constraint {
    var out = c;
    const e = &out.kind.angle;
    if (corner(s, out)) |m| {
        const on = [2]f64{ m.runs[0][0] + m.runs[0][1], m.runs[1][0] + m.runs[1][1] };
        // One line on each side of the corner (NaN, a line both ways, is
        // on neither): the angle beside it is the one between them.
        if (on[0] * on[1] < 0) e.value -= std.math.copysign(@as(f64, std.math.pi), e.value);
    }
    if (e.value < 0) {
        std.mem.swap(skl.GeomId, &e.a, &e.b);
        e.value = -e.value;
    }
    return out;
}

/// What the sketch's drawing covers (its construction, when that is all
/// there is): how far out its dimensions may go is counted from there.
pub fn covers(s: *const skl.Sketch) ?cdim.Box {
    for ([2]bool{ false, true }) |construction| {
        var lo: geom.Point = .{ .x = std.math.inf(f64), .y = std.math.inf(f64) };
        var hi: geom.Point = .{ .x = -std.math.inf(f64), .y = -std.math.inf(f64) };
        const add = struct {
            fn f(l: *geom.Point, h: *geom.Point, p: geom.Point, r: f64) void {
                l.* = .{ .x = @min(l.x, p.x - r), .y = @min(l.y, p.y - r) };
                h.* = .{ .x = @max(h.x, p.x + r), .y = @max(h.y, p.y + r) };
            }
        }.f;
        for (s.geometry.items) |g| {
            if (g.removed or g.reference or (g.construction and !construction)) continue;
            switch (g.kind) {
                .segment => |sg| for ([2]skl.Pt{ sg.a, sg.b }) |p| add(&lo, &hi, val(s, p), 0),
                .circle => |c| add(&lo, &hi, val(s, c.c), @abs(s.vars.items[c.r])),
                .arc => |c| {
                    // Its ends and its middle, and where it goes out
                    // farthest along the axes.
                    const o = val(s, c.c);
                    const a = val(s, c.a);
                    const b = val(s, c.b);
                    const r = dist(o, a);
                    const from = std.math.atan2(a.y - o.y, a.x - o.x);
                    const tau = 2 * std.math.pi;
                    const sweep = @mod(std.math.atan2(b.y - o.y, b.x - o.x) - from, tau);
                    add(&lo, &hi, a, 0);
                    add(&lo, &hi, b, 0);
                    for ([_][2]f64{ .{ 1, 0 }, .{ 0, 1 }, .{ -1, 0 }, .{ 0, -1 } }) |u| {
                        if (@mod(std.math.atan2(u[1], u[0]) - from, tau) <= sweep) add(&lo, &hi, .{ .x = o.x + r * u[0], .y = o.y + r * u[1] }, 0);
                    }
                },
                .ellipse => |e| {
                    const k = s.ellipseFrame(e);
                    for (0..25) |i| {
                        const t = k.t0 + k.sweep * @as(f64, @floatFromInt(i)) / 24;
                        add(&lo, &hi, .{ .x = k.c.x + k.u.x * @cos(t) + k.v.x * @sin(t), .y = k.c.y + k.u.y * @cos(t) + k.v.y * @sin(t) }, 0);
                    }
                },
                .bezier => |bz| for (s.bezierPoints(bz)) |p| add(&lo, &hi, p, 0),
                else => {},
            }
        }
        if (lo.x <= hi.x) return .{ lo, hi };
    }
    return null;
}

/// Where new length `id` stands (Mnemopyx, 2026-12-27: dimensions outside
/// their shape): `off` (mm) outside what it measures, on the side `side`
/// (1: its normal's), a distance between edges past both their ends on the
/// side nearer the drawing's outside, up or left of two alike; and out past
/// the lengths already along there, `step` from one to the next. Null when
/// it is no length.
pub fn outside(s: *const skl.Sketch, id: skl.ConstraintId, side: f64, off: f64, step: f64) ?f64 {
    const c = s.constraints.items[id];
    const ms = measure(s, c) orelse return null;
    const n = ms.normal;
    const at = (dot(ms.p0, n) + dot(ms.p1, n)) / 2;
    var way = side;
    var line = at + side * off;
    if (c.kind == .line_distance) {
        var lo = @min(dot(ms.p0, n), dot(ms.p1, n));
        var hi = @max(dot(ms.p0, n), dot(ms.p1, n));
        for (ms.extent) |e| if (e) |r| for (r) |v| if (std.math.isFinite(v)) {
            lo = @min(lo, v);
            hi = @max(hi, v);
        };
        const up: f64 = if (n.y > 1e-6 or (@abs(n.y) <= 1e-6 and n.x < 0)) 1 else -1;
        way = up;
        if (covers(s)) |b| {
            const middle = dot(mid(b[0], b[1]), n);
            const half = (@abs(n.x) * (b[1].x - b[0].x) + @abs(n.y) * (b[1].y - b[0].y)) / 2;
            const above = middle + half - hi;
            const below = lo - (middle - half);
            if (@abs(above - below) > off / 6) way = if (above < below) 1 else -1;
        }
        line = if (way > 0) hi + off else lo - off;
    }
    const a0 = @min(dot(ms.p0, ms.dir), dot(ms.p1, ms.dir)) - step / 2;
    const a1 = @max(dot(ms.p0, ms.dir), dot(ms.p1, ms.dir)) + step / 2;
    var again = true;
    for (0..32) |_| {
        if (!again) break;
        again = false;
        for (s.constraints.items, 0..) |o, i| {
            if (i == id or o.place.hidden) continue;
            const m = measure(s, o) orelse continue;
            if (@abs(m.dir.x * ms.dir.y - m.dir.y * ms.dir.x) > 1e-3) continue;
            const b0 = @min(dot(m.p0, ms.dir), dot(m.p1, ms.dir));
            const b1 = @max(dot(m.p0, ms.dir), dot(m.p1, ms.dir));
            if (b1 < a0 or b0 > a1) continue;
            const its = dot(mid(m.p0, m.p1), n) + placeOf(o, off).offset * dot(m.normal, n);
            if (@abs(its - line) >= step * 0.95) continue;
            line = its + way * step;
            again = true;
        }
    }
    return line - at;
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
/// by dragging it (a distance, radius, diameter or angle; a path's length
/// or a joint's angle, joined to it by a thin line as a sigil is).
pub fn placeable(s: *const skl.Sketch, c: skl.Constraint) bool {
    return measure(s, c) != null or round(s, c) != null or corner(s, c) != null or byContact(c);
}

/// Whether `c`'s place is an offset from where it touches what it holds.
fn byContact(c: skl.Constraint) bool {
    return isSigil(c) or c.kind == .angle or c.kind == .path_length or c.kind == .joint_angle;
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
/// within `reach` (mm) of what it measures and of the drawing, so it can go
/// outside whatever it is in; a radius's line turns to it; an angle's arc
/// goes out to it; a
/// sigil's centre goes there, kept as its offset from its point of contact
/// (Mnemopyx 2026-12-22). Null when it is not placed by dragging.
pub fn draggedTo(s: *const skl.Sketch, c: skl.Constraint, to: geom.Point, stand_off: f64, reach: f64) ?cdim.Placement {
    if (measure(s, c)) |ms| {
        return cdim.withinReachOf(ms, covers(s), cdim.textAt(ms, placeOf(c, stand_off), to), reach);
    }
    if (round(s, c)) |m| return cdim.radialWithinReachOf(m, covers(s), cdim.radialTextAt(m, c.place, to), reach);
    if (corner(s, c)) |m| return cdim.angularTextAt(m, covers(s), c.place, to, reach);
    if (!byContact(c)) return null;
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
/// place is of what it is drawn as (a length, a radius).
pub fn contact(s: *const skl.Sketch, c: skl.Constraint) ?geom.Point {
    return switch (c.kind) {
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter => null,
        .joint_angle => |j| s.point(j.a) catch null,
        // Halfway along its path.
        .path_length => |pl| blk: {
            const w = skl.wires.get(s, pl.wire) orelse break :blk null;
            var arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
            defer arena.deinit();
            const r = skl.wires.measure(s, arena.allocator(), w.pieces.items) catch break :blk null;
            break :blk (r.m.at(r.m.length() / 2) orelse break :blk null).at;
        },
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
