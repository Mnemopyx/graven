//! Packs a Graven extension into its .zip, for the build:
//! `ext-pack <out.zip> <extension.toml> [<entry name> <file>]...`
//! (apps/gui/ext_package.zig: the toml, then the module and each resource
//! under the names its toml gives them). Entries are stored, so
//! Graven reads them straight from the zip's bytes.

const std = @import("std");
const ext_package = @import("ext_package");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3 or (args.len - 3) % 2 != 0) {
        std.debug.print("usage: ext-pack <out.zip> <extension.toml> [<entry name> <file>]...\n", .{});
        std.process.exit(2);
    }
    const cwd = std.Io.Dir.cwd();
    var files: std.ArrayList(ext_package.zip.File) = .empty;
    try files.append(arena, .{ .deflate = false, .name = ext_package.toml_name, .data = try cwd.readFileAlloc(io, args[2], arena, .limited(1 << 20)) });
    var k: usize = 3;
    while (k < args.len) : (k += 2) {
        try files.append(arena, .{ .deflate = false, .name = args[k], .data = try cwd.readFileAlloc(io, args[k + 1], arena, .limited(64 << 20)) });
    }
    const zip = try ext_package.zip.write(gpa, files.items);
    defer gpa.free(zip);
    try cwd.writeFile(io, .{ .sub_path = args[1], .data = zip });
}
