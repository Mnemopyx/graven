//! Tables in flows (Mnemopyx, 2026-12-17: a flow holds in-line tables, as
//! Markdown does): putting one in at the flow cursor, editing its cells
//! (the caret in a cell: `writing.cell`), its rows and columns, and the
//! galley's grid for it.
const std = @import("std");
const dvui = @import("dvui");
const text_cursor = @import("../text_cursor.zig");
const layout = @import("graven_layout");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const canvas_colours = @import("../canvas/colours.zig");
const kit = @import("graven_tools").writing;
const writing = @import("../writing.zig");
const Parent = layout.model.Parent;
const FlowTable = layout.model.FlowTable;

fn cellText(t: FlowTable, cell: usize) []const u8 {
    return if (cell < t.cells.len) t.cells[cell] else "";
}

/// A table put in at the caret (three columns, a header and two rows,
/// empty), the caret in its first cell.
pub fn insertTable() void {
    const empty: [9][]const u8 = @splat("");
    writing.act(.{ .table = .{ .cols = 3, .cells = &empty, .header = true } });
}

/// An action of mode `canvas.flow.table` (the caret's motions, erasing and
/// selecting are the flow's, `edit.flowAction`); whether it was one.
pub fn tableAction(inv: keymap.Invocation) bool {
    if (writing.cell() == null) return false;
    writing.act(switch (inv.action) {
        kact("text.table.leave") => .leave_table,
        kact("text.table.add-row") => .{ .reshape = .{ .add = true, .column = false } },
        kact("text.table.add-column") => .{ .reshape = .{ .add = true, .column = true } },
        kact("text.table.remove-row") => .{ .reshape = .{ .add = false, .column = false } },
        kact("text.table.remove-column") => .{ .reshape = .{ .add = false, .column = true } },
        kact("text.table.next-cell") => .{ .cell = if (inv.arg == 1) .prev else .next },
        kact("text.table.next-row") => .{ .cell = .next_row },
        else => return false,
    });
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
pub fn drawGalleyTable(g: GalleyTable, t: FlowTable, rs: dvui.RectScale, f: dvui.Font, ink: dvui.Color, rule: dvui.Color, tint: dvui.Color, editing: ?writing.Cell) void {
    const s = rs.s;
    const o = rs.r;
    const cols = g.xs.len - 1;
    // The cell being edited, tinted.
    if (editing) |ce| if (ce.cell < (g.ys.len - 1) * cols) {
        const r = ce.cell / cols;
        const c = ce.cell % cols;
        const cr: dvui.Rect.Physical = .{ .x = o.x + g.xs[c] * s, .y = o.y + g.ys[r] * s, .w = (g.xs[c + 1] - g.xs[c]) * s, .h = (g.ys[r + 1] - g.ys[r]) * s };
        cr.fill(.{}, .{ .color = .{ .color = tint } });
        if (writing.cellSelection()) |sel| drawSelection(g, t, rs, f, ce.cell, sel, canvas_colours.now.selected.opacity(0.28));
        laid = .{ .index = g.index, .font = f, .width = g.xs[cols] };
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
    // The caret, or what is selected.
    if (editing) |ce| if (ce.cell < rows * cols) {
        const wf = fontOf(t, cols, ce.cell, f);
        if (writing.cellSelection() != null) return;
        const p = placeOf(g, t, f, ce.cell, ce.offset);
        const x = o.x + p.x * s;
        const y = o.y + p.y * s;
        text_cursor.draw(.{ .x = x, .y = y + wf.lineHeight() * s }, .{ .x = x, .y = y }, .{ .bold = wf.weight == .bold, .stem = text_cursor.stemOf(wf, s) });
    };
}

fn fontOf(t: FlowTable, cols: usize, cell: usize, f: dvui.Font) dvui.Font {
    return if (cell < cols and t.header) f.withWeight(.bold) else f;
}

/// Where byte `offset` of cell `cell` is, in the table's units, and its
/// line there: after the last word that starts before it, or at the cell's
/// start.
fn placeOf(g: GalleyTable, t: FlowTable, f: dvui.Font, cell: u32, offset: u32) struct { x: f32, y: f32, line: usize } {
    const cols = g.xs.len - 1;
    const wf = fontOf(t, cols, cell, f);
    const text = cellText(t, cell);
    const at = @min(offset, text.len);
    const top = g.ys[cell / cols] + galley_pad;
    var x: f32 = g.xs[cell % cols] + galley_pad;
    var y: f32 = top;
    for (g.words) |wd| if (wd.cell == cell and wd.from <= at) {
        const end = wd.from + wd.len;
        x = wd.x + wf.textSize(text[wd.from..@min(at, end)]).w;
        if (at > end) x += wf.textSize(text[end..at]).w;
        y = wd.y;
    };
    return .{ .x = x, .y = y, .line = @intFromFloat(@round((y - top) / f.lineHeight())) };
}

/// What is selected of cell `cell`, tinted, a piece a line.
fn drawSelection(g: GalleyTable, t: FlowTable, rs: dvui.RectScale, f: dvui.Font, cell: u32, sel: [2]u32, tint: dvui.Color) void {
    const text = cellText(t, cell);
    var from: ?@TypeOf(placeOf(g, t, f, cell, 0)) = null;
    var to: f32 = 0;
    var k = sel[0];
    while (true) {
        const p = placeOf(g, t, f, cell, k);
        if (from == null or p.line != from.?.line) {
            if (from) |a| fillLine(rs, a.x, a.y, to, f, tint);
            from = p;
        }
        to = p.x;
        if (k >= sel[1] or k >= text.len) break;
        k += std.unicode.utf8ByteSequenceLength(text[k]) catch 1;
    }
    fillLine(rs, from.?.x, from.?.y, to, f, tint);
}

fn fillLine(rs: dvui.RectScale, x0: f32, y: f32, x1: f32, f: dvui.Font, tint: dvui.Color) void {
    (dvui.Rect.Physical{ .x = rs.r.x + x0 * rs.s, .y = rs.r.y + y * rs.s, .w = (x1 - x0) * rs.s, .h = f.lineHeight() * rs.s }).fill(.{}, .{ .color = .{ .color = tint } });
}

/// The byte of cell `cell` nearest (`x`, `y`), the table's units.
pub fn offsetAt(g: GalleyTable, t: FlowTable, f: dvui.Font, cell: u32, x: f32, y: f32) u32 {
    const text = cellText(t, cell);
    const h = f.lineHeight();
    var best: u32 = 0;
    var least = std.math.inf(f32);
    var k: u32 = 0;
    while (true) {
        const p = placeOf(g, t, f, cell, k);
        // On its own line first.
        const d = @abs(p.x - x) + 1e4 * @max(0, @max(p.y - y, y - p.y - h));
        if (d < least) {
            least = d;
            best = k;
        }
        if (k >= text.len) return best;
        k += std.unicode.utf8ByteSequenceLength(text[k]) catch 1;
    }
}

/// The table the caret was drawn in last: how it is laid out again, for
/// the lines its text is on.
var laid: ?struct { index: usize, font: dvui.Font, width: f32 } = null;

/// Places stops `sts` of cell `e` of a table in flow `f` as the flow's
/// editor shows them (`writing.zig` gives the caret's motions this).
pub fn cellLines(f: kit.InFlow, e: kit.InCell, sts: []kit.Stop) void {
    const l = laid orelse return;
    if (l.index != e.index) return;
    const t = kit.cell.tableOf(&doc.state.model, .{ .flow = f, .cell = e }) orelse return;
    const g = layGalleyTable(dvui.currentWindow().arena(), t, e.index, l.font, l.width) catch return;
    if (e.cell >= (g.ys.len - 1) * (g.xs.len - 1)) return;
    for (sts) |*st| {
        const p = placeOf(g, t, l.font, e.cell, st.offset);
        st.segment = p.line;
        st.along = p.x;
    }
}
