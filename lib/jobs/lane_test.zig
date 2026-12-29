//! Lanes, their jobs stepped by the tests: each waits at a gate, so what
//! overlaps what is chosen, not left to the machine.

const std = @import("std");
const jobs = @import("root.zig");
const testing = std.testing;
const io = testing.io;

fn noWake() void {}

/// Lets one job through at a time, and says when one has come to it.
const Gate = struct {
    arrived: std.Io.Semaphore = .{},
    open: std.Io.Semaphore = .{},
};

fn Job(comptime the_order: jobs.Order) type {
    return struct {
        const Self = @This();
        n: u32,
        gate: *Gate,
        /// Jobs made and results made, not yet let go.
        live: *std.atomic.Value(i32),
        checks: bool = true,

        pub const name = "test job";
        pub const order = the_order;
        pub const Result = struct { n: u32, live: *std.atomic.Value(i32) };

        fn make(n: u32, gate: *Gate, live: *std.atomic.Value(i32)) Self {
            _ = live.fetchAdd(1, .monotonic);
            return .{ .n = n, .gate = gate, .live = live };
        }
        pub fn run(w: *Self, t: *jobs.Task) !Result {
            try t.at("waiting at the gate");
            w.gate.arrived.post(io);
            w.gate.open.waitUncancelable(io);
            if (w.checks) try t.check();
            _ = w.live.fetchAdd(1, .monotonic);
            return .{ .n = w.n, .live = w.live };
        }
        pub fn deinit(w: *Self) void {
            _ = w.live.fetchSub(1, .monotonic);
        }
        pub fn drop(r: *Result) void {
            _ = r.live.fetchSub(1, .monotonic);
        }
    };
}

fn waitTake(lane: anytype) @TypeOf(lane.take().?) {
    while (true) {
        if (lane.take()) |d| return d;
        std.Thread.yield() catch {};
    }
}

test "newest wins: what waits is replaced, what runs is finished and shown" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var gate: Gate = .{};
    var live: std.atomic.Value(i32) = .init(0);
    const J = Job(.newest);
    var lane: jobs.Lane(J) = .init(&host);
    const first = try lane.post(.make(1, &gate, &live));
    gate.arrived.waitUncancelable(io);
    // Posted while it runs, one after another: only the last is done.
    for (2..9) |n| _ = try lane.post(.make(@intCast(n), &gate, &live));
    const last = lane.tickets;
    try testing.expect(lane.busy());
    try testing.expect(lane.take() == null);
    gate.open.post(io);
    var d = waitTake(&lane);
    try testing.expectEqual(first, d.ticket);
    J.drop(&(d.result catch unreachable));
    gate.arrived.waitUncancelable(io);
    gate.open.post(io);
    d = waitTake(&lane);
    try testing.expectEqual(last, d.ticket);
    try testing.expectEqual(8, (try d.result).n);
    J.drop(&(d.result catch unreachable));
    lane.deinit();
    try testing.expectEqual(0, live.load(.monotonic));
}

test "all: each is done, in order" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var gate: Gate = .{};
    var live: std.atomic.Value(i32) = .init(0);
    const J = Job(.all);
    var lane: jobs.Lane(J) = .init(&host);
    for (1..6) |n| _ = try lane.post(.make(@intCast(n), &gate, &live));
    for (0..5) |_| gate.open.post(io);
    for (1..6) |n| {
        var d = waitTake(&lane);
        try testing.expectEqual(n, (try d.result).n);
        J.drop(&(d.result catch unreachable));
    }
    try testing.expect(!lane.busy());
    lane.deinit();
    try testing.expectEqual(0, live.load(.monotonic));
}

test "cancel: the one running stops at its check, nothing is handed over, the next goes on" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var gate: Gate = .{};
    var live: std.atomic.Value(i32) = .init(0);
    const J = Job(.newest);
    var lane: jobs.Lane(J) = .init(&host);
    // One that checks, and one that runs on to its end all the same.
    for ([_]bool{ true, false }) |checks| {
        var w: J = .make(1, &gate, &live);
        w.checks = checks;
        _ = try lane.post(w);
        gate.arrived.waitUncancelable(io);
        _ = try lane.post(.make(2, &gate, &live));
        lane.cancel();
        try testing.expect(!lane.busy());
        try testing.expect(lane.finishing() == null);
        // It holds up the next: that can be said.
        const next = try lane.post(.make(3, &gate, &live));
        const f = lane.finishing().?;
        try testing.expectEqualStrings("test job", f.job);
        try testing.expectEqualStrings("waiting at the gate", f.doing);
        gate.open.post(io);
        gate.arrived.waitUncancelable(io);
        gate.open.post(io);
        var d = waitTake(&lane);
        try testing.expectEqual(next, d.ticket);
        try testing.expectEqual(3, (try d.result).n);
        J.drop(&(d.result catch unreachable));
        try testing.expect(lane.finishing() == null);
    }
    // Ended with one running and one waiting.
    _ = try lane.post(.make(4, &gate, &live));
    gate.arrived.waitUncancelable(io);
    _ = try lane.post(.make(5, &gate, &live));
    // (Told to stop before the gate opens, else the one waiting may start,
    // and wait there for good.)
    lane.cancel();
    gate.open.post(io);
    lane.deinit();
    try testing.expectEqual(0, live.load(.monotonic));
}

test "what cannot check is ended: told to stop, and after its time though its result is wanted" {
    // Goes on until it is ended, as a Wasm module's loop does.
    const Endless = struct {
        ended: *std.Io.Event,
        gate: *Gate,
        ns: u64,

        pub const name = "endless test job";
        pub const order: jobs.Order = .newest;
        pub const Result = void;

        pub fn run(w: *@This(), t: *jobs.Task) !void {
            try t.endedBy(w.ended, end, w.ns);
            defer t.endedByNone();
            w.gate.arrived.post(io);
            w.ended.waitUncancelable(io);
        }
        fn end(ctx: *anyopaque) void {
            const e: *std.Io.Event = @ptrCast(@alignCast(ctx));
            e.set(io);
        }
        pub fn deinit(_: *@This()) void {}
        pub fn drop(_: *Result) void {}
    };
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var gate: Gate = .{};
    var lane: jobs.Lane(Endless) = .init(&host);
    defer lane.deinit();
    var told_to: std.Io.Event = .unset;
    _ = try lane.post(.{ .ended = &told_to, .gate = &gate, .ns = std.math.maxInt(u64) });
    gate.arrived.waitUncancelable(io);
    try testing.expect(!told_to.isSet());
    lane.cancel();
    try testing.expect(told_to.isSet());
    var late: std.Io.Event = .unset;
    const second = try lane.post(.{ .ended = &late, .gate = &gate, .ns = 1 });
    gate.arrived.waitUncancelable(io);
    const d = waitTake(&lane);
    try testing.expectEqual(second, d.ticket);
    try testing.expect(late.isSet());
}

/// The time, as the tests set it.
var clock: std.atomic.Value(u64) = .init(0);
fn told(_: std.Io) u64 {
    return clock.load(.monotonic);
}

test "a drain: longer than a frame between checks is told by name, once" {
    clock.store(0, .monotonic);
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake, .limit_ns = 16, .now = told };
    defer host.deinit();
    var t: jobs.Task = .{ .host = &host, .job = "meshes", .last = 0 };
    // In step: nothing to say.
    for (1..10) |i| {
        clock.store(i * 16, .monotonic);
        try t.check();
    }
    try testing.expect(host.news() == null);
    try t.at("cutting");
    clock.store(200, .monotonic);
    try testing.expect(!jobs.Task.hook(&t));
    const d = host.news().?;
    try testing.expectEqualStrings("meshes", d.job);
    try testing.expectEqualStrings("cutting", d.doing);
    try testing.expectEqual(56, d.worst_ns);
    // Again, no worse: counted, not said.
    clock.store(250, .monotonic);
    try t.check();
    try testing.expect(host.news() == null);
    try testing.expectEqual(2, host.drains.items[0].times);
    // Twice as long: said again.
    clock.store(400, .monotonic);
    try t.check();
    try testing.expectEqual(150, host.news().?.worst_ns);
    t.stop.store(true, .monotonic);
    try testing.expectError(error.Canceled, t.check());
}

test "newest first: each is done, the last posted before those waiting" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var gate: Gate = .{};
    var live: std.atomic.Value(i32) = .init(0);
    const J = Job(.newest_first);
    var lane: jobs.Lane(J) = .init(&host);
    _ = try lane.post(.make(1, &gate, &live));
    gate.arrived.waitUncancelable(io);
    for (2..5) |n| _ = try lane.post(.make(@intCast(n), &gate, &live));
    for ([_]u32{ 1, 4, 3, 2 }) |want| {
        gate.open.post(io);
        const d = waitTake(&lane);
        var r = try d.result;
        try testing.expectEqual(want, r.n);
        J.drop(&r);
    }
    lane.deinit();
    try testing.expectEqual(0, live.load(.monotonic));
}

/// Looks now and then, until told to stop.
const Watcher = struct {
    started: *std.Io.Semaphore,
    pub const name = "watcher";
    pub const Result = void;
    pub fn run(w: *Watcher, t: *jobs.Task) !void {
        w.started.post(io);
        while (true) try t.pause(60 * std.time.ns_per_s);
    }
    pub fn deinit(_: *Watcher) void {}
    pub fn drop(_: *void) void {}
};

test "a pause ends at once when the job is told to stop, and is no drain" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake, .limit_ns = 50 * std.time.ns_per_ms };
    defer host.deinit();
    var started: std.Io.Semaphore = .{};
    var lane: jobs.Lane(Watcher) = .init(&host);
    _ = try lane.post(.{ .started = &started });
    started.waitUncancelable(io);
    const from = host.now(io);
    try io.sleep(.fromMilliseconds(120), .awake);
    lane.deinit();
    try testing.expect(host.now(io) - from < 30 * std.time.ns_per_s);
    try testing.expect(host.news() == null);
}

/// Two that meet: each waits for the other, so they are done only side by
/// side.
const Pair = struct {
    here: *std.Io.Semaphore,
    there: *std.Io.Semaphore,
    pub const name = "pair";
    pub const order: jobs.Order = .all;
    pub const threads = 2;
    pub const Result = void;
    pub fn run(w: *Pair, _: *jobs.Task) !void {
        w.here.post(io);
        w.there.waitUncancelable(io);
    }
    pub fn deinit(_: *Pair) void {}
    pub fn drop(_: *void) void {}
};

test "a lane with threads does as many at a time" {
    if ((std.Thread.getCpuCount() catch 1) < 3) return error.SkipZigTest;
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var a: std.Io.Semaphore = .{};
    var b: std.Io.Semaphore = .{};
    var lane: jobs.Lane(Pair) = .init(&host);
    _ = try lane.post(.{ .here = &a, .there = &b });
    _ = try lane.post(.{ .here = &b, .there = &a });
    for (0..2) |_| try waitTake(&lane).result;
    try testing.expect(!lane.busy());
    lane.deinit();
}

/// Runs `argv` and gives what it said.
const Runs = struct {
    argv: []const []const u8,
    started: *std.Io.Semaphore,

    pub const name = "another program";
    pub const Result = struct { ok: bool, n: usize };

    pub fn run(w: *Runs, t: *jobs.Task) !Result {
        w.started.post(io);
        const r = try t.program(testing.allocator, "waiting for it", w.argv, null);
        defer testing.allocator.free(r.said);
        return .{ .ok = r.ok, .n = r.said.len };
    }

    pub fn deinit(_: *Runs) void {}

    pub fn drop(_: *Result) void {}
};

test "another program is run to its end, or ended when the job is told to stop" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var started: std.Io.Semaphore = .{};
    var lane: jobs.Lane(Runs) = .init(&host);
    for ([_][]const u8{ "echo abc; echo de >&2", "echo abcdef; exit 3" }, [_]bool{ true, false }) |script, ok| {
        _ = try lane.post(.{ .argv = &.{ "/bin/sh", "-c", script }, .started = &started });
        const d = waitTake(&lane);
        try testing.expectEqual(Runs.Result{ .ok = ok, .n = 7 }, try d.result);
        started.waitUncancelable(io);
    }
    // (A minute, were it waited for.)
    const from = std.Io.Clock.awake.now(io);
    _ = try lane.post(.{ .argv = &.{ "/bin/sleep", "60" }, .started = &started });
    started.waitUncancelable(io);
    lane.deinit();
    try testing.expect(from.durationTo(std.Io.Clock.awake.now(io)).toMilliseconds() < 10_000);
}
