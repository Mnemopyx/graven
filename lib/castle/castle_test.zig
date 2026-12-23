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
    .grow = undefined,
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
        const x = try t.add(gpa, .{ .input = .{ .k = 0 } });
        const y = try t.add(gpa, .{ .num = k });
        try t.finish(try t.add(gpa, .{ .binary = .{ .op = .mul, .x = x, .y = y } }));
        id.* = try l.add(&t);
    }
    try std.testing.expectEqual(ids[0], ids[1]);
    try std.testing.expect(ids[0] != ids[2]);
    try l.load();
    try std.testing.expectEqual(null, l.frame(ids[0], undefined));
}

test "a length and an angle never add up" {
    const gpa = std.testing.allocator;
    var t: castle.Tree = .{};
    defer t.deinit(gpa);
    const x = try t.add(gpa, .{ .len = 5 });
    const y = try t.add(gpa, .{ .ang = 5 });
    const z = try t.add(gpa, .{ .binary = .{ .op = .add, .x = x, .y = y } });
    try std.testing.expectEqual(.invalid, t.typeOf(z));
    // Nor does what is made of it, but an array holds it as an error.
    const n = try t.add(gpa, .{ .unary = .{ .op = .neg, .x = z } });
    try std.testing.expectEqual(.invalid, t.typeOf(n));
    const r = try t.add(gpa, .{ .range = 0 });
    try std.testing.expectEqual(.array, t.typeOf(try t.add(gpa, .{ .binary = .{ .op = .mul, .x = r, .y = n } })));
}

test "a tree against the rules is refused, not compiled" {
    const gpa = std.testing.allocator;
    const bad = error.BadTree;
    var t: castle.Tree = .{};
    defer t.deinit(gpa);
    const x = try t.add(gpa, .{ .num = 1 });
    // An operand not there, one used twice, by one node or by two.
    try std.testing.expectError(bad, t.add(gpa, .{ .unary = .{ .op = .neg, .x = @enumFromInt(7) } }));
    try std.testing.expectError(bad, t.add(gpa, .{ .binary = .{ .op = .add, .x = x, .y = x } }));
    try std.testing.expectError(bad, t.reduce(gpa, .sum, &.{ x, x }));
    const neg = try t.add(gpa, .{ .unary = .{ .op = .neg, .x = x } });
    try std.testing.expectError(bad, t.add(gpa, .{ .unary = .{ .op = .abs, .x = x } }));
    // A range's cells outside a reduction; a reduction of nothing.
    const cells = try t.add(gpa, .{ .cells = 3 });
    try std.testing.expectEqual(4, t.inputs);
    try std.testing.expectError(bad, t.add(gpa, .{ .unary = .{ .op = .neg, .x = cells } }));
    try std.testing.expectError(bad, t.reduce(gpa, .sum, &.{}));
    try std.testing.expectError(bad, t.add(gpa, .{ .lookup = .{ .kind = .offset, .base = 0, .a = neg } }));
    try std.testing.expectError(error.TooLarge, t.add(gpa, .{ .input = .{ .k = castle.tree.max_inputs } }));
    // A whole that is part of something else, or none; then not finished
    // twice, nor added to.
    var l: castle.Library = try .init(gpa, none);
    defer l.deinit();
    try std.testing.expectError(bad, t.finish(x));
    try std.testing.expectError(bad, t.finish(cells));
    try std.testing.expectError(bad, l.add(&t));
    const sum = try t.reduce(gpa, .sum, &.{ neg, cells });
    try t.finish(sum);
    try std.testing.expectError(bad, t.finish(sum));
    try std.testing.expectError(bad, t.add(gpa, .{ .num = 1 }));
    _ = try l.add(&t);
}

test "the deepest tree there may be compiles" {
    const gpa = std.testing.allocator;
    var t: castle.Tree = .{};
    defer t.deinit(gpa);
    var x = try t.add(gpa, .{ .input = .{ .k = 0 } });
    for (1..castle.tree.max_depth) |_| x = try t.add(gpa, .{ .unary = .{ .op = .neg, .x = x } });
    try std.testing.expectError(error.TooLarge, t.add(gpa, .{ .unary = .{ .op = .neg, .x = x } }));
    try t.finish(x);
    var l: castle.Library = try .init(gpa, none);
    defer l.deinit();
    _ = try l.add(&t);
    try l.load();
}
