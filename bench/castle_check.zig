//! `zig build castle-check`: sheets' formulas as Castle compiles them,
//! run by WAMR in the reactive step as the GUI runs them, against
//! zliveval's bytecode: the same value, kind and error, to the bit
//! (Mnemopyx, 2026-12-22). Then both timed. `-- interp`: WAMR's
//! interpreter instead of its Fast JIT; `-- 1000`: that many formulas.

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const layout = @import("graven_layout");
const sheet = @import("graven_sheet");
const Runner = @import("graven_castle_wamr").Runner;
const Model = layout.model.Model;
const compiled = sheet.compiled;
const Value = sheet.calc.Value;
const live = sheet.compiled.live;
const Bridge = @import("zliveval_parse.zig").Bridge;

var mode: c.RunningMode = c.Mode_Interp;

fn start() bool {
    var args = std.mem.zeroes(c.RuntimeInitArgs);
    args.mem_alloc_type = c.Alloc_With_System_Allocator;
    args.running_mode = mode;
    return c.wasm_runtime_full_init(&args);
}

const gpa = std.heap.smp_allocator;

fn now() u64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

fn ms(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / 1e6;
}

/// Cells the generated formulas read: typed values, then formulas giving
/// lengths, angles, truths and errors.
const typed = [_][]const u8{ "0", "1", "-1", "2", "3.5", "-0.25", "-0", "1e200", "-1e200", "1e-200", "7", "100", "", "hello", "3", "0.1", "1e308", "12.75", "-8", "0.5" };
const made = [_][]const u8{ "=5 mm", "=2in", "=-3 mm", "=0 mm", "=30°", "=-90°", "=0°", "=TRUE", "=FALSE", "=1/0", "=(-8)^0.5", "=5 mm + 30°", "=\"text\"", "=1=1", "=1e200*1e200", "=0.5in", "=45°", "=2^10", "=-0", "=1 mm / 2 mm", "=\"12\"", "=\" -3.5 \"", "=\"Hello\"", "=\"inf\"", "=\"nan\"", "=\"0x10\"", "=IF(1, \"\", 1)" };

const Gen = struct {
    r: std.Random,
    w: *std.Io.Writer,
    row: usize,

    fn atom(g: Gen) !void {
        switch (g.r.uintLessThan(u8, 12)) {
            0, 1 => try g.w.print("{d}", .{g.r.intRangeAtMost(i32, 0, 12)}),
            2 => try g.w.print("{d}", .{g.r.float(f64) * 100}),
            3 => try g.w.print("{d} mm", .{g.r.intRangeAtMost(i32, 0, 9)}),
            4 => try g.w.print("{d}°", .{g.r.intRangeAtMost(i32, 0, 9)}),
            5 => try g.w.writeAll(if (g.r.boolean()) "TRUE" else "FALSE"),
            6, 7, 8 => try g.w.print("In.B{d}", .{2 + g.r.uintLessThan(usize, typed.len)}),
            9, 10 => try g.w.print("In.C{d}", .{2 + g.r.uintLessThan(usize, made.len)}),
            // An earlier formula: errors and kinds pass between cells.
            else => if (g.row == 0) try g.w.writeAll("1") else try g.w.print("B{d}", .{2 + g.r.uintLessThan(usize, g.row)}),
        }
    }

    /// Joins `n` expressions as a function's arguments.
    fn call(g: Gen, name: []const u8, n: usize, depth: u32) anyerror!void {
        try g.w.print("{s}(", .{name});
        for (0..n) |i| {
            if (i > 0) try g.w.writeAll(", ");
            try g.expr(depth);
        }
        try g.w.writeAll(")");
    }

    fn pick(g: Gen, comptime of: []const []const u8) []const u8 {
        return of[g.r.uintLessThan(usize, of.len)];
    }

    const binaries = [_][]const u8{ "+", "-", "*", "/", "^", "+", "-", "*", "/", "=", "<>", "<", "<=", ">", ">=" };

    /// A text; texts of numbers, and names of cells.
    fn text(g: Gen) !void {
        switch (g.r.uintLessThan(u8, 4)) {
            0 => try g.w.print("\"{d}\"", .{g.r.intRangeAtMost(i32, -3, 12)}),
            1 => try g.w.print("\" In.{c}{d} \"", .{ g.r.intRangeAtMost(u8, 'A', 'D'), g.r.uintLessThan(usize, 33) }),
            else => try g.w.writeAll(g.pick(&.{ "\"\"", "\"hello\"", "\"HELLO\"", "\"help\"", "\"é\"", "\"1e999\"", "\"1_0\"", "\"In.B2:B3\"" })),
        }
    }

    fn range(g: Gen) !void {
        const r = g.r;
        const row = 2 + r.uintLessThan(usize, 26);
        switch (r.uintLessThan(u8, 10)) {
            0, 1, 2 => try g.w.print("In.B{d}:B{d}", .{ row, row + r.uintLessThan(usize, 6) }),
            3, 4 => try g.w.print("In.C{d}:C{d}", .{ row, row + r.uintLessThan(usize, 4) }),
            5 => try g.w.print("In.B{d}:C{d}", .{ row, row + r.uintLessThan(usize, 3) }),
            6 => try g.w.print("In.A{d}:D{d}", .{ row, row }),
            7 => try g.w.writeAll("In.B:B"),
            // Earlier formulas.
            8 => if (g.row < 4) try g.w.writeAll("In.B2:B4") else {
                const from = 2 + r.uintLessThan(usize, g.row - 3);
                try g.w.print("B{d}:B{d}", .{ from, from + r.uintLessThan(usize, 3) });
            },
            else => try g.w.print("In.B{d}:B{d}", .{ 6, 6 + r.uintLessThan(usize, 3) }),
        }
    }

    /// Something that is an array.
    fn array(g: Gen, depth: u32) anyerror!void {
        if (depth == 0 or g.r.uintLessThan(u8, 3) == 0) return g.range();
        switch (g.r.uintLessThan(u8, 8)) {
            0 => {
                try g.w.writeAll("IF(");
                try g.array(depth - 1);
                try g.w.writeAll(", ");
                if (g.r.boolean()) try g.array(depth - 1) else try g.expr(depth - 1);
                try g.w.writeAll(", ");
                if (g.r.boolean()) try g.array(depth - 1) else try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
            1 => {
                try g.w.print("{s}(", .{g.pick(&.{ "ABS", "ROUND", "NOT", "SIN", "SQRT", "-" })});
                try g.array(depth - 1);
                try g.w.writeAll(")");
            },
            else => {
                const first = g.r.boolean();
                try g.w.writeAll("(");
                if (first or g.r.boolean()) try g.array(depth - 1) else try g.expr(depth - 1);
                try g.w.print(" {s} ", .{binaries[g.r.uintLessThan(usize, binaries.len)]});
                if (!first or g.r.boolean()) try g.array(depth - 1) else try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
        }
    }

    fn expr(g: Gen, depth: u32) anyerror!void {
        if (depth == 0 or g.r.uintLessThan(u8, 6) == 0) return if (g.r.uintLessThan(u8, 8) == 0) g.text() else g.atom();
        switch (g.r.uintLessThan(u8, 20)) {
            0 => {
                try g.w.writeAll("-(");
                try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
            1, 2 => try g.call("IF", 3, depth - 1),
            3, 4, 5 => try g.call(g.pick(&.{ "SQRT", "ABS", "SIN", "COS", "TAN", "ASIN", "ACOS", "ATAN", "EXP", "LN", "FLOOR", "CEIL", "ROUND", "NOT" }), 1, depth - 1),
            6, 7 => try g.call(g.pick(&.{ "ATAN2", "POW", "MOD", "MIN", "MAX", "AND", "OR" }), 2, depth - 1),
            8 => try g.call(g.pick(&.{ "SUM", "PRODUCT", "AVERAGE", "COUNT", "MIN", "MAX", "AND", "OR" }), 3, depth - 1),
            9, 10, 11 => {
                try g.w.print("{s}(", .{g.pick(&.{ "SUM", "PRODUCT", "AVERAGE", "COUNT", "MIN", "MAX", "SUMPRODUCT" })});
                for (0..1 + g.r.uintLessThan(usize, 3)) |i| {
                    if (i > 0) try g.w.writeAll(", ");
                    switch (g.r.uintLessThan(u8, 4)) {
                        0 => try g.expr(depth - 1),
                        1, 2 => try g.range(),
                        else => try g.array(depth - 1),
                    }
                }
                try g.w.writeAll(")");
            },
            12 => {
                try g.w.writeAll("INDEX(");
                try g.range();
                for (0..1 + g.r.uintLessThan(usize, 2)) |_| {
                    if (g.r.uintLessThan(u8, 5) == 0) {
                        try g.w.writeAll(", ");
                        try g.expr(depth - 1);
                    } else try g.w.print(", {d}", .{g.r.intRangeAtMost(i32, 0, 4)});
                }
                try g.w.writeAll(")");
            },
            13 => {
                try g.w.print("OFFSET(In.B{d}, ", .{2 + g.r.uintLessThan(usize, 12)});
                if (g.r.uintLessThan(u8, 4) == 0) try g.expr(depth - 1) else try g.w.print("{d}", .{g.r.intRangeAtMost(i32, -3, 6)});
                try g.w.print(", {d})", .{g.r.intRangeAtMost(i32, -2, 2)});
            },
            14 => {
                try g.w.writeAll("INDIRECT(");
                if (g.r.uintLessThan(u8, 5) == 0) try g.expr(depth - 1) else try g.text();
                try g.w.writeAll(")");
            },
            else => {
                try g.w.writeAll("(");
                try g.expr(depth - 1);
                try g.w.print(" {s} ", .{binaries[g.r.uintLessThan(usize, binaries.len)]});
                try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
        }
    }
};

/// What is timed: one shape of formula but for its cells, each with a
/// number of its own, then one of each new thing.
const Shape = enum { alike, distinct, sum, array, text, functions, lookup };

const Doc = struct {
    m: *Model,
    in: usize,
    f: usize,
    /// How many formulas.
    n: usize,

    fn make(formulas: []const []const u8) !Doc {
        const m = try gpa.create(Model);
        m.* = .init(gpa);
        _ = try m.startCanvas(.mm);
        const in = try m.addWorksheet("In", 5, 30);
        const f = try m.addWorksheet("F", 3, formulas.len);
        const a = m.arena.allocator();
        const si = m.sheetIndex(in).?;
        const sf = m.sheetIndex(f).?;
        for (typed, 0..) |t, i| try m.sheets.items[si].setDataCell(a, i, 0, t);
        for (made, 0..) |t, i| try m.sheets.items[si].setDataCell(a, i, 1, t);
        for (formulas, 0..) |t, i| try m.sheets.items[sf].setDataCell(a, i, 0, t);
        return .{ .m = m, .in = si, .f = sf, .n = formulas.len };
    }

    fn free(d: Doc) void {
        d.m.deinit();
        gpa.destroy(d.m);
    }

    fn formula(d: Doc, i: usize) *sheet.model.Formula {
        return d.m.sheets.items[d.f].cellAt(i + 1, 1).?.formula().?;
    }

    fn set(d: Doc, row: usize, t: []const u8) !void {
        try d.m.sheets.items[d.in].setDataCell(d.m.arena.allocator(), row, 0, t);
        try d.m.syncSheets();
    }
};

fn same(a: ?Value, b: ?Value) bool {
    const x = a orelse return b == null;
    const y = b orelse return false;
    if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
    return switch (x) {
        .bool => |v| v == y.bool,
        .text => |v| std.mem.eql(u8, v, y.text),
        .err => |v| v == y.err,
        else => @as(u64, @bitCast(x.number().?)) == @as(u64, @bitCast(y.number().?)),
    };
}

fn sameArray(a: ?live.Spilled, b: ?live.Spilled) bool {
    const x = a orelse return b == null;
    const y = b orelse return false;
    if (x.rows != y.rows or x.cols != y.cols) return false;
    for (x.v, y.v) |p, q| if (!same(p, q)) return false;
    return true;
}

const Tally = struct { same: usize = 0, different: usize = 0, arrays: usize = 0, no_value: usize = 0, elsewhere: usize = 0, kinds: [6]usize = @splat(0) };

/// Every formula as the reactive model runs it, to the bit, against its
/// bytecode; and the value the model holds (where 0 and -0 are one).
fn compare(d: Doc, t: *Tally) !void {
    const calc = d.m.sheetCalc().?;
    const rt = d.m.sheet_react.?;
    // Not counted: only the model's own runs are.
    const ran = .{ rt.calc.compiled.ran, rt.calc.compiled.ran_elsewhere };
    defer {
        rt.calc.compiled.ran = ran[0];
        rt.calc.compiled.ran_elsewhere = ran[1];
    }
    // Not the sheet's rows: arrays past the last one make it longer.
    for (0..d.n) |i| {
        const f = d.formula(i);
        const s = try calc.snippetFor(gpa, f);
        defer if (s) |x| x.deinit();
        const want = if (s) |x| try x.run() else null;
        const want_array = if (s) |x| x.spill() else null;
        const run = try rt.calc.compiled.run(f, calc.books.provider(), .{});
        const got = if (run) |x| x.value else f.value;
        const got_array = if (run) |x| x.spill else want_array;
        const held = if (f.value) |v| v.number() else null;
        // The model does not run these again when the cell they find
        // changes (whichever runs them): their held value may be old.
        const finds = std.mem.indexOf(u8, f.source, "INDIRECT(") != null or std.mem.indexOf(u8, f.source, "OFFSET(") != null;
        if (want != null and run == null) {
            t.elsewhere += 1;
            if (t.elsewhere <= 10) std.debug.print("by zliveval: {s}\n", .{f.source});
        }
        if (same(got, want) and sameArray(got_array, want_array) and (finds or same(f.value, got) or held == got.?.number())) {
            t.same += 1;
            t.arrays += @intFromBool(want_array != null);
            t.no_value += @intFromBool(want == null);
            if (want) |v| t.kinds[@intFromEnum(std.meta.activeTag(v))] += 1;
        } else {
            t.different += 1;
            if (t.different <= 10) std.debug.print("DIFFERENT {s}\n  Castle {any}\n  zliveval {any}\n", .{ f.source, got, want });
        }
    }
}

/// `texts` (formulas of sheet `d.f`) read by Graven's parser and by
/// zliveval's: the same tree, references, unit and mistakes. How many
/// were not.
fn compareParsers(d: Doc, texts: []const []const u8) !usize {
    const books = d.m.sheetCalc().?.books;
    books.setCurrent(@intCast(d.f));
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var different: usize = 0;
    var mistakes: usize = 0;
    for (texts) |t| for ([_]bool{ false, true }) |names| {
        _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        const pv = books.provider();
        const want = Bridge.parse(a, t, pv, names);
        const got = sheet.formula.parse(a, t, .{ .provider = pv, .unit = sheet.calc.litUnit, .names = names });
        const ok = if (want) |w| (if (got) |g| Bridge.same(&w, w.tree.root.?, &g, g.tree.root.?) and std.meta.eql(w.unit, g.unit) else |_| false) else |we| (if (got) |_| false else |ge| we == ge);
        mistakes += @intFromBool(std.meta.isError(want));
        if (ok) continue;
        different += 1;
        if (different <= 10) std.debug.print("READ DIFFERENTLY {s}\n  Graven {any}\n  zliveval {any}\n", .{ t, if (got) |_| @as(?anyerror, null) else |e| e, if (want) |_| @as(?anyerror, null) else |e| e });
    };
    std.debug.print("read by both parsers: {d} texts, {d} of them mistakes, {d} read differently\n", .{ 2 * texts.len, mistakes, different });
    return different;
}

/// `texts`, each with a small mistake made in it (or not: some still
/// read).
fn broken(a: std.mem.Allocator, r: std.Random, texts: []const []const u8) ![]const []const u8 {
    const bits = [_][]const u8{ "(", ")", ",", "\"", " ", "=", "<", "-", "+", "^", ".", "e", "$", "n", "u", "em", "_", "in", "°", ":", "1", "A1", "In.B2", "#", "TRUE", "MAX(", "if (", ";", "\t", "Z99999", "Nowhere.B2" };
    const out = try a.alloc([]const u8, texts.len);
    for (texts, out) |t, *o| {
        const at = r.uintAtMost(usize, t.len);
        const drop = r.uintAtMost(usize, @min(2, t.len - at));
        const bit = bits[r.uintLessThan(usize, bits.len)];
        o.* = try std.mem.concat(a, u8, &.{ t[0..at], bit, t[at + drop ..] });
    }
    return out;
}

/// Bindings' formulas (`n`, `u`, `em`), as Wasm and by zliveval, with
/// their names given and not. How many differ.
fn bindings(d: Doc) !usize {
    const calc = d.m.sheetCalc().?;
    const al = d.m.arena.allocator();
    const texts = [_][]const u8{ "=n * 2 + 1", "=u", "=2 * u - 0.5 mm", "=IF(n > 3, u, em)", "=em * In.B3", "=SUM(In.B2:B6) + n", "=n", "=MAX(u, em, 3 mm)", "=u + 30°", "=5 mm" };
    var fs: [texts.len]*sheet.model.Formula = undefined;
    for (texts, &fs) |t, *f| f.* = (try sheet.model.Formula.make(al, t)).get(sheet.model.registry()).?;
    try calc.bind(&fs, al);
    const scopes = [_]compiled.Scope{ .{}, .{ .n = 1, .u = 19.05, .em = 4 }, .{ .n = 7, .u = -2, .em = 0 }, .{ .u = 1e308 }, .{ .n = 4 } };
    var different: usize = 0;
    var ran: usize = 0;
    for (0..texts.len) |k| for (scopes) |s| {
        const from = calc.compiled.ran;
        const got = calc.boundIn(k, s);
        ran += calc.compiled.ran - from;
        const lib = compiled.library;
        compiled.library = null;
        defer compiled.library = lib;
        const want = calc.boundIn(k, s);
        if (same(got, want)) continue;
        different += 1;
        std.debug.print("BINDING DIFFERENT {s} {any}\n  Castle {any}\n  zliveval {any}\n", .{ texts[k], s, got, want });
    };
    std.debug.print("bindings: {d} values, {d} run as Wasm, {d} different\n", .{ texts.len * scopes.len, ran, different });
    return different;
}

/// Formulas from the sheets' own tests.
const corpus = @embedFile("castle_corpus.txt");

pub fn main(init: std.process.Init.Minimal) !void {
    var it = init.args.iterate();
    _ = it.next();
    var interp = false;
    var count: usize = 10_000;
    while (it.next()) |x| {
        if (std.mem.eql(u8, x, "interp")) interp = true else count = try std.fmt.parseInt(usize, x, 10);
    }
    if (!interp and c.wasm_runtime_is_running_mode_supported(c.Mode_Fast_JIT)) mode = c.Mode_Fast_JIT;
    var runner: Runner = .init(start);
    var lib: castle.Library = try .init(gpa, runner.engine());
    defer lib.deinit();
    compiled.library = &lib;
    std.debug.print("WAMR, {s}\n", .{if (mode == c.Mode_Fast_JIT) "Fast JIT" else "interpreter"});

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var prng: std.Random.DefaultPrng = .init(20261222);
    var failed = false;
    const t_start = now();

    // 1. Generated formulas, and again after the cells they read change.
    {
        const n = count;
        const fs = try a.alloc([]const u8, n);
        for (fs, 0..) |*f, i| {
            var w: std.Io.Writer.Allocating = .init(a);
            try w.writer.writeAll("=");
            const g: Gen = .{ .r = prng.random(), .w = &w.writer, .row = i };
            const depth = 1 + g.r.uintLessThan(u32, 4);
            // Some are arrays standing alone.
            if (g.r.uintLessThan(u8, 12) == 0) try g.array(depth) else try g.expr(depth);
            f.* = w.written();
        }
        const d = try Doc.make(fs);
        defer d.free();
        try d.m.syncSheets();
        const r = &d.m.sheet_react.?.calc.compiled;
        var t: Tally = .{};
        try compare(d, &t);
        for ([_][]const u8{ "0", "4", "hello", "-2.5", "" }, 0..) |v, i| {
            try d.set(i, v);
            try compare(d, &t);
        }
        std.debug.print("generated: {d} formulas, {d} compiled; {d} values the same, {d} different\n", .{ n, r.count(), t.same, t.different });
        std.debug.print("  numbers {d}, lengths {d}, angles {d}, truths {d}, text {d}, errors {d}, none {d}; arrays among them {d}\n", .{ t.kinds[0], t.kinds[1], t.kinds[2], t.kinds[3], t.kinds[4], t.kinds[5], t.no_value, t.arrays });
        std.debug.print("  ({d:.0} ms)\n", .{ms(now() - t_start)});
        std.debug.print("  runs as Wasm {d}, by zliveval {d}; with a value but not as Wasm {d}\n", .{ r.ran, r.ran_elsewhere, t.elsewhere });
        if (t.different + t.elsewhere > 0) failed = true;
        if (try compareParsers(d, fs) + try compareParsers(d, try broken(a, prng.random(), fs)) > 0) failed = true;
    }
    // 2. The sheets' tests' formulas.
    {
        var fs: std.ArrayList([]const u8) = .empty;
        var lines = std.mem.tokenizeScalar(u8, corpus, '\n');
        while (lines.next()) |l| try fs.append(a, l);
        const d = try Doc.make(fs.items);
        defer d.free();
        try d.m.syncSheets();
        var t: Tally = .{};
        try compare(d, &t);
        std.debug.print("from the tests: {d} formulas, {d} compiled; {d} the same, {d} different\n", .{ fs.items.len, d.m.sheet_react.?.calc.compiled.count(), t.same, t.different });
        if (t.different + t.elsewhere > 0) failed = true;
        if (try compareParsers(d, fs.items) + try bindings(d) > 0) failed = true;
    }
    // 3. A long column with long texts: the memory grows before a run and
    // in one.
    {
        const d = try Doc.make(&.{ "=SUM(Long.B:B)", "=SUM(Long.B2:B6001 * 2)", "=COUNT(Long.B2:B6001)", "=Long.B2:B6001", "=SUM(IF(Long.B2:B6001 = Long.B8, 1, 0))", "=MAX(Long.B2:B6001 * Long.B2:B6001, 3)", "=OFFSET(Long.B2, 6, 0)" });
        defer d.free();
        const al = d.m.arena.allocator();
        const long = d.m.sheetIndex(try d.m.addWorksheet("Long", 2, 6000)).?;
        const text = try al.alloc(u8, 300);
        @memset(text, 'x');
        for (0..6000) |i| try d.m.sheets.items[long].setDataCell(al, i, 0, if (i % 7 == 6) text else try std.fmt.allocPrint(al, "{d}.5", .{i}));
        // Named again now that there is one.
        for (0..d.n) |i| try d.m.sheets.items[d.f].setDataCell(al, i, 0, try al.dupe(u8, d.formula(i).source));
        try d.m.syncSheets();
        var t: Tally = .{};
        try compare(d, &t);
        std.debug.print("long columns: {d} the same, {d} different, {d} not as Wasm; numbers {d}, texts {d}, arrays {d}\n", .{ t.same, t.different, t.elsewhere, t.kinds[0], t.kinds[4], t.arrays });
        if (t.different + t.elsewhere > 0 or t.arrays == 0) failed = true;
    }
    // 4. Edits one at a time: modules made, then made again as one.
    {
        const d = try Doc.make(&.{"=In.B3 + 0"});
        defer d.free();
        for (0..100) |i| {
            const s = try std.fmt.allocPrint(d.m.arena.allocator(), "=In.B5 * {d} + 0.125", .{i});
            try d.m.sheets.items[d.f].setDataCell(d.m.arena.allocator(), 0, 0, s);
            try d.m.syncSheets();
            const want = 2 * @as(f64, @floatFromInt(i)) + 0.125;
            if (d.formula(0).value.?.number().? != want) failed = true;
        }
        const r = &d.m.sheet_react.?.calc.compiled;
        std.debug.print("100 edits: {d} runs as Wasm, {d} by zliveval, {d} modules left\n", .{ r.ran, r.ran_elsewhere, lib.modules.items.len });
        // One of the cells read has no value (a length plus an angle).
        if (r.ran_elsewhere > 2 or lib.modules.items.len > castle.Library.max_modules) failed = true;
    }
    if (failed) {
        std.debug.print("FAILED\n", .{});
        std.process.exit(1);
    }

    // 5. Times: 10,000 formulas, all alike but for their cells, then each
    // with a number of its own.
    const n = count;
    const nf: f64 = @floatFromInt(n);
    for (std.enums.values(Shape)) |shape| {
        const fs = try a.alloc([]const u8, n);
        for (fs, 0..) |*f, i| f.* = switch (shape) {
            .alike => try std.fmt.allocPrint(a, "=(In.B{d} + 1) * 2 - In.B{d} / 4", .{ 2 + i % 8, 2 + (i / 8) % 8 }),
            .distinct => try std.fmt.allocPrint(a, "=(In.B{d} + {d}.5) * 2 - In.B{d} / 4", .{ 2 + i % 8, i, 2 + (i / 8) % 8 }),
            .sum => try std.fmt.allocPrint(a, "=SUM(In.B2:B25) + {d}", .{i % 8}),
            .array => try std.fmt.allocPrint(a, "=SUM(IF(In.B2:B25 > {d}, In.B2:B25 * 2, 0))", .{i % 8}),
            .text => try std.fmt.allocPrint(a, "=IF(In.B{d} = \"hello\", 1, 2)", .{2 + i % 16}),
            .functions => try std.fmt.allocPrint(a, "=ROUND(SQRT(ABS(In.B{d})) * SIN(In.B{d}))", .{ 2 + i % 6, 2 + (i / 6) % 6 }),
            .lookup => try std.fmt.allocPrint(a, "=INDEX(In.B2:B25, {d})", .{1 + i % 20}),
        };
        var open: [2]u64 = @splat(std.math.maxInt(u64));
        var again: [2]u64 = @splat(std.math.maxInt(u64));
        var runs: [2]u64 = @splat(std.math.maxInt(u64));
        for (0..3) |_| for ([_]bool{ false, true }) |wasm| {
            // Nothing compiled before: as when Graven has just started.
            lib.deinit();
            lib = try .init(gpa, runner.engine());
            compiled.library = if (wasm) &lib else null;
            const d = try Doc.make(fs);
            defer d.free();
            const k = @intFromBool(wasm);
            const t0 = now();
            try d.m.syncSheets();
            open[k] = @min(open[k], now() - t0);
            for (0..3) |j| {
                const t1 = now();
                try d.set(1, if (j % 2 == 0) "2" else "1");
                again[k] = @min(again[k], now() - t1);
            }
            const rt = d.m.sheet_react.?;
            const pv = rt.calc.books.provider();
            var fl: std.ArrayList(*sheet.model.Formula) = .empty;
            defer fl.deinit(gpa);
            for (0..n) |i| try fl.append(gpa, d.formula(i));
            if (wasm) {
                for (0..5) |_| {
                    const t2 = now();
                    for (fl.items) |f| std.mem.doNotOptimizeAway(try rt.calc.compiled.run(f, pv, .{}));
                    runs[k] = @min(runs[k], now() - t2);
                }
            } else {
                var sn: std.ArrayList(*sheet.calc.Snippet) = .empty;
                defer sn.deinit(gpa);
                for (fl.items) |f| try sn.append(gpa, (try rt.calc.snippetFor(gpa, f)).?);
                defer for (sn.items) |s| s.deinit();
                for (0..5) |_| {
                    const t2 = now();
                    for (sn.items) |s| std.mem.doNotOptimizeAway(try s.run());
                    runs[k] = @min(runs[k], now() - t2);
                }
            }
        };
        std.debug.print("\n{d} formulas, {s: <12}        zliveval   Castle\n", .{ n, @tagName(shape) });
        std.debug.print("  taken in and run first (ms)          {d:8.1} {d:8.1}\n", .{ ms(open[0]), ms(open[1]) });
        std.debug.print("  a cell changed, all run again (ms)   {d:8.1} {d:8.1}\n", .{ ms(again[0]), ms(again[1]) });
        std.debug.print("  one formula run (ns)                 {d:8.0} {d:8.0}\n", .{ ms(runs[0]) * 1e6 / nf, ms(runs[1]) * 1e6 / nf });
    }
}
