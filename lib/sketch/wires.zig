//! Wires (the owner, 2026-11-30): a path of a sketch's curves measured
//! and marked in equal parts, a grid laid along the path. Its marks are
//! not points of the sketch: no unknowns, no constraints; they are where
//! a pointer snaps along the path, as a background grid's lines are, and
//! are drawn as ticks across it. They follow the path as it changes,
//! since only the pieces of curves it runs along and the count are kept
//! (`Wire`, in `Sketch.wires`); the marks are worked out from them each
//! time, by `geom.arclength`.
//!
//! A path's length is exact where its curves have a closed form (straight
//! segments, circles and circular arcs) and integrated where they do not
//! (Bézier curves, ellipses).

const std = @import("std");
const geom = @import("graven_geom");
const root = @import("root.zig");
const pieces = @import("pieces.zig");

const Allocator = std.mem.Allocator;
const Point = geom.Point;
const Sketch = root.Sketch;
const arclength = geom.arclength;

/// A path marked in `count` equal parts: the pieces of curves it runs
/// along (in any order: they are joined end to end), and every `major`th
/// mark drawn longer (0: none), a ruler's.
pub const Wire = struct {
    pieces: std.ArrayList(pieces.Piece) = .empty,
    count: u32 = 10,
    major: u32 = 0,
    /// Taken away: kept so the others' indices hold.
    removed: bool = false,
};

pub const max_count: u32 = 10000;

/// A mark: where it is, the path's unit direction there, its index from
/// the path's start, whether it is a major one.
pub const Mark = struct { at: Point, dir: Point, index: u32, major: bool };

/// Lays a grid of `count` equal parts along the path pieces `ps` make
/// (made lasting first: `pieces.attach`); its index in `s.wires`.
pub fn add(s: *Sketch, a: Allocator, ps: []const pieces.Piece, count: u32) root.Error!u32 {
    if (ps.len == 0 or count == 0 or count > max_count) return error.WrongKind;
    var w: Wire = .{ .count = count };
    try w.pieces.appendSlice(a, ps);
    try s.wires.append(a, w);
    return @intCast(s.wires.items.len - 1);
}

/// Wire `i`, if it is there.
pub fn get(s: *const Sketch, i: u32) ?Wire {
    if (i >= s.wires.items.len or s.wires.items[i].removed) return null;
    return s.wires.items[i];
}

/// The segments pieces `ps` cover now, joined end to end into runs
/// (`Sketch.runs`), in `a`.
pub fn runsOf(s: *const Sketch, a: Allocator, ps: []const pieces.Piece) Allocator.Error![]Sketch.Run {
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (ps) |p| try pieces.appendSegments(s, a, p, &segs);
    return Sketch.runs(a, segs.items);
}

/// Whether pieces `ps` make one path (open or closed), end to end.
pub fn onePath(s: *const Sketch, a: Allocator, ps: []const pieces.Piece) Allocator.Error!bool {
    const rs = try runsOf(s, a, ps);
    return rs.len == 1;
}

/// The path pieces `ps` make, measured (its runs one after another: a
/// gap between two is not counted), in `a`; whether it closes.
pub fn measure(s: *const Sketch, a: Allocator, ps: []const pieces.Piece) Allocator.Error!struct { m: arclength.Measure, closed: bool } {
    const rs = try runsOf(s, a, ps);
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (rs) |r| try segs.appendSlice(a, r.segments);
    return .{ .m = try arclength.Measure.init(a, segs.items), .closed = rs.len == 1 and rs[0].closed };
}

/// The length of the path pieces `ps` make, mm.
pub fn length(s: *const Sketch, a: Allocator, ps: []const pieces.Piece) Allocator.Error!f64 {
    const r = try measure(s, a, ps);
    return r.m.length();
}

/// The marks of wire `w`: `count + 1` along an open path, its two ends
/// included; `count` round a closed one. In `a`.
pub fn marks(s: *const Sketch, a: Allocator, w: Wire) Allocator.Error![]Mark {
    const r = try measure(s, a, w.pieces.items);
    if (!(r.m.length() > 0)) return &.{};
    const ps = try r.m.divide(a, w.count);
    const n = if (r.closed and ps.len > 0) ps.len - 1 else ps.len;
    const out = try a.alloc(Mark, n);
    for (out, ps[0..n], 0..) |*o, p, i| o.* = .{
        .at = p.at,
        .dir = p.dir,
        .index = @intCast(i),
        .major = w.major > 0 and i % w.major == 0,
    };
    return out;
}

/// The length of one part of wire `w`, mm.
pub fn partLength(s: *const Sketch, a: Allocator, w: Wire) Allocator.Error!f64 {
    return (try length(s, a, w.pieces.items)) / @as(f64, @floatFromInt(@max(w.count, 1)));
}

/// A mark of a wire.
pub const Near = struct { wire: u32, mark: Mark };

/// The wire with a mark nearest `q` within `reach`, and that mark.
pub fn nearest(s: *const Sketch, a: Allocator, q: Point, reach: f64) Allocator.Error!?Near {
    var best: ?Near = null;
    var bd = reach;
    for (s.wires.items, 0..) |w, wi| {
        if (w.removed) continue;
        for (try marks(s, a, w)) |mk| {
            const d = std.math.hypot(mk.at.x - q.x, mk.at.y - q.y);
            if (d <= bd) {
                bd = d;
                best = .{ .wire = @intCast(wi), .mark = mk };
            }
        }
    }
    return best;
}

// Tests ----------------------------------------------------------------------

const testing = std.testing;

test "a wire along two sides of a square and an arc: equal parts, following the sketch" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s = try Sketch.init(a);
    const s1 = try s.addSegment(a, .{ .x = 0, .y = 0 }, .{ .x = 30, .y = 0 }, false);
    const s2 = try s.addSegment(a, .{ .x = 30, .y = 0 }, .{ .x = 30, .y = 30 }, false);
    _ = try s.addConstraint(a, .{ .kind = .{ .coincident = .{ .{ .geom = s1, .role = .end }, .{ .geom = s2, .role = .start } } } });
    const w = try add(&s, a, &.{ .{ .geom = s2 }, .{ .geom = s1 } }, 6);
    try testing.expect(try onePath(&s, a, s.wires.items[w].pieces.items));
    const ms = try marks(&s, a, get(&s, w).?);
    try testing.expectEqual(@as(usize, 7), ms.len);
    // 60 mm in six: a mark every 10 mm, the corner one of them.
    var corner = false;
    for (ms) |mk| if (@abs(mk.at.x - 30) < 1e-9 and @abs(mk.at.y) < 1e-9) {
        corner = true;
    };
    try testing.expect(corner);
    try testing.expectApproxEqAbs(@as(f64, 10), try partLength(&s, a, get(&s, w).?), 1e-12);
    // The side lengthened: the marks follow.
    _ = try s.drag(a, testing.allocator, .{ .geom = s2, .role = .end }, .{ .x = 30, .y = 60 });
    try testing.expectApproxEqAbs(@as(f64, 15), try partLength(&s, a, get(&s, w).?), 1e-9);
    const near = (try nearest(&s, a, .{ .x = 30.1, .y = 15.1 }, 1)).?;
    try testing.expectEqual(w, near.wire);
    try testing.expectApproxEqAbs(@as(f64, 15), near.mark.at.y, 1e-9);
}

test "a closed wire: as many marks as parts" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s = try Sketch.init(a);
    const c = try s.addCircle(a, .{ .x = 0, .y = 0 }, 10, false);
    const w = try add(&s, a, &.{.{ .geom = c }}, 12);
    s.wires.items[w].major = 3;
    const ms = try marks(&s, a, get(&s, w).?);
    try testing.expectEqual(@as(usize, 12), ms.len);
    try testing.expectApproxEqAbs(20 * std.math.pi, try length(&s, a, s.wires.items[w].pieces.items), 1e-9);
    var majors: usize = 0;
    for (ms) |mk| {
        if (mk.major) majors += 1;
        try testing.expectApproxEqAbs(@as(f64, 10), std.math.hypot(mk.at.x, mk.at.y), 1e-9);
    }
    try testing.expectEqual(@as(usize, 4), majors);
}
