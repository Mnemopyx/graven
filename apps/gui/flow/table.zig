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

/// An action of mode `canvas.flow.table`; whether it was one.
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
        kact("text.table.row-up") => .{ .cell = .above },
        kact("text.table.row-down") => .{ .cell = .below },
        kact("text.table.caret-left") => .{ .go = .{ .by = .char_prev } },
        kact("text.table.caret-right") => .{ .go = .{ .by = .char_next } },
        kact("text.table.caret-start") => .{ .go = .{ .by = .line_start } },
        kact("text.table.caret-end") => .{ .go = .{ .by = .line_end } },
        kact("text.table.delete-back") => .{ .erase = .{ .by = .char_prev } },
        kact("text.table.delete-forward") => .{ .erase = .{ .by = .char_next } },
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
        const x = o.x + cx * s;
        const y = o.y + cy * s;
        text_cursor.draw(.{ .x = x, .y = y + wf.lineHeight() * s }, .{ .x = x, .y = y }, .{ .bold = wf.weight == .bold, .stem = text_cursor.stemOf(wf, s) });
    };
}
