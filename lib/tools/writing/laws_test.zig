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
        S.text = .{ .m = &b.m, .stops = stops, .seen = seen, .lines = lines };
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

    /// A cell's text six to a line.
    fn lines(_: w.InFlow, _: w.InCell, sts: []w.Stop) void {
        for (sts, 0..) |*s, k| {
            s.segment = k / 6;
            s.along = @floatFromInt(k % 6);
        }
    }

    /// A byte a mm wide, a field a mm above or below what it is on.
    fn seen(_: std.mem.Allocator, _: w.Target, src: []const u8, rows: w.regions.Rows, places: []const w.regions.Place, out: []w.regions.Seen) void {
        for (places, out) |p, *o| {
            var rise: f64 = 0;
            var r = rows.at(p);
            while (r != 0) : (r = rows.list[r].holder) {
                const x = rows.list[r];
                const second = x.kind == .fraction and x.from > x.structure[0] + 6;
                rise += if (second or (x.kind == .scripts and std.mem.lastIndexOfScalar(u8, src[0..x.from], '_') orelse 0 > std.mem.lastIndexOfScalar(u8, src[0..x.from], '^') orelse 0)) -1 else 1;
            }
            o.* = .{ .along = @floatFromInt(p.at), .rise = rise, .line = 0 };
        }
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

test "writing an expression: from region to region" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.act(.equation);
    //                                    0123456789012345678901
    try b.act(.{ .source = .{ .text = "ax^2+\\frac{bc}{d_{e}}", .then = .{ .byte = 1 } } });
    const Way = struct { by: w.Motion, at: u32, inside: bool = false };
    for ([_]Way{
        // Into the exponent, to its end, out past it, and back.
        .{ .by = .char_next, .at = 2 },
        .{ .by = .line_up, .at = 3, .inside = true },
        .{ .by = .char_next, .at = 4, .inside = true },
        .{ .by = .char_next, .at = 4 },
        .{ .by = .char_prev, .at = 4, .inside = true },
        .{ .by = .line_down, .at = 4 },
        .{ .by = .line_start, .at = 0 },
        .{ .by = .line_end, .at = 21 },
        // In the fraction: from its top to its bottom, and a script there.
        .{ .by = .line_up, .at = 13 },
        .{ .by = .line_down, .at = 20 },
        .{ .by = .line_down, .at = 19 },
        .{ .by = .line_up, .at = 20 },
        .{ .by = .line_up, .at = 13 },
        .{ .by = .line_start, .at = 11 },
        .{ .by = .line_start, .at = 0 },
        // Nothing above: it stays.
        .{ .by = .line_up, .at = 0 },
    }, 0..) |x, k| {
        try b.act(.{ .go = .{ .by = x.by } });
        const q = b.hand.caret().expression.?;
        testing.expectEqual(w.regions.Place{ .at = x.at, .inside = x.inside }, w.regions.Place{ .at = q.offset, .inside = q.inside }) catch |err| {
            std.debug.print("step {d}\n", .{k});
            return err;
        };
    }
    // Typed at the end of an exponent with no braces, it is in it.
    try b.act(.{ .byte = .{ .at = 4 } });
    try b.act(.{ .go = .{ .by = .char_prev } });
    try b.act(.{ .type = "n" });
    try testing.expectEqualStrings("ax^{2n}+\\frac{bc}{d_{e}}", b.source());
    try testing.expectEqual(6, b.hand.caret().expression.?.offset);
    // Written before something else, it takes what is typed alone.
    try b.act(.{ .source = .{ .text = "cd", .then = .{ .byte = 1 } } });
    for ([_][]const u8{ "^", "2" }) |t| try b.act(.{ .type = t });
    try testing.expectEqualStrings("c^2d", b.source());
}

test "writing in a table's cell: words, lines and selections as in any text; up and down through its lines, then the cells" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const cells = [_][]const u8{ "one two three", "b", "cde", "d" };
    try b.act(.{ .table = .{ .cols = 2, .cells = &cells, .header = true } });
    const at = struct {
        fn f(x: *Bench, cell: u32, offset: u32) !void {
            const c = x.hand.caret().cell.?;
            try testing.expectEqual([2]u32{ cell, offset }, [2]u32{ c.cell, c.offset });
        }
    }.f;
    try b.act(.{ .byte = .{ .at = 3 } });
    try b.act(.{ .go = .{ .by = .word_next } });
    try at(&b, 0, 4);
    try b.act(.{ .go = .{ .by = .line_down } });
    try at(&b, 0, 10);
    try b.act(.{ .go = .{ .by = .line_down } });
    try at(&b, 0, 13);
    // Out below, in the column it began in, and back.
    try b.act(.{ .go = .{ .by = .line_down } });
    try at(&b, 2, 3);
    try b.act(.{ .go = .{ .by = .line_up } });
    try at(&b, 0, 13);
    try b.act(.{ .go = .{ .by = .line_up } });
    try at(&b, 0, 10);
    try b.act(.{ .go = .{ .by = .word_prev } });
    try b.act(.{ .go = .{ .by = .word_prev, .select = true } });
    try testing.expectEqual([2]u32{ 4, 8 }, b.hand.caret().cell.?.selection().?);
    try b.act(.{ .type = "2 " });
    try testing.expectEqualStrings("one 2 three", w.cell.tableOf(&b.m, b.hand.caret()).?.cells[0]);
    try b.act(.{ .erase = .{ .by = .word_prev } });
    try testing.expectEqualStrings("one three", w.cell.tableOf(&b.m, b.hand.caret()).?.cells[0]);
    try at(&b, 0, 4);
}
