//! Tables in flows (Mnemopyx, 2026-12-17: a flow holds in-line tables, as
//! Markdown does): putting one in at the flow cursor, editing its cells
//! (the caret in a cell: `doc.table_cell`), its rows and columns, and the
//! galley's grid for it.
const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const edit = @import("edit.zig");
const Parent = layout.model.Parent;
const FlowTable = layout.model.FlowTable;

/// The caret in a table's cell: the table (item `index` of a track's
/// flow), the cell (row by row) and the byte in its markup.
pub const CellEdit = struct { parent: Parent, region: usize, index: usize, cell: u32, offset: u32 = 0 };

/// The table the caret is in, as it stands.
pub fn tableOf(ce: CellEdit) ?FlowTable {
    const items = doc.state.model.flowItems(ce.parent, ce.region);
    if (ce.index >= items.len or items[ce.index].what != .table) return null;
    return items[ce.index].what.table;
}

fn cellText(t: FlowTable, cell: usize) []const u8 {
    return if (cell < t.cells.len) t.cells[cell] else "";
}

/// Typing in one cell merges into one undo step.
var typing_seq: u64 = 0;
fn typingKey(ce: CellEdit) u64 {
    return app.mergeKey(.{ "table cell", ce.parent, ce.region, ce.index, ce.cell, typing_seq });
}

/// A table put in at the flow cursor (three columns, a header and two
/// rows, empty), the caret in its first cell.
pub fn insertTable() void {
    const c = doc.track_cursor orelse return;
    _ = edit.deleteFlowSelection();
    const cur = doc.track_cursor orelse c;
    const empty: [9][]const u8 = @splat("");
    const t: FlowTable = .{ .cols = 3, .cells = &empty, .header = true };
    const pos = app.act(.insertTable, .{ cur.parent, cur.region, edit.flowPos(cur), t }) catch return;
    doc.track_cursor = .{ .parent = cur.parent, .region = cur.region, .index = pos.index };
    doc.flow_anchor = null;
    enter(.{ .parent = cur.parent, .region = cur.region, .index = pos.index - 2, .cell = 0 });
}

/// The caret into cell `ce` (at its end unless an offset is given).
pub fn enter(ce: CellEdit) void {
    var e = ce;
    if (tableOf(ce)) |t| e.offset = @min(ce.offset, @as(u32, @intCast(cellText(t, ce.cell).len)));
    doc.table_cell = e;
    typing_seq +%= 1;
    doc.flow_anchor = null;
    // The flow cursor just after the table (where Escape leaves it).
    doc.track_cursor = .{ .parent = ce.parent, .region = ce.region, .index = ce.index + 1 };
    doc.state.context = .{ .region = .{ .parent = ce.parent, .region = ce.region } };
}

/// The caret out of the table, the flow cursor after it.
pub fn leave() void {
    const ce = doc.table_cell orelse return;
    doc.table_cell = null;
    // A last row left empty (Tab past the end, then nothing typed) goes
    // when the table is left, as long as a body row stays.
    if (tableOf(ce)) |t| {
        const cols: usize = t.cols;
        const rows = t.rows();
        const min_rows: usize = if (t.header) 2 else 1;
        if (rows > min_rows) {
            var empty = true;
            for (t.cells[(rows - 1) * cols ..]) |c| {
                if (c.len != 0) empty = false;
            }
            if (empty) {
                const a = dvui.currentWindow().arena();
                if (reshaped(a, t, false, false, rows - 1)) |nt| {
                    if (nt.cells.ptr != t.cells.ptr)
                        app.act(.setTable, .{ ce.parent, ce.region, ce.index, nt }) catch {};
                } else |_| {}
            }
        }
    }
    const items = doc.state.model.flowItems(ce.parent, ce.region);
    const after = @min(ce.index + 2, items.len);
    doc.track_cursor = .{ .parent = ce.parent, .region = ce.region, .index = after };
}

/// Text typed into the cell at the caret.
pub fn typeText(txt: []const u8) void {
    const ce = doc.table_cell orelse return;
    const t = tableOf(ce) orelse return leave();
    const old = cellText(t, ce.cell);
    const o = @min(ce.offset, old.len);
    const a = dvui.currentWindow().arena();
    const new = std.mem.concat(a, u8, &.{ old[0..o], txt, old[o..] }) catch return;
    app.actM(typingKey(ce), .setTableCell, .{ ce.parent, ce.region, ce.index, ce.cell, new }) catch return;
    doc.table_cell.?.offset = @intCast(o + txt.len);
}

fn utf8Back(s: []const u8, o: usize) usize {
    var k = o;
    if (k == 0) return 0;
    k -= 1;
    while (k > 0 and (s[k] & 0xC0) == 0x80) k -= 1;
    return k;
}

fn utf8Fwd(s: []const u8, o: usize) usize {
    if (o >= s.len) return s.len;
    var k = o + 1;
    while (k < s.len and (s[k] & 0xC0) == 0x80) k += 1;
    return k;
}

/// The caret to cell `cell` (past the last: a row added).
fn toCell(ce: CellEdit, t: FlowTable, cell: usize) void {
    if (cell >= t.rows() * t.cols) {
        app.act(.setTableCell, .{ ce.parent, ce.region, ce.index, cell, "" }) catch return;
    }
    const nt = tableOf(ce) orelse return;
    var e = ce;
    e.cell = @intCast(cell);
    e.offset = @intCast(cellText(nt, cell).len);
    enter(e);
}

/// Table `t` with a row (`row` index) or column added or removed.
fn reshaped(a: std.mem.Allocator, t: FlowTable, add: bool, column: bool, at: usize) !FlowTable {
    const rows = t.rows();
    const cols: usize = t.cols;
    const new_rows = if (column) rows else if (add) rows + 1 else rows -| 1;
    const new_cols = if (!column) cols else if (add) cols + 1 else cols -| 1;
    if (new_rows == 0 or new_cols == 0) return t;
    const cells = try a.alloc([]const u8, new_rows * new_cols);
    for (0..new_rows) |r| for (0..new_cols) |c| {
        const src_r = if (column) r else if (add) (if (r < at) r else if (r == at) null else r - 1) else (if (r < at) r else r + 1);
        const src_c = if (!column) c else if (add) (if (c < at) c else if (c == at) null else c - 1) else (if (c < at) c else c + 1);
        cells[r * new_cols + c] = if (src_r != null and src_c != null) t.cell(src_r.?, src_c.?) else "";
    };
    var out = t;
    out.cells = cells;
    out.cols = @intCast(new_cols);
    if (column) {
        const al = try a.alloc(layout.model.Align, new_cols);
        for (al, 0..) |*x, c| {
            const src = if (add) (if (c < at) c else if (c == at) null else c - 1) else (if (c < at) c else c + 1);
            x.* = if (src) |s| (if (s < t.alignments.len) t.alignments[s] else .start) else .start;
        }
        out.alignments = al;
        out.columns = &.{};
    }
    return out;
}

/// Adds or removes a row or column at the caret's cell.
pub fn reshape(add: bool, column: bool) void {
    const ce = doc.table_cell orelse return;
    const t = tableOf(ce) orelse return;
    const cols: usize = t.cols;
    const row = ce.cell / cols;
    const col = ce.cell % cols;
    const at = if (column) (if (add) col + 1 else col) else (if (add) row + 1 else row);
    const a = dvui.currentWindow().arena();
    const nt = reshaped(a, t, add, column, at) catch return;
    if (nt.cells.ptr == t.cells.ptr) return;
    app.act(.setTable, .{ ce.parent, ce.region, ce.index, nt }) catch return;
    const ncols: usize = nt.cols;
    const nrow = if (!column and add) row + 1 else @min(row, nt.rows() - 1);
    const ncol = if (column and add) col + 1 else @min(col, ncols - 1);
    var e = ce;
    e.cell = @intCast(nrow * ncols + ncol);
    e.offset = 0;
    enter(e);
}

/// An action of mode `canvas.flow.table`; whether it was one.
pub fn tableAction(inv: keymap.Invocation) bool {
    const ce = doc.table_cell orelse return false;
    const t = tableOf(ce) orelse {
        doc.table_cell = null;
        return false;
    };
    const text = cellText(t, ce.cell);
    const cols: usize = t.cols;
    const total = t.rows() * cols;
    switch (inv.action) {
        kact("text.table.leave") => leave(),
        kact("text.table.add-row") => reshape(true, false),
        kact("text.table.add-column") => reshape(true, true),
        kact("text.table.remove-row") => reshape(false, false),
        kact("text.table.remove-column") => reshape(false, true),
        kact("text.table.next-cell") => {
            if (inv.arg == 1) {
                if (ce.cell > 0) toCell(ce, t, ce.cell - 1);
            } else toCell(ce, t, ce.cell + 1);
        },
        kact("text.table.next-row") => toCell(ce, t, ce.cell + cols),
        kact("text.table.row-up") => if (ce.cell >= cols) toCell(ce, t, ce.cell - cols),
        kact("text.table.row-down") => if (ce.cell + cols < total) toCell(ce, t, ce.cell + cols) else leave(),
        kact("text.table.caret-left") => {
            if (ce.offset > 0) doc.table_cell.?.offset = @intCast(utf8Back(text, ce.offset)) else if (ce.cell > 0) toCell(ce, t, ce.cell - 1);
        },
        kact("text.table.caret-right") => {
            if (ce.offset < text.len) doc.table_cell.?.offset = @intCast(utf8Fwd(text, ce.offset)) else if (ce.cell + 1 < total) {
                toCell(ce, t, ce.cell + 1);
                doc.table_cell.?.offset = 0;
            }
        },
        kact("text.table.caret-start") => doc.table_cell.?.offset = 0,
        kact("text.table.caret-end") => doc.table_cell.?.offset = @intCast(text.len),
        kact("text.table.delete-back"), kact("text.table.delete-forward") => {
            const back = inv.action == kact("text.table.delete-back");
            const o = @min(ce.offset, text.len);
            const lo = if (back) utf8Back(text, o) else o;
            const hi = if (back) o else utf8Fwd(text, o);
            if (hi == lo) return true;
            const a = dvui.currentWindow().arena();
            const new = std.mem.concat(a, u8, &.{ text[0..lo], text[hi..] }) catch return true;
            app.actM(typingKey(ce), .setTableCell, .{ ce.parent, ce.region, ce.index, ce.cell, new }) catch return true;
            doc.table_cell.?.offset = @intCast(lo);
        },
        else => return false,
    }
    return true;
}

// The galley's grid -----------------------------------------------------------

/// A table as the galley lays it out, in the text layout's units: its
/// column edges, row edges (from its top), and each word's place.
pub const GalleyTable = struct {
    index: usize,
    xs: []const f32,
    ys: []const f32,
    words: []const Word,
    /// Where it was drawn on screen last (for clicks), and the scale.
    screen: dvui.Rect.Physical = .{},
    scale: f32 = 1,

    pub const Word = struct { cell: u32, from: u32, len: u32, x: f32, y: f32, w: f32 };

    pub fn height(g: GalleyTable) f32 {
        return g.ys[g.ys.len - 1];
    }

    /// The cell at a point in its own units (from its top-left), if any.
    pub fn cellAt(g: GalleyTable, x: f32, y: f32) ?usize {
        if (x < g.xs[0] or y < 0) return null;
        var c: usize = 0;
        while (c + 2 < g.xs.len and x >= g.xs[c + 1]) c += 1;
        var r: usize = 0;
        while (r + 2 < g.ys.len and y >= g.ys[r + 1]) r += 1;
        if (y > g.height()) return null;
        return r * (g.xs.len - 1) + c;
    }
};

/// The padding round a cell's text, in the galley's units.
pub const galley_pad: f32 = 6;

/// Table `t` (item `index`) laid out `width` wide in font `f` (the header
/// row bold): equal columns, words wrapped greedily, each row as tall as
/// its tallest cell.
pub fn layGalleyTable(a: std.mem.Allocator, t: FlowTable, index: usize, f: dvui.Font, width: f32) !GalleyTable {
    const cols: usize = @max(1, t.cols);
    const rows = @max(1, t.rows());
    const xs = try a.alloc(f32, cols + 1);
    for (xs, 0..) |*x, k| x.* = width * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(cols));
    const ys = try a.alloc(f32, rows + 1);
    ys[0] = 0;
    var words: std.ArrayList(GalleyTable.Word) = .empty;
    const lh = f.lineHeight();
    const space = f.textSize(" ").w;
    for (0..rows) |r| {
        const rf = if (r == 0 and t.header) f.withWeight(.bold) else f;
        var lines_max: usize = 1;
        const row_first = words.items.len;
        for (0..cols) |c| {
            const text = t.cell(r, c);
            const inner = @max(1, xs[c + 1] - xs[c] - 2 * galley_pad);
            var line: usize = 0;
            var x: f32 = 0;
            var line_first = words.items.len;
            const alignment: layout.model.Align = if (c < t.alignments.len) t.alignments[c] else .start;
            var i: usize = 0;
            while (i < text.len) {
                while (i < text.len and text[i] == ' ') i += 1;
                if (i >= text.len) break;
                const from = i;
                while (i < text.len and text[i] != ' ') i += 1;
                const w = rf.textSize(text[from..i]).w;
                if (x > 0 and x + space + w > inner) {
                    shiftLine(words.items[line_first..], x, inner, alignment);
                    line += 1;
                    x = 0;
                    line_first = words.items.len;
                }
                if (x > 0) x += space;
                try words.append(a, .{ .cell = @intCast(r * cols + c), .from = @intCast(from), .len = @intCast(i - from), .x = xs[c] + galley_pad + x, .y = @floatFromInt(line), .w = w });
                x += w;
            }
            shiftLine(words.items[line_first..], x, inner, alignment);
            lines_max = @max(lines_max, line + 1);
        }
        for (words.items[row_first..]) |*w| w.y = ys[r] + galley_pad + w.y * lh;
        ys[r + 1] = ys[r] + @as(f32, @floatFromInt(lines_max)) * lh + 2 * galley_pad;
    }
    return .{ .index = index, .xs = xs, .ys = ys, .words = words.items };
}

fn shiftLine(ws: []GalleyTable.Word, used: f32, room: f32, alignment: layout.model.Align) void {
    const shift: f32 = switch (alignment) {
        .start => 0,
        .centre => @max(0, room - used) / 2,
        .end => @max(0, room - used),
    };
    for (ws) |*w| w.x += shift;
}

/// Table `g` drawn at `rs` (its top-left, the layout's scale): rules,
/// its words in font `f` (the header bold), the cell with the caret
/// tinted and the caret in it.
pub fn drawGalleyTable(g: GalleyTable, t: FlowTable, rs: dvui.RectScale, f: dvui.Font, ink: dvui.Color, rule: dvui.Color, tint: dvui.Color, caret_col: dvui.Color, editing: ?CellEdit) void {
    const s = rs.s;
    const o = rs.r;
    const cols = g.xs.len - 1;
    // The cell being edited, tinted.
    if (editing) |ce| if (ce.cell < (g.ys.len - 1) * cols) {
        const r = ce.cell / cols;
        const c = ce.cell % cols;
        const cr: dvui.Rect.Physical = .{ .x = o.x + g.xs[c] * s, .y = o.y + g.ys[r] * s, .w = (g.xs[c + 1] - g.xs[c]) * s, .h = (g.ys[r + 1] - g.ys[r]) * s };
        cr.fill(.{}, .{ .color = .{ .color = tint } });
    };
    const lw = @max(1, s);
    const w = g.xs[cols] * s;
    const h = g.height() * s;
    for (g.ys, 0..) |y, k| {
        const heavy = k == 1 and t.header;
        const th = if (heavy) 2 * lw else lw;
        (dvui.Rect.Physical{ .x = o.x, .y = o.y + y * s - th / 2, .w = w, .h = th }).fill(.{}, .{ .color = .{ .color = rule } });
    }
    for (g.xs) |x| (dvui.Rect.Physical{ .x = o.x + x * s - lw / 2, .y = o.y, .w = lw, .h = h }).fill(.{}, .{ .color = .{ .color = rule } });
    const rows = g.ys.len - 1;
    for (g.words) |wd| {
        const row = wd.cell / cols;
        const wf = if (row == 0 and t.header) f.withWeight(.bold) else f;
        const text = cellText(t, wd.cell)[wd.from .. wd.from + wd.len];
        const r: dvui.Rect.Physical = .{ .x = o.x + wd.x * s, .y = o.y + wd.y * s, .w = wd.w * s, .h = wf.lineHeight() * s };
        dvui.renderText(.{ .font = wf, .text = text, .rs = .{ .r = r, .s = s }, .color = ink }) catch {};
    }
    // The caret: after the last word that starts before it, or at the
    // cell's start.
    if (editing) |ce| if (ce.cell < rows * cols) {
        const row = ce.cell / cols;
        const col = ce.cell % cols;
        const wf = if (row == 0 and t.header) f.withWeight(.bold) else f;
        const text = cellText(t, ce.cell);
        var cx: f32 = g.xs[col] + galley_pad;
        var cy: f32 = g.ys[row] + galley_pad;
        for (g.words) |wd| if (wd.cell == ce.cell and wd.from <= ce.offset) {
            const upto = @min(ce.offset, wd.from + wd.len);
            cx = wd.x + wf.textSize(text[wd.from..upto]).w;
            if (ce.offset > wd.from + wd.len) cx += wf.textSize(text[wd.from + wd.len .. ce.offset]).w;
            cy = wd.y;
        };
        (dvui.Rect.Physical{ .x = o.x + cx * s - lw, .y = o.y + cy * s, .w = 2 * lw, .h = wf.lineHeight() * s }).fill(.{}, .{ .color = .{ .color = caret_col } });
    };
}
