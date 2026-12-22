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
const made = [_][]const u8{ "=5 mm", "=2in", "=-3 mm", "=0 mm", "=30°", "=-90°", "=0°", "=TRUE", "=FALSE", "=1/0", "=(-8)^0.5", "=5 mm + 30°", "=\"text\"", "=1=1", "=1e200*1e200", "=0.5in", "=45°", "=2^10", "=-0", "=1 mm / 2 mm" };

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

    fn expr(g: Gen, depth: u32) anyerror!void {
        if (depth == 0 or g.r.uintLessThan(u8, 6) == 0) return g.atom();
        switch (g.r.uintLessThan(u8, 10)) {
            0 => {
                try g.w.writeAll("-(");
                try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
            1, 2 => {
                try g.w.writeAll("IF(");
                try g.expr(depth - 1);
                try g.w.writeAll(", ");
                try g.expr(depth - 1);
                try g.w.writeAll(", ");
                try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
            else => {
                const ops = [_][]const u8{ "+", "-", "*", "/", "^", "+", "-", "*", "/", "=", "<>", "<", "<=", ">", ">=" };
                try g.w.writeAll("(");
                try g.expr(depth - 1);
                try g.w.print(" {s} ", .{ops[g.r.uintLessThan(usize, ops.len)]});
                try g.expr(depth - 1);
                try g.w.writeAll(")");
            },
        }
    }
};

const Doc = struct {
    m: *Model,
    in: usize,
    f: usize,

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
        return .{ .m = m, .in = si, .f = sf };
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

const Tally = struct { same: usize = 0, different: usize = 0, kinds: [6]usize = @splat(0) };

/// Every formula as the reactive model runs it, to the bit, against its
/// bytecode; and the value the model holds (where 0 and -0 are one).
fn compare(d: Doc, t: *Tally) !void {
    const calc = d.m.sheetCalc().?;
    const rt = d.m.sheet_react.?;
    // Not counted: only the model's own runs are.
    const ran = .{ rt.compiled.ran, rt.compiled.ran_elsewhere };
    defer {
        rt.compiled.ran = ran[0];
        rt.compiled.ran_elsewhere = ran[1];
    }
    const n = d.m.sheets.items[d.f].dataRows().len;
    for (0..n) |i| {
        const f = d.formula(i);
        const s = try calc.snippetFor(gpa, f);
        defer if (s) |x| x.deinit();
        const want = if (s) |x| try x.run() else null;
        const got = rt.compiled.run(f, calc.books.provider()) orelse f.value;
        const held = if (f.value) |v| v.number() else null;
        if (same(got, want) and (same(f.value, got) or held == got.?.number())) {
            t.same += 1;
            if (want) |v| t.kinds[@intFromEnum(std.meta.activeTag(v))] += 1;
        } else {
            t.different += 1;
            if (t.different <= 10) std.debug.print("DIFFERENT {s}\n  Castle {any}\n  zliveval {any}\n", .{ f.source, got, want });
        }
    }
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
            try (Gen{ .r = prng.random(), .w = &w.writer, .row = i }).expr(1 + prng.random().uintLessThan(u32, 4));
            f.* = w.written();
        }
        const d = try Doc.make(fs);
        defer d.free();
        try d.m.syncSheets();
        const r = &d.m.sheet_react.?.compiled;
        var t: Tally = .{};
        try compare(d, &t);
        for ([_][]const u8{ "0", "4", "hello", "-2.5", "" }, 0..) |v, i| {
            try d.set(i, v);
            try compare(d, &t);
        }
        std.debug.print("generated: {d} formulas, {d} compiled; {d} values the same, {d} different\n", .{ n, r.count(), t.same, t.different });
        std.debug.print("  numbers {d}, lengths {d}, angles {d}, truths {d}, text {d}, errors {d}\n", .{ t.kinds[0], t.kinds[1], t.kinds[2], t.kinds[3], t.kinds[4], t.kinds[5] });
        std.debug.print("  ({d:.0} ms)\n", .{ms(now() - t_start)});
        std.debug.print("  runs as Wasm {d}, by zliveval {d}\n", .{ r.ran, r.ran_elsewhere });
        if (t.different > 0) failed = true;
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
        std.debug.print("from the tests: {d} formulas, {d} compiled; {d} the same, {d} different\n", .{ fs.items.len, d.m.sheet_react.?.compiled.count(), t.same, t.different });
        if (t.different > 0) failed = true;
    }
    // 3. Edits one at a time: modules made, then made again as one.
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
        const r = &d.m.sheet_react.?.compiled;
        std.debug.print("100 edits: {d} runs as Wasm, {d} by zliveval, {d} modules left\n", .{ r.ran, r.ran_elsewhere, lib.modules.items.len });
        // Two of the cells read are not Castle's (a length plus an angle, text).
        if (r.ran_elsewhere > 2 or lib.modules.items.len > castle.Library.max_modules) failed = true;
    }
    if (failed) {
        std.debug.print("FAILED\n", .{});
        std.process.exit(1);
    }

    // 4. Times: 10,000 formulas, all alike but for their cells, then each
    // with a number of its own.
    const n = count;
    const nf: f64 = @floatFromInt(n);
    for ([_]bool{ true, false }) |alike| {
        const fs = try a.alloc([]const u8, n);
        for (fs, 0..) |*f, i| f.* = if (alike)
            try std.fmt.allocPrint(a, "=(In.B{d} + 1) * 2 - In.B{d} / 4", .{ 2 + i % 8, 2 + (i / 8) % 8 })
        else
            try std.fmt.allocPrint(a, "=(In.B{d} + {d}.5) * 2 - In.B{d} / 4", .{ 2 + i % 8, i, 2 + (i / 8) % 8 });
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
                    for (fl.items) |f| std.mem.doNotOptimizeAway(rt.compiled.run(f, pv));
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
        std.debug.print("\n{d} formulas, {s}        zliveval   Castle\n", .{ n, if (alike) "one shape  " else "all distinct" });
        std.debug.print("  taken in and run first (ms)          {d:8.1} {d:8.1}\n", .{ ms(open[0]), ms(open[1]) });
        std.debug.print("  a cell changed, all run again (ms)   {d:8.1} {d:8.1}\n", .{ ms(again[0]), ms(again[1]) });
        std.debug.print("  one formula run (ns)                 {d:8.0} {d:8.0}\n", .{ ms(runs[0]) * 1e6 / nf, ms(runs[1]) * 1e6 / nf });
    }
}
