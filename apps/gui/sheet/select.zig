const std = @import("std");
const layout = @import("graven_layout");
const doc = @import("../doc.zig");
const sheet_style = layout.sheet.style;
const edit = @import("edit.zig");
const links = @import("links.zig");
const view = @import("view.zig");

/// The block selected, in grid cells (A1 = 0, 0; a merged cell its whole
/// block): from the selected cell to the anchor, merges it meets taken
/// in whole.
pub fn sheetBlock(sh: *const layout.model.LegendSheet) ?layout.model.CellMerge {
    const sel = doc.sheet_sel;
    const a = sel.anchor orelse .{ sel.row, sel.col };
    const r0 = @min(a[0], sel.row);
    const c0 = @min(a[1], sel.col);
    var g: layout.model.CellMerge = .{ .row = @intCast(r0), .col = @intCast(c0), .rows = @intCast(@max(a[0], sel.row) - r0 + 1), .cols = @intCast(@max(a[1], sel.col) - c0 + 1) };
    var grew = true;
    while (grew) {
        grew = false;
        var mi = sh.eachMerge();
        while (mi.next()) |o| if (o.meets(g) and !std.meta.eql(o.join(g), g)) {
            g = g.join(o);
            grew = true;
        };
    }
    return g;
}

// The sheets' model, view and controller (the owner, 2026-12-11): this
// view reads a sheet and its style; every edit it makes is a block of
// edits committed through the controller (`layout.sheet.controller`), one
// action and one undo step.

/// The chosen cell or block as a style target, in the grid's counting
/// (row 1 and column A included, as any other cell).
pub fn styleTarget(sh: *const layout.model.LegendSheet) ?sheet_style.Target {
    const g = sheetBlock(sh) orelse return null;
    // A whole column or row chosen: the style's whole column or row.
    const all_rows = g.row == 0 and g.rows >= sheet_max_rows;
    const all_cols = g.col == 0 and g.cols >= sheet_max_cols;
    return .{ .row = g.row, .col = g.col, .rows = if (all_rows) 0 else g.rows, .cols = if (all_cols) 0 else g.cols };
}

/// The selected row's key as the context, so canvas views show it.
pub fn sheetSelectKey(si: usize) void {
    if (doc.sheet_sel.row == 0) return;
    if (links.sheetRowKey(si, doc.sheet_sel.row - 1)) |key| {
        doc.state.context = .{ .tile = key };
        view.sheet_seen_ctx = doc.state.context.key();
    }
}

/// How far a selection may go: a spreadsheet's cells go on past the
/// grid (typing there grows it).
pub const sheet_max_rows: usize = 100_000;

pub const sheet_max_cols: usize = 702;

/// The column a run of Tabs began in: Enter goes back to it.
pub var tab_col: ?usize = null;

/// The selection moved by keys: the view scrolls to show it.
pub var sheet_reveal: bool = false;

/// The last cell holding anything (Ctrl+End), or A1.
pub fn lastUsed(sh: *const layout.model.LegendSheet) [2]usize {
    var r: usize = 0;
    var c: usize = 0;
    var it = sh.eachCell();
    while (it.next()) |e| if (e.cell.text.len > 0) {
        r = @max(r, e.row);
        c = @max(c, e.col);
    };
    return .{ r, c };
}

/// Where Ctrl+arrow goes from `r`, `c` (0 up, 1 down, 2 right, 3 left):
/// along a run of filled cells, its far end; from an end or an empty
/// cell, the next filled one; none, the grid's edge.
fn jumpFrom(sh: *const layout.model.LegendSheet, r: usize, c: usize, dir: i32) [2]usize {
    const dr: i64 = switch (dir) {
        0 => -1,
        1 => 1,
        else => 0,
    };
    const dc: i64 = switch (dir) {
        2 => 1,
        3 => -1,
        else => 0,
    };
    const rows: i64 = @intCast(@max(sh.gridRows(), r + 1));
    const cols: i64 = @intCast(@max(sh.gridCols(), c + 1));
    const filled = struct {
        fn f(s: *const layout.model.LegendSheet, y: i64, x: i64) bool {
            return s.gridCell(@intCast(y), @intCast(x)).len > 0;
        }
    }.f;
    var y: i64 = @intCast(r);
    var x: i64 = @intCast(c);
    const inside = struct {
        fn f(yy: i64, xx: i64, ry: i64, rx: i64) bool {
            return yy >= 0 and xx >= 0 and yy < ry and xx < rx;
        }
    }.f;
    if (!inside(y + dr, x + dc, rows, cols)) return .{ r, c };
    if (filled(sh, y, x) and filled(sh, y + dr, x + dc)) {
        while (inside(y + dr, x + dc, rows, cols) and filled(sh, y + dr, x + dc)) {
            y += dr;
            x += dc;
        }
    } else {
        y += dr;
        x += dc;
        while (inside(y + dr, x + dc, rows, cols) and !filled(sh, y, x)) {
            y += dr;
            x += dc;
        }
    }
    return .{ @intCast(y), @intCast(x) };
}

/// Rows a page holds (Page Up, Page Down), as last drawn.
pub var page_rows: usize = 20;

/// Moves the selected cell (grid row and column, A1 = 0, 0), ending an
/// edit: 0 up, 1 down, 2 right, 3 left, 4 column A, 5 A1, 6 the last
/// cell used, 7 a page up, 8 a page down, 9 Enter (down; after Tabs,
/// back to their first column), 10 Shift+Enter (up), 11 Tab (right),
/// 12 Shift+Tab (left); 20 to 23: Ctrl+arrows (`jumpFrom`). Into a
/// merged cell, its first; out of one, by its far side.
pub fn sheetMove(dir: i32) void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    // Enter on a function's name being typed: the name completed.
    if (dir == 9 and edit.acceptCompletion()) return;
    edit.commitDraft();
    const sh = &doc.state.model.sheets.items[si];
    doc.sheet_sel.anchor = null;
    const sel = &doc.sheet_sel;
    if (dir != 11 and dir != 12 and dir != 9) tab_col = null;
    const d: i32 = switch (dir) {
        9 => 1,
        10 => 0,
        11 => 2,
        12 => 3,
        else => dir,
    };
    if (d < 4) if (sh.mergeAt(sel.row, sel.col)) |g| switch (d) {
        1 => sel.row = g.row + g.rows - 1,
        2 => sel.col = g.col + g.cols - 1,
        else => {},
    };
    switch (d) {
        0 => sel.row -|= 1,
        1 => sel.row = @min(sel.row + 1, sheet_max_rows - 1),
        2 => {
            if (dir == 11 and tab_col == null) tab_col = sel.col;
            sel.col = @min(sel.col + 1, sheet_max_cols - 1);
        },
        3 => sel.col -|= 1,
        4 => sel.col = 0,
        5 => sel.* = .{ .sheet = sel.sheet },
        6 => {
            const l = lastUsed(sh);
            sel.row = l[0];
            sel.col = l[1];
        },
        7 => sel.row -|= page_rows,
        8 => sel.row = @min(sel.row + page_rows, sheet_max_rows - 1),
        20...23 => {
            const to = jumpFrom(sh, sel.row, sel.col, d - 20);
            sel.row = to[0];
            sel.col = to[1];
        },
        else => {},
    }
    if (dir == 9) if (tab_col) |tc| {
        sel.col = tc;
        tab_col = null;
    };
    if (sh.mergeAt(sel.row, sel.col)) |g| {
        sel.row = g.row;
        sel.col = g.col;
    }
    sheet_reveal = true;
    sheetSelectKey(si);
}

/// Grows or shrinks the block selected, the chosen cell staying put and
/// the block's far corner (`anchor`) moving, as in a spreadsheet: a cell
/// up (0), down (1), right (2) or left (3); 4 to 7 as Ctrl+arrows go; 8
/// to column A.
pub fn sheetExtend(dir: i32) void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    edit.commitDraft();
    tab_col = null;
    const sel = &doc.sheet_sel;
    var end = sel.anchor orelse .{ sel.row, sel.col };
    switch (dir) {
        0 => end[0] -|= 1,
        1 => end[0] = @min(end[0] + 1, sheet_max_rows - 1),
        2 => end[1] = @min(end[1] + 1, sheet_max_cols - 1),
        3 => end[1] -|= 1,
        4...7 => end = jumpFrom(&doc.state.model.sheets.items[si], end[0], end[1], dir - 4),
        8 => end[1] = 0,
        else => {},
    }
    sel.anchor = if (end[0] == sel.row and end[1] == sel.col) null else end;
    reveal_end = true;
}

/// The block's far corner moved by keys: the view scrolls to show it.
pub var reveal_end: bool = false;

/// Every cell chosen (Ctrl+A).
pub fn sheetSelectAll() void {
    edit.commitDraft();
    doc.sheet_sel.row = 0;
    doc.sheet_sel.col = 0;
    doc.sheet_sel.anchor = .{ sheet_max_rows - 1, sheet_max_cols - 1 };
}

/// The block chosen, cut to the cells the sheet has (a whole column or
/// row chosen reaches far past them).
pub fn usedBlock(sh: *const layout.model.LegendSheet) ?layout.model.CellMerge {
    const g = sheetBlock(sh) orelse return null;
    if (g.row >= sh.gridRows() or g.col >= sh.gridCols()) return if (g.rows == 1 and g.cols == 1) g else null;
    var n = g;
    n.rows = @intCast(@min(g.rows, sh.gridRows() - g.row));
    n.cols = @intCast(@min(g.cols, sh.gridCols() - g.col));
    return n;
}
