//! The rules every tool keeps (docs/tools.md), over the views' tools: a
//! new one is covered by being listed, from its example.

const std = @import("std");
const jobs = @import("graven_jobs");
const views = @import("root.zig");
const testing = std.testing;

fn noWake() void {}

/// One window of three tabs, 0, 1 and 2; 2 shown.
const Bench = struct {
    host: jobs.Host,
    l: views.Layout,
    s: views.Session,

    fn init(b: *Bench) void {
        b.* = .{ .host = .{ .gpa = testing.allocator, .io = testing.io, .wake = noWake }, .l = .init(.{ .target = 1 }), .s = undefined };
        _ = b.l.addTab(0, .{ .target = 2 }).?;
        _ = b.l.addTab(0, .{ .target = 3 }).?;
        b.s = .init(testing.allocator, &b.host);
    }
    fn deinit(b: *Bench) void {
        b.s.deinit();
        b.host.deinit();
    }
    fn view(b: *Bench) views.Session.View {
        return .{ .of = &b.l, .rev = b.l.mark() };
    }
};

test "every tool of the views: let go at any point, it leaves no trace" {
    for (views.all) |t| for (0..t.example.len) |n| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        var b: Bench = undefined;
        b.init();
        defer b.deinit();
        const was = b.l.mark();
        b.s.choose(t);
        for (t.example[0..n]) |a| try testing.expectEqual(null, b.s.answer(b.view(), a));
        if (n > 0) b.s.aim(b.view(), t.example[n], 0);
        _ = b.s.tick(b.view());
        try testing.expect(b.s.escape(.back));
        try testing.expect(b.s.tick(b.view()) == null);
        try testing.expect(b.s.run.tool == null);
        try testing.expectEqual(was, b.l.mark());
    };
}

test "every tool of the views: what was shown last is what is made" {
    for (views.all) |t| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        var b: Bench = undefined;
        b.init();
        defer b.deinit();
        b.s.choose(t);
        const last = t.example.len - 1;
        for (t.example[0..last]) |a| try testing.expectEqual(null, b.s.answer(b.view(), a));
        b.s.aim(b.view(), t.example[last], 0);
        try testing.expect(b.s.tick(b.view()) == null);
        const shown = b.s.shown.?.action.?;
        try testing.expect(b.s.release(b.view(), t.example[last], 0) == null);
        const x = b.s.tick(b.view()).?.made;
        try testing.expectEqual(shown, x.action.?);
        try testing.expect(b.l.do(x.action.?));
        try testing.expect(b.l.valid());
        b.s.handedOver(b.view());
        try testing.expect(b.s.run.tool == null);
    }
}

test "a tab let go where it is: nothing shown, nothing made; not moved, a click" {
    var b: Bench = undefined;
    b.init();
    defer b.deinit();
    const from: views.Answer = .{ .at = .{ .x = 0, .y = 0 }, .view = 2 };
    // Last and shown already.
    const same: views.Answer = .{ .at = .{ .x = 50, .y = 0 }, .to = .{ .tabs = .{ .of = 0 } } };
    b.s.choose(&views.move);
    try testing.expectEqual(null, b.s.answer(b.view(), from));
    b.s.aim(b.view(), same, 6);
    try testing.expect(b.s.tick(b.view()) == null);
    try testing.expect(b.s.shown == null);
    try testing.expect(b.s.release(b.view(), same, 6) == null);
    try testing.expect(b.s.tick(b.view()).? == .refused);
    try testing.expect(b.s.run.tool == null);
    // Outside every window.
    b.s.choose(&views.move);
    try testing.expectEqual(null, b.s.answer(b.view(), from));
    try testing.expect(b.s.release(b.view(), .{ .at = .{ .x = 50, .y = 0 } }, 6) == null);
    try testing.expect(b.s.tick(b.view()) == null);
    try testing.expect(b.s.run.tool == null);
    // Not moved.
    b.s.choose(&views.move);
    try testing.expectEqual(null, b.s.answer(b.view(), from));
    try testing.expectEqual(2, b.s.release(b.view(), .{ .at = .{ .x = 3, .y = 0 } }, 6).?.view.?);
}
