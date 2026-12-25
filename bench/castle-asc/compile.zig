//! Compiles files of AssemblyScript with Castle for `compare.mjs`: each
//! argument's module beside it (`.wasm`), and it optimized (`.O.wasm`), or
//! its problems (`.txt`). What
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

/// The words of a program's first line: see `compare.mjs`.
const How = struct {
    asserts: bool = false,
    collects: bool = false,
    minimal: bool = false,
    exports: bool = false,

    fn of(source: []const u8) How {
        const end = std.mem.indexOfScalar(u8, source, '\n') orelse return .{};
        if (!std.mem.startsWith(u8, source, "// ")) return .{};
        var how: How = .{};
        var words = std.mem.splitSequence(u8, source["// ".len..end], ", ");
        next: while (words.next()) |word| {
            inline for (comptime std.meta.fieldNames(How)) |name| if (std.mem.eql(u8, word, name)) {
                @field(how, name) = true;
                continue :next;
            };
            return .{};
        }
        return how;
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const cwd = std.Io.Dir.cwd();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args[1..]) |path| {
        const source = try cwd.readFileAlloc(init.io, path, gpa, .unlimited);
        defer gpa.free(source);
        const how: How = .of(source);
        var folder: Folder = .{ .io = init.io, .path = path[0 .. path.len - ".ts".len] };
        for ([_][]const u8{ "", ".O" }) |more| {
            var c = try castle.compile(gpa, source, .{
                .name = "m",
                .reader = .{ .context = &folder, .read = Folder.read },
                .runtime = if (how.collects) .incremental else if (how.minimal) .minimal else .stub,
                .export_runtime = how.exports,
                .no_assert = !how.asserts,
                .optimize = more.len > 0,
            });
            defer c.deinit();
            var out: std.Io.Writer.Allocating = .init(gpa);
            defer out.deinit();
            for (c.problems) |p| try out.writer.print("{s} {d} {d} {d} {f}\n", .{ p.file, @backingInt(p.at.code), p.at.start, p.at.end, p });
            const name = try std.fmt.allocPrint(gpa, "{s}{s}.{s}", .{ path, more, if (c.wasm != null) "wasm" else "txt" });
            defer gpa.free(name);
            try cwd.writeFile(init.io, .{ .sub_path = name, .data = c.wasm orelse out.written() });
            if (c.wasm == null) break;
        }
    }
}
