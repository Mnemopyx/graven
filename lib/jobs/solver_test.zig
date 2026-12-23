//! A sketch solved on a lane: stopped part way by its cancel, and several
//! sketches at once, each saying only what its own solve found.

const std = @import("std");
const jobs = @import("graven_jobs");
const skl = @import("zparades_sketch");
const testing = std.testing;
const io = testing.io;

fn noWake() void {}

/// A round-rect asked to be `h` high.
const Solve = struct {
    arena: *std.heap.ArenaAllocator,
    h: f64,
    /// Goes on solving until it is stopped.
    forever: bool = false,
    began: *std.Io.Semaphore,

    pub const name = "solve";
    pub const order: jobs.Order = .all;
    pub const Result = struct { no_room: bool, solved: bool };

    pub fn run(w: *Solve, t: *jobs.Task) !Result {
        const a = w.arena.allocator();
        var s = try skl.Sketch.init(a);
        s.stop = .{ .ctx = t, .asked = jobs.Task.hook };
        const id = try skl.library.addRoundRect(&s, a, .corners, .{ .x0 = 0, .y0 = 0, .x1 = 40, .y1 = 30 }, 6, false);
        _ = try s.solve(a);
        const first = (try skl.library.object(&s, id)).geometry.items[0];
        const R = skl.library.RoundRect;
        const c: skl.ConstraintId = @intCast(s.constraints.items.len);
        _ = try s.addConstraint(a, .{ .kind = .{ .line_distance = .{ .p = .{ .geom = first + R.top, .role = .start }, .line = first + R.bottom, .value = 20 } } });
        w.began.post(io);
        var i: usize = 0;
        while (w.forever or i < 20) : (i += 1) {
            try s.setValue(c, 20 + @as(f64, @floatFromInt(i % 7)));
            _ = try s.solve(a);
        }
        try s.setValue(c, w.h);
        const res = try s.solve(a);
        return .{ .no_room = s.last.no_room, .solved = res.solved };
    }
    pub fn deinit(w: *Solve) void {
        w.arena.deinit();
        testing.allocator.destroy(w.arena);
    }
    pub fn drop(_: *Result) void {}

    fn make(h: f64, forever: bool, began: *std.Io.Semaphore) !Solve {
        const ar = try testing.allocator.create(std.heap.ArenaAllocator);
        ar.* = .init(std.heap.page_allocator);
        return .{ .arena = ar, .h = h, .forever = forever, .began = began };
    }
};

test "a sketch's solve stops when its job is cancelled" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var began: std.Io.Semaphore = .{};
    var lane: jobs.Lane(Solve) = .init(&host);
    defer lane.deinit();
    _ = try lane.post(try .make(20, true, &began));
    began.waitUncancelable(io);
    lane.cancel();
    // The next is done, so the last one ended.
    _ = try lane.post(try .make(18, false, &began));
    const d = while (true) {
        if (lane.take()) |d| break d;
        std.Thread.yield() catch {};
    };
    try testing.expect((try d.result).solved);
}

test "sketches solved on several lanes at once each say what their own solve found" {
    var host: jobs.Host = .{ .gpa = testing.allocator, .io = io, .wake = noWake };
    defer host.deinit();
    var began: std.Io.Semaphore = .{};
    var lanes: [4]jobs.Lane(Solve) = undefined;
    for (&lanes) |*l| l.* = .init(&host);
    defer for (&lanes) |*l| l.deinit();
    // Under twice its radius high there is no room: refused.
    for (&lanes, 0..) |*l, i| for (0..3) |_| {
        _ = try l.post(try .make(if (i % 2 == 0) 8 else 18, false, &began));
    };
    for (&lanes, 0..) |*l, i| for (0..3) |_| {
        const d = while (true) {
            if (l.take()) |d| break d;
            std.Thread.yield() catch {};
        };
        const r = try d.result;
        try testing.expectEqual(i % 2 == 0, r.no_room);
        try testing.expectEqual(i % 2 != 0, r.solved);
    };
}
