//! Edits to one sheet (the owner, 2026-12-11: edit logic lives with the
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
            r.values.items[c.col] = try al.dupe(u8, c.text);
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
            shift(sh, false, k + 1, 1);
            return true;
        },
        .remove_row => |r| {
            if (r.row >= sh.dataRows().len) return error.NoSuchItem;
            sh.removeRow(r.row);
            shift(sh, false, r.row + 1, -1);
            return true;
        },
        .remove_column => |c| {
            if (c.col >= sh.columnCount()) return error.NoSuchItem;
            sh.removeColumn(c.col);
            shift(sh, true, c.col + 1, -1);
            return true;
        },
        .insert_column => |c| {
            const k = @min(c.at, sh.columnCount());
            try sh.insertColumn(al, k, try al.dupe(u8, c.title), .{ .kind = .general });
            shift(sh, true, k + 1, 1);
            return true;
        },
    }
}

/// The grid grown to hold cell `row`, `col` (A1 = 0, 0): rows added
/// below, empty; columns added at the right, general (a spreadsheet's
/// cells, as the owner asked 2026-12-11).
pub fn grow(sh: *Sheet, al: Allocator, row: usize, col: usize) Allocator.Error!void {
    try sh.ensureTitles(al);
    // A sheet's names' column keeps a format of its own.
    if (sh.formats.items.len == 0) try sh.formats.append(al, .{});
    while (sh.columnCount() < col) try sh.addColumn(al, "", .{ .kind = .general });
    while (sh.grid.items.len <= row) {
        var r = try SheetRow.of(al, "", &.{});
        try r.pad(al, sh.columnCount());
        try sh.grid.append(al, r);
    }
}

/// Merges and style kept in step with a row (`col` false) or column
/// inserted at grid row or column `at` (`by` 1) or removed there (`by`
/// -1).
pub fn shift(sh: *Sheet, col: bool, at: usize, by: i2) void {
    sh.style.shift(col, at, by);
    var i: usize = 0;
    while (i < sh.merges.items.len) {
        if (sh.merges.items[i].shifted(col, at, by)) |g| {
            sh.merges.items[i] = g;
            i += 1;
        } else _ = sh.merges.orderedRemove(i);
    }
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
    }
    return true;
}

/// Splits every merge meeting the block from grid `row`, `col`, `rows` by
/// `cols`: its cells shown again, each with the text it kept.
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
