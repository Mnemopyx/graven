//! Triangle meshes as files hold them (STL, 3MF: `lib/format`).

const std = @import("std");

/// Triangles: positions and each triangle's corners (outside wound
/// counter-clockwise, as the files have them).
pub const Mesh = struct {
    pos: []const [3]f32 = &.{},
    tris: []const [3]u32 = &.{},

    /// Its bounds: least and greatest corner.
    pub fn bounds(m: Mesh) struct { lo: [3]f32, hi: [3]f32 } {
        var lo: [3]f32 = .{ std.math.inf(f32), std.math.inf(f32), std.math.inf(f32) };
        var hi: [3]f32 = .{ -std.math.inf(f32), -std.math.inf(f32), -std.math.inf(f32) };
        for (m.pos) |p| for (0..3) |k| {
            lo[k] = @min(lo[k], p[k]);
            hi[k] = @max(hi[k], p[k]);
        };
        return .{ .lo = lo, .hi = hi };
    }
};
