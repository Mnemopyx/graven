//! What is done with the caret in a cell of a table in a flow.

const std = @import("std");
const layout = @import("graven_layout");
const w = @import("root.zig");
const Maker = w.Maker;
const FlowTable = layout.model.FlowTable;

pub const To = enum {
    next,
    prev,
    /// The cell below; past the last row, one more.
    next_row,
    above,
    /// The cell below; past the last row, out of the table.
    below,
};

/// The caret in cell `cell` of the table that is item `index` of `f`'s
/// flow: the flow's own just after the table, where leaving it goes.
pub fn into(f: w.InFlow, index: usize, cell: u32, offset: u32) w.Caret {
    return .{ .flow = f.at(.{ .index = index + 1 }), .cell = .{ .index = index, .cell = cell, .offset = offset } };
}

/// The table the caret is in, as it stands.
pub fn tableOf(m: *const layout.model.Model, c: w.Caret) ?FlowTable {
    const f = c.flow orelse return null;
    const e = c.cell orelse return null;
    if (!m.hasParent(f.parent) or f.region >= m.regionsIn(f.parent).len) return null;
    const items = m.flowItems(f.parent, f.region);
    if (e.index >= items.len or items[e.index].what != .table) return null;
    return items[e.index].what.table;
}

pub fn make(m: *Maker, act: w.Act) Maker.Error!void {
    const t = tableOf(m.text.m, m.caret) orelse {
        m.caret.cell = null;
        return;
    };
    const e = &m.caret.cell.?;
    const text = textOf(t, e.cell);
    const at = @min(e.offset, @as(u32, @intCast(text.len)));
    const total = t.rows() * t.cols;
    const picked = e.selection();
    const over = picked orelse [2]u32{ at, at };
    switch (act) {
        .type => |s| try put(m, text, over, s),
        .paste => |p| {
            // A cell is one line.
            const line = try m.a.dupe(u8, p.text);
            std.mem.replaceScalar(u8, line, '\n', ' ');
            try put(m, text, over, line);
            m.moved = true;
        },
        .erase => |x| {
            const r: [2]u32 = if (picked) |p| p else switch (x) {
                .by => |by| blk: {
                    const sts = try stopsOf(m, e.*, text);
                    const to = sts[layout.caret.motion(sts, find(sts, at), by, null)].offset;
                    break :blk .{ @min(at, to), @max(at, to) };
                },
                .line => .{ 0, @intCast(text.len) },
                .line_end => .{ at, @intCast(text.len) },
            };
            if (r[0] != r[1]) try put(m, text, r, "");
        },
        .go => |g| try go(m, t, text, g.by, g.select),
        .select_all => {
            to_(e, @intCast(text.len));
            if (text.len > 0) e.anchor = 0;
        },
        .unselect => e.anchor = null,
        .byte => |b| {
            const from = e.anchor orelse at;
            to_(e, @min(b.at, @as(u32, @intCast(text.len))));
            if (b.select) e.anchor = from;
        },
        .cell => |to| switch (to) {
            .prev => if (e.cell > 0) toCell(m, t, e.cell - 1),
            .above => if (e.cell >= t.cols) toCell(m, t, e.cell - @as(u32, @intCast(t.cols))),
            .below => if (e.cell + t.cols < total) toCell(m, t, e.cell + @as(u32, @intCast(t.cols))) else return leave(m, t),
            .next, .next_row => {
                const cell = e.cell + (if (to == .next) 1 else @as(u32, @intCast(t.cols)));
                // Past the last: a row more.
                if (cell >= total) try m.edit(.{ .set_cell = .{ .index = e.index, .cell = cell, .text = "" } });
                toCell(m, t, cell);
            },
        },
        .reshape => |r| {
            const row = e.cell / t.cols;
            const col = e.cell % t.cols;
            const own = if (r.column) col else row;
            const nt = try reshaped(m.a, t, r.add, r.column, if (r.add) own + 1 else own) orelse return;
            try m.edit(.{ .set_table = .{ .index = e.index, .table = nt } });
            const nrow = if (r.add and !r.column) row + 1 else @min(row, nt.rows() - 1);
            const ncol = if (r.add and r.column) col + 1 else @min(col, nt.cols - 1);
            e.cell = @intCast(nrow * nt.cols + ncol);
            to_(e, 0);
        },
        .leave_table => return leave(m, t),
        else => {},
    }
}

fn textOf(t: FlowTable, cell: usize) []const u8 {
    return if (cell < t.cells.len) t.cells[cell] else "";
}

/// `s` put in the cell's text in place of `r` of it.
fn put(m: *Maker, text: []const u8, r: [2]u32, s: []const u8) Maker.Error!void {
    const e = &m.caret.cell.?;
    try m.edit(.{ .set_cell = .{ .index = e.index, .cell = e.cell, .text = try std.mem.concat(m.a, u8, &.{ text[0..r[0]], s, text[r[1]..] }) } });
    to_(e, r[0] + @as(u32, @intCast(s.len)));
    m.joins = true;
}

/// The caret at the end of cell `cell`.
fn toCell(m: *Maker, t: FlowTable, cell: u32) void {
    const e = &m.caret.cell.?;
    e.cell = cell;
    to_(e, @intCast(textOf(t, cell).len));
}

/// The caret at byte `at` of its cell, nothing selected.
fn to_(e: *w.InCell, at: u32) void {
    e.offset = at;
    e.anchor = null;
    e.column = null;
}

/// The motions every text's caret has, over the cell's own stops, as it
/// shows; past the cell's ends, into the cell beside, above or below.
fn go(m: *Maker, t: FlowTable, text: []const u8, by: w.Motion, select: bool) Maker.Error!void {
    const e = &m.caret.cell.?;
    // Without selecting, a selection falls to its start or its end first.
    if (!select and (by == .char_prev or by == .char_next)) if (e.selection()) |r| return to_(e, if (by == .char_prev) r[0] else r[1]);
    const sts = try stopsOf(m, e.*, text);
    const i = find(sts, e.offset);
    const j = layout.caret.motion(sts, i, by, e.column);
    if (!select) switch (by) {
        .char_prev, .word_prev => if (i == 0) {
            if (e.cell > 0) toCell(m, t, e.cell - 1);
            return;
        },
        .char_next, .word_next => if (i + 1 == sts.len) {
            if (e.cell + 1 < t.rows() * t.cols) {
                toCell(m, t, e.cell + 1);
                to_(e, 0);
            }
            return;
        },
        .line_up, .line_down => {
            const column = e.column orelse sts[i].along;
            const last = sts[if (by == .line_up) 0 else sts.len - 1].segment;
            if (sts[i].segment != last) {
                to_(e, sts[j].offset);
            } else {
                const was = e.cell;
                try make(m, .{ .cell = if (by == .line_up) .above else .below });
                if (m.caret.cell == null) return;
                // (There is none above the first row.)
                if (e.cell == was) return;
                const there = try stopsOf(m, e.*, textOf(t, e.cell));
                const line = there[if (by == .line_up) there.len - 1 else 0].segment;
                var best: ?w.Stop = null;
                for (there) |st| {
                    if (st.segment != line) continue;
                    if (best == null or @abs(st.along - column) < @abs(best.?.along - column)) best = st;
                }
                to_(e, best.?.offset);
            }
            e.column = column;
            return;
        },
        else => {},
    };
    const from = e.anchor orelse e.offset;
    const column = if (by == .line_up or by == .line_down) e.column orelse sts[i].along else null;
    to_(e, sts[j].offset);
    e.column = column;
    if (select) e.anchor = from;
}

/// Every place for the caret in the text of cell `e`, as it shows.
fn stopsOf(m: *Maker, e: w.InCell, text: []const u8) Maker.Error![]w.Stop {
    const f = m.caret.flow.?;
    var out: std.ArrayList(w.Stop) = .empty;
    var k: u32 = 0;
    while (true) : (k = after(text, k)) {
        try out.append(m.a, .{ .index = 0, .offset = k, .parent = f.parent, .along = @floatFromInt(out.items.len) });
        if (k >= text.len) break;
    }
    layout.caret.mark(out.items, &.{.{ .what = .{ .run = .{ .content = text } } }});
    m.text.lines(f, e, out.items);
    return out.items;
}

fn find(sts: []const w.Stop, at: u32) usize {
    return layout.caret.at(sts, .{ .index = 0, .offset = at }).?;
}

/// Out of the table, after the break that follows it. A last row left
/// empty (Tab past the end, then nothing typed) goes, as long as one of
/// the table's own rows stays.
fn leave(m: *Maker, t: FlowTable) Maker.Error!void {
    const e = m.caret.cell.?;
    const f = &m.caret.flow.?;
    const rows = t.rows();
    if (rows > @as(usize, if (t.header) 2 else 1)) {
        const empty = for (t.cells[(rows - 1) * t.cols ..]) |c| {
            if (c.len > 0) break false;
        } else true;
        if (empty) if (try reshaped(m.a, t, false, false, rows - 1)) |nt| try m.edit(.{ .set_table = .{ .index = e.index, .table = nt } });
    }
    f.* = f.at(.{ .index = @min(e.index + 2, m.text.m.flowItems(f.parent, f.region).len) });
    m.caret.cell = null;
}

fn after(s: []const u8, at: u32) u32 {
    if (at >= s.len) return @intCast(s.len);
    var k = at + 1;
    while (k < s.len and (s[k] & 0xC0) == 0x80) k += 1;
    return k;
}

/// Table `t` with a row or a column put in at `at`, or taken out; null:
/// there would be none left.
fn reshaped(a: std.mem.Allocator, t: FlowTable, add: bool, column: bool, at: usize) std.mem.Allocator.Error!?FlowTable {
    const rows = t.rows();
    const cols: usize = t.cols;
    const new_rows = if (column) rows else if (add) rows + 1 else rows -| 1;
    const new_cols = if (!column) cols else if (add) cols + 1 else cols -| 1;
    if (new_rows == 0 or new_cols == 0) return null;
    // Where line `k` of the new table was; null: it is new.
    const was = struct {
        fn f(k: usize, put_in: bool, there: usize) ?usize {
            if (k < there) return k;
            if (!put_in) return k + 1;
            return if (k == there) null else k - 1;
        }
    }.f;
    const cells = try a.alloc([]const u8, new_rows * new_cols);
    for (0..new_rows) |r| for (0..new_cols) |c| {
        const from_r = if (column) r else was(r, add, at);
        const from_c = if (column) was(c, add, at) else c;
        cells[r * new_cols + c] = if (from_r != null and from_c != null) t.cell(from_r.?, from_c.?) else "";
    };
    var out = t;
    out.cells = cells;
    out.cols = @intCast(new_cols);
    if (column) {
        const al = try a.alloc(layout.model.Align, new_cols);
        for (al, 0..) |*x, c| {
            const from = was(c, add, at);
            x.* = if (from != null and from.? < t.alignments.len) t.alignments[from.?] else .start;
        }
        out.alignments = al;
        out.columns = &.{};
    }
    return out;
}
