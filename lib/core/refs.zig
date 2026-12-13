//! References to a project's grids, for zliveval (Mnemopyx, 2026-12-12):
//! `lib/core` registers into zliveval as its reference provider, so a
//! formula holds cells by ID and zliveval never learns about grids.
//!
//! A `Book` is the grids references can reach: every sheet of the
//! project, each under a key unique in the project (references reach
//! across documents within a project, never outside it). A reference
//! (`zliveval.Ref`, 64 bits) is a kind (cell or range), a sheet's key and
//! the cell's or range's ID in that sheet's grid.
//!
//! Text it reads and prints, Excel's forms in Graven's spelling:
//!
//!     A1  $A$1  A$1         a cell (`$`: kept when a formula is copied)
//!     A1:C9                 a range of cells
//!     B:D  $B:$B            whole columns
//!     Mine.A1  Mine.B:D     on sheet "Mine" (by its name now)
//!     M3.Pitch              by names: the row whose first cell reads
//!                           "M3", the column whose first cell reads
//!                           "Pitch" (held by ID, printed by the names it
//!                           has now; an address once a name is gone)
//!
//! Whole rows (`3:5`) are references too, but formula text reaches them
//! only after a sheet's name or a `$` (`Mine.3:5`, `$3:$5`): a digit
//! starts a number.

const std = @import("std");
const live = @import("zliveval");
const grid = @import("grid.zig");

const Allocator = std.mem.Allocator;
const Grid = grid.Grid;
const CellId = grid.CellId;
const RangeId = grid.RangeId;
const Box = grid.Box;
const Ref = live.Ref;
const RefFlags = live.RefFlags;

/// A sheet's key: unique in the project, kept for the sheet's life (30
/// bits: it shares a reference's 64 with the kind and an ID). Its high 10
/// bits are the part holding the sheet (its project number), its low 20
/// the sheet's number in that part. Part 0 is the part holding the
/// reference itself, so a part's references to its own sheets never
/// depend on the project it is in, and a part copied to another project
/// keeps them.
pub const SheetKey = u32;
pub const max_sheet_key: SheetKey = (1 << 30) - 1;
pub const max_part: u32 = (1 << 10) - 1;
pub const max_local_sheet: u32 = (1 << 20) - 1;

pub fn sheetKey(part: u32, local: u32) SheetKey {
    std.debug.assert(part <= max_part and local <= max_local_sheet);
    return (part << 20) | local;
}

/// The part a key names (0: the reference's own).
pub fn partOf(k: SheetKey) u32 {
    return k >> 20;
}

/// The sheet's number within its part.
pub fn localOf(k: SheetKey) u32 {
    return k & max_local_sheet;
}

pub const Kind = enum(u2) { cell = 0, range = 1 };

/// What a reference holds.
pub const Decoded = struct { kind: Kind, sheet: SheetKey, id: u32 };

pub fn encode(kind: Kind, sheet: SheetKey, id: u32) Ref {
    std.debug.assert(sheet <= max_sheet_key);
    return @enumFromInt((@as(u64, @intFromEnum(kind)) << 62) | (@as(u64, sheet) << 32) | id);
}

pub fn decode(r: Ref) Decoded {
    const x = @intFromEnum(r);
    return .{ .kind = @enumFromInt(@as(u2, @intCast(x >> 62))), .sheet = @intCast((x >> 32) & max_sheet_key), .id = @truncate(x) };
}

pub fn cellRef(sheet: SheetKey, c: CellId) Ref {
    return encode(.cell, sheet, @intFromEnum(c));
}

pub fn rangeRef(sheet: SheetKey, r: RangeId) Ref {
    return encode(.range, sheet, @intFromEnum(r));
}

/// What content means: the client's (a sheet's cell wrapper).
pub const Hooks = struct {
    ctx: *anyopaque,
    /// The value of content `content` on sheet `sheet`.
    value: *const fn (ctx: *anyopaque, sheet: SheetKey, content: u32) live.Value,
    /// Its text as shown (row and column names are read from it).
    text: *const fn (ctx: *anyopaque, sheet: SheetKey, content: u32) []const u8,
    /// A formula's new value for a cell (null: the client keeps none).
    write: ?*const fn (ctx: *anyopaque, sheet: SheetKey, cell: CellId, v: live.Value) void = null,
    /// Whether a name as shown (a sheet's name, a row's first cell, a
    /// column's first cell) is the one written in a formula (null: the
    /// same text, trimmed).
    same: ?*const fn (ctx: *anyopaque, shown: []const u8, written: []const u8, what: Naming) bool = null,
    /// How a name as shown is written in a formula (null: as it is, and
    /// only a name of one word is printed).
    spell: ?*const fn (ctx: *anyopaque, shown: []const u8, what: Naming, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void = null,
};

/// What a name names.
pub const Naming = enum { sheet, row, col };

pub const Sheet = struct { key: SheetKey, name: []const u8, grid: *Grid };

/// A reference as found in a formula's text: where, and what it names.
pub const Noted = struct { at: u32, len: u32, ref: Ref, flags: RefFlags };

pub const Book = struct {
    gpa: Allocator,
    sheets: std.ArrayList(Sheet) = .empty,
    /// The sheet unqualified text means (the formula's own).
    current: SheetKey = 0,
    hooks: Hooks,
    /// Ranges zliveval reads (`covering` looks at these only).
    watched: std.AutoHashMapUnmanaged(Ref, void) = .empty,
    /// Watched ranges' blocks, kept until positions change.
    boxes: std.ArrayList(struct { ref: Ref, sheet: SheetKey, box: Box }) = .empty,
    boxes_at: u64 = std.math.maxInt(u64),
    /// While set, each reference resolved is noted here, with where it
    /// stood in the text starting at `noted_from` (a formula's source:
    /// its references can then be printed again in place, the rest of
    /// the text kept as typed, as Excel keeps it).
    noted: ?*std.ArrayList(Noted) = null,
    noted_from: usize = 0,

    pub fn init(gpa: Allocator, hooks: Hooks) Book {
        return .{ .gpa = gpa, .hooks = hooks };
    }

    pub fn deinit(bk: *Book) void {
        for (bk.sheets.items) |s| bk.gpa.free(s.name);
        bk.sheets.deinit(bk.gpa);
        bk.watched.deinit(bk.gpa);
        bk.boxes.deinit(bk.gpa);
    }

    /// Adds (or renames) a sheet.
    pub fn put(bk: *Book, key: SheetKey, name: []const u8, g: *Grid) Allocator.Error!void {
        const copy = try bk.gpa.dupe(u8, name);
        for (bk.sheets.items) |*s| if (s.key == key) {
            bk.gpa.free(s.name);
            s.* = .{ .key = key, .name = copy, .grid = g };
            return;
        };
        bk.sheets.append(bk.gpa, .{ .key = key, .name = copy, .grid = g }) catch |e| {
            bk.gpa.free(copy);
            return e;
        };
        bk.boxes_at = std.math.maxInt(u64);
    }

    /// Drops a sheet (references to it read `#REF!`).
    pub fn drop(bk: *Book, key: SheetKey) void {
        for (bk.sheets.items, 0..) |s, i| if (s.key == key) {
            bk.gpa.free(s.name);
            _ = bk.sheets.orderedRemove(i);
            bk.boxes_at = std.math.maxInt(u64);
            return;
        };
    }

    pub fn sheet(bk: *const Book, key: SheetKey) ?Sheet {
        for (bk.sheets.items) |s| if (s.key == key) return s;
        return null;
    }

    pub fn provider(bk: *Book) live.Provider {
        return .{ .ctx = bk, .vt = &vtable };
    }

    fn of(ctx: *anyopaque) *Book {
        return @ptrCast(@alignCast(ctx));
    }

    const vtable: live.Provider.VTable = .{
        .resolve = resolve,
        .print = print,
        .typeOf = typeOf,
        .read = read,
        .write = write,
        .isRange = isRange,
        .extent = extent,
        .items = items,
        .covering = covering,
        .step = step,
        .watch = watch,
    };

    // ------------------------------------------------------------ text

    fn resolve(ctx: *anyopaque, s: []const u8) ?live.Provider.Found {
        const bk = of(ctx);
        const f = bk.resolveAt(s) orelse return null;
        if (bk.noted) |list| list.append(bk.gpa, .{ .at = @intCast(@intFromPtr(s.ptr) - bk.noted_from), .len = @intCast(f.len), .ref = f.ref, .flags = f.flags }) catch {};
        return f;
    }

    /// A reference's text now, as a formula prints it (`print`).
    pub fn printRef(bk: *Book, r: Ref, f: RefFlags, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
        return print(bk, r, f, out, gpa);
    }

    fn resolveAt(bk: *Book, s: []const u8) ?live.Provider.Found {
        var key = bk.current;
        var i: usize = 0;
        // A sheet's name before '.' (the longest that fits).
        var best: usize = 0;
        if (bk.hooks.same) |same| {
            if (word(s, 0)) |w| if (w.end < s.len and s[w.end] == '.') for (bk.sheets.items) |sh| {
                if (same(bk.hooks.ctx, sh.name, s[0..w.end], .sheet)) {
                    best = w.end;
                    key = sh.key;
                    break;
                }
            };
        } else for (bk.sheets.items) |sh| {
            if (sh.name.len > best and s.len > sh.name.len and std.mem.startsWith(u8, s, sh.name) and s[sh.name.len] == '.') {
                best = sh.name.len;
                key = sh.key;
            }
        }
        if (best > 0) i = best + 1;
        const sh = bk.sheet(key) orelse return null;
        const g = sh.grid;
        var f: RefFlags = .{};
        // Whole columns, whole rows.
        if (tracks(s, i, .cols)) |t| {
            const a = t.a - 1;
            const z = t.z - 1;
            if (a >= g.cols.len() or z >= g.cols.len()) return null;
            f.abs_col = t.abs_a;
            f.abs_col2 = t.abs_z;
            const id = g.range(.{ .cols = .{ g.cols.at(a), g.cols.at(z) } }) catch return null;
            return .{ .ref = rangeRef(key, id), .len = t.end, .flags = f };
        }
        if (tracks(s, i, .rows)) |t| {
            const a = t.a - 1;
            const z = t.z - 1;
            if (a >= g.rows.len() or z >= g.rows.len()) return null;
            f.abs_row = t.abs_a;
            f.abs_row2 = t.abs_z;
            const id = g.range(.{ .rows = .{ g.rows.at(a), g.rows.at(z) } }) catch return null;
            return .{ .ref = rangeRef(key, id), .len = t.end, .flags = f };
        }
        if (address(s, i)) |a| {
            if (a.row >= g.rows.len() or a.col >= g.cols.len()) return null;
            const c0 = g.cellAt(a.row, a.col) catch return null;
            f.abs_col = a.abs_col;
            f.abs_row = a.abs_row;
            if (a.end < s.len and s[a.end] == ':') if (address(s, a.end + 1)) |z| {
                if (z.row >= g.rows.len() or z.col >= g.cols.len()) return null;
                const c1 = g.cellAt(z.row, z.col) catch return null;
                f.abs_col2 = z.abs_col;
                f.abs_row2 = z.abs_row;
                const id = g.range(.{ .cells = .{ c0, c1 } }) catch return null;
                return .{ .ref = rangeRef(key, id), .len = z.end, .flags = f };
            };
            return .{ .ref = cellRef(key, c0), .len = a.end, .flags = f };
        }
        // By names: Row.Col, and a range of two (`M3.Pitch:M8.Pitch`).
        const n1 = bk.namedAt(key, g, s, i) orelse return null;
        f.named = true;
        if (n1.end < s.len and s[n1.end] == ':') if (bk.namedAt(key, g, s, n1.end + 1)) |n2| {
            const id = g.range(.{ .cells = .{ n1.cell, n2.cell } }) catch return null;
            return .{ .ref = rangeRef(key, id), .len = n2.end, .flags = f };
        };
        return .{ .ref = cellRef(key, n1.cell), .len = n1.end, .flags = f };
    }

    /// The cell `Row.Col` at `s[i..]` names, and where its text ends.
    fn namedAt(bk: *const Book, key: SheetKey, g: *Grid, s: []const u8, i: usize) ?struct { cell: CellId, end: usize } {
        const w1 = word(s, i) orelse return null;
        if (w1.end >= s.len or s[w1.end] != '.') return null;
        const w2 = word(s, w1.end + 1) orelse return null;
        if (w2.end < s.len and (s[w2.end] == '.' or s[w2.end] == '(')) return null;
        const c = bk.named(key, g, s[i..w1.end], s[w1.end + 1 .. w2.end]) orelse return null;
        return .{ .cell = c, .end = w2.end };
    }

    const Match = struct {
        bk: *const Book,
        key: SheetKey,
        name: []const u8,
        what: Naming,
        fn eq(m: @This(), content: u32) bool {
            const shown = std.mem.trim(u8, m.bk.hooks.text(m.bk.hooks.ctx, m.key, content), " ");
            if (m.bk.hooks.same) |same| return same(m.bk.hooks.ctx, shown, m.name, m.what);
            return std.mem.eql(u8, shown, m.name);
        }
    };

    /// The cell whose row's first cell reads `row` and whose column's
    /// first cell reads `col`.
    fn named(bk: *const Book, key: SheetKey, g: *Grid, row: []const u8, col: []const u8) ?CellId {
        if (g.rows.len() == 0 or g.cols.len() == 0) return null;
        const rc = g.find(.cols, g.cols.at(0), Match{ .bk = bk, .key = key, .name = row, .what = .row }, Match.eq) orelse return null;
        const cc = g.find(.rows, g.rows.at(0), Match{ .bk = bk, .key = key, .name = col, .what = .col }, Match.eq) orelse return null;
        return g.cellOn(g.tracksOf(rc)[0], g.tracksOf(cc)[1]) catch null;
    }

    fn print(ctx: *anyopaque, r: Ref, f: RefFlags, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
        const bk = of(ctx);
        const d = decode(r);
        const sh = bk.sheet(d.sheet) orelse return out.appendSlice(gpa, "#REF!");
        const g = sh.grid;
        const start = out.items.len;
        if (d.sheet != bk.current) {
            try bk.spelled(sh.name, .sheet, out, gpa);
            try out.append(gpa, '.');
        }
        switch (d.kind) {
            .cell => {
                const c: CellId = @enumFromInt(d.id);
                const p = g.pos(c) orelse {
                    out.shrinkRetainingCapacity(start);
                    return out.appendSlice(gpa, "#REF!");
                };
                if (f.named and try bk.printNames(d.sheet, g, p, out, gpa)) return;
                try printCell(p, f.abs_col, f.abs_row, out, gpa);
            },
            .range => {
                const id: RangeId = @enumFromInt(d.id);
                if (g.box(id) == null) {
                    out.shrinkRetainingCapacity(start);
                    return out.appendSlice(gpa, "#REF!");
                }
                switch (g.rangeOf(id)) {
                    .cells => |c| {
                        const p0 = g.pos(c[0]).?;
                        const p1 = g.pos(c[1]).?;
                        if (f.named) {
                            const at = out.items.len;
                            if (try bk.printNames(d.sheet, g, p0, out, gpa)) {
                                try out.append(gpa, ':');
                                if (try bk.printNames(d.sheet, g, p1, out, gpa)) return;
                            }
                            out.shrinkRetainingCapacity(at);
                        }
                        try printCell(p0, f.abs_col, f.abs_row, out, gpa);
                        try out.append(gpa, ':');
                        try printCell(p1, f.abs_col2, f.abs_row2, out, gpa);
                    },
                    .cols => |t| {
                        if (f.abs_col) try out.append(gpa, '$');
                        try letters(g.cols.rank(t[0]).?, out, gpa);
                        try out.append(gpa, ':');
                        if (f.abs_col2) try out.append(gpa, '$');
                        try letters(g.cols.rank(t[1]).?, out, gpa);
                    },
                    .rows => |t| {
                        if (f.abs_row) try out.append(gpa, '$');
                        try out.print(gpa, "{d}", .{g.rows.rank(t[0]).? + 1});
                        try out.append(gpa, ':');
                        if (f.abs_row2) try out.append(gpa, '$');
                        try out.print(gpa, "{d}", .{g.rows.rank(t[1]).? + 1});
                    },
                }
            },
        }
    }

    /// A name as a formula writes it (`Hooks.spell`).
    fn spelled(bk: *const Book, shown: []const u8, what: Naming, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
        if (bk.hooks.spell) |sp| return sp(bk.hooks.ctx, shown, what, out, gpa);
        try out.appendSlice(gpa, shown);
    }

    /// The cell at position `p` printed by the names it has now (its
    /// row's first cell, its column's), if both are set and still name
    /// it alone; false (nothing printed) else.
    fn printNames(bk: *const Book, key: SheetKey, g: *Grid, p: [2]u32, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!bool {
        if (p[0] == 0 or p[1] == 0) return false;
        const rn = bk.textAt(key, g, p[0], 0) orelse return false;
        const cn = bk.textAt(key, g, 0, p[1]) orelse return false;
        const start = out.items.len;
        try bk.spelled(rn, .row, out, gpa);
        const mid = out.items.len;
        try out.append(gpa, '.');
        try bk.spelled(cn, .col, out, gpa);
        // Still unique: the names find this cell.
        const ok = blk: {
            const back = bk.named(key, g, out.items[start..mid], out.items[mid + 1 ..]) orelse break :blk false;
            const bp = g.pos(back) orelse break :blk false;
            break :blk bp[0] == p[0] and bp[1] == p[1];
        };
        if (!ok) out.shrinkRetainingCapacity(start);
        return ok;
    }

    fn textAt(bk: *const Book, key: SheetKey, g: *const Grid, r: u32, c: u32) ?[]const u8 {
        const id = g.peek(r, c) orelse return null;
        const pl = g.placement(id) orelse return null;
        const t = std.mem.trim(u8, bk.hooks.text(bk.hooks.ctx, key, pl.content), " ");
        if (t.len == 0) return null;
        if (bk.hooks.spell == null and (word(t, 0) == null or word(t, 0).?.end != t.len)) return null;
        return t;
    }

    // ----------------------------------------------------------- values

    fn typeOf(_: *anyopaque, _: Ref) live.Type {
        return .any;
    }

    fn read(ctx: *anyopaque, r: Ref) live.Value {
        const bk = of(ctx);
        const d = decode(r);
        if (d.kind != .cell) return .{ .err = .value };
        const sh = bk.sheet(d.sheet) orelse return .{ .err = .ref };
        const c: CellId = @enumFromInt(d.id);
        if (!sh.grid.alive(c)) return .{ .err = .ref };
        const pl = sh.grid.placement(c) orelse return .{ .num = 0 };
        return bk.hooks.value(bk.hooks.ctx, d.sheet, pl.content);
    }

    fn write(ctx: *anyopaque, r: Ref, v: live.Value) void {
        const bk = of(ctx);
        const w = bk.hooks.write orelse return;
        const d = decode(r);
        if (d.kind != .cell) return;
        w(bk.hooks.ctx, d.sheet, @enumFromInt(d.id), v);
    }

    // ------------------------------------------------------- positions

    fn isRange(_: *anyopaque, r: Ref) bool {
        return decode(r).kind == .range;
    }

    fn boxOf(bk: *const Book, r: Ref) ?struct { Box, *Grid } {
        const d = decode(r);
        const sh = bk.sheet(d.sheet) orelse return null;
        return switch (d.kind) {
            .range => .{ sh.grid.box(@enumFromInt(d.id)) orelse return null, sh.grid },
            .cell => blk: {
                const p = sh.grid.pos(@enumFromInt(d.id)) orelse return null;
                break :blk .{ .{ .r0 = p[0], .c0 = p[1], .r1 = p[0], .c1 = p[1] }, sh.grid };
            },
        };
    }

    fn extent(ctx: *anyopaque, r: Ref) ?live.Extent {
        const bk = of(ctx);
        const bg = bk.boxOf(r) orelse return null;
        const b = bg[0];
        const origin = bg[1].cellAt(b.r0, b.c0) catch return null;
        return .{ .origin = cellRef(decode(r).sheet, origin), .rows = b.rows(), .cols = b.cols() };
    }

    fn items(ctx: *anyopaque, r: Ref, out: *std.ArrayList(Ref), gpa: Allocator) Allocator.Error!void {
        const bk = of(ctx);
        const bg = bk.boxOf(r) orelse return;
        const key = decode(r).sheet;
        var cells: std.ArrayList(CellId) = .empty;
        defer cells.deinit(bg[1].gpa);
        try bg[1].contentIn(bg[0], &cells);
        try out.ensureUnusedCapacity(gpa, cells.items.len);
        for (cells.items) |c| out.appendAssumeCapacity(cellRef(key, c));
    }

    /// The watched ranges holding cell `r`: their blocks are kept until
    /// any sheet's positions change, then found again (a scan of the
    /// watched ranges; an interval index per sheet when a profile asks).
    fn covering(ctx: *anyopaque, r: Ref, out: *std.ArrayList(Ref), gpa: Allocator) Allocator.Error!void {
        const bk = of(ctx);
        const d = decode(r);
        if (d.kind != .cell) return;
        const sh = bk.sheet(d.sheet) orelse return;
        const p = sh.grid.pos(@enumFromInt(d.id)) orelse return;
        var gen: u64 = bk.watched.count();
        for (bk.sheets.items) |s| gen +%= s.grid.generation *% 1_000_003 +% s.key;
        if (gen != bk.boxes_at) {
            bk.boxes.clearRetainingCapacity();
            var it = bk.watched.keyIterator();
            while (it.next()) |w| {
                const bg = bk.boxOf(w.*) orelse continue;
                try bk.boxes.append(bk.gpa, .{ .ref = w.*, .sheet = decode(w.*).sheet, .box = bg[0] });
            }
            bk.boxes_at = gen;
        }
        for (bk.boxes.items) |b| if (b.sheet == d.sheet and b.box.has(p[0], p[1])) try out.append(gpa, b.ref);
    }

    fn step(ctx: *anyopaque, r: Ref, rows: i64, cols: i64) ?Ref {
        const bk = of(ctx);
        const d = decode(r);
        if (d.kind != .cell) return null;
        const sh = bk.sheet(d.sheet) orelse return null;
        const c = (sh.grid.step(@enumFromInt(d.id), rows, cols) catch return null) orelse return null;
        return cellRef(d.sheet, c);
    }

    fn watch(ctx: *anyopaque, r: Ref, on: bool) Allocator.Error!void {
        const bk = of(ctx);
        if (on) try bk.watched.put(bk.gpa, r, {}) else _ = bk.watched.remove(r);
        bk.boxes_at = std.math.maxInt(u64);
    }
};

// ------------------------------------------------------------- lexing

const Addr = struct { row: u32, col: u32, abs_col: bool, abs_row: bool, end: usize };

/// `$A$1`-style at `s[i..]`, not followed by more of a name.
fn address(s: []const u8, i_in: usize) ?Addr {
    var i = i_in;
    const abs_col = i < s.len and s[i] == '$';
    if (abs_col) i += 1;
    const c0 = i;
    var col: u64 = 0;
    while (i < s.len and std.ascii.isUpper(s[i]) and i - c0 < 4) : (i += 1) col = col * 26 + (s[i] - 'A' + 1);
    if (i == c0) return null;
    const abs_row = i < s.len and s[i] == '$';
    if (abs_row) i += 1;
    const r0 = i;
    var row: u64 = 0;
    while (i < s.len and std.ascii.isDigit(s[i]) and i - r0 < 9) : (i += 1) row = row * 10 + (s[i] - '0');
    if (i == r0 or row == 0) return null;
    if (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_' or s[i] == '.' or s[i] == '(')) return null;
    return .{ .row = @intCast(row - 1), .col = @intCast(col - 1), .abs_col = abs_col, .abs_row = abs_row, .end = i };
}

const Tracks = struct { a: u32, z: u32, abs_a: bool, abs_z: bool, end: usize };

/// `B:D` (columns) or `3:5` (rows), `$` allowed before each end; 1-based.
fn tracks(s: []const u8, i_in: usize, which: grid.Dir) ?Tracks {
    var i = i_in;
    var ends: [2]u32 = undefined;
    var abs: [2]bool = undefined;
    for (0..2) |k| {
        if (k == 1) {
            if (i >= s.len or s[i] != ':') return null;
            i += 1;
        }
        abs[k] = i < s.len and s[i] == '$';
        if (abs[k]) i += 1;
        const st = i;
        var v: u64 = 0;
        if (which == .cols) {
            while (i < s.len and std.ascii.isUpper(s[i]) and i - st < 4) : (i += 1) v = v * 26 + (s[i] - 'A' + 1);
        } else {
            while (i < s.len and std.ascii.isDigit(s[i]) and i - st < 9) : (i += 1) v = v * 10 + (s[i] - '0');
        }
        if (i == st or v == 0) return null;
        ends[k] = @intCast(v);
    }
    if (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_' or s[i] == '.')) return null;
    return .{ .a = ends[0], .z = ends[1], .abs_a = abs[0], .abs_z = abs[1], .end = i };
}

/// A name: letters, digits, underscores, starting with a letter or `_`
/// (or a digit: row names such as "10" are allowed).
fn word(s: []const u8, i: usize) ?struct { end: usize } {
    var j = i;
    while (j < s.len and (std.ascii.isAlphanumeric(s[j]) or s[j] == '_')) j += 1;
    if (j == i) return null;
    return .{ .end = j };
}

fn letters(col: u32, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
    var buf: [8]u8 = undefined;
    var n: usize = 0;
    var c = col + 1;
    while (c > 0) : (c = (c - 1) / 26) {
        buf[n] = @intCast('A' + (c - 1) % 26);
        n += 1;
    }
    while (n > 0) {
        n -= 1;
        try out.append(gpa, buf[n]);
    }
}

fn printCell(p: [2]u32, abs_col: bool, abs_row: bool, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
    if (abs_col) try out.append(gpa, '$');
    try letters(p[1], out, gpa);
    if (abs_row) try out.append(gpa, '$');
    try out.print(gpa, "{d}", .{p[0] + 1});
}

test "refs: formulas across sheets, by address and by names, through edits" {
    const ga = std.testing.allocator;
    // Content: text per handle (numbers read as numbers).
    const Store = struct {
        texts: std.ArrayList([]const u8) = .empty,
        fn add(st: *@This(), t: []const u8) u32 {
            st.texts.append(std.testing.allocator, t) catch unreachable;
            return @intCast(st.texts.items.len - 1);
        }
        fn value(ctx: *anyopaque, _: SheetKey, c: u32) live.Value {
            const st: *@This() = @ptrCast(@alignCast(ctx));
            const t = st.texts.items[c];
            return if (std.fmt.parseFloat(f64, t)) |v| .{ .num = v } else |_| .{ .text = t };
        }
        fn text(ctx: *anyopaque, _: SheetKey, c: u32) []const u8 {
            const st: *@This() = @ptrCast(@alignCast(ctx));
            return st.texts.items[c];
        }
    };
    var st: Store = .{};
    defer st.texts.deinit(ga);
    var mine = try Grid.init(ga, 10, 4);
    defer mine.deinit();
    var calc = try Grid.init(ga, 10, 4);
    defer calc.deinit();
    // Mine: names in column A, titles in row 1.
    //        Pitch  Clearance
    //   M3   0.5    3.4
    //   M4   0.7    4.5
    //   M5   0.8    5.5
    const cells = [_]struct { u32, u32, []const u8 }{
        .{ 0, 1, "Pitch" }, .{ 0, 2, "Clearance" },
        .{ 1, 0, "M3" },    .{ 1, 1, "0.5" },
        .{ 1, 2, "3.4" },   .{ 2, 0, "M4" },
        .{ 2, 1, "0.7" },   .{ 2, 2, "4.5" },
        .{ 3, 0, "M5" },    .{ 3, 1, "0.8" },
        .{ 3, 2, "5.5" },
    };
    for (cells) |c| try mine.place(try mine.cellAt(c[0], c[1]), .{ .content = st.add(c[2]) });

    var bk = Book.init(ga, .{ .ctx = &st, .value = Store.value, .text = Store.text });
    defer bk.deinit();
    try bk.put(1, "Mine", &mine);
    try bk.put(2, "Calc", &calc);
    bk.current = 2;

    var b: live.Builder = .init(ga);
    defer b.deinit();
    b.provider = bk.provider();
    const Names = struct {
        fn find(_: *anyopaque, _: *live.Builder, _: []const u8) live.text.Error!?live.Expr {
            return null;
        }
    };
    var dummy: u8 = 0;
    const names: live.text.Names = .{ .ctx = &dummy, .find = Names.find };
    const formulas = [_][]const u8{
        "=Mine.M4.Clearance * 2",
        "=SUM(Mine.B:B)",
        "=SUM(Mine.$B$2:C3)",
        "=INDEX(Mine.B2:B4, 3)",
        "=Mine.B3 + A1",
    };
    var params: [formulas.len]live.Param = undefined;
    for (formulas, 0..) |f, i| {
        const c = try calc.cellAt(@intCast(i), 1);
        params[i] = b.ref(cellRef(2, c));
        try params[i].reassign(try live.text.parse(&b, f, names, null));
    }
    var p: live.Program = .init(ga);
    defer p.deinit();
    try p.lower(&b);
    try p.runAll();
    const want = [_]f64{ 9, 2.0, 0.5 + 3.4 + 0.7 + 4.5, 0.8, 0.7 };
    for (params, want) |q, w| try std.testing.expectApproxEqAbs(w, p.num(q).?, 1e-12);

    const Print = struct {
        fn of(bb: *live.Builder, q: live.Param, out: *std.ArrayList(u8)) ![]const u8 {
            out.clearRetainingCapacity();
            try live.text.print(bb, .{ .id = bb.assignmentOf(q.id).? }, out, std.testing.allocator);
            return out.items;
        }
    };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(ga);
    try std.testing.expectEqualStrings("Mine.M4.Clearance*2", try Print.of(&b, params[0], &out));

    // Rows inserted in Mine above M4: names and addresses follow.
    try mine.insert(.rows, 2, 2);
    try p.structural();
    try p.run();
    try std.testing.expectEqualStrings("Mine.M4.Clearance*2", try Print.of(&b, params[0], &out));
    try std.testing.expectEqualStrings("SUM(Mine.$B$2:C5)", try Print.of(&b, params[2], &out));
    try std.testing.expectEqualStrings("INDEX(Mine.B2:B6, 3)", try Print.of(&b, params[3], &out));
    try std.testing.expectEqualStrings("Mine.B5+A1", try Print.of(&b, params[4], &out));
    try std.testing.expectApproxEqAbs(@as(f64, 9), p.num(params[0]).?, 1e-12);
    // INDEX's third row of B2:B6 is now an empty, inserted row.
    try std.testing.expectEqual(@as(f64, 0), p.num(params[3]).?);

    // A value typed in Mine: only what reads it runs.
    const pitch_m4 = mine.peek(4, 1).?;
    st.texts.items[mine.placement(pitch_m4).?.content] = "1.5";
    try p.setRef(&b, cellRef(1, pitch_m4), .{ .num = 1.5 });
    try p.run();
    try std.testing.expectApproxEqAbs(@as(f64, 2.8), p.num(params[1]).?, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), p.num(params[4]).?, 1e-12);

    // The row name "M4" renamed: the formula shows the new name.
    const m4 = mine.peek(4, 0).?;
    st.texts.items[mine.placement(m4).?.content] = "M4x";
    try std.testing.expectEqualStrings("Mine.M4x.Clearance*2", try Print.of(&b, params[0], &out));
    // Cleared: the address shows.
    _ = mine.take(m4);
    try std.testing.expectEqualStrings("Mine.C5*2", try Print.of(&b, params[0], &out));

    // M4's row deleted: #REF!.
    var removed: std.ArrayList(struct { CellId, grid.Placement }) = .empty;
    defer removed.deinit(ga);
    try mine.remove(.rows, 4, 1, &removed);
    try p.setRef(&b, cellRef(1, pitch_m4), .{ .err = .ref });
    try p.setRef(&b, cellRef(1, mine.peek(1, 2) orelse unreachable), .{ .num = 3.4 });
    try p.structural();
    try p.run();
    try std.testing.expectEqualStrings("#REF!+A1", try Print.of(&b, params[4], &out));
    try std.testing.expectEqual(live.Value{ .err = .ref }, p.of(params[4]).?);

    // Mine.B2 (0.5) moved to Mine.D10: the formula reading it follows.
    const b2 = mine.peek(1, 1).?;
    const p6 = b.ref(cellRef(2, try calc.cellAt(6, 1)));
    try p6.reassign(try live.text.parse(&b, "=Mine.B2*10", names, null));
    try p.lower(&b);
    try p.run();
    try std.testing.expectApproxEqAbs(@as(f64, 5), p.num(p6).?, 1e-12);
    var moved: std.ArrayList(grid.Moved) = .empty;
    defer moved.deinit(ga);
    var replaced: std.ArrayList(grid.Placement) = .empty;
    defer replaced.deinit(ga);
    try mine.moveBlock(.{ .r0 = 1, .c0 = 1, .r1 = 1, .c1 = 1 }, 9, 3, &moved, &replaced);
    for (moved.items) |m| try b.retarget(cellRef(1, m.from), cellRef(1, m.to));
    try p.lower(&b);
    try p.structural();
    try p.run();
    try std.testing.expectEqualStrings("Mine.D10*10", try Print.of(&b, p6, &out));
    try std.testing.expectApproxEqAbs(@as(f64, 5), p.num(p6).?, 1e-12);
    _ = b2;
}
