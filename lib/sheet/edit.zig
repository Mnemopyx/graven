//! Edits to one sheet (Mnemopyx, 2026-12-11: edit logic lives with the
//! model, as Blender's kernel and Zed's model crates keep theirs; see
//! docs/source-layout.md): what a block's edits (`block.zig`) do to the
//! sheet itself. What a sheet drives elsewhere in a document (keys'
//! slots, captions, parameters, a renamed row's object) is the
//! document's propagation, not here: the document applies the edits it
//! must see itself (a row's name, a column made from slots) and passes
//! the rest to `apply`.

const std = @import("std");
const model = @import("model.zig");
const block_ = @import("block.zig");
const style_ = @import("style.zig");

const Allocator = std.mem.Allocator;
const Sheet = model.LegendSheet;
const CellMerge = model.CellMerge;
const SheetRow = model.SheetRow;

pub const Error = Allocator.Error || error{ Sealed, NoSuchItem, BadValue };

/// Whether edit `e` is the sheet's alone (`apply` does it whole), or
/// something in a document must see it too (a row's name renames its
/// object; a new column takes its slots' text).
pub fn sheetOnly(e: block_.Edit) bool {
    return switch (e) {
        .cell => |c| c.col > 0 or c.row == 0,
        .insert_column => false,
        else => true,
    };
}

/// Applies `e` (`sheetOnly`) to `sh`, its text and keys copied into `al`
/// (the sheet's). Returns whether the sheet changed.
pub fn apply(sh: *Sheet, al: Allocator, e: block_.Edit) Error!bool {
    if (sh.readOnly()) return error.Sealed;
    switch (e) {
        .cell => |c| {
            if (std.mem.eql(u8, sh.gridCell(c.row, c.col), c.text)) return false;
            try grow(sh, al, c.row, c.col);
            const r = &sh.grid.items[c.row];
            try r.pad(al, sh.columnCount());
            r.cells.items[c.col].text = try al.dupe(u8, c.text);
            return true;
        },
        .style => |s| {
            if (!style_.accepts(s.key, s.value)) return error.BadValue;
            try sh.style.set(al, s.target, try al.dupe(u8, s.key), try al.dupe(u8, s.value));
            return true;
        },
        .merge => |g| return merge(sh, al, g.row, g.col, g.rows, g.cols, g.across),
        .unmerge => |g| return unmerge(sh, g.row, g.col, g.rows, g.cols),
        .insert_row => |r| {
            var row = try SheetRow.of(al, try al.dupe(u8, r.name), &.{});
            try row.pad(al, sh.columnCount());
            const k = @min(r.at, sh.dataRows().len);
            try sh.insertRow(al, k, row);
            return true;
        },
        .remove_row => |r| {
            if (r.row >= sh.dataRows().len) return error.NoSuchItem;
            try sh.removeRow(al, r.row);
            return true;
        },
        .remove_column => |c| {
            if (c.col >= sh.columnCount()) return error.NoSuchItem;
            try sh.removeColumn(al, c.col);
            return true;
        },
        .move => |v| {
            try sh.moveCells(al, v.row, v.col, v.rows, v.cols, v.to_row, v.to_col);
            return true;
        },
        .insert_column => |c| {
            const k = @min(c.at, sh.columnCount());
            try sh.insertColumn(al, k, try al.dupe(u8, c.title), .{ .kind = .general });
            return true;
        },
    }
}

/// The grid grown to hold cell `row`, `col` (A1 = 0, 0): rows added
/// below, empty; columns added at the right, general (a spreadsheet's
/// cells, as Mnemopyx asked 2026-12-11).
pub fn grow(sh: *Sheet, al: Allocator, row: usize, col: usize) Allocator.Error!void {
    try sh.growTo(al, row, col);
}


/// Merges the block from grid `row`, `col` (A1 = 0, 0), `rows` by `cols`
/// into one cell (`across`: each row on its own), the grid grown to hold
/// it; merges it meets join it. A single cell merges nothing.
pub fn merge(sh: *Sheet, al: Allocator, row: usize, col: usize, rows: usize, cols: usize, across: bool) Error!bool {
    const nr: u32 = @intCast(@max(1, rows));
    const nc: u32 = @intCast(@max(1, cols));
    if (nc < 2 and (across or nr < 2)) return false;
    try grow(sh, al, row + nr - 1, col + nc - 1);
    for (0..if (across) nr else 1) |k| {
        var g: CellMerge = .{ .row = @intCast(row + k), .col = @intCast(col), .rows = if (across) 1 else nr, .cols = nc };
        var i: usize = 0;
        while (i < sh.merges.items.len) {
            if (sh.merges.items[i].meets(g)) {
                g = g.join(sh.merges.orderedRemove(i));
                i = 0;
            } else i += 1;
        }
        try sh.merges.append(al, g);
        // Excel's merge: the covered cells' content is deleted (Mnemopyx,
        // 2026-12-12: "Go with the Excel delete behavior of underlying
        // cells"); undo brings it back. References to them read empty.
        for (g.row..g.row + g.rows) |r| {
            try sh.grid.items[r].pad(al, sh.columnCount());
            for (g.col..g.col + g.cols) |c| {
                if (r == g.row and c == g.col) continue;
                sh.grid.items[r].cells.items[c] = .{};
            }
        }
    }
    return true;
}

/// Splits every merge meeting the block from grid `row`, `col`, `rows` by
/// `cols`: its cells shown again (empty: merging deleted their content).
pub fn unmerge(sh: *Sheet, row: usize, col: usize, rows: usize, cols: usize) bool {
    const b: CellMerge = .{ .row = @intCast(row), .col = @intCast(col), .rows = @intCast(@max(rows, 1)), .cols = @intCast(@max(cols, 1)) };
    var i: usize = 0;
    var any = false;
    while (i < sh.merges.items.len) {
        if (sh.merges.items[i].meets(b)) {
            _ = sh.merges.orderedRemove(i);
            any = true;
        } else i += 1;
    }
    return any;
}
