const std = @import("std");
const castle = @import("root.zig");

/// An engine that runs nothing.
const none: castle.Engine = .{ .ctx = undefined, .vt = &.{
    .here = struct {
        fn f(_: *anyopaque) bool {
            return true;
        }
    }.f,
    .load = struct {
        fn f(_: *anyopaque, bytes: []const u8) ?castle.Engine.Module {
            std.testing.expectEqualSlices(u8, "\x00asm\x01\x00\x00\x00", bytes[0..8]) catch unreachable;
            return null;
        }
    }.f,
    .unload = undefined,
    .func = undefined,
    .call = undefined,
} };

test "formulas of the same shape share a function, others do not" {
    const gpa = std.testing.allocator;
    var l: castle.Library = try .init(gpa, none);
    defer l.deinit();
    var ids: [3]castle.Library.Id = undefined;
    for (&ids, [_]f64{ 2, 2, 3 }) |*id, k| {
        var t: castle.Tree = .{};
        defer t.deinit(gpa);
        const x = try t.add(gpa, .{ .input = 0 });
        const y = try t.add(gpa, .{ .num = k });
        t.root = try t.add(gpa, .{ .binary = .{ .op = .mul, .x = x, .y = y } });
        id.* = try l.add(&t);
    }
    try std.testing.expectEqual(ids[0], ids[1]);
    try std.testing.expect(ids[0] != ids[2]);
    try l.load();
    try std.testing.expectEqual(null, l.call(ids[0]));
}

test "a length and an angle never add up" {
    const gpa = std.testing.allocator;
    var t: castle.Tree = .{};
    defer t.deinit(gpa);
    const x = try t.add(gpa, .{ .len = 5 });
    const y = try t.add(gpa, .{ .ang = 5 });
    try std.testing.expectError(error.TypeMismatch, t.add(gpa, .{ .binary = .{ .op = .add, .x = x, .y = y } }));
}
