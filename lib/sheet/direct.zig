//! A formula worked out by itself, straight from its sheets' texts: what a
//! cell reads as before the sheets are synced (`calc.resultOf`: in the
//! middle of an edit, or in a document never synced). Nothing is kept, and
//! no sheet need have its tracks: a reference here is a place.

const std = @import("std");
const values = @import("values.zig");
const model = @import("model.zig");
const calc = @import("calc.zig");
const book = @import("book.zig");
const formula = @import("formula.zig");
const compiled = @import("compiled.zig");

const Allocator = std.mem.Allocator;
const Ref = values.Ref;
const Value = values.Value;
const Place = calc.Place;
const Result = calc.Result;
const Sheets = []const *const model.LegendSheet;

/// What the formula at `pl` reads as (text in `a`, an arena).
pub fn result(a: Allocator, m: Sheets, pl: Place) Allocator.Error!Result {
    var x: Direct = .{ .a = a, .m = m, .runs = .{ .al = a } };
    return x.at(pl);
}

const cycle = "#CYCLE!";

const Direct = struct {
    a: Allocator,
    m: Sheets,
    runs: compiled.Formulas,
    /// The formulas worked out so far; one being worked out is a cycle to
    /// whatever reads it meanwhile.
    got: std.AutoHashMapUnmanaged(Place, Result) = .empty,
    /// The sheet of the formula being read.
    sheet: u32 = 0,
    ranges: std.ArrayList(struct { from: Place, to: Place }) = .empty,
    /// A formula found as another ran (INDIRECT, OFFSET), not worked out
    /// yet.
    missed: ?Place = null,

    fn at(x: *Direct, pl: Place) Allocator.Error!Result {
        if (x.got.get(pl)) |r| return r;
        try x.got.put(x.a, pl, .{ .fault = cycle });
        const r = try x.work(pl);
        try x.got.put(x.a, pl, r);
        return r;
    }

    fn work(x: *Direct, pl: Place) Allocator.Error!Result {
        x.sheet = pl.s;
        const p = formula.parse(x.a, calc.cellText(x.m, pl), .{ .provider = x.provider(), .unit = model.litUnit }) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return .{ .fault = calc.faultLabel(err) };
        };
        // The formulas it reads first.
        var cells: std.ArrayList(Ref) = .empty;
        for (p.reads) |r| switch (r) {
            .cell => |c| try cells.append(x.a, c),
            .range, .cells => |c| try items(x, c, &cells, x.a),
            .text, .name => {},
        };
        for (cells.items) |c| if (x.isFormula(place(c))) if (isCycle(try x.at(place(c)))) return .{ .fault = cycle };
        while (true) {
            x.missed = null;
            const r = try x.runs.once(&p, x.provider()) orelse return .{ .fault = calc.faultLabel(error.TypeMismatch) };
            if (x.missed) |c| {
                if (isCycle(try x.at(c))) return .{ .fault = cycle };
                continue;
            }
            return .{ .value = if (r.value == .text) .{ .text = try x.a.dupe(u8, r.value.text) } else r.value };
        }
    }

    fn isCycle(r: Result) bool {
        return r == .fault and std.mem.eql(u8, r.fault, cycle);
    }

    fn inGrid(x: *const Direct, pl: Place) bool {
        return pl.r < x.m[pl.s].gridRows() and pl.c < x.m[pl.s].gridCols();
    }

    fn isFormula(x: *const Direct, pl: Place) bool {
        return x.inGrid(pl) and calc.calcCell(x.m[pl.s], pl.r, pl.c) and calc.isFormula(calc.cellText(x.m, pl));
    }

    // ------------------------------------------------------- references

    const range_bit = 1 << 63;

    fn cell(pl: Place) Ref {
        return @enumFromInt(@as(u64, pl.s) << 40 | @as(u64, pl.r) << 16 | pl.c);
    }

    fn place(r: Ref) Place {
        const n = @intFromEnum(r);
        return .{ .s = @intCast(n >> 40), .r = @truncate(n >> 16 & 0xff_ffff), .c = @truncate(n & 0xffff) };
    }

    fn provider(x: *Direct) values.Provider {
        return .{ .ctx = x, .vt = &.{ .resolve = resolve, .print = print, .read = read, .isRange = isRange, .extent = extent, .items = items, .step = step } };
    }

    fn of(ctx: *anyopaque) *Direct {
        return @ptrCast(@alignCast(ctx));
    }

    /// The name or address at the start of `s`, its `$`s left out.
    fn word(s: []const u8, buf: []u8) ?struct { text: []const u8, end: usize } {
        var i: usize = 0;
        var n: usize = 0;
        while (i < s.len and (s[i] == '$' or formula.nameChar(s, i))) : (i += 1) if (s[i] != '$') {
            if (n == buf.len) return null;
            buf[n] = s[i];
            n += 1;
        };
        return if (n == 0) null else .{ .text = buf[0..n], .end = i };
    }

    /// The column `text` names alone (`B`).
    fn column(text: []const u8) ?u32 {
        var buf: [8]u8 = undefined;
        const ad = calc.splitAddress(std.fmt.bufPrint(&buf, "{s}1", .{text}) catch return null) orelse return null;
        return if (ad.row == 0) @intCast(ad.col) else null;
    }

    fn resolve(ctx: *anyopaque, s: []const u8) ?values.Provider.Found {
        const x = of(ctx);
        var b1: [128]u8 = undefined;
        var b2: [128]u8 = undefined;
        const f = word(s, &b1) orelse return null;
        if (f.end < s.len and s[f.end] == ':') if (word(s[f.end + 1 ..], &b2)) |t| {
            const len = f.end + 1 + t.end;
            // Whole columns, on a sheet named or not.
            var sheet = x.sheet;
            var first = f.text;
            if (std.mem.indexOfScalar(u8, first, '.')) |d| for (x.m, 0..) |o, oi| if (model.namePartIs(o.name, first[0..d])) {
                sheet = @intCast(oi);
                first = first[d + 1 ..];
                break;
            };
            const rows: u32 = @intCast(x.m[sheet].gridRows());
            if (rows > 0) if (column(first)) |ca| if (column(t.text)) |cb|
                return x.range(.{ .s = sheet, .r = 0, .c = @min(ca, cb) }, .{ .s = sheet, .r = rows - 1, .c = @max(ca, cb) }, len);
            const from = calc.placeOf(x.m, x.sheet, f.text) orelse return null;
            const to = calc.placeOf(x.m, from.s, t.text) orelse return null;
            if (from.s != to.s) return null;
            return x.range(.{ .s = from.s, .r = @min(from.r, to.r), .c = @min(from.c, to.c) }, .{ .s = from.s, .r = @max(from.r, to.r), .c = @max(from.c, to.c) }, len);
        };
        return .{ .ref = cell(calc.placeOf(x.m, x.sheet, f.text) orelse return null), .len = f.end };
    }

    fn range(x: *Direct, from: Place, to: Place, len: usize) ?values.Provider.Found {
        x.ranges.append(x.a, .{ .from = from, .to = to }) catch return null;
        return .{ .ref = @enumFromInt(range_bit | (x.ranges.items.len - 1)), .len = len };
    }

    fn print(_: *anyopaque, _: Ref, _: values.RefFlags, _: *std.ArrayList(u8), _: Allocator) Allocator.Error!void {}

    fn read(ctx: *anyopaque, r: Ref) Value {
        const x = of(ctx);
        const pl = place(r);
        if (!x.inGrid(pl)) return .{ .num = 0 };
        if (!x.isFormula(pl)) return book.valueOf(x.m[pl.s], pl.r, pl.c, calc.cellText(x.m, pl));
        const got = x.got.get(pl) orelse {
            x.missed = pl;
            return .{ .num = 0 };
        };
        return switch (got) {
            .value => |v| v,
            .fault => |f| blk: {
                // Found as it ran, on a loop.
                if (std.mem.eql(u8, f, cycle)) x.missed = pl;
                break :blk .{ .err = .value };
            },
        };
    }

    fn isRange(_: *anyopaque, r: Ref) bool {
        return @intFromEnum(r) & range_bit != 0;
    }

    fn extent(ctx: *anyopaque, r: Ref) ?values.Extent {
        if (!isRange(ctx, r)) return .{ .origin = r, .rows = 1, .cols = 1 };
        const b = of(ctx).ranges.items[@intCast(@intFromEnum(r) & ~@as(u64, range_bit))];
        return .{ .origin = cell(b.from), .rows = b.to.r - b.from.r + 1, .cols = b.to.c - b.from.c + 1 };
    }

    fn items(ctx: *anyopaque, r: Ref, out: *std.ArrayList(Ref), gpa: Allocator) Allocator.Error!void {
        const x = of(ctx);
        const b = x.ranges.items[@intCast(@intFromEnum(r) & ~@as(u64, range_bit))];
        const sh = x.m[b.from.s];
        for (b.from.r..@min(b.to.r + 1, sh.gridRows())) |i| for (b.from.c..@min(b.to.c + 1, sh.gridCols())) |j| {
            const pl: Place = .{ .s = b.from.s, .r = @intCast(i), .c = @intCast(j) };
            if (std.mem.trim(u8, calc.cellText(x.m, pl), " ").len > 0) try out.append(gpa, cell(pl));
        };
    }

    fn step(_: *anyopaque, r: Ref, rows: i64, cols: i64) ?Ref {
        const pl = place(r);
        const i = @as(i64, pl.r) + rows;
        const j = @as(i64, pl.c) + cols;
        if (i < 0 or j < 0 or i >= 1 << 20 or j >= 1 << 14) return null;
        return cell(.{ .s = pl.s, .r = @intCast(i), .c = @intCast(j) });
    }
};
