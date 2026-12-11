//! 3MF read: a package's model meshes, as 3D references.

const std = @import("std");
const geom = @import("graven_geom");
const Allocator = std.mem.Allocator;
const Mesh = geom.TriMesh;

pub const Error = Allocator.Error || error{ BadMesh, Unsupported };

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

test "a 3MF Graven writes reads back: its triangles and vertices" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const threemf = @import("write.zig");
    const square: geom.Region = .{ .wires = &.{.{ .segments = &.{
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
