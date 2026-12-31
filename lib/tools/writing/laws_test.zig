//! The rules every tool keeps (docs/tools.md), over text written in a
//! document: what differs is that nothing of it is a trial.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const w = @import("root.zig");
const testing = std.testing;

fn noWake() void {}

/// A track to write in. Its stops are those of a layout with a segment a
/// line, characters one mm wide.
const Bench = struct {
    host: jobs.Host,
    h: layout.history.History,
    m: layout.Model,
    hand: w.Hand(*Bench),
    style: layout.model.StyleId,
    arena: std.heap.ArenaAllocator,

    var shown: *Bench = undefined;

    fn init(b: *Bench) !void {
        const gpa = testing.allocator;
        b.* = .{ .host = .{ .gpa = gpa, .io = testing.io, .wake = noWake }, .h = .init(gpa), .m = .init(gpa), .hand = undefined, .style = undefined, .arena = .init(gpa) };
        shown = b;
        b.style = try b.m.addStyle("Body", .{ .cap_height = 2.5 });
        const p = try b.m.addPanel("Panel", 200, 200);
        _ = try b.m.addTracks(.{ .panel = p }, .{ .name = "T", .origin = .{ .x = 0, .y = 90 }, .style = b.style, .count = 4, .length = 40, .pitch = 6 });
        try b.h.reset(&b.m);
        b.hand = .init(gpa, &b.host);
        b.hand.put(b.view(), .{ .flow = .{ .parent = .{ .panel = 0 }, .region = 0, .index = 0 } });
    }

    fn deinit(b: *Bench) void {
        b.hand.deinit();
        b.m.deinit();
        b.h.deinit();
        b.host.deinit();
        b.arena.deinit();
    }

    fn view(b: *Bench) w.Session.View {
        const S = struct {
            var text: w.Text = undefined;
        };
        S.text = .{ .m = &b.m, .stops = stops };
        return .{ .of = &S.text, .rev = b.m.revision, .conditions = .{ .options = .{ .style = b.style } } };
    }

    fn stops(p: layout.model.Parent, region: usize) []const w.Stop {
        const a = shown.arena.allocator();
        var out: std.ArrayList(w.Stop) = .empty;
        var at: w.Stop = .{ .index = 0, .parent = p };
        for (shown.m.flowItems(p, region), 0..) |it, i| {
            at.index = i;
            at.offset = 0;
            const len: usize = if (it.what == .run) it.what.run.content.len else 1;
            for (0..len) |k| {
                at.offset = @intCast(k);
                out.append(a, at) catch unreachable;
                at.along += 1;
            }
            if (it.breaks()) {
                at.segment += 1;
                at.along = 0;
            }
        }
        out.append(a, .{ .index = shown.m.flowItems(p, region).len, .parent = p, .segment = at.segment, .along = at.along }) catch unreachable;
        layout.caret.mark(out.items, shown.m.flowItems(p, region));
        return out.items;
    }

    pub fn do(b: *Bench, comptime tag: layout.history.Tag, args: layout.history.Args(@tagName(tag)), key: u64) !layout.history.Result(@tagName(tag)) {
        return b.h.doMerged(&b.m, key, tag, args);
    }

    fn act(b: *Bench, a: w.Act) !void {
        try testing.expectEqual(null, b.hand.act(b.view(), a, b));
    }

    fn all(b: *Bench) ![]const u8 {
        const items = b.m.flowItems(.{ .panel = 0 }, 0);
        return b.m.flowText(b.arena.allocator(), .{ .panel = 0 }, 0, .{ .index = 0 }, .{ .index = items.len });
    }

    fn holds(b: *Bench, text: []const u8, steps: usize) !void {
        try testing.expectEqualStrings(text, try b.all());
        try testing.expectEqual(steps, b.h.stepCount());
    }

    fn source(b: *Bench) []const u8 {
        return b.hand.caret().expression.?.source(b.arena.allocator(), &b.m).?;
    }
};

test "writing: each character the document's at once; typing until the caret moves is one step" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    for ([_][]const u8{ "a", "ab", "abc" }, "abc") |so_far, ch| {
        try b.act(.{ .type = &.{ch} });
        try b.holds(so_far, 1);
    }
    // Taken back a character is typing too.
    try b.act(.{ .erase = .{ .by = .char_prev } });
    try b.act(.{ .type = "d" });
    try b.holds("abd", 1);
    // The tool is on still, its caret after what was typed.
    try testing.expectEqual(1, b.hand.session.run.n);
    try b.act(.{ .go = .{ .by = .char_prev } });
    try b.holds("abd", 1);
    try b.act(.{ .type = "c" });
    try b.holds("abcd", 2);
    try testing.expect(try b.h.undo(&b.m));
    try b.holds("abd", 1);
    // Taken away, nothing is written.
    b.hand.put(b.view(), .{});
    try testing.expectEqual(null, b.hand.caret().flow);
    try b.act(.{ .type = "x" });
    try b.holds("abd", 1);
}

test "writing: over a selection, in one step; a paragraph ended over one too" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.act(.{ .type = "one two" });
    try b.act(.{ .go = .{ .by = .word_prev, .select = true } });
    try testing.expectEqual(4, b.hand.caret().flow.?.selection().?[0].offset);
    try b.act(.{ .type = "2" });
    try b.holds("one 2", 2);
    try b.act(.select_all);
    try b.act(.{ .end = .paragraph });
    try b.act(.{ .type = "x" });
    try b.holds("\nx", 4);
    try testing.expect(try b.h.undo(&b.m));
    try testing.expect(try b.h.undo(&b.m));
    try b.holds("one 2", 2);
}

test "writing: up and down keep to the column they began in; two characters changed over" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    for ([_][]const u8{ "abcdef", "gh", "ijklmn" }, 0..) |line, i| {
        if (i > 0) try b.act(.{ .end = .line });
        try b.act(.{ .type = line });
    }
    try b.act(.{ .go = .{ .by = .char_prev } });
    try b.act(.{ .go = .{ .by = .line_up } });
    try testing.expectEqual(5, b.hand.caret().flow.?.column.?);
    try b.act(.{ .go = .{ .by = .line_up } });
    try testing.expectEqual(w.FlowPos{ .index = 0, .offset = 5 }, b.hand.caret().flow.?.pos());
    try b.act(.transpose);
    try b.act(.{ .go = .{ .by = .line_start } });
    try b.act(.{ .erase = .line_end });
    try b.act(.{ .type = "z" });
    try testing.expectEqualStrings("z\ngh\nijklmn", try b.all());
}

test "writing in a table: from cell to cell, a row added past the last and dropped when it is left empty" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const empty: [4][]const u8 = @splat("");
    try b.act(.{ .table = .{ .cols = 2, .cells = &empty, .header = true } });
    const table = struct {
        fn f(x: *Bench) layout.model.FlowTable {
            return w.cell.tableOf(&x.m, x.hand.caret()).?;
        }
    }.f;
    const steps = b.h.stepCount();
    try b.act(.{ .type = "é" });
    try b.act(.{ .type = "1" });
    try b.act(.{ .go = .{ .by = .char_prev } });
    try b.act(.{ .erase = .{ .by = .char_prev } });
    try testing.expectEqualStrings("1", table(&b).cells[0]);
    try testing.expectEqual(steps + 2, b.h.stepCount());
    try b.act(.{ .reshape = .{ .add = true, .column = true } });
    try testing.expectEqual(3, table(&b).cols);
    try testing.expectEqual(1, b.hand.caret().cell.?.cell);
    for (0..5) |_| try b.act(.{ .cell = .next });
    try testing.expectEqual(3, table(&b).rows());
    const kept = b.hand.caret();
    try b.act(.leave_table);
    try testing.expectEqual(null, b.hand.caret().cell);
    try testing.expectEqual(2, w.cell.tableOf(&b.m, kept).?.rows());
}

test "writing an expression: braces paired and passed, objects taken whole, its source the run's at once" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.act(.equation);
    const steps = b.h.stepCount();
    for ([_][]const u8{ "\\frac", "{", "a", "}", "{", "b", "}", "+", "c" }) |t| try b.act(.{ .type = t });
    try testing.expectEqualStrings("\\frac{a}{b}+c", b.source());
    try testing.expectEqual(steps + 1, b.h.stepCount());
    try b.act(.{ .go = .{ .by = .line_start, .select = true } });
    try testing.expectEqual([2]u32{ 0, 13 }, b.hand.caret().expression.?.selection().?);
    try b.act(.{ .byte = .{ .at = 11 } });
    try b.act(.{ .go = .{ .by = .line_start, .select = true } });
    try b.act(.{ .type = "d" });
    try testing.expectEqualStrings("d+c", b.source());
    try b.act(.{ .object = .{ .from = 2, .to = 3 } });
    try b.act(.{ .source = .{ .text = "d+\\sqrt{c}", .then = .{ .object = .{ 2, 10 } } } });
    try testing.expectEqual(10, b.hand.caret().expression.?.head_end.?);
    // Undone from under it, it is no longer there to be written in.
    while (try b.h.undo(&b.m)) {}
    try b.act(.{ .type = "x" });
    try testing.expectEqual(null, b.hand.caret().expression);
}
