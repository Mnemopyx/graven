//! Threads are started here and nowhere else (Mnemopyx, 2026-12-23: a
//! toolkit, not one-offs): a search of the sources, which can be fooled,
//! but not by accident. Run from the repository's root.

const std = @import("std");
const testing = std.testing;

const starts = [_][]const u8{ "Thread.spawn(", "io.concurrent(", "io.async(", ".concurrent(io", ".async(io", ".concurrent(dvui.io", ".async(dvui.io" };

fn startsThread(text: []const u8) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "//")) continue;
        for (starts) |s| if (std.mem.indexOf(u8, line, s) != null) return true;
    }
    return false;
}

test "threads are started by lib/jobs only" {
    const io = testing.io;
    const gpa = testing.allocator;
    var bad: usize = 0;
    var files: usize = 0;
    for ([_][]const u8{ "apps", "lib", "bridge" }) |top| {
        var dir = try std.Io.Dir.cwd().openDir(io, top, .{ .iterate = true });
        defer dir.close(io);
        var it = try dir.walk(gpa);
        defer it.deinit();
        while (try it.next(io)) |e| {
            if (e.kind != .file or !std.mem.endsWith(u8, e.path, ".zig") or std.mem.endsWith(u8, e.path, "_test.zig")) continue;
            files += 1;
            const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ top, e.path });
            defer gpa.free(path);
            if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
            if (std.mem.startsWith(u8, path, "lib/jobs/")) continue;
            const text = try dir.readFileAlloc(io, e.path, gpa, .limited(64 << 20));
            defer gpa.free(text);
            if (!startsThread(text)) continue;
            std.debug.print("{s} starts a thread of its own: make it a job on a lane (lib/jobs)\n", .{path});
            bad += 1;
        }
    }
    try testing.expect(files > 100);
    try testing.expectEqual(0, bad);
}
