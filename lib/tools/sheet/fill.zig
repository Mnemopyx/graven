//! The fill handle dragged from the block chosen, down or right of it:
//! each line of the block carried on, numbers (two or more, no formulas)
//! as a series of the same step, anything else copied over and over,
//! formulas' addresses moved.

const std = @import("std");
const layout = @import("graven_layout");
const sheet = @import("root.zig");
const shiftRefs = layout.sheet.calc.shiftRefs;

pub const tool: sheet.Tool = .{
    .name = "fill",
    .next = sheet.asks(&.{
        .{ .kind = .grip, .ask = "" },
        .{ .kind = .goes, .ask = "Let go on the last cell to fill. " },
    }),
    .make = make,
    .after = .leave,
    .held = true,
    .example = &.{
        .{ .at = .{ .x = 5, .y = 30 }, .cell = .{ 2, 1 }, .on = .block },
        .{ .at = .{ .x = 5, .y = 90 }, .cell = .{ 6, 1 } },
    },
};

fn make(m: *sheet.Maker, c: sheet.Answers) sheet.Maker.Error!void {
    const g = m.options.block;
    const to = c[1].cell;
    const down = to[0] >= g.row + g.rows;
    const right = !down and to[1] >= g.col + g.cols;
    m.outline = g;
    if (!down and !right) return;
    const n: usize = if (down) g.rows else g.cols;
    const lines: usize = if (down) g.cols else g.rows;
    const end = if (down) to[0] + 1 - g.row else to[1] + 1 - g.col;
    if (down) m.outline.?.rows = @intCast(end) else m.outline.?.cols = @intCast(end);
    m.choose = .{ .row = g.row, .col = g.col, .anchor = if (down) .{ to[0], g.col + g.cols - 1 } else .{ g.row + g.rows - 1, to[1] } };
    if (!m.final) return;
    for (0..lines) |li| {
        const step = series(m, g, down, li, n);
        for (n..end) |k| {
            const p = at(g, down, li, k);
            if (step) |s| {
                const v = s.last + s.by * @as(f64, @floatFromInt(k - n + 1));
                try m.edits.setCell(p[0], p[1], try std.fmt.allocPrint(m.a, "{d}", .{@round(v * 1e9) / 1e9}));
            } else {
                const src = at(g, down, li, k % n);
                const t = try shiftRefs(m.a, m.sheet.gridCell(src[0], src[1]), away(src[0], p[0]), away(src[1], p[1]));
                try m.edits.setCell(p[0], p[1], t);
            }
        }
    }
}

/// Cell `k` along line `line` of block `g`.
fn at(g: sheet.Block, down: bool, line: usize, k: usize) sheet.Cell {
    return if (down) .{ g.row + k, g.col + line } else .{ g.row + line, g.col + k };
}

fn away(from: usize, to: usize) i64 {
    return @as(i64, @intCast(to)) - @as(i64, @intCast(from));
}

/// The step of the numbers along `line`, and the last; null: no series.
fn series(m: *const sheet.Maker, g: sheet.Block, down: bool, line: usize, n: usize) ?struct { last: f64, by: f64 } {
    if (n < 2 or n > 64) return null;
    var first: f64 = 0;
    var last: f64 = 0;
    for (0..n) |k| {
        const p = at(g, down, line, k);
        last = std.fmt.parseFloat(f64, std.mem.trim(u8, m.sheet.gridCell(p[0], p[1]), " ")) catch return null;
        if (k == 0) first = last;
    }
    return .{ .last = last, .by = (last - first) / @as(f64, @floatFromInt(n - 1)) };
}
