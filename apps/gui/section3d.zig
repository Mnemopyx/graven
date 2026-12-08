//! Cut planes in a 3D view (the owner, 2026-12-08: "establish cut planes
//! where the 2D cut profile may be displayed in an inset"). A plane square
//! to one axis cuts the view's mesh; where it crosses each triangle is a
//! segment, and together they outline the section. The section is drawn
//! flat by filling between its segments row by row (even-odd), so it needs
//! no chaining into loops and shows any number of pieces and holes.
//!
//! From the mesh, so within its tolerance of the exact solids; every 3D
//! view's mesh can be cut the same way, whatever made it.

const std = @import("std");

pub const Axis = enum(u2) {
    x,
    y,
    z,

    /// The section's own across and up: the two other axes, as seen
    /// looking along this one towards its positive end (x: y across, z
    /// up; y: x across, z up; z: x across, y up).
    pub fn plane(a: Axis) [2]usize {
        return switch (a) {
            .x => .{ 1, 2 },
            .y => .{ 0, 2 },
            .z => .{ 0, 1 },
        };
    }

    pub fn name(a: Axis) []const u8 {
        return @tagName(a);
    }
};

/// A view's cut: off, or a plane square to `axis` at `at` (mm).
pub const Cut = struct {
    axis: ?Axis = null,
    at: f64 = 0,
    /// Set the first time it is shown on a mesh (at its middle).
    placed: bool = false,
};

pub const Seg = [2][2]f64;

pub const Section = struct {
    segs: []Seg,
    lo: [2]f64,
    hi: [2]f64,

    pub fn isEmpty(s: Section) bool {
        return s.segs.len == 0;
    }
};

/// Where the plane `axis` = `at` crosses the triangles of a mesh (`skip`:
/// triangles left out, such as a ground plane), in the plane's own
/// coordinates (`Axis.plane`).
pub fn slice(a: std.mem.Allocator, pos: []const [3]f32, tris: []const [3]u32, skip: ?[]const bool, axis: Axis, at: f64) std.mem.Allocator.Error!Section {
    const k: usize = @intFromEnum(axis);
    const uv = axis.plane();
    var out: std.ArrayList(Seg) = .empty;
    var lo: [2]f64 = .{ std.math.inf(f64), std.math.inf(f64) };
    var hi: [2]f64 = .{ -std.math.inf(f64), -std.math.inf(f64) };
    for (tris, 0..) |t, ti| {
        if (skip) |s| if (s[ti]) continue;
        var d: [3]f64 = undefined;
        for (0..3) |i| d[i] = @as(f64, pos[t[i]][k]) - at;
        var pts: [2][2]f64 = undefined;
        var n: usize = 0;
        for (0..3) |i| {
            const j = (i + 1) % 3;
            // Each edge crossing the plane (an end on it counts on the
            // edge leaving it upward only, so a vertex is not met twice).
            if ((d[i] < 0) == (d[j] < 0)) continue;
            const f = d[i] / (d[i] - d[j]);
            const p = pos[t[i]];
            const q = pos[t[j]];
            if (n < 2) pts[n] = .{ p[uv[0]] + f * (q[uv[0]] - p[uv[0]]), p[uv[1]] + f * (q[uv[1]] - p[uv[1]]) };
            n += 1;
        }
        if (n != 2) continue;
        try out.append(a, pts);
        for (pts) |p| for (0..2) |c| {
            lo[c] = @min(lo[c], p[c]);
            hi[c] = @max(hi[c], p[c]);
        };
    }
    return .{ .segs = try out.toOwnedSlice(a), .lo = lo, .hi = hi };
}

/// The spans inside the section along the line v = `v` (across), in
/// order, into `out` (pairs: from, to); even-odd.
pub fn spans(a: std.mem.Allocator, s: Section, v: f64, out: *std.ArrayList([2]f64)) std.mem.Allocator.Error!void {
    var xs: std.ArrayList(f64) = .empty;
    defer xs.deinit(a);
    for (s.segs) |sg| {
        const p = sg[0];
        const q = sg[1];
        if ((p[1] <= v) == (q[1] <= v)) continue;
        const f = (v - p[1]) / (q[1] - p[1]);
        try xs.append(a, p[0] + f * (q[0] - p[0]));
    }
    std.mem.sort(f64, xs.items, {}, std.sort.asc(f64));
    var i: usize = 0;
    while (i + 1 < xs.items.len) : (i += 2) try out.append(a, .{ xs.items[i], xs.items[i + 1] });
}

test "section3d: a cube cut through its middle is a square, filled across" {
    const t = std.testing;
    // A unit cube's twelve triangles.
    const pos = [_][3]f32{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 1, 1, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 }, .{ 1, 0, 1 }, .{ 1, 1, 1 }, .{ 0, 1, 1 } };
    const tris = [_][3]u32{
        .{ 0, 2, 1 }, .{ 0, 3, 2 }, .{ 4, 5, 6 }, .{ 4, 6, 7 },
        .{ 0, 1, 5 }, .{ 0, 5, 4 }, .{ 1, 2, 6 }, .{ 1, 6, 5 },
        .{ 2, 3, 7 }, .{ 2, 7, 6 }, .{ 3, 0, 4 }, .{ 3, 4, 7 },
    };
    const s = try slice(t.allocator, &pos, &tris, null, .y, 0.5);
    defer t.allocator.free(s.segs);
    try t.expectEqual(@as(usize, 8), s.segs.len);
    try t.expectApproxEqAbs(0, s.lo[0], 1e-9);
    try t.expectApproxEqAbs(1, s.hi[1], 1e-9);
    var sp: std.ArrayList([2]f64) = .empty;
    defer sp.deinit(t.allocator);
    try spans(t.allocator, s, 0.3, &sp);
    try t.expectEqual(@as(usize, 1), sp.items.len);
    try t.expectApproxEqAbs(0, sp.items[0][0], 1e-9);
    try t.expectApproxEqAbs(1, sp.items[0][1], 1e-9);
}
