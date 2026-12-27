const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
pub const SheetBlock = layout.sheet.block.Block;
const sheet_style = layout.sheet.style;
const calc_ = layout.sheet.calc;
const links = @import("links.zig");
const entry = @import("entry.zig");
const select = @import("select.zig");

/// Commits block `b` to sheet `id`; `key` joins it to the step before
/// with the same key (typing into one cell).
pub fn commitBlock(id: layout.model.ObjectId, b: *const SheetBlock, key: ?u64) layout.history.Error!void {
    if (b.empty()) return;
    if (key) |k| {
        _ = try app.actM(k, .applySheetBlock, .{ id, b.edits.items });
    } else try app.act(.applySheetBlock, .{ id, b.edits.items });
}

/// One grid cell's text (A1 = 0, 0; past the grid, it grows), as a block
/// of one edit.
pub fn setCellText(id: layout.model.ObjectId, row: usize, col: usize, text: []const u8, key: ?u64) layout.history.Error!void {
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    try b.setCell(row, col, text);
    try commitBlock(id, &b, key);
}

/// A cell holding a file's path, to hold the name of what is imported from
/// it instead.
pub const NamingCell = struct {
    sheet: layout.model.ObjectId,
    row: usize,
    col: usize,

    /// (Where it still holds `path`: the sheet may have been edited while
    /// the file was read.)
    pub fn name(c: NamingCell, path: []const u8, to: []const u8) void {
        const m = &doc.state.model;
        const sh = m.sheets.items[m.sheetIndex(c.sheet) orelse return];
        if (c.row >= sh.gridRows() or c.col >= sh.gridCols()) return;
        if (!std.mem.eql(u8, std.mem.trim(u8, sh.gridCell(c.row, c.col), " "), path)) return;
        setCellText(c.sheet, c.row, c.col, to, null) catch {};
    }
};

/// Every cell of the block chosen emptied: one block, one step.
pub fn sheetClear() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.readOnly()) {
        app.tell("A built-in sheet is read-only: make an editable copy to clear its cells. ");
        return;
    }
    const g = select.sheetBlock(sh) orelse return;
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    for (g.row..@min(g.row + g.rows, sh.gridRows())) |r| for (g.col..@min(g.col + g.cols, sh.gridCols())) |c| {
        if (sh.covered(r, c) or sh.gridCell(r, c).len == 0) continue;
        b.setCell(r, c, "") catch return;
    };
    commitBlock(id, &b, null) catch {};
}

/// `key: typed` on `t`, as a block of one edit; "none" (or nothing)
/// clears it. A value its key's contract does not read is refused.
pub fn setStyle(id: layout.model.ObjectId, t: sheet_style.Target, key: []const u8, typed: []const u8) void {
    const v0 = std.mem.trim(u8, typed, " ");
    const v = if (std.ascii.eqlIgnoreCase(v0, "none")) "" else v0;
    if (v.len > 0 and !sheet_style.accepts(key, v)) {
        app.tell("That value does not read as the property takes it. ");
        return;
    }
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    b.setStyle(t, key, v) catch return;
    commitBlock(id, &b, null) catch {};
}

/// Sets `key: value` on `t` as given (`none` kept: an outline set to none
/// overrides one inherited), one step.
pub fn setStyleExact(id: layout.model.ObjectId, t: sheet_style.Target, key: []const u8, value: []const u8) void {
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    b.setStyle(t, key, value) catch return;
    commitBlock(id, &b, null) catch {};
}

/// Merges the block selected (0: into one cell, 1: each row on its own);
/// a merged cell chosen alone (2, or 0 on one): unmerged. The selection
/// then the merged cell's first.
pub fn sheetMerge(how: i32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.readOnly()) {
        app.tell("A built-in sheet is read-only: make an editable copy to merge its cells. ");
        return;
    }
    const g = select.usedBlock(sh) orelse return;
    const lone = sh.mergeAt(g.row, g.col) != null and (std.meta.eql(sh.mergeAt(g.row, g.col).?, g));
    if (how == 2 or (how == 0 and lone)) {
        var b: SheetBlock = .init(dvui.currentWindow().arena());
        b.add(.{ .unmerge = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols } }) catch return;
        commitBlock(id, &b, null) catch {};
    } else {
        if (g.rows * g.cols < 2) {
            app.tell("Choose more than one cell to merge (Shift+click or Shift+arrows). ");
            return;
        }
        var b: SheetBlock = .init(dvui.currentWindow().arena());
        b.add(.{ .merge = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols, .across = how == 1 } }) catch return;
        commitBlock(id, &b, null) catch {};
    }
    doc.sheet_sel = .{ .sheet = id, .row = g.row, .col = g.col };
}

/// The chosen cell's span set to `cols` across by `rows` down (its merge
/// resized; 1 by 1 unmerges it): span is a cell attribute in Properties
/// (Mnemopyx, 2026-12-15), Merge and Unmerge being verbs on the ribbon
/// and the cell's pop-up. One undo step.
pub fn setSpan(cols: u32, rows: u32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const at = sh.mergeAt(doc.sheet_sel.row, doc.sheet_sel.col);
    const row: u32 = if (at) |g| g.row else @intCast(doc.sheet_sel.row);
    const col: u32 = if (at) |g| g.col else @intCast(doc.sheet_sel.col);
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    if (at) |g| b.add(.{ .unmerge = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols } }) catch return;
    if (cols * rows > 1) b.add(.{ .merge = .{ .row = row, .col = col, .rows = rows, .cols = cols, .across = false } }) catch return;
    if (b.edits.items.len == 0) return;
    commitBlock(id, &b, null) catch {};
    doc.sheet_sel = .{ .sheet = id, .row = row, .col = col };
}

/// Cells copied (Ctrl+C): where from, and their text as written, so a
/// paste here moves formulas' addresses (the clipboard gets the values
/// shown, tab-separated, for other programs).
/// `cut`: the block was cut (Ctrl+X), not copied: pasting moves it,
/// references following (Excel), once.
var clip: struct { sheet: layout.model.ObjectId = .none, row: usize = 0, col: usize = 0, rows: usize = 0, cols: usize = 0, cells: std.ArrayList([]const u8) = .empty, tsv: std.ArrayList(u8) = .empty, cut: bool = false } = .{};

/// The selected cell's text as written (a merged cell's first).
pub fn selText(sh: *const layout.model.LegendSheet) []const u8 {
    const r = doc.sheet_sel.row;
    const c = doc.sheet_sel.col;
    const t = sh.gridCell(r, c);
    // A percentage and a date are entered as shown (12%, 2026-12-12),
    // as in a spreadsheet's input line.
    const f = sh.style.format(r, c) orelse return t;
    if (f != .percent and f != .date) return t;
    const x = std.fmt.parseFloat(f64, std.mem.trim(u8, t, " ")) catch return t;
    const buf = dvui.currentWindow().arena().alloc(u8, 64) catch return t;
    if (f == .date) return layout.sheet.numfmt.show(buf, x, sh.style.resolved(r, c));
    return std.fmt.bufPrint(buf, "{d}%", .{@round(x * 100 * 1e10) / 1e10}) catch t;
}

/// Copies the block chosen (Ctrl+C): its cells as written kept here, the
/// values shown on the clipboard, a row a line, cells split by tabs.
pub fn sheetCopy() void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    const sh = doc.state.model.sheets.items[si];
    const g = select.usedBlock(sh) orelse return;
    const al = doc.state.gpa;
    for (clip.cells.items) |t| al.free(t);
    clip.cells.clearRetainingCapacity();
    clip.tsv.clearRetainingCapacity();
    clip.sheet = sh.id;
    clip.cut = false;
    clip.row = g.row;
    clip.col = g.col;
    clip.rows = g.rows;
    clip.cols = g.cols;
    for (g.row..g.row + g.rows) |r| {
        for (g.col..g.col + g.cols) |c| {
            const t = sh.gridCell(r, c);
            clip.cells.append(al, al.dupe(u8, t) catch "") catch return;
            var fb: [64]u8 = undefined;
            const shown = if (calc_.isFormula(t)) doc.state.model.sheetFormulaShown(si, r, c, &fb) orelse t else t;
            if (c > g.col) clip.tsv.append(al, '\t') catch {};
            for (shown) |ch| clip.tsv.append(al, if (ch == '\t' or ch == '\n') ' ' else ch) catch {};
        }
        clip.tsv.append(al, '\n') catch {};
    }
    dvui.clipboardTextSet(clip.tsv.items);
    app.tell("Copied. ");
}

/// Cuts the block chosen (Ctrl+X): copied, and marked to move where it
/// is pasted next (Excel: the cells stay until then; references to them
/// follow them).
pub fn sheetCut() void {
    sheetCopy();
    if (clip.cells.items.len == 0) return;
    clip.cut = true;
    app.tell("Cut: paste to move it. ");
}

/// Pastes at the selected cell (Ctrl+V): what was copied here as written,
/// formulas' addresses moved by as far as it moved; else the clipboard's
/// text, a row a line, cells split by tabs. One step.
pub fn sheetPaste() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    if (doc.state.model.sheets.items[si].readOnly()) return entry.start(null);
    entry.accept();
    const a = dvui.currentWindow().arena();
    const r0 = doc.sheet_sel.row;
    const c0 = doc.sheet_sel.col;
    var b: SheetBlock = .init(a);
    const text = dvui.clipboardText();
    const ours = clip.cells.items.len > 0 and std.mem.eql(u8, std.mem.trimEnd(u8, text, "\r\n"), std.mem.trimEnd(u8, clip.tsv.items, "\n"));
    if (ours and clip.cut and clip.sheet == id) {
        // A cut pasted on its own sheet: the cells moved.
        clip.cut = false;
        b.move(clip.row, clip.col, clip.rows, clip.cols, r0, c0) catch return;
        doc.sheet_sel.anchor = .{ r0 + clip.rows - 1, c0 + clip.cols - 1 };
        commitBlock(id, &b, null) catch {};
        return;
    }
    if (ours) {
        const dr = @as(i64, @intCast(r0)) - @as(i64, @intCast(clip.row));
        const dc = @as(i64, @intCast(c0)) - @as(i64, @intCast(clip.col));
        for (0..clip.rows) |r| for (0..clip.cols) |c| {
            const t = calc_.shiftRefs(a, clip.cells.items[r * clip.cols + c], dr, dc) catch return;
            b.setCell(r0 + r, c0 + c, t) catch return;
        };
        doc.sheet_sel.anchor = .{ r0 + clip.rows - 1, c0 + clip.cols - 1 };
        // A cut pasted on another sheet: its cells moved there, references
        // following them.
        if (clip.cut) {
            clip.cut = false;
            app.act(.moveSheetCells, .{ clip.sheet, clip.row, clip.col, clip.rows, clip.cols, id, r0, c0 }) catch {};
            return;
        }
    } else {
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\r\n"), '\n');
        var r: usize = 0;
        var wide: usize = 1;
        while (lines.next()) |ln| : (r += 1) {
            var cells = std.mem.splitScalar(u8, std.mem.trimEnd(u8, ln, "\r"), '\t');
            var c: usize = 0;
            while (cells.next()) |t| : (c += 1) b.setCell(r0 + r, c0 + c, a.dupe(u8, t) catch return) catch return;
            wide = @max(wide, c);
        }
        if (r > 1 or wide > 1) doc.sheet_sel.anchor = .{ r0 + r - 1, c0 + wide - 1 };
    }
    commitBlock(id, &b, null) catch {};
}

/// Fills the block chosen from its first row down (0, Ctrl+D) or its
/// first column right (1, Ctrl+R): formulas' addresses moved. A single
/// cell takes the cell above it, or left of it.
pub fn sheetFill(how: i32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    entry.accept();
    var g = select.sheetBlock(sh) orelse return;
    if (g.rows >= select.sheet_max_rows) g.rows = @intCast(sh.gridRows() -| g.row);
    if (g.cols >= select.sheet_max_cols) g.cols = @intCast(sh.gridCols() -| g.col);
    const a = dvui.currentWindow().arena();
    var b: SheetBlock = .init(a);
    if (how == 0) {
        const single = g.rows == 1;
        if (single and g.row == 0) return;
        const from = if (single) g.row - 1 else g.row;
        for (g.col..g.col + g.cols) |c| for (from + 1..g.row + g.rows) |r| {
            b.setCell(r, c, calc_.shiftRefs(a, sh.gridCell(from, c), @intCast(r - from), 0) catch return) catch return;
        };
    } else {
        const single = g.cols == 1;
        if (single and g.col == 0) return;
        const from = if (single) g.col - 1 else g.col;
        for (g.row..g.row + g.rows) |r| for (from + 1..g.col + g.cols) |c| {
            b.setCell(r, c, calc_.shiftRefs(a, sh.gridCell(r, from), 0, @intCast(c - from)) catch return) catch return;
        };
    }
    commitBlock(id, &b, null) catch {};
}

/// `key: value` (a size in points) on `t`, joined with the step before
/// under the same `key_parts`.
pub fn setStyleKeyed(id: layout.model.ObjectId, t: sheet_style.Target, key: []const u8, pt: f32, key_parts: anytype) void {
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    const v = std.fmt.allocPrint(dvui.currentWindow().arena(), "{d}", .{@round(pt * 10) / 10}) catch return;
    b.setStyle(t, key, v) catch return;
    commitBlock(id, &b, app.mergeKey(key_parts)) catch {};
}

/// Whether the selected cell's sheet is a built-in's read-only copy.
pub fn sheetReadOnly() bool {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return false;
    return doc.state.model.sheets.items[si].readOnly();
}

/// Inserts rows above the block chosen, as many as it has (Ctrl++, the
/// context menu), or columns before it when whole columns are chosen
/// (`cols` true: columns whatever is chosen). One step.
pub fn sheetInsert(cols_asked: bool) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const g = select.sheetBlock(sh) orelse return;
    entry.accept();
    const a = dvui.currentWindow().arena();
    var b: SheetBlock = .init(a);
    if (cols_asked or g.rows >= select.sheet_max_rows) {
        // Titled by the next free letters.
        var next: usize = sh.gridCols();
        for (0..g.cols) |_| {
            const name = while (true) {
                const n = layout.model.Model.columnLetters(a, next) catch return;
                next += 1;
                if (sh.columnTitled(n) == null) break n;
            };
            b.add(.{ .insert_column = .{ .at = g.col, .title = name } }) catch return;
        }
    } else {
        // New rows are empty, as a spreadsheet's.
        for (0..g.rows) |_| b.add(.{ .insert_row = .{ .at = g.row, .name = "" } }) catch return;
    }
    commitBlock(id, &b, null) catch {};
}

/// Deletes the rows of the block chosen (Ctrl+-, the context menu), or
/// its columns when whole columns are chosen (`cols` true: columns
/// whatever is chosen). One step.
pub fn sheetDelete(cols_asked: bool) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const g = select.sheetBlock(sh) orelse return;
    entry.accept();
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    if (cols_asked or g.rows >= select.sheet_max_rows) {
        for (0..@min(g.cols, sh.gridCols() -| g.col)) |_| b.add(.{ .remove_column = .{ .col = g.col } }) catch return;
    } else {
        const n = @min(g.rows, sh.gridRows() -| g.row);
        for (0..n) |_| b.add(.{ .remove_row = .{ .row = g.row } }) catch return;
    }
    commitBlock(id, &b, null) catch return;
    doc.sheet_sel.anchor = null;
}

/// Freezes rows and columns, as Calc's View › Freeze Cells: `how` 0 those
/// above and left of the chosen cell (or unfreezes, if frozen), 1 the
/// first row, 2 the first column. One `freeze` property, on the first
/// cell that scrolls; one step.
pub fn sheetFreeze(how: i32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    const frozen = sh.style.freeze();
    const at: [2]usize = switch (how) {
        1 => .{ 1, 0 },
        2 => .{ 0, 1 },
        else => if (frozen != null) .{ 0, 0 } else .{ doc.sheet_sel.row, doc.sheet_sel.col },
    };
    if (how == 0 and frozen == null and at[0] == 0 and at[1] == 0) {
        app.tell("Choose the first cell that should scroll: the rows above it and the columns left of it stay put. ");
        return;
    }
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    b.setStyle(.sheet, "freeze", "") catch return;
    if (at[0] != 0 or at[1] != 0) b.setStyle(.cell(at[0], at[1]), "freeze", "yes") catch return;
    commitBlock(id, &b, null) catch {};
}
