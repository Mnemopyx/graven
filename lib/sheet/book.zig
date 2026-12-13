//! A document's sheets on `graven_core`'s grids (Mnemopyx, 2026-12-12):
//! each sheet's rows and columns as the tracks it keeps (`SheetRow.track`,
//! `LegendSheet.col_tracks`), the cells references have named as its cell
//! table (`LegendSheet.cell_tracks`), and every cell with something in it
//! placed on its grid. The `Book` over them is zliveval's reference
//! provider: formulas name cells by ID through it, read their values and
//! print their current addresses and names.
//!
//! Derived, never saved: made again whenever the sheets' shape changes
//! (`Calc`). Only the cell table it adds to is written back to the
//! sheets (`keep`), so a reference saved in a formula finds its cell.

const std = @import("std");
const core = @import("graven_core");
const live = @import("zparades").zliveval;
const model = @import("model.zig");

const Allocator = std.mem.Allocator;
const cells = @import("cells/root.zig");
const refs = cells.refs;
const Grid = cells.Grid;
const CellId = cells.CellId;
const Sheet = model.LegendSheet;

/// A cell by place: sheet index, grid row, grid column (A1 = 0, 0).
pub const Place = struct { s: u32, r: u32, c: u32 };

pub const Books = struct {
    a: Allocator,
    sheets: []const Sheet,
    grids: std.ArrayList(*Grid) = .empty,
    book: refs.Book,
    /// Content handles: the place of each cell placed on a grid.
    spots: std.ArrayList(Place) = .empty,

    /// Grids of `sheets` as they are (`ensureTracks` done), in `a`.
    pub fn make(a: Allocator, sheets: []const Sheet) Allocator.Error!*Books {
        const bs = try a.create(Books);
        bs.* = .{ .a = a, .sheets = sheets, .book = undefined };
        bs.book = .init(a, .{ .ctx = bs, .value = value, .text = text, .same = same, .spell = spell });
        for (sheets, 0..) |*sh, si| {
            const rows = try sh.rowTracks(a);
            const g = try a.create(Grid);
            g.* = try .initTracks(a, rows, sh.col_tracks.items, sh.next_track, sh.cell_tracks.items, sh.ranges.items);
            try bs.grids.append(a, g);
            try bs.book.put(key(sh), sh.name, g);
            for (sh.grid.items, 0..) |r, ri| for (r.cells.items, 0..) |c, ci| {
                if (ci >= g.cols.len()) break;
                if (std.mem.trim(u8, c.text, " ").len == 0) continue;
                try bs.placeAt(@intCast(si), @intCast(ri), @intCast(ci));
            };
        }
        return bs;
    }

    /// A sheet's key as its own part's formulas name it: part 0 (this
    /// part), the sheet's ID as its number in the part. Another part's
    /// formulas would name it with this part's project number in the high
    /// bits (`refs.sheetKey`; not evaluated yet).
    pub fn key(sh: *const Sheet) refs.SheetKey {
        return refs.sheetKey(0, @intCast(@intFromEnum(sh.id) & refs.max_local_sheet));
    }

    pub fn provider(bs: *Books) live.Provider {
        return bs.book.provider();
    }

    /// The sheet unqualified references in a formula mean.
    pub fn setCurrent(bs: *Books, s: u32) void {
        bs.book.current = key(&bs.sheets[s]);
    }

    /// The cell at `pl` (made if need be), as a reference.
    pub fn refAt(bs: *Books, pl: Place) Allocator.Error!live.Ref {
        const g = bs.grids.items[pl.s];
        return refs.cellRef(key(&bs.sheets[pl.s]), try g.cellAt(pl.r, pl.c));
    }

    /// The cell at `pl` as a reference if it was ever made.
    pub fn peekAt(bs: *const Books, pl: Place) ?live.Ref {
        const g = bs.grids.items[pl.s];
        if (pl.r >= g.rows.len() or pl.c >= g.cols.len()) return null;
        return refs.cellRef(key(&bs.sheets[pl.s]), g.peek(pl.r, pl.c) orelse return null);
    }

    /// Where a cell reference's cell is now (null: gone, or a range).
    pub fn placeOf(bs: *const Books, r: live.Ref) ?Place {
        const d = refs.decode(r);
        if (d.kind != .cell) return null;
        for (bs.sheets, 0..) |*sh, si| if (key(sh) == d.sheet) {
            const p = bs.grids.items[si].pos(@enumFromInt(d.id)) orelse return null;
            return .{ .s = @intCast(si), .r = p[0], .c = p[1] };
        };
        return null;
    }

    /// The cell at `pl` placed (it has content now) or taken off (empty).
    pub fn content(bs: *Books, pl: Place, filled: bool) Allocator.Error!void {
        const g = bs.grids.items[pl.s];
        if (pl.r >= g.rows.len() or pl.c >= g.cols.len()) return;
        if (filled) {
            if (g.peek(pl.r, pl.c)) |c| if (g.placement(c) != null) return;
            try bs.placeAt(pl.s, pl.r, pl.c);
        } else if (g.peek(pl.r, pl.c)) |c| _ = g.take(c);
    }

    fn placeAt(bs: *Books, s: u32, r: u32, c: u32) Allocator.Error!void {
        const g = bs.grids.items[s];
        const id = try g.cellAt(r, c);
        try g.place(id, .{ .content = @intCast(bs.spots.items.len) });
        try bs.spots.append(bs.a, .{ .s = s, .r = r, .c = c });
    }

    /// The cells the grids made since the sheets were read, written into
    /// the sheets' cell tables (so saved references find them again).
    pub fn keep(bs: *const Books, sheets: []Sheet, al: Allocator) Allocator.Error!void {
        for (sheets, bs.grids.items) |*sh, g| {
            const have = sh.cell_tracks.items.len;
            if (g.tracks.items.len - 1 > have) for (g.tracks.items[1 + have ..]) |t| {
                try sh.cell_tracks.append(al, .{ @intFromEnum(t[0]), @intFromEnum(t[1]) });
            };
            const hr = sh.ranges.items.len;
            if (g.ranges.items.len > hr) for (hr..g.ranges.items.len) |k| {
                try sh.ranges.append(al, g.saved(@enumFromInt(k)));
            };
        }
    }

    // ------------------------------------------------------------ hooks

    fn of(ctx: *anyopaque) *Books {
        return @ptrCast(@alignCast(ctx));
    }

    fn cellText(bs: *const Books, content_: u32) []const u8 {
        const pl = bs.spots.items[content_];
        const sh = &bs.sheets[pl.s];
        if (sh.covered(pl.r, pl.c)) return "";
        return sh.gridCell(pl.r, pl.c);
    }

    fn text(ctx: *anyopaque, _: refs.SheetKey, content_: u32) []const u8 {
        return of(ctx).cellText(content_);
    }

    /// A cell's value as typed (a formula's comes from the program; one
    /// read here has none: its formula failed).
    fn value(ctx: *anyopaque, _: refs.SheetKey, content_: u32) live.Value {
        const bs = of(ctx);
        const pl = bs.spots.items[content_];
        return valueOf(&bs.sheets[pl.s], pl.r, pl.c, bs.cellText(content_));
    }

    fn same(_: *anyopaque, shown: []const u8, written: []const u8, what: refs.Naming) bool {
        return switch (what) {
            .col => model.titlePartIs(shown, written),
            else => model.namePartIs(shown, written),
        };
    }

    /// A name as written in a formula: each character that cannot be in
    /// one as `_`; a column's title without its unit (`namePartIs`).
    fn spell(_: *anyopaque, shown: []const u8, what: refs.Naming, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
        const t = if (what == .col) Sheet.stripUnit(shown) else shown;
        for (t) |ch| try out.append(gpa, if (std.ascii.isAlphanumeric(ch) or ch == '_') ch else '_');
    }
};

/// What a cell's text `t` reads as in a formula: empty 0, a number in
/// its column's base unit, text in a general column; a formula (here
/// with no result) or anything else `#VALUE!`.
pub fn valueOf(sh: *const Sheet, r: u32, c: u32, raw: []const u8) live.Value {
    _ = r;
    const t = std.mem.trim(u8, raw, " ");
    if (t.len == 0) return .{ .num = 0 };
    const ms = sh.gridFormat(c);
    if (t[0] == '=') return .{ .err = .value };
    if (ms.value(t)) |x| return .{ .num = x };
    return if (ms.kind == .general or ms.kind == .markup) .{ .text = t } else .{ .err = .value };
}

/// Cut and pasted on another sheet (Excel): the block of `rows` × `cols`
/// cells at `row`, `col` of `sheets[from]` moves, wrappers and all, to
/// `to_row`, `to_col` of `sheets[to]`, its place on `from` left empty.
/// Every reference to a moved cell, in any sheet's formula, follows it to
/// the other sheet (its program and noted spans rewritten in place); one to
/// a cell landed on reads #REF!; a moved formula's references to cells
/// left behind keep naming them, printed with their sheet's name. Ranges
/// stay on their sheet. Both sheets' `moves` change, so the calculation
/// is made again.
pub fn moveAcross(al: Allocator, sheets: []Sheet, from: usize, row: usize, col: usize, rows: usize, cols: usize, to: usize, to_row: usize, to_col: usize) Allocator.Error!void {
    if (rows == 0 or cols == 0) return;
    if (from == to) return sheets[from].moveCells(al, row, col, rows, cols, to_row, to_col);
    const a = &sheets[from];
    const b = &sheets[to];
    try a.growTo(al, row + rows - 1, col + cols - 1);
    try b.growTo(al, to_row + rows - 1, to_col + cols - 1);
    try a.ensureTracks(al);
    try b.ensureTracks(al);
    for (a.grid.items) |*r| try r.pad(al, a.columnCount());
    for (b.grid.items) |*r| try r.pad(al, b.columnCount());
    const Pair = [2]u32;
    const Map = struct {
        from: live.Ref,
        to: live.Ref,
    };
    var map: std.ArrayList(Map) = .empty;
    const ka = Books.key(a);
    const kb = Books.key(b);
    for (0..rows) |r| for (0..cols) |c| {
        const src: Pair = .{ a.grid.items[row + r].track, a.col_tracks.items[col + c] };
        const dst: Pair = .{ b.grid.items[to_row + r].track, b.col_tracks.items[to_col + c] };
        // The cells on `to` landed on: gone (their references read #REF!).
        for (b.cell_tracks.items) |*t| if (t[0] == dst[0] and t[1] == dst[1]) {
            t.* = .{ 0, 0 };
        };
        // Each ID naming the moved cell: a new one there.
        var fresh: ?live.Ref = null;
        for (a.cell_tracks.items, 0..) |t, i| if (t[0] == src[0] and t[1] == src[1]) {
            if (fresh == null) {
                try b.cell_tracks.append(al, dst);
                fresh = refs.cellRef(kb, @enumFromInt(@as(u32, @intCast(b.cell_tracks.items.len))));
            }
            try map.append(al, .{ .from = refs.cellRef(ka, @enumFromInt(@as(u32, @intCast(i + 1)))), .to = fresh.? });
        };
        const cell = &a.grid.items[row + r].cells.items[col + c];
        b.grid.items[to_row + r].cells.items[to_col + c] = cell.*;
        cell.* = .{};
    };
    const Ctx = struct {
        map: []const Map,
        fn f(cx: @This(), r: live.Ref) ?live.Ref {
            for (cx.map) |m| if (m.from == r) return m.to;
            return null;
        }
    };
    const cx: Ctx = .{ .map = map.items };
    if (map.items.len > 0) for (sheets) |*sh| for (sh.grid.items) |*sr| for (sr.cells.items) |*cell| {
        if (cell.program.len == 0) continue;
        const bytes = try al.dupe(u8, cell.program);
        const n = live.Builder.mapExprRefs(bytes, cx, Ctx.f) catch continue;
        if (n == 0) continue;
        cell.program = bytes;
        const spans = try al.dupe(model.RefSpan, cell.refs);
        for (spans) |*sp| if (cx.f(@enumFromInt(sp.ref))) |t| {
            sp.ref = @intFromEnum(t);
        };
        cell.refs = spans;
    };
    a.moves +%= 1;
    b.moves +%= 1;
}
