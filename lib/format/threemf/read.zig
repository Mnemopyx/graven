//! 3MF read: a package's model meshes, as 3D references.

const std = @import("std");
const zip = @import("graven_format_zip");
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

/// The first entry of ZIP archive `bytes` whose name ends `suffix`, or null.
fn zipEntry(a: Allocator, bytes: []const u8, suffix: []const u8) Error!?[]const u8 {
    var it = zip.Entries.init(bytes) orelse return error.BadMesh;
    while (it.next()) |e| if (std.mem.endsWith(u8, e.name, suffix)) return zip.view(a, e) catch |err| switch (err) {
        error.Corrupt => error.BadMesh,
        else => |x| x,
    };
    return if (it.complete()) null else error.BadMesh;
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
