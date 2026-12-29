//! The circles on a panel, however each was made: a hole its outline or a
//! cutout has, a circle drawn on it or in a sketch on one of its faces, a
//! hole of its layers. What a click is on, for a tool that would know its
//! size (`apps/gui/ext_tools.zig`).

const std = @import("std");
const geom = @import("graven_geom");
const model = @import("model.zig");
const Allocator = std.mem.Allocator;
const Point = geom.Point;

pub const Circle = struct {
    /// In the panel's own frame, mm.
    at: Point,
    diameter: f64,
    /// A hole one of the panel's layers makes at a sketch's point.
    drilled: bool = false,
};

/// How far from round, of its radius, still is: a circle from an SVG file
/// is cubics (2.7e-4 out), one from a drawing exchanged may be chords.
const round_tol = 1e-3;

/// The circle closed wire `w` is, if it is one.
pub fn of(w: geom.Wire) ?Circle {
    if (w.segments.len == 0) return null;
    var b: geom.Box = .empty;
    for (w.segments) |s| for (0..8) |k| {
        const p = s.at(@as(f64, @floatFromInt(k)) / 8);
        b = b.join(.{ .x0 = p.x, .y0 = p.y, .x1 = p.x, .y1 = p.y });
    };
    // (Its middle by the points' own mean would be off where segments are
    // not alike; of the box, off by how the points fall. Made good once.)
    var c: Point = .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
    c = centreBy(w, c) orelse return null;
    var lo = std.math.inf(f64);
    var hi: f64 = 0;
    for (w.segments) |s| for (0..8) |k| {
        const p = s.at(@as(f64, @floatFromInt(k)) / 8);
        const d = std.math.hypot(p.x - c.x, p.y - c.y);
        lo = @min(lo, d);
        hi = @max(hi, d);
    };
    if (!(lo > 1e-6) or hi - lo > round_tol * hi) return null;
    // All the way round, not an arc closed on itself.
    if (b.width() < 1.9 * lo or b.height() < 1.9 * lo) return null;
    return .{ .at = c, .diameter = lo + hi };
}

/// The centre of the circle through three of the wire's points well apart,
/// seen from `mid`.
fn centreBy(w: geom.Wire, mid: Point) ?Point {
    var far: [3]Point = undefined;
    for (&far, 0..) |*f, i| {
        const th = @as(f64, @floatFromInt(i)) * 2 * std.math.pi / 3;
        const dir: Point = .{ .x = @cos(th), .y = @sin(th) };
        var best = -std.math.inf(f64);
        for (w.segments) |s| for (0..8) |k| {
            const p = s.at(@as(f64, @floatFromInt(k)) / 8);
            const d = (p.x - mid.x) * dir.x + (p.y - mid.y) * dir.y;
            if (d > best) {
                best = d;
                f.* = p;
            }
        };
    }
    const ax = far[1].x - far[0].x;
    const ay = far[1].y - far[0].y;
    const bx = far[2].x - far[0].x;
    const by = far[2].y - far[0].y;
    const d = 2 * (ax * by - ay * bx);
    if (@abs(d) < 1e-12) return null;
    const a2 = ax * ax + ay * ay;
    const b2 = bx * bx + by * by;
    return .{ .x = far[0].x + (by * a2 - ay * b2) / d, .y = far[0].y + (ax * b2 - bx * a2) / d };
}

/// The circles on panel `pi`, but for its own outermost edge.
pub fn on(m: *const model.Model, a: Allocator, pi: usize) Allocator.Error![]const Circle {
    var out: std.ArrayList(Circle) = .empty;
    const pn = m.panels.items[pi];
    if (pn.edge) |e| for (e.shapes, 0..) |s, k| {
        const from: usize = if (k == 0) 1 else 0;
        if (s.outline.wires.len > from) for (s.outline.wires[from..]) |w| if (of(w)) |c| try out.append(a, c);
    };
    for (pn.content.art.items) |pa| {
        const to = pa.matrix();
        for (pa.shapes) |s| for ((s.outline.transformed(a, to) catch continue).wires) |w| if (of(w)) |c| try out.append(a, c);
    }
    for (m.sketches.items) |si| {
        if (model.refId(si.support.panel) != pn.id) continue;
        const sk = si.usedConst();
        for (sk.geometry.items) |g| if (g.kind == .circle and sk.isOutput(g)) {
            const c = g.kind.circle;
            try out.append(a, .{ .at = sk.val(c.c), .diameter = 2 * sk.vars.items[c.r] });
        };
    }
    for (pn.part.fab.layers) |l| if (l.source == .holes) {
        const h = l.source.holes;
        for (try m.holePlaces(a, model.refId(h.sketch))) |p| try out.append(a, .{ .at = p, .diameter = model.measure.mmOf(h.diameter), .drilled = true });
    };
    return out.items;
}

/// The circle on panel `pi` that `p` (its frame) is in: the smallest, a
/// drilled one before others there.
pub fn at(m: *const model.Model, a: Allocator, pi: usize, p: Point) Allocator.Error!?Circle {
    var got: ?Circle = null;
    for (try on(m, a, pi)) |c| {
        if (std.math.hypot(p.x - c.at.x, p.y - c.at.y) > c.diameter / 2 * (1 + round_tol)) continue;
        if (got) |g| {
            const same = std.math.hypot(g.at.x - c.at.x, g.at.y - c.at.y) < 1e-3;
            if (same and g.drilled) continue;
            if (!(same and c.drilled) and c.diameter >= g.diameter) continue;
        }
        got = c;
    }
    return got;
}

test "a wire is a circle however it is drawn, and a square or an oval is not" {
    const t = std.testing;
    const c: Point = .{ .x = 3, .y = -2 };
    const arcs = [_]geom.Segment{ .{ .arc = .circle(c, 2.15, 0.3, 2) }, .{ .arc = .circle(c, 2.15, 2.3, 2 * std.math.pi - 2) } };
    const got = of(.{ .segments = &arcs }).?;
    try t.expectApproxEqAbs(4.3, got.diameter, 1e-9);
    try t.expectApproxEqAbs(3, got.at.x, 1e-9);
    try t.expectApproxEqAbs(-2, got.at.y, 1e-9);
    var chords: [96]geom.Segment = undefined;
    for (&chords, 0..) |*s, k| {
        const th = @as(f64, @floatFromInt(k)) * 2 * std.math.pi / 96;
        const next = th + 2 * std.math.pi / 96.0;
        s.* = .{ .line = .{ .{ .x = 5 * @cos(th), .y = 5 * @sin(th) }, .{ .x = 5 * @cos(next), .y = 5 * @sin(next) } } };
    }
    try t.expectApproxEqAbs(10, of(.{ .segments = &chords }).?.diameter, 0.01);
    const oval = [_]geom.Segment{.{ .arc = .ellipse(c, .{ .x = 2, .y = 0 }, .{ .x = 0, .y = 2.1 }, 0, 2 * std.math.pi) }};
    try t.expectEqual(null, of(.{ .segments = &oval }));
    const p = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 4, .y = 0 }, .{ .x = 4, .y = 4 }, .{ .x = 0, .y = 4 } };
    const sq = [_]geom.Segment{ .{ .line = .{ p[0], p[1] } }, .{ .line = .{ p[1], p[2] } }, .{ .line = .{ p[2], p[3] } }, .{ .line = .{ p[3], p[0] } } };
    try t.expectEqual(null, of(.{ .segments = &sq }));
}
