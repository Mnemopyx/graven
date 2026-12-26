//! The GUI's files are read and written off the event thread, through
//! `apps/gui/files.zig` (Mnemopyx, 2026-12-26: on the common frameworks): a
//! search of its sources, which can be fooled, but not by accident. Run
//! from the repository's root.

const std = @import("std");
const testing = std.testing;

const calls = [_][]const u8{ ".readFileAlloc(", ".writeFile(", ".createFile(", ".createFileAtomic(", ".copyFile(" };

/// How often each file of `apps/gui` still does, and why it may. A number
/// goes down, not up: a new import, export or anything else of a document's
/// is a struct for `files.read` or `files.write`.
const allowed = [_]struct { []const u8, usize, []const u8 }{
    .{ "files.zig", 1, "the way itself" },
    .{ "motd.zig", 2, "in its job; its cache, a few lines, at start" },
    .{ "plan_files.zig", 1, "in its job" },
    .{ "saving.zig", 1, "in its job" },
    .{ "staged_save.zig", 2, "in saves' job; a save that did not finish looked for before its file is opened" },
    .{ "log_file.zig", 1, "in saves' job" },
    .{ "view3d/mesh_jobs.zig", 1, "in its job" },
    .{ "recovery_log.zig", 1, "at start: what runs that ended without closing left" },
    .{ "settings.zig", 2, "a small file of settings" },
    .{ "screen_profile.zig", 2, "a small file, at start or when the screen changes" },
    .{ "iconfile.zig", 2, "icons, at start" },
    .{ "fontwin.zig", 1, "a font file added, small" },
    .{ "wasm_widgets.zig", 1, "installed extensions, at start" },
    .{ "contrast_review.zig", 1, "a developer's tool" },
    .{ "main.zig", 8, "the examples' titles (once), fonts, the glyphs' cache, a 3D reference unpacked, a copy kept before unsaved steps are thrown away, and two developer's dumps" },
};

fn count(text: []const u8) usize {
    var n: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "//")) continue;
        for (calls) |c| n += std.mem.count(u8, line, c);
    }
    return n;
}

test "the GUI reads and writes files through files.zig only" {
    const io = testing.io;
    const gpa = testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(io, "apps/gui", .{ .iterate = true });
    defer dir.close(io);
    var it = try dir.walk(gpa);
    defer it.deinit();
    var bad: usize = 0;
    var files: usize = 0;
    while (try it.next(io)) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.path, ".zig") or std.mem.endsWith(u8, e.path, "_test.zig")) continue;
        files += 1;
        const path = try gpa.dupe(u8, e.path);
        defer gpa.free(path);
        if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
        const text = try dir.readFileAlloc(io, e.path, gpa, .limited(64 << 20));
        defer gpa.free(text);
        const n = count(text);
        const may = for (allowed) |a| {
            if (std.mem.eql(u8, a[0], path)) break a[1];
        } else 0;
        if (n == may) continue;
        if (n > may)
            std.debug.print("apps/gui/{s} reads or writes {d} files itself ({d} allowed): make it a struct for files.read or files.write (apps/gui/files.zig)\n", .{ path, n, may })
        else
            std.debug.print("apps/gui/{s} reads or writes {d} files itself, fewer than the {d} allowed: take the number in lib/jobs/files_test.zig down\n", .{ path, n, may });
        bad += 1;
    }
    try testing.expect(files > 100);
    try testing.expectEqual(0, bad);
}
