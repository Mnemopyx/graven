//! What stands round a 3D view's parts and is no part of them: a machine's
//! bed and its grid, the sheet a part is cut from. Flat faces, some seen
//! through, and lines; drawn with the parts on the GPU (`upload`,
//! `gpu.Scene.props`), else on the CPU before them (`draw`).

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const camera3d = @import("camera3d.zig");
const shade3d = @import("shade3d.zig");
const beads = @import("beads.zig");
const v3 = layout.geom.v3;

pub const Props = struct {
    /// (A frame's.)
    a: std.mem.Allocator,
    solid: std.ArrayList(gpu.MeshVertex) = .empty,
    clear: std.ArrayList(gpu.MeshVertex) = .empty,
    lines: std.ArrayList(gpu.EdgeVertex) = .empty,
    lo: [3]f64 = @splat(std.math.inf(f64)),
    hi: [3]f64 = @splat(-std.math.inf(f64)),

    pub fn isEmpty(p: *const Props) bool {
        return p.solid.items.len + p.clear.items.len + p.lines.items.len == 0;
    }

    /// What it covers, mm.
    pub fn box(p: *const Props) ?[2][3]f64 {
        return if (p.hi[0] >= p.lo[0]) .{ p.lo, p.hi } else null;
    }

    fn cover(p: *Props, q: [3]f64) [3]f32 {
        for (0..3) |k| {
            p.lo[k] = @min(p.lo[k], q[k]);
            p.hi[k] = @max(p.hi[k], q[k]);
        }
        return .{ @floatCast(q[0]), @floatCast(q[1]), @floatCast(q[2]) };
    }

    /// The triangle `t`, counter-clockwise seen from outside, in `colour`
    /// (seen through where its opacity says).
    pub fn tri(p: *Props, t: [3][3]f64, colour: dvui.Color) !void {
        const n = v3.unit(v3.cross(v3.sub(t[1], t[0]), v3.sub(t[2], t[0])));
        const c = display.fix(colour);
        const into = if (colour.a == 255) &p.solid else &p.clear;
        for (t) |q| try into.append(p.a, .{ .pos = p.cover(q), .normal = .{ @floatCast(n[0]), @floatCast(n[1]), @floatCast(n[2]) }, .colour = .{ c.r, c.g, c.b, colour.a }, .look = .{ 20, 0, 0, 0 } });
    }

    pub fn quad(p: *Props, q: [4][3]f64, colour: dvui.Color) !void {
        try p.tri(.{ q[0], q[1], q[2] }, colour);
        try p.tri(.{ q[0], q[2], q[3] }, colour);
    }

    pub fn line(p: *Props, from: [3]f64, to: [3]f64, colour: dvui.Color) !void {
        const c = display.fix(colour);
        const p0 = p.cover(from);
        const p1 = p.cover(to);
        for ([6][2]f32{ .{ 0, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ 0, -1 }, .{ 1, 1 }, .{ 0, 1 } }) |corner|
            try p.lines.append(p.a, .{ .p0 = p0, .p1 = p1, .corner = corner, .colour = .{ c.r, c.g, c.b, 255 } });
    }

    /// Ready on the GPU, with what stands there in place of it.
    pub fn upload(p: *Props) bool {
        var h = std.hash.Wyhash.init(p.solid.items.len);
        h.update(std.mem.sliceAsBytes(p.solid.items));
        h.update(std.mem.sliceAsBytes(p.clear.items));
        h.update(std.mem.sliceAsBytes(p.lines.items));
        const from = p.solid.items.len;
        const all = std.mem.concat(p.a, gpu.MeshVertex, &.{ p.solid.items, p.clear.items }) catch return false;
        return gpu.uploadProps(h.final(), all, p.lines.items, from);
    }

    /// Drawn on the CPU, in the order put in.
    pub fn draw(p: *const Props, area: dvui.Rect.Physical, c: camera3d.Cam3d) void {
        const ax = camera3d.camAxes(c);
        const lights = shade3d.lightsFor(camera3d.camAxes(c.unsquashed()));
        for ([_][]const gpu.MeshVertex{ p.solid.items, p.clear.items }) |verts| {
            var from: usize = 0;
            while (from < verts.len) : (from += 6000) {
                const part = verts[from..@min(from + 6000, verts.len)];
                var b = dvui.Triangles.Builder.init(p.a, part.len, part.len) catch return;
                for (part, 0..) |v, k| {
                    var lit = shade3d.shade(.{ .r = v.colour[0], .g = v.colour[1], .b = v.colour[2] }, v3.from32(v.normal), lights, .{ .gloss = 0.08 });
                    lit.a = v.colour[3];
                    b.appendVertex(.{ .pos = beads.screen(v3.from32(v.pos), area, c, ax), .col = .fromColor(lit) });
                    if (k % 3 == 2) b.appendTriangles(&.{ @intCast(k - 2), @intCast(k - 1), @intCast(k) });
                }
                dvui.renderTriangles(b.build_unowned(), null) catch {};
            }
        }
        var k: usize = 0;
        while (k < p.lines.items.len) : (k += 6) {
            const l = p.lines.items[k];
            dvui.Path.stroke(.{ .points = &.{ beads.screen(v3.from32(l.p0), area, c, ax), beads.screen(v3.from32(l.p1), area, c, ax) } }, .{ .thickness = dvui.windowNaturalScale(), .color = .{ .color = .{ .r = l.colour[0], .g = l.colour[1], .b = l.colour[2] } } });
        }
    }
};
