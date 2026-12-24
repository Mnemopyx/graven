//! Compiles files of AssemblyScript with Castle for `compare.mjs`: each
//! argument's module beside it (`.wasm`), or its problems (`.txt`).

const std = @import("std");
const castle = @import("graven_castle");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const cwd = std.Io.Dir.cwd();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args[1..]) |path| {
        const source = try cwd.readFileAlloc(init.io, path, gpa, .unlimited);
        defer gpa.free(source);
        var c = try castle.compile(gpa, source);
        defer c.deinit();
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        for (c.problems) |p| try out.writer.print("{d} {d} {d} {f}\n", .{ @backingInt(p.code), p.start, p.end, p });
        const name = try std.fmt.allocPrint(gpa, "{s}.{s}", .{ path, if (c.wasm != null) "wasm" else "txt" });
        defer gpa.free(name);
        try cwd.writeFile(init.io, .{ .sub_path = name, .data = c.wasm orelse out.written() });
    }
}
