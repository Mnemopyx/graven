//! What there is to see in a program beside its path (Mnemopyx, 2026-12-28,
//! "color by speed, width or time"): how long each feature and each layer
//! takes, and how its moves' speeds, widths and powers range.

const std = @import("std");
const Allocator = std.mem.Allocator;
const gcode = @import("root.zig");
const Feature = gcode.Feature;

/// What a program's moves may be coloured by.
pub const By = enum {
    feature,
    speed,
    width,
    layer_time,
    power,

    pub fn label(b: By) []const u8 {
        return switch (b) {
            .feature => "Feature",
            .speed => "Speed",
            .width => "Line width",
            .layer_time => "Layer time",
            .power => "Power",
        };
    }

    pub fn unit(b: By) []const u8 {
        return switch (b) {
            .feature => "",
            .speed => "mm/s",
            .width => "mm",
            .layer_time => "s",
            .power => "%",
        };
    }

    /// What a dialect's programs are worth colouring by, its usual first.
    pub fn of(d: gcode.Dialect) []const By {
        return if (d.additive()) &.{ .feature, .speed, .width, .layer_time } else &.{ .power, .speed };
    }
};

pub const Measures = struct {
    /// Seconds spent laying each feature.
    feature: [std.enums.values(Feature).len]f64 = @splat(0),
    /// Seconds spent going from place to place.
    travel: f64 = 0,
    /// Seconds each layer takes, all its moves.
    layer: []const f32 = &.{},
    /// The least and most of what is measured, over what is laid or burnt.
    range: std.EnumArray(By, [2]f32) = .initFill(.{ 0, 0 }),

    pub fn of(a: Allocator, p: gcode.Program, ends: []const f64, stop: ?gcode.Stop) (Allocator.Error || error{Canceled})!Measures {
        var m: Measures = .{};
        const layer = try a.alloc(f32, p.layers.len);
        @memset(layer, 0);
        m.layer = layer;
        for (0..p.count()) |k| {
            try gcode.Stop.check(stop, k);
            const s = ends[k] - (if (k > 0) ends[k - 1] else 0);
            if (p.layer[k] < layer.len) layer[p.layer[k]] += @floatCast(s);
            switch (p.kind[k]) {
                .extrude => m.feature[@backingInt(p.feature[k])] += s,
                .travel => m.travel += s,
                else => {},
            }
        }
        var any = false;
        for (0..p.count()) |k| {
            if (!made(p, k)) continue;
            for (std.enums.values(By)) |b| {
                const v = m.value(p, k, b);
                const r = m.range.getPtr(b);
                r.* = if (any) .{ @min(r[0], v), @max(r[1], v) } else .{ v, v };
            }
            any = true;
        }
        return m;
    }

    /// Move `k` of `p` measured by `b`.
    pub fn value(m: Measures, p: gcode.Program, k: usize, b: By) f32 {
        return switch (b) {
            .feature => 0,
            .speed => p.feed[k],
            .width => p.width[k],
            .layer_time => if (p.layer[k] < m.layer.len) m.layer[p.layer[k]] else 0,
            .power => 100 * p.amount[k],
        };
    }

    /// Where value `v` of `b` is in its range, 0 to 1.
    pub fn part(m: Measures, b: By, v: f32) f32 {
        const r = m.range.get(b);
        if (!(r[1] - r[0] > 1e-3 * @abs(r[1]))) return 0.5;
        return std.math.clamp((v - r[0]) / (r[1] - r[0]), 0, 1);
    }
};

/// Whether move `k` leaves something: lays a bead or burns.
pub fn made(p: gcode.Program, k: usize) bool {
    return p.kind[k] == .extrude or p.kind[k] == .burn;
}

/// How high move `k`'s bead is: its layer's height over the one before.
pub fn beadHeight(p: gcode.Program, k: usize) f32 {
    const l = p.layer[k];
    if (l >= p.layers.len) return 0.2;
    const below: f32 = if (l > 0) p.layers[l - 1] else 0;
    const h = p.layers[l] - below;
    return if (h > 0.01 and h < 2) h else 0.2;
}

test "a program's measures: seconds by feature and layer, and its ranges" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d: gcode.Diag = .{};
    const p = try gcode.read(a,
        \\M83
        \\G1 Z0.2 F600
        \\;TYPE:External perimeter
        \\G1 X100 E4 F3000
        \\;TYPE:Internal infill
        \\G1 Y100 E4 F6000
        \\G1 Z0.5 F600
        \\G1 X0 E4 F6000
    , .{}, &d);
    const ends = try gcode.plan.times(a, p, null);
    const m = try Measures.of(a, p, ends, null);
    try std.testing.expect(m.feature[@backingInt(Feature.outer_wall)] > 2);
    try std.testing.expect(m.feature[@backingInt(Feature.infill)] > 2);
    try std.testing.expectEqual(@as(f32, 50), m.range.get(.speed)[0]);
    try std.testing.expectEqual(@as(f32, 100), m.range.get(.speed)[1]);
    try std.testing.expectEqual(@as(usize, 2), m.layer.len);
    var sum: f64 = 0;
    for (m.layer) |s| sum += s;
    try std.testing.expectApproxEqAbs(ends[ends.len - 1], sum, 1e-3);
    try std.testing.expectEqual(@as(f32, 0.5), m.part(.speed, 75));
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), beadHeight(p, p.count() - 1), 1e-5);
}
