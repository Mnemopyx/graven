//! The rules every tool keeps (docs/tools.md), over the sheet's tools: a
//! new one is covered by being listed, from its example.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const sheet = @import("root.zig");
const testing = std.testing;

fn noWake() void {}

/// A sheet of numbers, text and a formula; B2:B3 chosen.
const Bench = struct {
    host: jobs.Host,
    h: layout.history.History,
    m: layout.Model,
    s: sheet.Session,
    id: layout.model.ObjectId,
    options: sheet.Options = .{ .chosen = .{ .row = 1, .col = 1, .anchor = .{ 2, 1 } }, .block = .{ .row = 1, .col = 1, .rows = 2 } },

    fn init(b: *Bench) !void {
        const gpa = testing.allocator;
        b.* = .{ .host = .{ .gpa = gpa, .io = testing.io, .wake = noWake }, .h = .init(gpa), .m = .init(gpa), .s = undefined, .id = undefined };
        _ = try b.m.startCanvas(.mm);
        try b.h.reset(&b.m);
        b.id = try b.h.do(&b.m, .addSheetCsv, .{ "Bolts", "name,length,twice\nM3,10,=B2*2\nM4,12,=B3*2\nM5,20,\nM6,30,\n", "" });
        b.s = .init(gpa, &b.host);
    }
    fn deinit(b: *Bench) void {
        b.s.deinit();
        b.m.deinit();
        b.h.deinit();
        b.host.deinit();
    }
    fn of(b: *Bench) *const sheet.Sheet {
        return b.m.sheets.items[b.m.sheetIndex(b.id).?];
    }
    fn view(b: *Bench) sheet.Session.View {
        return .{ .of = b.of(), .rev = b.m.revision, .conditions = .{ .options = b.options } };
    }
    fn saved(b: *Bench) ![]u8 {
        return layout.native.encode(testing.allocator, &b.m);
    }
    /// The answers given, each aimed at first; the last by letting go.
    fn play(b: *Bench, t: *const sheet.Tool, answers: []const sheet.Answer) !void {
        b.s.choose(t);
        for (answers, 0..) |a, i| {
            b.s.aim(b.view(), a, 0);
            try testing.expect(b.s.tick(b.view()) == null);
            if (i == 0) try testing.expectEqual(null, b.s.answer(b.view(), a)) else try testing.expect(b.s.release(b.view(), a, 0) == null);
        }
    }
};

test "every sheet tool: let go at any point, it leaves no trace" {
    for (sheet.all) |t| for (0..t.example.len) |n| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const rev = b.m.revision;
        try b.play(t, t.example[0..n]);
        if (n > 0) b.s.aim(b.view(), t.example[n], 0);
        _ = b.s.tick(b.view());
        try testing.expect(b.s.escape(.back));
        try testing.expect(b.s.tick(b.view()) == null);
        try testing.expect(b.s.run.tool == null);
        try testing.expectEqual(rev, b.m.revision);
    };
}

test "every sheet tool: what was shown last is what is made, in one step, the same undone" {
    for (sheet.all) |t| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const before = try b.saved();
        defer testing.allocator.free(before);
        const steps = b.h.stepCount();
        b.s.choose(t);
        const last = t.example[t.example.len - 1];
        for (t.example[0 .. t.example.len - 1]) |a| try testing.expectEqual(null, b.s.answer(b.view(), a));
        b.s.aim(b.view(), last, 0);
        try testing.expect(b.s.tick(b.view()) == null);
        const shown = b.s.shown.?;
        const choose = shown.choose;
        const outline = shown.outline;
        const size = shown.size;
        try testing.expect(choose != null or outline != null or size != null);
        if (t.held) try testing.expect(b.s.release(b.view(), last, 0) == null) else try testing.expectEqual(null, b.s.answer(b.view(), last));
        var x = b.s.tick(b.view()).?.made;
        defer x.drop();
        try testing.expectEqual(choose, x.choose);
        try testing.expectEqual(outline, x.outline);
        try testing.expectEqual(size, x.size);
        try testing.expectEqual(t.only_chooses, x.edits.len == 0);
        if (x.edits.len > 0) try b.h.do(&b.m, .applySheetBlock, .{ b.id, x.edits });
        b.s.handedOver(b.view());
        try testing.expect(b.s.run.tool == null);
        try testing.expectEqual(steps + @intFromBool(x.edits.len > 0), b.h.stepCount());
        if (x.edits.len == 0) continue;
        try testing.expect(try b.h.undo(&b.m));
        const undone = try b.saved();
        defer testing.allocator.free(undone);
        try testing.expectEqualSlices(u8, before, undone);
    }
}

test "let go where it was pressed, it is a click; a sheet that cannot be written to is not taken hold of" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    b.s.choose(&sheet.move);
    const a = sheet.move.example[0];
    try testing.expectEqual(null, b.s.answer(b.view(), a));
    try testing.expectEqual(a, b.s.release(b.view(), a, 1).?);
    try testing.expect(b.s.tick(b.view()) == null);
    b.m.sheets.items[b.m.sheetIndex(b.id).?].builtin = "css-named-colours";
    try testing.expect(b.of().readOnly());
    for ([_]*const sheet.Tool{ &sheet.move, &sheet.fill, &sheet.size, &sheet.enter }) |t| {
        b.s.choose(t);
        try testing.expect(b.s.answer(b.view(), t.example[0]) != null);
    }
}

test "filling: numbers go on as a series, a formula's addresses move" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    b.options = .{ .chosen = .{ .row = 1, .col = 1, .anchor = .{ 2, 2 } }, .block = .{ .row = 1, .col = 1, .rows = 2, .cols = 2 } };
    try b.play(&sheet.fill, &.{ .{ .at = .{ .x = 0, .y = 0 }, .cell = .{ 2, 2 }, .on = .block }, .{ .at = .{ .x = 0, .y = 50 }, .cell = .{ 4, 2 } } });
    var x = b.s.tick(b.view()).?.made;
    defer x.drop();
    try b.h.do(&b.m, .applySheetBlock, .{ b.id, x.edits });
    b.s.handedOver(b.view());
    try testing.expectEqualStrings("14", b.of().gridCell(3, 1));
    try testing.expectEqualStrings("16", b.of().gridCell(4, 1));
    try testing.expectEqualStrings("=B4*2", b.of().gridCell(3, 2));
    try testing.expectEqualStrings("=B5*2", b.of().gridCell(4, 2));
}

test "typed in a cell: a trial until it is accepted, then one step; what it held already, none" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    b.id = try b.h.do(&b.m, .addWorksheet, .{ "Costs", @as(usize, 3), @as(usize, 5) });
    const cell: sheet.Cell = .{ 3, 2 };
    b.s.choose(&sheet.enter);
    b.s.aim(b.view(), .of(cell, "=B4"), 0);
    b.s.aim(b.view(), .of(cell, "=B4*3"), 0);
    try testing.expect(b.s.tick(b.view()) == null);
    try testing.expectEqualStrings("", b.of().gridCell(3, 2));
    for ([_][]const u8{ "=B4*3", "=B4*3", "50%" }, [_]usize{ 1, 0, 2 }) |typed, edits| {
        b.s.choose(&sheet.enter);
        try testing.expectEqual(null, b.s.answer(b.view(), .of(cell, typed)));
        var x = b.s.tick(b.view()).?.made;
        defer x.drop();
        try testing.expectEqual(edits, x.edits.len);
        if (edits > 0) try b.h.do(&b.m, .applySheetBlock, .{ b.id, x.edits });
        b.s.handedOver(b.view());
    }
    try testing.expectEqualStrings("0.5", b.of().gridCell(3, 2));
    try testing.expectEqual(.percent, b.of().style.format(3, 2).?);
}
