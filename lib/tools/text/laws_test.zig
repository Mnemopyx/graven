//! The rules every tool keeps (docs/tools.md), over text typed in a field.

const std = @import("std");
const jobs = @import("graven_jobs");
const text = @import("root.zig");
const testing = std.testing;

fn noWake() void {}

/// A field that takes numbers, holding 5.
const Bench = struct {
    host: jobs.Host,
    s: text.Session,
    held: text.Held = .{ .text = "5" },

    fn init(b: *Bench) void {
        b.* = .{ .host = .{ .gpa = testing.allocator, .io = testing.io, .wake = noWake }, .s = undefined };
        b.s = .init(testing.allocator, &b.host);
        b.s.choose(&text.field);
    }
    fn deinit(b: *Bench) void {
        b.s.deinit();
        b.host.deinit();
    }
    fn view(b: *Bench) text.Session.View {
        return .{ .of = &b.held, .rev = std.hash.Wyhash.hash(0, b.held.text), .conditions = .{ .read = .{ .of = b, .f = number } } };
    }
    fn number(_: *const anyopaque, t: []const u8) ?[]const u8 {
        _ = std.fmt.parseFloat(f64, t) catch return "Not a number. ";
        return null;
    }
    fn typed(b: *Bench, t: []const u8) void {
        b.s.aim(b.view(), .of(t), 0);
        std.debug.assert(b.s.tick(b.view()) == null);
    }
};

test "a field: what is typed is a trial, read the same as when it is accepted; then the next edit is of that" {
    var b: Bench = undefined;
    b.init();
    defer b.deinit();
    b.typed("1");
    b.typed("12");
    try testing.expectEqualStrings("12", b.s.shown.?.text.?);
    try testing.expectEqualStrings("5", b.held.text);
    try testing.expectEqual(null, b.s.answer(b.view(), .of("12")));
    try testing.expectEqualStrings("12", b.s.tick(b.view()).?.made.text.?);
    b.held.text = "12";
    b.s.handedOver(b.view());
    // On still; the same again changes nothing.
    try testing.expect(b.s.run.tool == &text.field);
    try testing.expectEqual(null, b.s.answer(b.view(), .of("12")));
    try testing.expectEqual(null, b.s.tick(b.view()).?.made.text);
}

test "a field: refused while typed and when accepted, for the same reason; escape leaves no trace" {
    var b: Bench = undefined;
    b.init();
    defer b.deinit();
    b.typed("1x");
    try testing.expectEqualStrings("Not a number. ", b.s.wont.?);
    // Other text in the same place, as long.
    b.typed("17");
    try testing.expectEqual(null, b.s.wont);
    b.typed("1x");
    try testing.expectEqual(null, b.s.answer(b.view(), .of("1x")));
    try testing.expectEqualStrings("Not a number. ", b.s.tick(b.view()).?.refused);
    try testing.expect(b.s.run.tool == &text.field);
    b.typed("7");
    try testing.expect(b.s.escape(.deselect));
    try testing.expect(b.s.tick(b.view()) == null);
    try testing.expect(b.s.run.tool == null);
    try testing.expectEqual(null, b.s.shown);
}
