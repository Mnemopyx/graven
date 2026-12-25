//! Compiles files of AssemblyScript with Castle for `compare.mjs`: each
//! argument's module beside it (`.wasm`), or its problems (`.txt`). What
//! `1.ts` imports is in the folder `1`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const castle = @import("graven_castle");

const Folder = struct {
    io: std.Io,
    path: []const u8,

    fn read(context: ?*anyopaque, a: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
        const f: *Folder = @ptrCast(@alignCast(context.?));
        const whole = try std.fs.path.join(a, &.{ f.path, path });
        return std.Io.Dir.cwd().readFileAlloc(f.io, whole, a, .unlimited) catch |e| switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const cwd = std.Io.Dir.cwd();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args[1..]) |path| {
        const source = try cwd.readFileAlloc(init.io, path, gpa, .unlimited);
        defer gpa.free(source);
        var folder: Folder = .{ .io = init.io, .path = path[0 .. path.len - ".ts".len] };
        var c = try castle.compile(gpa, source, .{
            .name = "m",
            .reader = .{ .context = &folder, .read = Folder.read },
            .no_assert = !std.mem.startsWith(u8, source, "// asserts"),
        });
        defer c.deinit();
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        for (c.problems) |p| try out.writer.print("{s} {d} {d} {d} {f}\n", .{ p.file, @backingInt(p.at.code), p.at.start, p.at.end, p });
        const name = try std.fmt.allocPrint(gpa, "{s}.{s}", .{ path, if (c.wasm != null) "wasm" else "txt" });
        defer gpa.free(name);
        try cwd.writeFile(init.io, .{ .sub_path = name, .data = c.wasm orelse out.written() });
    }
}
