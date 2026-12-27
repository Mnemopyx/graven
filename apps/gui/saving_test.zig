//! Saves and recovery logs written on their lane: what was handed over,
//! whatever is done to the document meanwhile, and never half a file.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const saving = @import("saving.zig");
const log_file = @import("log_file.zig");
const M = layout.model;
const history = layout.history;
const testing = std.testing;
const io = testing.io;

fn noWake() void {}

const who: history.Writer = .{ .id = @splat(7), .device = "test", .tool = "test" };

const Bench = struct {
    m: M.Model,
    h: history.History,
    panel: usize,
    tmp: testing.TmpDir,
    buf: [std.Io.Dir.max_path_bytes]u8 = undefined,
    len: usize = 0,

    fn init(b: *Bench) !void {
        const gpa = testing.allocator;
        b.* = .{ .m = .init(gpa), .h = .init(gpa), .panel = 0, .tmp = testing.tmpDir(.{}) };
        _ = try b.m.startCanvas(.mm);
        b.panel = try b.m.addPanel("Panel", 200, 200);
        try b.h.reset(&b.m);
        b.len = try b.tmp.dir.realPath(io, &b.buf);
    }

    fn deinit(b: *Bench) void {
        b.h.deinit();
        b.m.deinit();
        b.tmp.cleanup();
    }

    fn dir(b: *Bench) []const u8 {
        return b.buf[0..b.len];
    }

    fn art(b: *Bench, name: []const u8) !void {
        _ = try b.h.do(&b.m, .addArt, .{ b.panel, .{ .name = name, .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    }

    fn save(b: *Bench, opened: ?[32]u8, backup: ?[]const u8) !saving.Work {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        return .{ .what = .{ .save = .{
            .meta = .{},
            .views = "",
            .path = try std.fs.path.join(a, &.{ b.dir(), "new", "part.gnf" }),
            .work_folder = try std.fs.path.join(a, &.{ b.dir(), "work" }),
            .opened = opened,
            .backup = if (backup) |n| try std.fs.path.join(a, &.{ b.dir(), n }) else null,
            .doc = try layout.native.Copy.take(testing.allocator, &b.m),
        } }, .arena = arena };
    }

    fn log(b: *Bench) !saving.Work {
        return .{ .arena = .init(testing.allocator), .what = .{ .log = .{
            .history = try b.h.lend(),
            .dir = b.dir(),
            .name = "part.log",
            .path = "/p/part.gnf",
            .base = @splat(3),
            .writer = who,
            .time = 1,
        } } };
    }

    fn read(b: *Bench, name: []const u8) ![]u8 {
        return b.tmp.dir.readFileAlloc(io, name, testing.allocator, .limited(1 << 24));
    }

    /// What the file holds is the document with `n` drawings.
    fn holds(b: *Bench, name: []const u8, n: usize) !void {
        const bytes = try b.read(name);
        defer testing.allocator.free(bytes);
        var o = try history.openFile(testing.allocator, bytes);
        defer o.model.deinit();
        defer o.history.deinit();
        try testing.expectEqual(n, o.model.panels.items[b.panel].content.art.items.len);
    }
};

fn wait(lane: *saving.Lane) !saving.Work.Result {
    while (true) if (lane.takeWithin(std.time.ns_per_s)) |d| return d.result;
}

test "what is saved is the document as it was when asked, and the next save knows it" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: saving.Lane = .init(&host);
    defer lane.deinit();

    try b.art("first");
    b.h.saveBegun();
    _ = try lane.post(try b.save(null, null));
    // Edited while it is saved: that is not saved.
    try b.art("second");
    const one = (try wait(&lane)).save;
    try testing.expectEqual(.saved, one.outcome);
    try testing.expect(b.h.isDirty());
    b.h.saveDone();
    try testing.expect(b.h.isDirty());
    _ = try b.h.undo(&b.m);
    try testing.expect(!b.h.isDirty());
    _ = try b.h.redoStep(&b.m);
    try b.holds("new/part.gnf", 1);

    // Over what the first wrote: nobody else's.
    _ = try lane.post(try b.save(one.base, null));
    const two = (try wait(&lane)).save;
    try testing.expectEqual(.saved, two.outcome);
    try b.holds("new/part.gnf", 2);

    // Written by another since: left as it is, unless told to go over it,
    // and theirs kept.
    try b.tmp.dir.writeFile(io, .{ .sub_path = "new/part.gnf", .data = "theirs" });
    _ = try lane.post(try b.save(two.base, null));
    try testing.expectEqual(.conflict, (try wait(&lane)).save.outcome);
    _ = try lane.post(try b.save(null, "backup.gnf"));
    const over = (try wait(&lane)).save;
    try testing.expectEqual(.saved, over.outcome);
    try testing.expect(over.backed_up);
    const theirs = try b.read("backup.gnf");
    defer testing.allocator.free(theirs);
    try testing.expectEqualStrings("theirs", theirs);
    try b.holds("new/part.gnf", 2);
    // Nothing left staged.
    var pending = try b.tmp.dir.openDir(io, "work/pending", .{ .iterate = true });
    defer pending.close(io);
    var it = pending.iterate();
    try testing.expectEqual(null, try it.next(io));
}

test "a copy saves as the document itself does" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.art("one");
    const direct = try history.archiveBytes(&b.h, &b.m, testing.allocator);
    defer testing.allocator.free(direct);
    var copy: layout.native.Copy = try .take(testing.allocator, &b.m);
    var m = try copy.open();
    defer m.deinit();
    const through = try layout.native.archive.write(testing.allocator, &m, .{}, "");
    defer testing.allocator.free(through);
    try testing.expectEqual(log_file.baseOf(direct), log_file.baseOf(through));
}

test "a log is lent: the history goes on, starts over and ends while it is written" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: saving.Lane = .init(&host);
    defer lane.deinit();
    try b.art("first");
    try b.art("second");
    const want = try history.prepareWrite(&b.h, testing.allocator, who, 1, .autosave);
    defer testing.allocator.free(want);
    const early = try b.log();
    _ = try b.h.undo(&b.m);
    try b.art("third");
    const later = try b.log();
    // Folded away, and started over, under both.
    try b.h.fold(1);
    try b.h.reset(&b.m);
    try b.art("fourth");
    _ = try lane.post(later);
    try testing.expectEqual(.log, try wait(&lane));
    _ = try lane.post(early);
    try testing.expectEqual(.log, try wait(&lane));
    const bytes = try b.read("part.log");
    defer testing.allocator.free(bytes);
    const l = log_file.parse(bytes).?;
    try testing.expectEqualStrings("/p/part.gnf", l.path);
    try testing.expectEqualSlices(u8, want, l.bytes);
    // Its removal comes after what was asked before it.
    _ = try lane.post(try b.log());
    _ = try lane.post(.{ .arena = .init(testing.allocator), .what = .{ .drop = .{ .dir = b.dir(), .name = "part.log" } } });
    try testing.expectEqual(.log, try wait(&lane));
    try testing.expectEqual(.drop, try wait(&lane));
    try testing.expectError(error.FileNotFound, b.tmp.dir.access(io, "part.log", .{}));
}

test "undone past the save, the log still holds the document as it is" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.art("first");
    try b.art("second");
    b.h.markSaved();
    _ = try b.h.undo(&b.m);
    const steps = try history.prepareWrite(&b.h, testing.allocator, who, 1, .autosave);
    defer testing.allocator.free(steps);
    var o = try history.openFile(testing.allocator, steps);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqual(1, o.model.panels.items[b.panel].content.art.items.len);
    try testing.expect(o.unsaved != null);
}

/// A host whose clock stops the job at its `at`th look at it.
const Stopping = struct {
    var at: usize = 0;
    var seen: usize = 0;
    var task: ?*jobs.Task = null;

    fn now(_: std.Io) u64 {
        seen += 1;
        if (seen == at) task.?.stop.store(true, .release);
        return 0;
    }
};

test "a save told to stop writes the whole file or leaves it alone" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.art("first");
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake, .now = Stopping.now };
    defer host.deinit();
    try b.tmp.dir.createDirPath(io, "new");
    var stopped: usize = 0;
    var at: usize = 1;
    while (at < 50) : (at += 1) {
        try b.tmp.dir.writeFile(io, .{ .sub_path = "new/part.gnf", .data = "before" });
        var task: jobs.Task = .{ .host = &host, .job = "saving", .last = 0 };
        Stopping.at = at;
        Stopping.seen = 0;
        Stopping.task = &task;
        var w = try b.save(null, null);
        defer w.deinit();
        if (w.run(&task)) |r| {
            try testing.expectEqual(.saved, r.save.outcome);
            try b.holds("new/part.gnf", 1);
            if (Stopping.seen < at) break;
        } else |err| {
            try testing.expectEqual(error.Canceled, err);
            stopped += 1;
            const is = try b.read("new/part.gnf");
            defer testing.allocator.free(is);
            try testing.expectEqualStrings("before", is);
        }
    }
    try testing.expectEqual(3, stopped);
}

test {
    _ = log_file;
}
