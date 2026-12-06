//! Mesh files read as 3D references (plan 9, the owner 2026-12-06: STL and
//! 3MF as well as STEP, read-only): the triangles of an STL (binary or
//! ASCII) or of a 3MF package's model, in the file's own axes and units.
//! Nothing here edits a mesh: it is shown, placed and printed as it is.

const std = @import("std");
const Allocator = std.mem.Allocator;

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

pub const Error = Allocator.Error || error{ BadMesh, Unsupported };

/// Which kind of mesh file `path` names, by its extension; null for any
/// other (STEP, read through OCCT).
pub const Kind = enum { stl, threemf };
pub fn kindOf(path: []const u8) ?Kind {
    const ext = std.fs.path.extension(path);
    if (std.ascii.eqlIgnoreCase(ext, ".stl")) return .stl;
    if (std.ascii.eqlIgnoreCase(ext, ".3mf")) return .threemf;
    return null;
}

/// The mesh in `bytes`, a file of kind `kind`.
pub fn read(a: Allocator, kind: Kind, bytes: []const u8) Error!Mesh {
    return switch (kind) {
        .stl => readStl(a, bytes),
        .threemf => read3mf(a, bytes),
    };
}

/// An STL file: binary (an 80-byte header, a count, 50 bytes a triangle)
/// when its length says so, else ASCII ("vertex x y z" lines).
pub fn readStl(a: Allocator, bytes: []const u8) Error!Mesh {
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

/// A 3MF package: its model part's meshes, every object's in one (their
/// build transforms are not applied yet).
pub fn read3mf(a: Allocator, bytes: []const u8) Error!Mesh {
    const xml = try zipEntry(a, bytes, ".model") orelse return error.BadMesh;
    var pos: std.ArrayList([3]f32) = .empty;
    var tris: std.ArrayList([3]u32) = .empty;
    var base: u32 = 0;
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, xml, i, '<')) |lt| {
        const gt = std.mem.indexOfScalarPos(u8, xml, lt, '>') orelse break;
        const tag = xml[lt + 1 .. gt];
        i = gt + 1;
        if (std.mem.startsWith(u8, tag, "mesh")) {
            base = @intCast(pos.items.len);
        } else if (std.mem.startsWith(u8, tag, "vertex ")) {
            try pos.append(a, .{ try attrFloat(tag, "x"), try attrFloat(tag, "y"), try attrFloat(tag, "z") });
        } else if (std.mem.startsWith(u8, tag, "triangle ")) {
            try tris.append(a, .{ base + try attrInt(tag, "v1"), base + try attrInt(tag, "v2"), base + try attrInt(tag, "v3") });
        }
    }
    if (tris.items.len == 0) return error.BadMesh;
    for (tris.items) |t| for (t) |v| if (v >= pos.items.len) return error.BadMesh;
    return .{ .pos = pos.items, .tris = tris.items };
}

fn attr(tag: []const u8, name: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, tag, i, name)) |k| {
        i = k + 1;
        if (k == 0 or tag[k - 1] != ' ') continue;
        var j = k + name.len;
        while (j < tag.len and tag[j] == ' ') j += 1;
        if (j >= tag.len or tag[j] != '=') continue;
        j += 1;
        while (j < tag.len and tag[j] == ' ') j += 1;
        if (j >= tag.len or (tag[j] != '"' and tag[j] != '\'')) continue;
        const q = tag[j];
        const end = std.mem.indexOfScalarPos(u8, tag, j + 1, q) orelse return null;
        return tag[j + 1 .. end];
    }
    return null;
}

fn attrFloat(tag: []const u8, name: []const u8) Error!f32 {
    return std.fmt.parseFloat(f32, attr(tag, name) orelse return error.BadMesh) catch error.BadMesh;
}

fn attrInt(tag: []const u8, name: []const u8) Error!u32 {
    return std.fmt.parseInt(u32, attr(tag, name) orelse return error.BadMesh, 10) catch error.BadMesh;
}

/// The first entry of ZIP archive `bytes` whose name ends `suffix`
/// (stored or deflated), or null.
fn zipEntry(a: Allocator, bytes: []const u8, suffix: []const u8) Error!?[]const u8 {
    // The end of central directory record, searched back from the end.
    if (bytes.len < 22) return error.BadMesh;
    var e: usize = bytes.len - 22;
    while (true) : (e -= 1) {
        if (std.mem.readInt(u32, bytes[e..][0..4], .little) == 0x06054b50) break;
        if (e == 0) return error.BadMesh;
    }
    const count = std.mem.readInt(u16, bytes[e + 10 ..][0..2], .little);
    var at: usize = std.mem.readInt(u32, bytes[e + 16 ..][0..4], .little);
    for (0..count) |_| {
        if (at + 46 > bytes.len or std.mem.readInt(u32, bytes[at..][0..4], .little) != 0x02014b50) return error.BadMesh;
        const method = std.mem.readInt(u16, bytes[at + 10 ..][0..2], .little);
        const csize = std.mem.readInt(u32, bytes[at + 20 ..][0..4], .little);
        const usize_ = std.mem.readInt(u32, bytes[at + 24 ..][0..4], .little);
        const nlen = std.mem.readInt(u16, bytes[at + 28 ..][0..2], .little);
        const xlen = std.mem.readInt(u16, bytes[at + 30 ..][0..2], .little);
        const clen = std.mem.readInt(u16, bytes[at + 32 ..][0..2], .little);
        const local = std.mem.readInt(u32, bytes[at + 42 ..][0..4], .little);
        if (at + 46 + nlen > bytes.len) return error.BadMesh;
        const name = bytes[at + 46 ..][0..nlen];
        at += 46 + nlen + xlen + clen;
        if (!std.mem.endsWith(u8, name, suffix)) continue;
        if (local + 30 > bytes.len) return error.BadMesh;
        const lnlen = std.mem.readInt(u16, bytes[local + 26 ..][0..2], .little);
        const lxlen = std.mem.readInt(u16, bytes[local + 28 ..][0..2], .little);
        const start = local + 30 + lnlen + lxlen;
        if (start + csize > bytes.len) return error.BadMesh;
        const data = bytes[start..][0..csize];
        switch (method) {
            0 => return data,
            8 => {
                var in: std.Io.Reader = .fixed(data);
                const window = try a.alloc(u8, std.compress.flate.max_window_len);
                var d: std.compress.flate.Decompress = .init(&in, .raw, window);
                var out: std.Io.Writer.Allocating = try .initCapacity(a, usize_);
                _ = d.reader.streamRemaining(&out.writer) catch return error.BadMesh;
                return out.written();
            },
            else => return error.Unsupported,
        }
    }
    return null;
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
    const m = try readStl(a, ascii);
    try testing.expectEqual(1, m.tris.len);
    try testing.expectEqual(10, m.pos[1][0]);
    var bin: [134]u8 = @splat(0);
    std.mem.writeInt(u32, bin[80..84], 1, .little);
    const pts = [_]f32{ 0, 0, 0, 10, 0, 0, 0, 5, 0 };
    for (pts, 0..) |v, k| std.mem.writeInt(u32, bin[96 + 4 * k ..][0..4], @bitCast(v), .little);
    const b = try readStl(a, &bin);
    try testing.expectEqual(1, b.tris.len);
    try testing.expectEqual(5, b.pos[2][1]);
    try testing.expectEqual(10, b.bounds().hi[0]);
}

test "a 3MF Graven writes reads back: its triangles and vertices" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const threemf = @import("threemf.zig");
    const geom = @import("graven_geom");
    const square: geom.Outline = .{ .contours = &.{.{ .segments = &.{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } } },
        .{ .line = .{ .{ .x = 10, .y = 0 }, .{ .x = 10, .y = 10 } } },
        .{ .line = .{ .{ .x = 10, .y = 10 }, .{ .x = 0, .y = 10 } } },
        .{ .line = .{ .{ .x = 0, .y = 10 }, .{ .x = 0, .y = 0 } } },
    } }} };
    const prism = try threemf.prism(a, square, 0, 4, 0.05);
    const pkg = try threemf.package(a, "Cube", &.{.{ .name = "Cube", .colour = "white", .color = .{ .r = 255, .g = 255, .b = 255 }, .mesh = prism }});
    const m = try read3mf(a, pkg);
    try testing.expectEqual(prism.triangles.len, m.tris.len);
    try testing.expectEqual(4, m.bounds().hi[2]);
}
