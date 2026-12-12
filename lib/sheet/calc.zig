//! Sheet formulas: a cell of a number, length or angle column whose text
//! starts with `=` is a formula (zliveval's formula text, lenient: the
//! owner, 2026-12-11). Its names are other cells: `sheet.row.column`
//! (as sketches name them), or `row.column` in its own sheet; ranges
//! `a:b` cover the block between two cells of one sheet (`SUM(M3.Pitch:
//! M8.Pitch)`), their empty cells left out. Lengths and angles are in
//! base units (mm, degrees), as the document holds them.
//!
//! `Calc` keeps every value cell as a zliveval parameter of one program,
//! a formula as its assignment: a cell edited recomputes only what reads
//! it (dependent re-evaluation). It is derived, never saved: made again
//! when the sheets' shape (sheets, rows, columns) changes, and checked
//! against each cell's text, so a value read from a stale calc is never
//! used (`value` then evaluates the formula directly).

const std = @import("std");
const live = @import("zparades").zliveval;
const model = @import("model.zig");
const units_ = @import("zparades_constraint").units;

const Allocator = std.mem.Allocator;
/// The sheets a calc covers: a document's, in order (formulas name
/// cells of any of them).
const Sheets = []const model.LegendSheet;
const Expr = live.Expr;
const Names = live.text.Names;
const PError = live.text.Error;

/// The functions a formula may call (for completion while typing).
pub const functions = live.text.functions;

/// Whether `text` is a formula: its first non-space character `=`.
pub fn isFormula(text: []const u8) bool {
    const t = std.mem.trimStart(u8, text, " ");
    return t.len > 1 and t[0] == '=';
}

fn oom(r: live.Error!void) Allocator.Error!void {
    r catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
}

/// Whether a column holds values a formula can give.
fn computed(ms: model.ColumnMeasure) bool {
    return switch (ms.kind) {
        .number, .length, .angle, .general => true,
        else => false,
    };
}

/// Whether grid cell `r`, `c` of `sh` is a calc's: a value cell
/// (`valueCell`) of a column a formula can give.
fn calcCell(sh: *const model.LegendSheet, r: usize, c: usize) bool {
    return computed(sh.gridFormat(c)) and sh.valueCell(r, c);
}

/// A cell by place: sheet index, grid row, grid column (A1 = 0, 0; the
/// owner, 2026-12-11: column A and row 1 are cells like any other).
pub const Place = struct { s: u32, r: u32, c: u32 };

/// What a formula reads as: its value, or the label of why it has none.
pub const Result = union(enum) {
    value: live.Value,
    fault: []const u8,
};

fn faultLabel(err: anyerror) []const u8 {
    return switch (err) {
        error.UnknownName => "#NAME?",
        error.Cycle => "#CYCLE!",
        error.TypeMismatch => "#VALUE!",
        else => "#ERROR!",
    };
}

/// Calcs made so far (`Calc.serial`).
var made: u64 = 0;

pub const Calc = struct {
    a: Allocator,
    b: live.Builder,
    p: live.Program,
    shape: u64 = 0,
    cells: std.ArrayList(Cell) = .empty,
    at: std.AutoHashMapUnmanaged(Place, u32) = .empty,
    /// A range's items, while a formula is parsed.
    items: std.ArrayList(Expr) = .empty,
    /// The cells whose text or value the last sync that changed any
    /// changed (the controller's change list), and a count bumped with
    /// it: a view refreshes only these when the count moves, and all of
    /// them when the calc itself is another (made again).
    changed: std.ArrayList(Place) = .empty,
    generation: u64 = 0,
    /// Which calc this is, among every one made in this run: a view
    /// tells one made again from the last by it.
    serial: u64 = 0,

    const Cell = struct {
        place: Place,
        /// The text last taken (null: none yet); compared by identity, as
        /// an edit always gives a cell new text.
        text: ?[]const u8 = null,
        param: live.ParamId,
        formula: bool = false,
        fault: ?[]const u8 = null,
        /// Its value as last run (texts by content), to tell a change.
        last: ?live.Value = null,
    };

    fn same(a: ?live.Value, b: ?live.Value) bool {
        const x = a orelse return b == null;
        const y = b orelse return false;
        if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
        return switch (x) {
            .text => |t| std.mem.eql(u8, t, y.text),
            .num, .len, .ang => |v| v == y.number().?,
            .bool => |v| v == y.bool,
            .err => |e| e == y.err,
        };
    }

    /// A calc of `m`'s sheets as they are, in `a` (the model's arena).
    pub fn make(a: Allocator, m: Sheets) Allocator.Error!*Calc {
        const c = try a.create(Calc);
        made += 1;
        c.* = .{ .a = a, .b = .init(a), .p = .init(a), .shape = shapeOf(m), .serial = made };
        for (m, 0..) |sh, si| {
            for (0..sh.gridCols()) |ci| {
                if (!computed(sh.gridFormat(ci))) continue;
                for (0..sh.gridRows()) |ri| {
                    if (!sh.valueCell(ri, ci)) continue;
                    var nb: [40]u8 = undefined;
                    const name = std.fmt.bufPrint(&nb, "{d}.{d}.{d}", .{ si, ri, ci }) catch unreachable;
                    const pl: Place = .{ .s = @intCast(si), .r = @intCast(ri), .c = @intCast(ci) };
                    const prm = c.b.param(name);
                    try c.at.put(a, pl, @intCast(c.cells.items.len));
                    try c.cells.append(a, .{ .place = pl, .param = prm.id });
                }
            }
        }
        if (c.b.failure()) |e| return @errorCast(e);
        return c;
    }

    /// The shape of `m`'s sheets: what a calc's cells are placed by.
    pub fn shapeOf(m: Sheets) u64 {
        var h = std.hash.Wyhash.init(0x5ca1c);
        for (m) |sh| {
            h.update(std.mem.asBytes(&sh.id));
            h.update(sh.name);
            h.update(std.mem.asBytes(&sh.grid.items.len));
            for (0..sh.gridCols()) |ci| {
                h.update(sh.gridCell(0, ci));
                h.update(&.{ 0, @intFromEnum(sh.gridFormat(ci).kind) });
            }
            for (sh.dataRows()) |r| {
                h.update(r.key());
                h.update(&.{0});
            }
            h.update(std.mem.sliceAsBytes(sh.merges.items));
        }
        return h.final();
    }

    /// A cell's text; a cell a merge covers, empty.
    fn cellText(m: Sheets, pl: Place) []const u8 {
        const sh = &m[pl.s];
        if (sh.covered(pl.r, pl.c)) return "";
        return sh.gridCell(pl.r, pl.c);
    }

    /// Takes the cells' texts as they are now: formulas edited given their
    /// new assignments, values their numbers; then runs what they reach.
    pub fn sync(c: *Calc, m: Sheets) Allocator.Error!void {
        var changed: std.ArrayList(u32) = .empty;
        defer changed.deinit(c.a);
        for (c.cells.items, 0..) |*cell, i| {
            const t = cellText(m, cell.place);
            if (cell.text) |old| if (old.ptr == t.ptr and old.len == t.len) continue;
            cell.text = t;
            cell.fault = null;
            const prm = c.b.paramOf(cell.param);
            if (isFormula(t)) {
                cell.formula = true;
                const e = c.parse(m, cell.place.s, t) catch |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    c.b.err = null;
                    cell.fault = faultLabel(err);
                    try oom(prm.unassign());
                    try changed.append(c.a, @intCast(i));
                    continue;
                };
                prm.reassign(e) catch |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    c.b.err = null;
                    cell.fault = faultLabel(err);
                    try oom(prm.unassign());
                    try changed.append(c.a, @intCast(i));
                };
            } else {
                if (cell.formula) try oom(prm.unassign());
                cell.formula = false;
                try changed.append(c.a, @intCast(i));
            }
        }
        c.p.lower(&c.b) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        for (changed.items) |i| {
            const cell = c.cells.items[i];
            const prm = c.b.paramOf(cell.param);
            const ms = m[cell.place.s].gridFormat(cell.place.c);
            const t = std.mem.trim(u8, cell.text.?, " ");
            const v: live.Value = if (cell.fault != null) .{ .err = .value } else if (t.len == 0) .{ .num = 0 } else if (ms.value(t)) |x| .{ .num = x } else if (ms.kind == .general) .{ .text = t } else .{ .err = .value };
            c.p.setValue(prm, v) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        }
        c.p.run() catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        // What changed: each cell whose text was taken, or whose value
        // the run moved.
        var moved = false;
        for (c.cells.items, 0..) |*cell, i| {
            const v = c.p.of(c.b.paramOf(cell.param));
            const own = std.mem.indexOfScalar(u32, changed.items, @intCast(i)) != null;
            if (!own and same(cell.last, v)) continue;
            if (!moved) c.changed.clearRetainingCapacity();
            moved = true;
            cell.last = if (v) |x| switch (x) {
                .text => |t| .{ .text = try c.a.dupe(u8, t) },
                else => x,
            } else null;
            try c.changed.append(c.a, cell.place);
        }
        if (moved) c.generation += 1;
    }

    const Ctx = struct { c: *Calc, m: Sheets, sheet: u32 };

    fn parse(c: *Calc, m: Sheets, sheet: u32, text: []const u8) PError!Expr {
        var ctx: Ctx = .{ .c = c, .m = m, .sheet = sheet };
        return live.text.parse(&c.b, text, .{ .ctx = &ctx, .find = find, .range = range }, null);
    }

    fn find(p: *anyopaque, b: *live.Builder, name: []const u8) PError!?Expr {
        const x: *Ctx = @ptrCast(@alignCast(p));
        const pl = placeOf(x.m, x.sheet, name) orelse return null;
        const i = x.c.at.get(pl) orelse return if (pastGrid(x.m, pl)) b.num(0) else null;
        return b.paramOf(x.c.cells.items[i].param).value();
    }

    fn range(p: *anyopaque, b: *live.Builder, from: []const u8, to: []const u8) PError!?[]const Expr {
        const x: *Ctx = @ptrCast(@alignCast(p));
        const f = placeOf(x.m, x.sheet, from) orelse return null;
        const t = placeOf(x.m, x.sheet, to) orelse return null;
        if (f.s != t.s) return null;
        x.c.items.clearRetainingCapacity();
        for (@min(f.r, t.r)..@max(f.r, t.r) + 1) |r| for (@min(f.c, t.c)..@max(f.c, t.c) + 1) |col| {
            const pl: Place = .{ .s = f.s, .r = @intCast(r), .c = @intCast(col) };
            const i = x.c.at.get(pl) orelse continue;
            if (std.mem.trim(u8, cellText(x.m, pl), " ").len == 0) continue;
            try x.c.items.append(x.c.a, b.paramOf(x.c.cells.items[i].param).value());
        };
        return x.c.items.items;
    }

    /// What the cell at `pl` reads as, if this calc took its text `text`.
    fn result(c: *Calc, pl: Place, text: []const u8) ?Result {
        const i = c.at.get(pl) orelse return null;
        const cell = c.cells.items[i];
        const t = cell.text orelse return null;
        if (t.ptr != text.ptr or t.len != text.len) return null;
        if (cell.fault) |f| return .{ .fault = f };
        const v = c.p.of(c.b.paramOf(cell.param)) orelse return null;
        return .{ .value = v };
    }
};

/// Whether `pl` is past its sheet's grid: an empty cell, as a
/// spreadsheet's are everywhere (it reads as 0).
fn pastGrid(m: Sheets, pl: Place) bool {
    const sh = &m[pl.s];
    return pl.r >= sh.gridRows() or pl.c >= sh.gridCols();
}

/// The cell at spreadsheet address `text` (`B3`: letters for the column,
/// then the row's number) in sheet `sheet` (index): A1 the grid's first
/// cell, as in any spreadsheet. A cell past the grid is one too (empty).
pub fn address(m: Sheets, sheet: u32, text: []const u8) ?Place {
    _ = m;
    var i: usize = 0;
    var col: usize = 0;
    while (i < text.len and std.ascii.isUpper(text[i])) : (i += 1) col = col * 26 + (text[i] - 'A' + 1);
    if (i == 0 or i == text.len or i > 3) return null;
    const row = std.fmt.parseInt(u32, text[i..], 10) catch return null;
    if (row < 1 or row > 1_048_576) return null;
    return .{ .s = sheet, .r = row - 1, .c = @intCast(col - 1) };
}

/// The cell a formula in sheet `sheet` (index) names: `sheet.row.column`
/// or `row.column` (see `Model.cellNamed`).
fn placeOf(m: Sheets, sheet: u32, name: []const u8) ?Place {
    if (model.cellNamed(m, name)) |c| return .{ .s = @intCast(c.index), .r = @intCast(c.row + 1), .c = @intCast(c.col + 1) };
    if (address(m, sheet, name)) |pl| return pl;
    var it = std.mem.splitScalar(u8, name, '.');
    const rp = it.next() orelse return null;
    const cp = it.next() orelse return null;
    if (it.next() != null) return null;
    const sh = m[sheet];
    const row = for (sh.dataRows(), 0..) |r, i| {
        if (model.namePartIs(r.key(), rp)) break i;
    } else {
        // `sheet.B3`: another sheet's cell by address.
        for (m, 0..) |o, oi| if (model.namePartIs(o.name, rp)) return address(m, @intCast(oi), cp);
        return null;
    };
    const col = for (sh.titles(), 0..) |cn, i| {
        if (model.titlePartIs(cn.text, cp)) break i;
    } else return null;
    return .{ .s = sheet, .r = @intCast(row + 1), .c = @intCast(col + 1) };
}

/// What formula cell (`sheet` index, grid `row`, `col`) reads as: from `m`'s
/// calc when it took the cell's text, else evaluated here (formulas it
/// names evaluated in turn, a loop of them a cycle).
pub fn resultOf(m: Sheets, calc: ?*Calc, sheet: usize, row: usize, col: usize, buf: []u8) Result {
    const pl: Place = .{ .s = @intCast(sheet), .r = @intCast(row), .c = @intCast(col) };
    const text = Calc.cellText(m, pl);
    if (calc) |c| if (c.result(pl, text)) |r| return r;
    return direct(m, pl, buf);
}

const Direct = struct {
    m: Sheets,
    sheet: u32,
    depth: u32,
    items: [256]Expr = undefined,

    fn cell(x: *Direct, b: *live.Builder, pl: Place) PError!?Expr {
        if (pastGrid(x.m, pl)) return b.num(0);
        const sh = x.m[pl.s];
        const ms = sh.gridFormat(pl.c);
        if (!calcCell(&sh, pl.r, pl.c)) return null;
        const t = std.mem.trim(u8, Calc.cellText(x.m, pl), " ");
        if (isFormula(t)) {
            if (x.depth >= 32) return error.Cycle;
            var inner: Direct = .{ .m = x.m, .sheet = pl.s, .depth = x.depth + 1 };
            return try live.text.parse(b, t, .{ .ctx = &inner, .find = find, .range = range }, null);
        }
        if (t.len == 0) return b.num(0);
        if (ms.value(t)) |v| return b.num(v);
        return if (ms.kind == .general) b.text(t) else error.TypeMismatch;
    }

    fn find(p: *anyopaque, b: *live.Builder, name: []const u8) PError!?Expr {
        const x: *Direct = @ptrCast(@alignCast(p));
        return x.cell(b, placeOf(x.m, x.sheet, name) orelse return null);
    }

    fn range(p: *anyopaque, b: *live.Builder, from: []const u8, to: []const u8) PError!?[]const Expr {
        const x: *Direct = @ptrCast(@alignCast(p));
        const f = placeOf(x.m, x.sheet, from) orelse return null;
        const t = placeOf(x.m, x.sheet, to) orelse return null;
        if (f.s != t.s) return null;
        var n: usize = 0;
        for (@min(f.r, t.r)..@max(f.r, t.r) + 1) |r| for (@min(f.c, t.c)..@max(f.c, t.c) + 1) |col| {
            const pl: Place = .{ .s = f.s, .r = @intCast(r), .c = @intCast(col) };
            if (std.mem.trim(u8, Calc.cellText(x.m, pl), " ").len == 0) continue;
            const e = (try x.cell(b, pl)) orelse continue;
            if (n == x.items.len) return error.TypeMismatch;
            x.items[n] = e;
            n += 1;
        };
        return x.items[0..n];
    }
};

fn direct(m: Sheets, pl: Place, buf: []u8) Result {
    var mem: [32 * 1024]u8 = undefined;
    var fba = std.heap.BufferFirstAllocator.init(&mem, std.heap.page_allocator);
    const a = fba.allocator();
    var b: live.Builder = .init(a);
    defer b.deinit();
    var x: Direct = .{ .m = m, .sheet = pl.s, .depth = 0 };
    const e = live.text.parse(&b, Calc.cellText(m, pl), .{ .ctx = &x, .find = Direct.find, .range = Direct.range }, null) catch |err| return .{ .fault = faultLabel(err) };
    var p = b.evaluate(a, &.{}) catch |err| return .{ .fault = faultLabel(err) };
    defer p.deinit();
    const v = p.get(e) orelse return .{ .fault = "#ERROR!" };
    return .{ .value = switch (v) {
        .text => |s| blk: {
            const n = @min(s.len, buf.len);
            @memcpy(buf[0..n], s[0..n]);
            break :blk .{ .text = buf[0..n] };
        },
        else => v,
    } };
}

/// A formula cell's result as the sheet shows it: a number in its
/// column's unit, text, TRUE/FALSE, or an error's label.
pub fn shown(m: Sheets, calc: ?*Calc, sheet: usize, row: usize, col: usize, buf: []u8) []const u8 {
    var tb: [128]u8 = undefined;
    const r = resultOf(m, calc, sheet, row, col, &tb);
    const v = switch (r) {
        .fault => |f| return f,
        .value => |v| v,
    };
    const ms = m[sheet].gridFormat(col);
    return switch (v) {
        .err => |e| e.label(),
        .bool => |t| if (t) "TRUE" else "FALSE",
        .text => |s| std.fmt.bufPrint(buf, "{s}", .{s}) catch s,
        .num, .len, .ang => |x| blk: {
            const shownv = if (ms.kind == .number or ms.kind == .general) x else units_.fromBase(x, ms.unit);
            break :blk std.fmt.bufPrint(buf, "{d}", .{@round(shownv * 1e9) / 1e9}) catch "";
        },
    };
}

/// Formula `text` copied `dr` rows and `dc` columns away (fill, paste):
/// each cell address in it (`B3`) moved with it, as a spreadsheet moves
/// relative references; one moved off the sheet's top or left becomes
/// `#REF!`. Text in quotes and names (`M3.Pitch`, `SUM`) stay. Text that
/// is not a formula is returned as it is.
pub fn shiftRefs(al: Allocator, text: []const u8, dr: i64, dc: i64) Allocator.Error![]const u8 {
    if (!isFormula(text) or (dr == 0 and dc == 0)) return text;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '"') {
            const end = if (std.mem.indexOfScalarPos(u8, text, i + 1, '"')) |k| k + 1 else text.len;
            try out.appendSlice(al, text[i..end]);
            i = end;
            continue;
        }
        const word = std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '.';
        if (!word) {
            try out.append(al, ch);
            i += 1;
            continue;
        }
        var j = i;
        while (j < text.len and (std.ascii.isAlphanumeric(text[j]) or text[j] == '_' or text[j] == '.')) j += 1;
        const tok = text[i..j];
        // A function's name (followed by a bracket) or a dotted name is
        // no address.
        const call = j < text.len and text[j] == '(';
        if (!call and std.mem.indexOfScalar(u8, tok, '.') == null) if (splitAddress(tok)) |ad| {
            const r = @as(i64, ad.row) + dr;
            const c = @as(i64, ad.col) + dc;
            if (r < 0 or c < 0) {
                try out.appendSlice(al, "#REF!");
            } else {
                try appendLetters(al, &out, @intCast(c));
                try out.print(al, "{d}", .{r + 1});
            }
            i = j;
            continue;
        };
        try out.appendSlice(al, tok);
        i = j;
    }
    return out.items;
}

/// `B3` as grid row and column (2, 1); null for anything else.
/// Formula `text` after a row (`col` false) or column inserted at grid
/// row or column `at` (A1 = 0, 0; `by` 1) or removed there (`by` -1): each
/// address at or past it moved with its cell, as a spreadsheet keeps its
/// references (Mnemopyx, 2026-12-12). An address of a removed cell is
/// `#REF!`, unless it ends a range (`A1:A5` with row 5 removed: `A1:A4`)
/// or begins one (the cells after it move up into its place). Text in
/// quotes and names stay; text that is not a formula is returned as it is.
pub fn adjustRefs(al: Allocator, text: []const u8, col: bool, at: usize, by: i2) Allocator.Error![]const u8 {
    if (!isFormula(text)) return text;
    var out: std.ArrayList(u8) = .empty;
    var changed = false;
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '"') {
            const end = if (std.mem.indexOfScalarPos(u8, text, i + 1, '"')) |k| k + 1 else text.len;
            try out.appendSlice(al, text[i..end]);
            i = end;
            continue;
        }
        if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '.')) {
            try out.append(al, ch);
            i += 1;
            continue;
        }
        var j = i;
        while (j < text.len and (std.ascii.isAlphanumeric(text[j]) or text[j] == '_' or text[j] == '.')) j += 1;
        const tok = text[i..j];
        const call = j < text.len and text[j] == '(';
        if (!call and std.mem.indexOfScalar(u8, tok, '.') == null) if (splitAddress(tok)) |ad| {
            var r: i64 = ad.row;
            var c: i64 = ad.col;
            const idx = if (col) &c else &r;
            const a: i64 = @intCast(at);
            var gone = false;
            if (by > 0) {
                if (idx.* >= a) idx.* += 1;
            } else if (idx.* > a) {
                idx.* -= 1;
            } else if (idx.* == a) {
                const ends_range = i > 0 and text[i - 1] == ':';
                const begins_range = j < text.len and text[j] == ':';
                if (ends_range) idx.* -= 1 else if (!begins_range) gone = true;
            }
            if (gone or r < 0 or c < 0) {
                try out.appendSlice(al, "#REF!");
            } else {
                try appendLetters(al, &out, @intCast(c));
                try out.print(al, "{d}", .{r + 1});
            }
            if (gone or r != ad.row or c != ad.col) changed = true;
            i = j;
            continue;
        };
        try out.appendSlice(al, tok);
        i = j;
    }
    return if (changed) out.items else text;
}

test "rows and columns inserted and removed: the addresses follow their cells" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const al = a.allocator();
    try std.testing.expectEqualStrings("=A1+A4", try adjustRefs(al, "=A1+A3", false, 1, 1));
    try std.testing.expectEqualStrings("=SUM(A2:A6)", try adjustRefs(al, "=SUM(A2:A5)", false, 2, 1));
    try std.testing.expectEqualStrings("=SUM(A2:A4)", try adjustRefs(al, "=SUM(A2:A5)", false, 4, -1));
    try std.testing.expectEqualStrings("=#REF!+B2", try adjustRefs(al, "=A2+C2", true, 0, -1));
    try std.testing.expectEqualStrings("=C1&\"B1\"", try adjustRefs(al, "=B1&\"B1\"", true, 1, 1));
    try std.testing.expectEqualStrings("plain B1", try adjustRefs(al, "plain B1", true, 0, 1));
}

fn splitAddress(tok: []const u8) ?struct { row: u32, col: u32 } {
    var i: usize = 0;
    var col: u32 = 0;
    while (i < tok.len and std.ascii.isUpper(tok[i])) : (i += 1) col = col * 26 + (tok[i] - 'A' + 1);
    if (i == 0 or i > 3 or i == tok.len) return null;
    for (tok[i..]) |d| if (!std.ascii.isDigit(d)) return null;
    const row = std.fmt.parseInt(u32, tok[i..], 10) catch return null;
    if (row < 1) return null;
    return .{ .row = row - 1, .col = col - 1 };
}

fn appendLetters(al: Allocator, out: *std.ArrayList(u8), col: usize) Allocator.Error!void {
    var buf: [8]u8 = undefined;
    var k: usize = buf.len;
    var n = col + 1;
    while (n > 0) {
        n -= 1;
        k -= 1;
        buf[k] = 'A' + @as(u8, @intCast(n % 26));
        n /= 26;
    }
    try out.appendSlice(al, buf[k..]);
}

test "a formula filled or pasted elsewhere: its addresses move with it" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const al = a.allocator();
    try std.testing.expectEqualStrings("=A2*2", try shiftRefs(al, "=A1*2", 1, 0));
    try std.testing.expectEqualStrings("=SUM(B2:B4)+M3.Pitch", try shiftRefs(al, "=SUM(A2:A4)+M3.Pitch", 0, 1));
    try std.testing.expectEqualStrings("=#REF!+\"A1\"", try shiftRefs(al, "=A1+\"A1\"", -1, 0));
    try std.testing.expectEqualStrings("=AA1", try shiftRefs(al, "=Z1", 0, 1));
    try std.testing.expectEqualStrings("plain A1", try shiftRefs(al, "plain A1", 1, 1));
}
