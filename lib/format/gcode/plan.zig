//! Timing a program's moves as the firmware plans them (Mnemopyx,
//! 2026-12-20, stage 4 of "G-code import and simulated manufacturing"):
//! each move a trapezoid (speed up at the acceleration, cruise at its
//! feed, slow down), its corners taken at the speed the firmware allows
//! there (Marlin's and GRBL's junction deviation, Klipper's square corner
//! velocity), the speeds passed back and forth so none needs more than
//! the acceleration gives. Retracts and dwells stop the head and take
//! their own time.

const std = @import("std");
const Allocator = std.mem.Allocator;
const gcode = @import("root.zig");
const Dialect = gcode.Dialect;

/// How the firmware takes a corner.
pub const Corner = union(enum) {
    /// mm (Marlin's M205 J, GRBL's $11).
    junction_deviation: f32,
    /// mm/s (Klipper's square_corner_velocity).
    square_corner_velocity: f32,

    pub fn defaultFor(d: Dialect) Corner {
        return switch (d) {
            .marlin => .{ .junction_deviation = 0.013 },
            .klipper => .{ .square_corner_velocity = 5 },
            // (Its jerk, as its profiles give it.)
            .bambu => .{ .square_corner_velocity = 9 },
            .grbl => .{ .junction_deviation = 0.01 },
        };
    }

    /// The deviation at acceleration `a` (Klipper's velocity as one).
    fn deviation(c: Corner, a: f64) f64 {
        return switch (c) {
            .junction_deviation => |j| j,
            .square_corner_velocity => |v| @as(f64, v) * v * (std.math.sqrt2 - 1) / a,
        };
    }
};

/// The acceleration a dialect's machines have until the file sets one,
/// mm/s² (typical, not any one machine's).
pub fn defaultAccel(d: Dialect) f64 {
    return switch (d) {
        .marlin => 1500,
        .klipper => 3000,
        .bambu => 10000,
        .grbl => 1000,
    };
}

/// Each move's end, in seconds from the start (cumulative).
pub fn times(a: Allocator, p: gcode.Program, stop: ?gcode.Stop) (Allocator.Error || error{Canceled})![]f64 {
    const n = p.count();
    const out = try a.alloc(f64, n);
    errdefer a.free(out);
    if (n == 0) return out;
    const len = try a.alloc(f64, n);
    defer a.free(len);
    const unit = try a.alloc([3]f64, n);
    defer a.free(unit);
    // v² allowed at each move's start (n + 1 boundaries).
    const v2 = try a.alloc(f64, n + 1);
    defer a.free(v2);
    for (0..n) |i| {
        try gcode.Stop.check(stop, i);
        var d: [3]f64 = undefined;
        var l2: f64 = 0;
        for (0..3) |c| {
            d[c] = @as(f64, p.pos[i + 1][c]) - p.pos[i][c];
            l2 += d[c] * d[c];
        }
        len[i] = @sqrt(l2);
        unit[i] = if (len[i] > 0) .{ d[0] / len[i], d[1] / len[i], d[2] / len[i] } else .{ 0, 0, 0 };
    }
    // Junction limits.
    v2[0] = 0;
    v2[n] = 0;
    for (1..n) |i| {
        try gcode.Stop.check(stop, i);
        if (len[i - 1] == 0 or len[i] == 0) {
            v2[i] = 0;
            continue;
        }
        const vmax = @min(cruise(p, i - 1), cruise(p, i));
        const cos_t = -(unit[i - 1][0] * unit[i][0] + unit[i - 1][1] * unit[i][1] + unit[i - 1][2] * unit[i][2]);
        var lim = vmax * vmax;
        if (cos_t > 0.999999) {
            lim = 0;
        } else if (cos_t > -0.999999) {
            const acc: f64 = p.accel[i];
            const sin_half = @sqrt(0.5 * (1 - cos_t));
            const vj2 = acc * p.corner.deviation(acc) * sin_half / (1 - sin_half);
            lim = @min(lim, vj2);
        }
        v2[i] = lim;
    }
    // Backward, then forward: no change of speed beyond what the
    // acceleration gives over a move.
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        try gcode.Stop.check(stop, i);
        if (len[i] == 0) continue;
        v2[i] = @min(v2[i], v2[i + 1] + 2 * @as(f64, p.accel[i]) * len[i]);
    }
    for (0..n) |k| {
        try gcode.Stop.check(stop, k);
        if (len[k] == 0) continue;
        v2[k + 1] = @min(v2[k + 1], v2[k] + 2 * @as(f64, p.accel[k]) * len[k]);
    }
    var t: f64 = 0;
    for (0..n) |k| {
        try gcode.Stop.check(stop, k);
        t += switch (p.kind[k]) {
            .dwell => @max(0, p.amount[k]),
            .retract => if (len[k] == 0) @abs(p.amount[k]) / @max(cruise(p, k), 1) else 0,
            else => trapezoid(len[k], @sqrt(v2[k]), @sqrt(v2[k + 1]), cruise(p, k), p.accel[k]),
        };
        out[k] = t;
    }
    return out;
}

fn cruise(p: gcode.Program, i: usize) f64 {
    return @max(@as(f64, p.feed[i]), 0.1);
}

/// The time to go `l` mm starting at `v0`, ending at `v1`, cruising at
/// no more than `vc`, at acceleration `acc`.
fn trapezoid(l: f64, v0: f64, v1: f64, vc_: f64, acc_: f32) f64 {
    if (l <= 0) return 0;
    const acc: f64 = @max(acc_, 1);
    const vc = @max(vc_, @max(v0, v1));
    const da = (vc * vc - v0 * v0) / (2 * acc);
    const dd = (vc * vc - v1 * v1) / (2 * acc);
    if (da + dd <= l) return (vc - v0) / acc + (vc - v1) / acc + (l - da - dd) / vc;
    const vp = @sqrt(@max(0, (2 * acc * l + v0 * v0 + v1 * v1) / 2));
    return (vp - v0) / acc + (vp - v1) / acc;
}

/// The move under time `t` (seconds), and how far along it (0 to 1, by
/// time): the last move and 1 past the end.
pub const At = struct { move: usize, along: f64 };

pub fn at(ends: []const f64, t: f64) At {
    if (ends.len == 0) return .{ .move = 0, .along = 0 };
    var lo: usize = 0;
    var hi: usize = ends.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (ends[mid] < t) lo = mid + 1 else hi = mid;
    }
    if (lo >= ends.len) return .{ .move = ends.len - 1, .along = 1 };
    const start = if (lo == 0) 0 else ends[lo - 1];
    const span = ends[lo] - start;
    return .{ .move = lo, .along = if (span > 0) std.math.clamp((t - start) / span, 0, 1) else 1 };
}

test "a straight line long enough to cruise takes its distance over feed, plus ramps" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var d: gcode.Diag = .{};
    const p = try gcode.read(arena.allocator(), "M204 S1000\nG1 X100 F6000\n", .{}, &d);
    const t = try times(arena.allocator(), p, null);
    // 100 mm at 100 mm/s, 1000 mm/s²: 0.1 s up and down (5 mm each),
    // 90 mm cruising: 0.9 s; 1.1 s in all.
    try std.testing.expectApproxEqAbs(@as(f64, 1.1), t[0], 1e-9);
    // A square: corners slow it, so it takes longer than its sides alone.
    const sq = try gcode.read(arena.allocator(), "M204 S1000\nG1 X100 F6000\nG1 Y100\nG1 X0\nG1 Y0\n", .{}, &d);
    const ts = try times(arena.allocator(), sq, null);
    try std.testing.expect(ts[3] > 4.0 and ts[3] < 4 * 1.1 + 1e-9);
    // Klipper's corners at 5 mm/s.
    const k = try gcode.read(arena.allocator(), ";FLAVOR:Klipper\nSET_VELOCITY_LIMIT ACCEL=1000\nG1 X100 F6000\nG1 Y100\n", .{}, &d);
    const tk = try times(arena.allocator(), k, null);
    try std.testing.expect(tk[1] > 2.0);
    const w = at(ts, ts[0] + (ts[1] - ts[0]) / 2);
    try std.testing.expectEqual(@as(usize, 1), w.move);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), w.along, 1e-9);
}
