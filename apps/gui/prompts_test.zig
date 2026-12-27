//! Prompts are drawn by `prompts.zig` only (`Dialog`, `question`, `line`,
//! `ask`): a search of the GUI's sources for windows opened otherwise, which
//! can be fooled, but not by accident. Run from the repository's root.

const std = @import("std");
const testing = std.testing;

/// The files of `apps/gui` that open a window themselves, how many, and why
/// they may. A number goes down, not up: what asks something is a prompt.
const allowed = [_]struct { []const u8, usize, []const u8 }{
    .{ "prompts.zig", 1, "the way itself" },
    .{ "ghost.zig", 1, "panes" },
    .{ "ribbon_pane.zig", 1, "the ribbon's drops" },
    .{ "links_window.zig", 1, "a developer's window, open while other work goes on" },
    .{ "fontwin.zig", 2, "Install and Remove, inside the Fonts window, which is a window of its own" },
    .{ "main.zig", 3, "display correction, screen size and a use case's next steps, open while other work goes on" },
};

test "prompts are drawn by prompts.zig only" {
    const io = testing.io;
    const gpa = testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(io, "apps/gui", .{ .iterate = true });
    defer dir.close(io);
    var it = try dir.walk(gpa);
    defer it.deinit();
    var bad: usize = 0;
    var seen: usize = 0;
    while (try it.next(io)) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.path, ".zig") or std.mem.endsWith(u8, e.path, "_test.zig")) continue;
        seen += 1;
        const path = try gpa.dupe(u8, e.path);
        defer gpa.free(path);
        if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
        const text = try dir.readFileAlloc(io, e.path, gpa, .limited(64 << 20));
        defer gpa.free(text);
        var n: usize = 0;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "//")) continue;
            n += std.mem.count(u8, line, "dvui.floatingWindow(");
        }
        const may = for (allowed) |a| {
            if (std.mem.eql(u8, a[0], path)) break a[1];
        } else 0;
        if (n == may) continue;
        if (n > may)
            std.debug.print("apps/gui/{s} opens {d} windows itself ({d} allowed): what asks something is a prompts.question, a prompts.line or a prompts.Dialog\n", .{ path, n, may })
        else
            std.debug.print("apps/gui/{s} opens {d} windows itself, fewer than the {d} allowed: take the number in apps/gui/prompts_test.zig down\n", .{ path, n, may });
        bad += 1;
    }
    try testing.expect(seen > 100);
    try testing.expectEqual(0, bad);
}
