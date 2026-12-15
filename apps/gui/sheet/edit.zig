const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
pub const SheetBlock = layout.sheet.block.Block;
const sheet_style = layout.sheet.style;
const calc_ = layout.sheet.calc;
const links = @import("links.zig");
const select = @import("select.zig");
const view = @import("view.zig");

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

/// Every cell of the block chosen emptied: one block, one step.
pub fn sheetClear() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) {
        doc.state.status = "A built-in sheet is read-only: make an editable copy to clear its cells. ";
        return;
    }
    const g = select.sheetBlock(sh) orelse return;
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    for (g.row..@min(g.row + g.rows, sh.gridRows())) |r| for (g.col..@min(g.col + g.cols, sh.gridCols())) |c| {
        if (sh.covered(r, c) or sh.gridCell(r, c).len == 0) continue;
        // A row's name naming a key or a text holder stays: emptied, it
        // would unname what it drives.
        if (c == 0 and r > 0 and links.sheetRowLink(si, r - 1) != null) continue;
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
        doc.state.status = "That value does not read as the property takes it. ";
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
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) {
        doc.state.status = "A built-in sheet is read-only: make an editable copy to merge its cells. ";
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
            doc.state.status = "Choose more than one cell to merge (Shift+click or Shift+arrows). ";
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
    const sh = &doc.state.model.sheets.items[si];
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

/// The cell being edited: its text as typed so far (committed when the
/// edit ends, dropped by Escape), and whether it began by typing over the
/// cell (Left and Right then end it and move: a spreadsheet's enter mode)
/// or by F2, a click or the input line (they move the caret: edit mode).
const Draft = struct {
    sheet: layout.model.ObjectId,
    row: usize,
    col: usize,
    typed: bool,
    len: usize = 0,
    buf: [1024]u8 = undefined,

    pub fn text(d: *const Draft) []const u8 {
        return d.buf[0..d.len];
    }

    pub fn set(d: *Draft, t: []const u8) void {
        d.len = @min(t.len, d.buf.len);
        @memcpy(d.buf[0..d.len], t[0..d.len]);
    }
};

pub var draft: ?Draft = null;

/// While a formula is typed: where the address of a cell clicked (or the
/// block dragged over) goes in the draft, the address put there last
/// replaced by the next (Calc's pointing). Null once typed past.
pub var point_from: ?usize = null;

/// Where a cell clicked now would put its address in the draft: after
/// `=`, an operator, `(` or `,`, or over the address pointed last.
pub fn pointAt() ?usize {
    const d = draft orelse return null;
    const t = d.text();
    if (t.len == 0 or t[0] != '=') return null;
    if (point_from) |p| if (p <= t.len) return p;
    const e = std.mem.trimEnd(u8, t, " ");
    if (e.len == 0) return null;
    return if (std.mem.indexOfScalar(u8, "=+-*/^(,;:<>&", e[e.len - 1]) != null) t.len else null;
}

/// Puts the address of the block from `r0`, `c0` to `r1`, `c1` (grid
/// coordinates) in the draft where `pointAt` says.
pub fn point(r0: usize, c0: usize, r1: usize, c1: usize) void {
    const at = pointAt() orelse return;
    const d = &draft.?;
    const a = dvui.currentWindow().arena();
    const ra = @min(r0, r1);
    const rb = @max(r0, r1);
    const ca = @min(c0, c1);
    const cb = @max(c0, c1);
    const l0 = layout.model.Model.columnLetters(a, ca) catch return;
    const addr = if (ra == rb and ca == cb) std.fmt.allocPrint(a, "{s}{d}", .{ l0, ra + 1 }) catch return else blk: {
        const l1 = layout.model.Model.columnLetters(a, cb) catch return;
        break :blk std.fmt.allocPrint(a, "{s}{d}:{s}{d}", .{ l0, ra + 1, l1, rb + 1 }) catch return;
    };
    const t = std.fmt.allocPrint(a, "{s}{s}", .{ d.text()[0..at], addr }) catch return;
    d.set(t);
    point_from = at;
    // The editor shows it, its cursor at the end.
    view.sheet_focus_for = 0;
}

/// A function the formula's last word begins (`=SU` → SUM), while typed:
/// its name and how much of the draft the word takes.
pub fn completion() ?struct { name: []const u8, word: usize } {
    const d = draft orelse return null;
    const t = d.text();
    if (t.len < 2 or t[0] != '=') return null;
    var i = t.len;
    while (i > 1 and std.ascii.isAlphabetic(t[i - 1])) i -= 1;
    const word = t[i..];
    if (word.len == 0) return null;
    if (i > 1 and (std.ascii.isAlphanumeric(t[i - 1]) or t[i - 1] == '.' or t[i - 1] == '_')) return null;
    for (layout.sheet.calc.functions) |f| {
        if (f.len > word.len and std.ascii.startsWithIgnoreCase(f, word)) return .{ .name = f, .word = word.len };
    }
    return null;
}

/// Enter while a completion shows: the function's name and `(` typed in
/// its place, the edit going on; whether there was one.
pub fn acceptCompletion() bool {
    const c = completion() orelse return false;
    const d = &draft.?;
    const t = d.text();
    const a = dvui.currentWindow().arena();
    const up = std.ascii.allocUpperString(a, c.name) catch return false;
    d.set(std.fmt.allocPrint(a, "{s}{s}(", .{ t[0 .. t.len - c.word], up }) catch return false);
    point_from = null;
    view.sheet_focus_for = 0;
    return true;
}

/// Whether a cell is being edited (the keymap's `sheet.edit` mode).
pub var sheet_editing: bool = false;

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

/// Starts editing the selected cell: with its text (F2, a click, the
/// input line), or afresh with `typed` (typing over it).
pub fn startEdit(typed: ?[]const u8) void {
    if (sheetReadOnly()) {
        app.tell("A built-in sheet is read-only: Make an editable copy in its properties to change it. ");
        return;
    }
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    var d: Draft = .{ .sheet = doc.sheet_sel.sheet, .row = doc.sheet_sel.row, .col = doc.sheet_sel.col, .typed = typed != null };
    d.set(typed orelse selText(&doc.state.model.sheets.items[si]));
    draft = d;
    sheet_editing = true;
    view.sheet_focus_for = 0;
    select.sheet_reveal = true;
}

/// Ends the edit, its text given to the cell (one step); a row's name
/// renames what the row names.
pub fn commitDraft() void {
    const d = draft orelse return;
    draft = null;
    point_from = null;
    sheet_editing = false;
    view.sheet_focus_for = 0;
    const si = doc.state.model.sheetIndex(d.sheet) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    const t = d.text();
    if (std.mem.eql(u8, sh.gridCell(d.row, d.col), t)) return;
    // A row's name may be emptied only where it names nothing.
    if (d.col == 0 and d.row > 0 and std.mem.trim(u8, t, " ").len == 0 and links.sheetRowLink(si, d.row - 1) != null) return;
    const a = dvui.currentWindow().arena();
    // A value typed with its format (12%, $1,234.50, 2026-12-12) in a
    // worksheet's cell: the value kept, the format given to the cell, as
    // a spreadsheet reads it.
    if (sh.data and d.row > 0 and d.col > 0 and sh.valueCell(d.row, d.col) and sh.gridFormat(d.col).kind == .general) if (layout.sheet.numfmt.recognise(t)) |got| {
        var b: SheetBlock = .init(a);
        b.setCell(d.row, d.col, std.fmt.allocPrint(a, "{d}", .{got.value}) catch return) catch return;
        if (sh.style.format(d.row, d.col) != got.format) b.setStyle(.cell(@intCast(d.row), @intCast(d.col)), "format", @tagName(got.format)) catch return;
        commitBlock(d.sheet, &b, null) catch {};
        return;
    };
    setCellText(d.sheet, d.row, d.col, a.dupe(u8, t) catch return, null) catch |err| {
        app.tell(if (err == error.DuplicateDesignator) "That name is another key's: the row keeps its own. " else "The cell was not changed. ");
    };
}

/// Drops the edit: the cell keeps what it held (Escape).
pub fn cancelDraft() void {
    draft = null;
    point_from = null;
    sheet_editing = false;
    view.sheet_focus_for = 0;
}

/// Typing on a shown cell: it is edited afresh, with what was typed.
pub fn sheetEditWith(typed: []const u8) void {
    startEdit(typed);
}

/// Copies the block chosen (Ctrl+C): its cells as written kept here, the
/// values shown on the clipboard, a row a line, cells split by tabs.
pub fn sheetCopy() void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    const sh = &doc.state.model.sheets.items[si];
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
    doc.state.status = "Copied. ";
}

/// Cuts the block chosen (Ctrl+X): copied, and marked to move where it
/// is pasted next (Excel: the cells stay until then; references to them
/// follow them).
pub fn sheetCut() void {
    sheetCopy();
    if (clip.cells.items.len == 0) return;
    clip.cut = true;
    doc.state.status = "Cut: paste to move it. ";
}

/// Pastes at the selected cell (Ctrl+V): what was copied here as written,
/// formulas' addresses moved by as far as it moved; else the clipboard's
/// text, a row a line, cells split by tabs. One step.
pub fn sheetPaste() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    if (doc.state.model.sheets.items[si].readOnly()) return startEdit(null);
    commitDraft();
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
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    commitDraft();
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

/// The fill handle dragged from the block chosen to cell `to` (down or
/// right of it): each line of the block carried on: numbers (two or more,
/// no formulas) as a series of the same step, anything else copied over
/// and over, formulas' addresses moved.
pub fn fillTo(to: [2]usize) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const g = select.sheetBlock(sh) orelse return;
    const down = to[0] >= g.row + g.rows;
    const right = !down and to[1] >= g.col + g.cols;
    if (!down and !right) return;
    const a = dvui.currentWindow().arena();
    var b: SheetBlock = .init(a);
    const n = if (down) g.rows else g.cols;
    const lines = if (down) g.cols else g.rows;
    const end = if (down) to[0] + 1 - g.row else to[1] + 1 - g.col;
    for (0..lines) |li| {
        const at = struct {
            fn f(gg: layout.model.CellMerge, dn: bool, l: usize, k: usize) [2]usize {
                return if (dn) .{ gg.row + k, gg.col + l } else .{ gg.row + l, gg.col + k };
            }
        }.f;
        // A series: two or more numbers, nothing else.
        var xs: [64]f64 = undefined;
        var series = n >= 2 and n <= xs.len;
        if (series) for (0..n) |k| {
            const p = at(g, down, li, k);
            xs[k] = std.fmt.parseFloat(f64, std.mem.trim(u8, sh.gridCell(p[0], p[1]), " ")) catch {
                series = false;
                break;
            };
        };
        const step = if (series) (xs[n - 1] - xs[0]) / @as(f64, @floatFromInt(n - 1)) else 0;
        for (n..end) |k| {
            const p = at(g, down, li, k);
            if (series) {
                const v = xs[n - 1] + step * @as(f64, @floatFromInt(k - n + 1));
                b.setCell(p[0], p[1], std.fmt.allocPrint(a, "{d}", .{@round(v * 1e9) / 1e9}) catch return) catch return;
            } else {
                const src = at(g, down, li, k % n);
                const t = calc_.shiftRefs(a, sh.gridCell(src[0], src[1]), @as(i64, @intCast(p[0])) - @as(i64, @intCast(src[0])), @as(i64, @intCast(p[1])) - @as(i64, @intCast(src[1]))) catch return;
                b.setCell(p[0], p[1], t) catch return;
            }
        }
    }
    commitBlock(id, &b, null) catch {};
    doc.sheet_sel.anchor = if (down) .{ to[0], g.col + g.cols - 1 } else .{ g.row + g.rows - 1, to[1] };
    doc.sheet_sel.row = g.row;
    doc.sheet_sel.col = g.col;
}

/// `key: value` (a size in points) on `t`, joined with the step before
/// under the same `key_parts` (one undo step for a drag).
pub fn setStyleKeyed(id: layout.model.ObjectId, t: sheet_style.Target, key: []const u8, pt: f32, key_parts: anytype) void {
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    const v = std.fmt.allocPrint(dvui.currentWindow().arena(), "{d}", .{@round(pt * 10) / 10}) catch return;
    b.setStyle(t, key, v) catch return;
    commitBlock(id, &b, app.mergeKey(key_parts)) catch {};
}

/// Whether the selected cell's sheet is a built-in's read-only copy.
fn sheetReadOnly() bool {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return false;
    return doc.state.model.sheets.items[si].readOnly();
}

/// Inserts rows above the block chosen, as many as it has (Ctrl++, the
/// context menu), or columns before it when whole columns are chosen
/// (`cols` true: columns whatever is chosen). One step.
pub fn sheetInsert(cols_asked: bool) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const g = select.sheetBlock(sh) orelse return;
    commitDraft();
    const key = app.mergeKey(.{ "sheet insert", @backingInt(id), g.row, g.col, doc.hist.stepCount() });
    if (cols_asked or g.rows >= select.sheet_max_rows) {
        // Column A holds the rows' names: new columns go after it.
        const at: usize = @max(g.col, 1) - 1;
        const a = dvui.currentWindow().arena();
        for (0..g.cols) |_| {
            const cur = &doc.state.model.sheets.items[si];
            var k: usize = cur.columnCount();
            const name = while (true) : (k += 1) {
                const n = layout.model.Model.columnLetters(a, k) catch return;
                for (0..cur.columnCount()) |_ci| { const c = cur.titleCell(_ci);
                    if (std.mem.eql(u8, c.text, n)) break;
                } else break n;
            };
            _ = app.actM(key, .addSheetColumn, .{ id, @min(at, cur.columnCount()), name }) catch return;
            if (cur.data) _ = app.actM(key, .setSheetColumnMeasure, .{ id, @min(at, cur.columnCount() - 1), layout.model.ColumnMeasure{ .kind = .general } }) catch {};
        }
    } else {
        if (g.row == 0) {
            app.tell("Row 1 holds the columns' titles: choose a row below it to insert above. ");
            return;
        }
        // A worksheet's new rows are empty, as a spreadsheet's; a sheet
        // naming keys gives each a name no row has.
        var n: usize = 1;
        for (0..g.rows) |_| {
            const cur = &doc.state.model.sheets.items[si];
            var nb: [32]u8 = undefined;
            const name = if (cur.data) "" else while (true) : (n += 1) {
                const t = std.fmt.bufPrint(&nb, "Row{d}", .{n}) catch return;
                for (0..cur.dataRows().len) |ri| {
                    if (std.mem.eql(u8, cur.key(ri), t)) break;
                } else break t;
            };
            _ = app.actM(key, .addSheetRow, .{ id, @as(?usize, g.row - 1), name }) catch return;
        }
    }
}

/// Deletes the rows of the block chosen (Ctrl+-, the context menu), or
/// its columns when whole columns are chosen (`cols` true: columns
/// whatever is chosen). One step.
pub fn sheetDelete(cols_asked: bool) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const g = select.sheetBlock(sh) orelse return;
    commitDraft();
    const key = app.mergeKey(.{ "sheet delete", @backingInt(id), g.row, g.col, doc.hist.stepCount() });
    if (cols_asked or g.rows >= select.sheet_max_rows) {
        if (g.col == 0) {
            app.tell("Column A holds the rows' names and stays. ");
            return;
        }
        const n = @min(g.cols, sh.columnCount() -| (g.col - 1));
        for (0..n) |_| _ = app.actM(key, .removeSheetColumn, .{ id, g.col - 1 }) catch return;
    } else {
        if (g.row == 0) {
            app.tell("Row 1 holds the columns' titles and stays. ");
            return;
        }
        const n = @min(g.rows, sh.dataRows().len -| (g.row - 1));
        for (0..n) |_| _ = app.actM(key, .removeSheetRow, .{ id, g.row - 1 }) catch return;
    }
    doc.sheet_sel.anchor = null;
}

/// Moves the cells of block `g` by `dr` rows and `dc` columns (its edge
/// dragged): the cells it leaves emptied, those it covers overwritten,
/// references following the content (Excel), the selection going with
/// it. One step.
pub fn moveBlock(g: layout.model.CellMerge, dr: i64, dc: i64) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const r0 = @as(i64, g.row) + dr;
    const c0 = @as(i64, g.col) + dc;
    if (r0 < 0 or c0 < 0) return;
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    b.move(g.row, g.col, g.rows, g.cols, @intCast(r0), @intCast(c0)) catch return;
    commitBlock(id, &b, null) catch return;
    doc.sheet_sel.row = @intCast(@as(i64, @intCast(doc.sheet_sel.row)) + dr);
    doc.sheet_sel.col = @intCast(@as(i64, @intCast(doc.sheet_sel.col)) + dc);
    if (doc.sheet_sel.anchor) |an| doc.sheet_sel.anchor = .{ @intCast(@as(i64, @intCast(an[0])) + dr), @intCast(@as(i64, @intCast(an[1])) + dc) };
}

/// Freezes rows and columns, as Calc's View › Freeze Cells: `how` 0 those
/// above and left of the chosen cell (or unfreezes, if frozen), 1 the
/// first row, 2 the first column. One `freeze` property, on the first
/// cell that scrolls; one step.
pub fn sheetFreeze(how: i32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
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
