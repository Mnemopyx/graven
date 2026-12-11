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
const model = @import("../model.zig");
const units_ = @import("zparades_constraint").units;

const Allocator = std.mem.Allocator;
const Model = model.Model;
const Expr = live.Expr;
const Names = live.text.Names;
const PError = live.text.Error;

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
        .number, .length, .angle => true,
        else => false,
    };
}

/// A cell by place: sheet index, row, column (from 0, after the names).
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
    pub fn make(a: Allocator, m: *const Model) Allocator.Error!*Calc {
        const c = try a.create(Calc);
        made += 1;
        c.* = .{ .a = a, .b = .init(a), .p = .init(a), .shape = shapeOf(m), .serial = made };
        for (m.sheets.items, 0..) |sh, si| {
            for (0..sh.columnCount()) |ci| {
                if (!computed(sh.measure(ci))) continue;
                for (0..sh.dataRows().len) |ri| {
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
    pub fn shapeOf(m: *const Model) u64 {
        var h = std.hash.Wyhash.init(0x5ca1c);
        for (m.sheets.items) |sh| {
            h.update(std.mem.asBytes(&sh.id));
            h.update(sh.name);
            h.update(std.mem.asBytes(&sh.dataRows().len));
            for (sh.titles(), 0..) |col, ci| {
                h.update(col);
                h.update(&.{ 0, @intFromEnum(sh.measure(ci).kind) });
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
    fn cellText(m: *const Model, pl: Place) []const u8 {
        const sh = &m.sheets.items[pl.s];
        if (sh.covered(pl.r, pl.c)) return "";
        const cells = sh.dataRows()[pl.r].cells();
        return if (pl.c < cells.len) cells[pl.c] else "";
    }

    /// Takes the cells' texts as they are now: formulas edited given their
    /// new assignments, values their numbers; then runs what they reach.
    pub fn sync(c: *Calc, m: *const Model) Allocator.Error!void {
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
            const ms = m.sheets.items[cell.place.s].measure(cell.place.c);
            const t = std.mem.trim(u8, cell.text.?, " ");
            const v: live.Value = if (cell.fault != null) .{ .err = .value } else if (t.len == 0) .{ .num = 0 } else if (ms.value(t)) |x| .{ .num = x } else .{ .err = .value };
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

    const Ctx = struct { c: *Calc, m: *const Model, sheet: u32 };

    fn parse(c: *Calc, m: *const Model, sheet: u32, text: []const u8) PError!Expr {
        var ctx: Ctx = .{ .c = c, .m = m, .sheet = sheet };
        return live.text.parse(&c.b, text, .{ .ctx = &ctx, .find = find, .range = range }, null);
    }

    fn find(p: *anyopaque, b: *live.Builder, name: []const u8) PError!?Expr {
        const x: *Ctx = @ptrCast(@alignCast(p));
        const pl = placeOf(x.m, x.sheet, name) orelse return null;
        const i = x.c.at.get(pl) orelse return null;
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

/// The cell at spreadsheet address `text` (`B3`: letters for the column,
/// then the row's number) in sheet `sheet` (index), as the sheet view
/// shows its addresses: column A the names, B the first column; row 1
/// the titles, row 2 the first row. Null for one of those (not a value)
/// or one past the sheet.
pub fn address(m: *const Model, sheet: u32, text: []const u8) ?Place {
    var i: usize = 0;
    var col: usize = 0;
    while (i < text.len and std.ascii.isUpper(text[i])) : (i += 1) col = col * 26 + (text[i] - 'A' + 1);
    if (i == 0 or i == text.len or i > 3) return null;
    const row = std.fmt.parseInt(usize, text[i..], 10) catch return null;
    if (col < 2 or row < 2) return null;
    const sh = m.sheets.items[sheet];
    if (col - 2 >= sh.columnCount() or row - 2 >= sh.dataRows().len) return null;
    return .{ .s = sheet, .r = @intCast(row - 2), .c = @intCast(col - 2) };
}

/// The cell a formula in sheet `sheet` (index) names: `sheet.row.column`
/// or `row.column` (see `Model.cellNamed`).
fn placeOf(m: *const Model, sheet: u32, name: []const u8) ?Place {
    if (m.cellNamed(name)) |c| return .{ .s = @intCast(m.sheetIndex(c.sheet).?), .r = @intCast(c.row), .c = @intCast(c.col) };
    if (address(m, sheet, name)) |pl| return pl;
    var it = std.mem.splitScalar(u8, name, '.');
    const rp = it.next() orelse return null;
    const cp = it.next() orelse return null;
    if (it.next() != null) return null;
    const sh = m.sheets.items[sheet];
    const row = for (sh.dataRows(), 0..) |r, i| {
        if (Model.namePartIs(r.key(), rp)) break i;
    } else {
        // `sheet.B3`: another sheet's cell by address.
        for (m.sheets.items, 0..) |o, oi| if (Model.namePartIs(o.name, rp)) return address(m, @intCast(oi), cp);
        return null;
    };
    const col = for (sh.titles(), 0..) |cn, i| {
        if (Model.titlePartIs(cn, cp)) break i;
    } else return null;
    return .{ .s = sheet, .r = @intCast(row), .c = @intCast(col) };
}

/// What formula cell (`sheet` index, `row`, `col`) reads as: from `m`'s
/// calc when it took the cell's text, else evaluated here (formulas it
/// names evaluated in turn, a loop of them a cycle).
pub fn resultOf(m: *const Model, sheet: usize, row: usize, col: usize, buf: []u8) Result {
    const pl: Place = .{ .s = @intCast(sheet), .r = @intCast(row), .c = @intCast(col) };
    const text = Calc.cellText(m, pl);
    if (m.sheet_calc) |c| if (c.result(pl, text)) |r| return r;
    return direct(m, pl, buf);
}

const Direct = struct {
    m: *const Model,
    sheet: u32,
    depth: u32,
    items: [256]Expr = undefined,

    fn cell(x: *Direct, b: *live.Builder, pl: Place) PError!?Expr {
        const sh = x.m.sheets.items[pl.s];
        const ms = sh.measure(pl.c);
        if (!computed(ms)) return null;
        const t = std.mem.trim(u8, Calc.cellText(x.m, pl), " ");
        if (isFormula(t)) {
            if (x.depth >= 32) return error.Cycle;
            var inner: Direct = .{ .m = x.m, .sheet = pl.s, .depth = x.depth + 1 };
            return try live.text.parse(b, t, .{ .ctx = &inner, .find = find, .range = range }, null);
        }
        if (t.len == 0) return b.num(0);
        return if (ms.value(t)) |v| b.num(v) else error.TypeMismatch;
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

fn direct(m: *const Model, pl: Place, buf: []u8) Result {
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
pub fn shown(m: *const Model, sheet: usize, row: usize, col: usize, buf: []u8) []const u8 {
    var tb: [128]u8 = undefined;
    const r = resultOf(m, sheet, row, col, &tb);
    const v = switch (r) {
        .fault => |f| return f,
        .value => |v| v,
    };
    const ms = m.sheets.items[sheet].measure(col);
    return switch (v) {
        .err => |e| e.label(),
        .bool => |t| if (t) "TRUE" else "FALSE",
        .text => |s| std.fmt.bufPrint(buf, "{s}", .{s}) catch s,
        .num, .len, .ang => |x| blk: {
            const shownv = if (ms.kind == .number) x else units_.fromBase(x, ms.unit);
            break :blk std.fmt.bufPrint(buf, "{d}", .{@round(shownv * 1e9) / 1e9}) catch "";
        },
    };
}
