//! STL: triangle meshes read as 3D references (binary or ASCII), in the
//! file's own axes and units (`graven_format_stl`; lib/format,
//! docs/source-layout.md).

const std = @import("std");
const core = @import("graven_core");
const geom = @import("graven_geom");
const Allocator = std.mem.Allocator;
const Mesh = geom.TriMesh;

pub const info: core.FormatInfo = .{
    .id = "stl",
    .name = "STL mesh",
    .description = "Triangles (binary or ASCII), read as 3D references in their own axes and units; never edited.",
    .extensions = &.{".stl"},
    .media_type = "model/stl",
    .reads = true,
    .writes = false,
};

pub const Error = Allocator.Error || error{BadMesh};

/// An STL file: binary (an 80-byte header, a count, 50 bytes a triangle)
/// when its length says so, else ASCII ("vertex x y z" lines).
pub fn read(a: Allocator, bytes: []const u8) Error!Mesh {
    if (bytes.len >= 84) {
        const n = std.mem.readInt(u32, bytes[80..84], .little);
        if (84 + @as(usize, n) * 50 == bytes.len) {
            const pos = try a.alloc([3]f32, 3 * @as(usize, n));
            const tris = try a.alloc([3]u32, n);
            for (0..n) |i| {
                const rec = bytes[84 + 50 * i ..][0..50];
                for (0..3) |v| {
                    for (0..3) |k| pos[3 * i + v][k] = @bitCast(std.mem.readInt(u32, rec[12 + 12 * v + 4 * k ..][0..4], .little));
                }
                const b: u32 = @intCast(3 * i);
                tris[i] = .{ b, b + 1, b + 2 };
            }
            return .{ .pos = pos, .tris = tris };
        }
    }
    var pos: std.ArrayList([3]f32) = .empty;
    var it = std.mem.tokenizeAny(u8, bytes, " \t\r\n");
    while (it.next()) |tok| {
        if (!std.mem.eql(u8, tok, "vertex")) continue;
        var p: [3]f32 = undefined;
        for (&p) |*c| c.* = std.fmt.parseFloat(f32, it.next() orelse return error.BadMesh) catch return error.BadMesh;
        try pos.append(a, p);
    }
    if (pos.items.len == 0 or pos.items.len % 3 != 0) return error.BadMesh;
    const tris = try a.alloc([3]u32, pos.items.len / 3);
    for (tris, 0..) |*t, i| {
        const b: u32 = @intCast(3 * i);
        t.* = .{ b, b + 1, b + 2 };
    }
    return .{ .pos = pos.items, .tris = tris };
}


const testing = std.testing;

test "an ASCII STL and a binary one: the same triangle" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ascii =
        \\solid t
        \\facet normal 0 0 1
        \\ outer loop
        \\  vertex 0 0 0
        \\  vertex 10 0 0
        \\  vertex 0 5 0
        \\ endloop
        \\endfacet
        \\endsolid t
    ;
    const m = try read(a, ascii);
    try testing.expectEqual(1, m.tris.len);
    try testing.expectEqual(10, m.pos[1][0]);
    var bin: [134]u8 = @splat(0);
    std.mem.writeInt(u32, bin[80..84], 1, .little);
    const pts = [_]f32{ 0, 0, 0, 10, 0, 0, 0, 5, 0 };
    for (pts, 0..) |v, k| std.mem.writeInt(u32, bin[96 + 4 * k ..][0..4], @bitCast(v), .little);
    const b = try read(a, &bin);
    try testing.expectEqual(1, b.tris.len);
    try testing.expectEqual(5, b.pos[2][1]);
    try testing.expectEqual(10, b.bounds().hi[0]);
}
