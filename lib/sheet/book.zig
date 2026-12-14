//! A document's sheets on the grids references resolve through: each
//! sheet's rows and columns (their IDs, the tracks of
//! `LegendSheet.cells`) numbered for its grid, its kept ranges interned,
//! and every cell with something in it placed. The `Book` over them is
//! zliveval's reference provider: formulas name cells through it, read
//! their values and print their current addresses and names.
//!
//! Derived, never saved: made again whenever the sheets' shape changes
//! (`Calc`). A formula keeps what its references name as `RefTarget`s
//! (sheet, row ID, column ID; or a kept range's ID): `handleOf` turns one
//! into zliveval's reference for this build, `targetOf` back. Ranges first
//! named in a formula are kept in their sheet (`keep`).

const std = @import("std");
const core = @import("graven_core");
pub const live = @import("zparades").zliveval;
const model = @import("model.zig");

const Allocator = std.mem.Allocator;
const cells = @import("cells/root.zig");
const refs = cells.refs;
const Grid = cells.Grid;
const CellId = cells.CellId;
const RangeId = cells.grid.RangeId;
const TrackId = cells.grid.TrackId;
const Sheet = model.LegendSheet;
const Id = core.Id;
const RefTarget = model.RefTarget;

/// A cell by place: sheet index, grid row, grid column (A1 = 0, 0).
pub const Place = struct { s: u32, r: u32, c: u32 };

/// A sheet of another document of the project (a workbook's) that this
/// document's formulas may name: read-only here, its cells' values from
/// its own document (`value`), its key carrying that document's project
/// number (`refs.sheetKey`).
pub const Lent = struct {
    /// The document's project number (`graven_project.Part.number`).
    home: u32,
    sheet: *const Sheet,
    ctx: *const anyopaque,
    /// A cell's value, by grid row and column (A1 = 0, 0).
    value: *const fn (ctx: *const anyopaque, sheet: *const Sheet, r: u32, c: u32) live.Value,
};

pub const Books = struct {
    a: Allocator,
    /// This document's sheets, then the lent ones (`lent`), as copies.
    sheets: []Sheet,
    /// How many of `sheets` are this document's own.
    host: usize = 0,
    lent: []const Lent = &.{},
    grids: std.ArrayList(*Grid) = .empty,
    book: refs.Book,
    /// Content handles: the place of each cell placed on a grid.
    spots: std.ArrayList(Place) = .empty,
    numbers: std.ArrayList(Numbers) = .empty,
    /// Ranges formulas named for the first time, to keep in their sheets.
    new_ranges: std.ArrayList(struct { sheet: u32, range: model.KeptRange }) = .empty,
    /// Values arrays spilled into cells (the calc's), read before a
    /// cell's own.
    spill: ?*const std.AutoHashMapUnmanaged(Place, live.Value) = null,

    /// Per sheet: its rows' and columns' IDs numbered for its grid, and
    /// its kept ranges by ID.
    const Numbers = struct {
        num: std.AutoHashMapUnmanaged(Id, u32) = .empty,
        /// By number (0: none).
        ids: std.ArrayList(Id) = .empty,
        range_of: std.AutoHashMapUnmanaged(Id, RangeId) = .empty,
        kept_of: std.AutoHashMapUnmanaged(RangeId, Id) = .empty,

        fn number(n: *Numbers, a: Allocator, id: Id) Allocator.Error!u32 {
            if (id != .none) if (n.num.get(id)) |k| return k;
            const k: u32 = @intCast(n.ids.items.len);
            try n.ids.append(a, id);
            if (id != .none) try n.num.put(a, id, k);
            return k;
        }

        fn track(n: *const Numbers, id: Id) ?TrackId {
            return @enumFromInt(n.num.get(id) orelse return null);
        }

        fn idOf(n: *const Numbers, t: TrackId) Id {
            const k = @intFromEnum(t);
            return if (k < n.ids.items.len) n.ids.items[k] else .none;
        }
    };

    /// Grids of `sheets` as they are (`ensureTracks` done), in `a`.
    pub fn make(a: Allocator, own: []const Sheet, lent: []const Lent) Allocator.Error!*Books {
        const bs = try a.create(Books);
        const sheets = try a.alloc(Sheet, own.len + lent.len);
        @memcpy(sheets[0..own.len], own);
        for (lent, sheets[own.len..]) |l, *sh| sh.* = l.sheet.*;
        bs.* = .{ .a = a, .sheets = sheets, .host = own.len, .lent = try a.dupe(Lent, lent), .book = undefined };
        bs.book = .init(a, .{ .ctx = bs, .value = value, .text = text, .same = same, .spell = spell });
        for (sheets, 0..) |*sh, si| {
            var n: Numbers = .{};
            try n.ids.append(a, .none);
            const row_ids = try sh.rowTracks(a);
            const rows = try a.alloc(u32, row_ids.len);
            for (row_ids, rows) |id, *k| k.* = try n.number(a, id);
            const col_ids = try sh.trackIds(a, .cols);
            const cols = try a.alloc(u32, col_ids.len);
            for (col_ids, cols) |id, *k| k.* = try n.number(a, id);
            const g = try a.create(Grid);
            g.* = try .initTracks(a, rows, cols, @intCast(n.ids.items.len), &.{}, &.{});
            for (sh.kept_ranges.items) |kr| {
                const r = try bs.legacyRange(g, &n, kr) orelse continue;
                const rid = try g.range(r);
                try n.range_of.put(a, kr.id, rid);
                const gop = try n.kept_of.getOrPut(a, rid);
                if (!gop.found_existing) gop.value_ptr.* = kr.id;
            }
            try bs.numbers.append(a, n);
            try bs.grids.append(a, g);
            try bs.book.put(bs.keyAt(si), sh.name, g);
            var it = sh.eachCell();
            while (it.next()) |e| {
                if (e.row >= sh.grid.items.len) continue;
                if (std.mem.trim(u8, e.cell.text, " ").len == 0) continue;
                try bs.placeAt(@intCast(si), @intCast(e.row), @intCast(e.col));
            }
        }
        return bs;
    }

    fn legacyRange(_: *Books, g: *Grid, n: *const Numbers, kr: model.KeptRange) Allocator.Error!?cells.grid.Range {
        return switch (kr.kind) {
            .cells => .{ .cells = .{
                try g.cellOn(n.track(kr.a[0]) orelse return null, n.track(kr.a[1]) orelse return null),
                try g.cellOn(n.track(kr.b[0]) orelse return null, n.track(kr.b[1]) orelse return null),
            } },
            .rows => .{ .rows = .{ n.track(kr.a[0]) orelse return null, n.track(kr.b[0]) orelse return null } },
            .cols => .{ .cols = .{ n.track(kr.a[1]) orelse return null, n.track(kr.b[1]) orelse return null } },
        };
    }

    fn sheetIndex(bs: *const Books, k: refs.SheetKey) ?usize {
        for (0..bs.sheets.len) |si| if (bs.keyAt(si) == k) return si;
        return null;
    }

    /// Sheet `si`'s key: its own number, and for a lent sheet its
    /// document's project number.
    pub fn keyAt(bs: *const Books, si: usize) refs.SheetKey {
        const own = key(&bs.sheets[si]);
        if (si < bs.host) return own;
        return refs.sheetKey(bs.lent[si - bs.host].home, refs.localOf(own));
    }

    /// This document's own sheets as they are now (they may have moved).
    pub fn setOwn(bs: *Books, own: []const Sheet) void {
        @memcpy(bs.sheets[0..@min(own.len, bs.host)], own[0..@min(own.len, bs.host)]);
    }

    /// The reference, for this build, to what `t` names (`#REF!` when it
    /// is gone: a sheet, row or column removed, a cell landed on).
    pub fn handleOf(bs: *Books, t: RefTarget) Allocator.Error!live.Ref {
        const dead = refs.cellRef(t.sheet, .none);
        const si = bs.sheetIndex(t.sheet) orelse return dead;
        const n = &bs.numbers.items[si];
        const g = bs.grids.items[si];
        return switch (t.kind) {
            .dead => dead,
            .cell => refs.cellRef(t.sheet, try g.cellOn(n.track(t.a) orelse return dead, n.track(t.b) orelse return dead)),
            .range => refs.rangeRef(t.sheet, n.range_of.get(t.a) orelse return dead),
        };
    }

    /// What reference `r` names, to keep in a formula. A range named for
    /// the first time is kept in its sheet (by `keep`).
    pub fn targetOf(bs: *Books, r: live.Ref) Allocator.Error!RefTarget {
        const d = refs.decode(r);
        const si = bs.sheetIndex(d.sheet) orelse return .{};
        const n = &bs.numbers.items[si];
        const g = bs.grids.items[si];
        switch (d.kind) {
            .cell => {
                const t = g.tracksOf(@enumFromInt(d.id));
                const row = n.idOf(t[0]);
                const col = n.idOf(t[1]);
                if (row == .none or col == .none) return .{};
                return .cellAt(d.sheet, row, col);
            },
            .range => {
                const rid: RangeId = @enumFromInt(d.id);
                if (n.kept_of.get(rid)) |id| return .{ .kind = .range, .sheet = d.sheet, .a = id };
                var kr: model.KeptRange = .{ .id = Id.fresh(), .kind = .cells };
                switch (g.rangeOf(rid)) {
                    .cells => |c| {
                        const ta = g.tracksOf(c[0]);
                        const tb = g.tracksOf(c[1]);
                        kr.a = .{ n.idOf(ta[0]), n.idOf(ta[1]) };
                        kr.b = .{ n.idOf(tb[0]), n.idOf(tb[1]) };
                    },
                    .rows => |t| {
                        kr.kind = .rows;
                        kr.a[0] = n.idOf(t[0]);
                        kr.b[0] = n.idOf(t[1]);
                    },
                    .cols => |t| {
                        kr.kind = .cols;
                        kr.a[1] = n.idOf(t[0]);
                        kr.b[1] = n.idOf(t[1]);
                    },
                }
                try n.kept_of.put(bs.a, rid, kr.id);
                try n.range_of.put(bs.a, kr.id, rid);
                try bs.new_ranges.append(bs.a, .{ .sheet = @intCast(si), .range = kr });
                return .{ .kind = .range, .sheet = d.sheet, .a = kr.id };
            },
        }
    }

    /// A sheet's key as its own part's formulas name it: part 0 (this
    /// part), the sheet's ID as its number in the part. Another part's
    /// formulas would name it with this part's project number in the high
    /// bits (`refs.sheetKey`; not evaluated yet).
    pub fn key(sh: *const Sheet) refs.SheetKey {
        return sh.refKey();
    }

    pub fn provider(bs: *Books) live.Provider {
        return bs.book.provider();
    }

    /// The sheet unqualified references in a formula mean.
    pub fn setCurrent(bs: *Books, s: u32) void {
        bs.book.current = bs.keyAt(s);
    }

    /// The cell at `pl` (made if need be), as a reference.
    pub fn refAt(bs: *Books, pl: Place) Allocator.Error!live.Ref {
        const g = bs.grids.items[pl.s];
        return refs.cellRef(bs.keyAt(pl.s), try g.cellAt(pl.r, pl.c));
    }

    /// The cell at `pl` as a reference if it was ever made.
    pub fn peekAt(bs: *const Books, pl: Place) ?live.Ref {
        const g = bs.grids.items[pl.s];
        if (pl.r >= g.rows.len() or pl.c >= g.cols.len()) return null;
        return refs.cellRef(bs.keyAt(pl.s), g.peek(pl.r, pl.c) orelse return null);
    }

    /// Where a cell reference's cell is now (null: gone, or a range).
    pub fn placeOf(bs: *const Books, r: live.Ref) ?Place {
        const d = refs.decode(r);
        if (d.kind != .cell) return null;
        for (0..bs.sheets.len) |si| if (bs.keyAt(si) == d.sheet) {
            const p = bs.grids.items[si].pos(@enumFromInt(d.id)) orelse return null;
            return .{ .s = @intCast(si), .r = p[0], .c = p[1] };
        };
        return null;
    }

    /// Sheet `s` of these (by place): this document's own (its index
    /// among them), or a lent one (its document's project number and the
    /// sheet's ID there).
    pub fn sheetAt(bs: *const Books, s: u32) union(enum) { own: usize, lent: struct { home: u32, id: core.ObjectId } } {
        if (s < bs.host) return .{ .own = s };
        const l = bs.lent[s - bs.host];
        return .{ .lent = .{ .home = l.home, .id = l.sheet.id } };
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

    /// The ranges formulas named for the first time, kept in their
    /// sheets (so a saved formula's target finds its range again).
    pub fn keep(bs: *Books, sheets: []Sheet, al: Allocator) Allocator.Error!void {
        // (A range in a lent sheet is not kept: that sheet is another
        // document's.)
        for (bs.new_ranges.items) |nr| if (nr.sheet < sheets.len) try sheets[nr.sheet].kept_ranges.append(al, nr.range);
        bs.new_ranges.clearRetainingCapacity();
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
        if (bs.spill) |sp| if (sp.get(pl)) |v| return v;
        if (pl.s >= bs.host) {
            const l = bs.lent[pl.s - bs.host];
            return l.value(l.ctx, l.sheet, pl.r, pl.c);
        }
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

/// Cut and pasted (Excel): the block of `rows` × `cols` cells at `row`,
/// `col` of `sheets[from]` moves, wrappers and all, to `to_row`, `to_col`
/// of `sheets[to]` (the same sheet or another), its place left empty.
/// Every reference to a moved cell, in any sheet's formula, follows it;
/// one to a cell landed on reads #REF!; a moved formula's references to
/// cells left behind keep naming them, printed with their sheet's name.
/// On one sheet a range moved whole moves with it; across sheets ranges
/// stay on their sheet. The sheets' `moves` change, so the calculation is
/// made again.
pub fn moveAcross(al: Allocator, sheets: []Sheet, from: usize, row: usize, col: usize, rows: usize, cols: usize, to: usize, to_row: usize, to_col: usize) Allocator.Error!void {
    if (rows == 0 or cols == 0) return;
    var moved: std.ArrayList(model.Moved) = .empty;
    var landed: std.ArrayList(RefTarget) = .empty;
    if (from == to) {
        try sheets[from].moveBlock(al, row, col, rows, cols, to_row, to_col, &moved, &landed);
    } else {
        const a = &sheets[from];
        const b = &sheets[to];
        try a.growTo(al, row + rows - 1, col + cols - 1);
        try b.growTo(al, to_row + rows - 1, to_col + cols - 1);
        try a.ensureTracks(al);
        try b.ensureTracks(al);
        const ka = a.refKey();
        const kb = b.refKey();
        // Taken out first, then put down: the content keeps its ID.
        const Taken = struct { id: Id, cell: model.Cell };
        const taken = try al.alloc(?Taken, rows * cols);
        for (0..rows) |r| for (0..cols) |c| {
            const dst: RefTarget = .cellAt(kb, b.trackAt(.rows, to_row + r), b.trackAt(.cols, to_col + c));
            try moved.append(al, .{ .from = .cellAt(ka, a.trackAt(.rows, row + r), a.trackAt(.cols, col + c)), .to = dst });
            try landed.append(al, dst);
            taken[r * cols + c] = if (a.takeContent(row + r, col + c)) |t| .{ .id = t.id, .cell = t.cell } else null;
        };
        for (0..rows) |r| for (0..cols) |c| {
            b.clearCell(to_row + r, to_col + c);
            if (taken[r * cols + c]) |t| try b.putContent(al, to_row + r, to_col + c, t.id, t.cell);
        };
        a.moves +%= 1;
        b.moves +%= 1;
    }
    try model.followMoves(sheets, al, moved.items, landed.items);
}
