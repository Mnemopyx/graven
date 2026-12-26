//! The block chosen moved by its edge: the cells it leaves emptied, those
//! it covers overwritten, references following the content (Excel), what
//! is chosen going with it.

const sheet = @import("root.zig");

pub const tool: sheet.Tool = .{
    .name = "move",
    .next = sheet.asks(&.{
        .{ .kind = .grip, .ask = "" },
        .{ .kind = .goes, .ask = "Let go where it goes. " },
    }),
    .make = make,
    .after = .leave,
    .held = true,
    .example = &.{
        .{ .at = .{ .x = 5, .y = 5 }, .cell = .{ 1, 1 }, .on = .block },
        .{ .at = .{ .x = 90, .y = 60 }, .cell = .{ 5, 2 } },
    },
};

fn make(m: *sheet.Maker, c: sheet.Answers) sheet.Maker.Error!void {
    const g = m.options.block;
    const row = shifted(g.row, c, 0) orelse return m.refuse("There are no cells there. ");
    const col = shifted(g.col, c, 1) orelse return m.refuse("There are no cells there. ");
    m.outline = .{ .row = @intCast(row), .col = @intCast(col), .rows = g.rows, .cols = g.cols };
    if (row == g.row and col == g.col) return;
    try m.edits.move(g.row, g.col, g.rows, g.cols, row, col);
    // (The cell chosen and the far corner are of the block, or in a merge
    // it took in.)
    const s = m.options.chosen;
    m.choose = .{
        .row = shifted(s.row, c, 0) orelse row,
        .col = shifted(s.col, c, 1) orelse col,
        .anchor = if (s.anchor) |a| .{ shifted(a[0], c, 0) orelse row, shifted(a[1], c, 1) orelse col } else null,
    };
}

/// `at`, moved as the pointer went down (0) or across (1); null: past the
/// first row or column.
fn shifted(at: usize, c: sheet.Answers, axis: u1) ?usize {
    const to = at + c[1].cell[axis];
    return if (to < c[0].cell[axis]) null else to - c[0].cell[axis];
}
