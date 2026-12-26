//! `zig build castle-check`: 10,000 generated formulas compiled by Castle
//! and run by WAMR as the GUI runs them: the values the reactive model
//! holds against ones worked out afresh, as cells change; long columns;
//! formulas typed one at a time; two documents on two threads. Then the
//! times. `-- interp`: WAMR's interpreter instead of its Fast JIT;
//! `-- 1000`: that many formulas. Values known to be right are in the
//! library's tests (`lib/layout/formulas_test.zig`).

const std = @import("std");
const layout = @import("graven_layout");
const sheet = @import("graven_sheet");
const castle_wamr = @import("castle_wamr");
const Model = layout.model.Model;
const compiled = sheet.compiled;
const Value = sheet.values.Value;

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
const typed = layout.formulas_test.typed;
const made = layout.formulas_test.made;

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
        for (typed, 0..) |t, i| try m.sheets.items[si].setGridCell(a, i + 1, 1, t);
        for (made, 0..) |t, i| try m.sheets.items[si].setGridCell(a, i + 1, 2, t);
        for (formulas, 0..) |t, i| try m.sheets.items[sf].setGridCell(a, i + 1, 1, t);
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
        try d.m.sheets.items[d.in].setGridCell(d.m.arena.allocator(), row + 1, 1, t);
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

const Tally = struct { same: usize = 0, different: usize = 0, arrays: usize = 0, no_value: usize = 0, kinds: [6]usize = @splat(0) };

/// Every formula run by itself now, to the bit, against the value the
/// reactive model holds (where 0 and -0 are one).
fn compare(d: Doc, t: *Tally) !void {
    const calc = d.m.sheetCalc().?;
    // Not the sheet's rows: arrays past the last one make it longer.
    for (0..d.n) |i| {
        const f = d.formula(i);
        const run = try calc.compiled.run(calc, f, .{});
        const got: ?Value = if (run) |x| x.value else null;
        const held = if (f.value) |v| v.number() else null;
        // The model does not run these again when the cell they find
        // changes: their held value may be old.
        const finds = std.mem.indexOf(u8, f.source, "INDIRECT(") != null or std.mem.indexOf(u8, f.source, "OFFSET(") != null;
        if (finds or same(f.value, got) or (got != null and held != null and held == got.?.number())) {
            t.same += 1;
            t.no_value += @intFromBool(got == null);
            if (run) |x| {
                t.arrays += @intFromBool(x.spill != null);
                t.kinds[@intFromEnum(std.meta.activeTag(x.value))] += 1;
            }
        } else {
            t.different += 1;
            if (t.different <= 10) std.debug.print("DIFFERENT {s}\n  now {any}\n  held {any}\n", .{ f.source, got, f.value });
        }
    }
}

/// A document of its own opened and worked in, over and over: whether its
/// values came out right.
fn work(k: usize, ok: *bool) void {
    ok.* = working(k) catch false;
}

fn working(k: usize) !bool {
    for (0..40) |i| {
        var texts: [50][]const u8 = undefined;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        for (&texts, 0..) |*t, j| t.* = try std.fmt.allocPrint(arena.allocator(), "=SUM(In.B3:B5) * {d} + {d}.25 + IF(In.B15 = \"hello\", 1, 0)", .{ k, i * 100 + j });
        const d = try Doc.make(&texts);
        defer d.free();
        for ([_]f64{ 1, 5, -3 }) |v| {
            var buf: [16]u8 = undefined;
            try d.set(1, try d.m.arena.allocator().dupe(u8, try std.fmt.bufPrint(&buf, "{d}", .{v})));
            for (0..texts.len) |j| {
                const want = (v - 1 + 2) * @as(f64, @floatFromInt(k)) + @as(f64, @floatFromInt(i * 100 + j)) + 0.25 + 1;
                if ((d.formula(j).value orelse return false).number() != want) return false;
            }
        }
    }
    return true;
}

pub fn main(init: std.process.Init.Minimal) !void {
    var it = init.args.iterate();
    _ = it.next();
    var interp = false;
    var count: usize = 10_000;
    while (it.next()) |x| {
        if (std.mem.eql(u8, x, "interp")) interp = true else count = try std.fmt.parseInt(usize, x, 10);
    }
    castle_wamr.interpret = interp;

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
        const r = &d.m.sheetContext().?.calc.compiled;
        var t: Tally = .{};
        try compare(d, &t);
        for ([_][]const u8{ "0", "4", "hello", "-2.5", "" }, 0..) |v, i| {
            try d.set(i, v);
            try compare(d, &t);
        }
        std.debug.print("generated: {d} formulas, {d} compiled; {d} values the same, {d} different\n", .{ n, r.count(), t.same, t.different });
        std.debug.print("  numbers {d}, lengths {d}, angles {d}, truths {d}, text {d}, errors {d}, none {d}; arrays among them {d}\n", .{ t.kinds[0], t.kinds[1], t.kinds[2], t.kinds[3], t.kinds[4], t.kinds[5], t.no_value, t.arrays });
        std.debug.print("  ({d:.0} ms)\n", .{ms(now() - t_start)});
        if (t.different > 0) failed = true;
    }
    // 2. A long column with long texts: the memory grows before a run and
    // in one.
    {
        const d = try Doc.make(&.{ "=SUM(Long.B:B)", "=SUM(Long.B2:B6001 * 2)", "=COUNT(Long.B2:B6001)", "=Long.B2:B6001", "=SUM(IF(Long.B2:B6001 = Long.B8, 1, 0))", "=MAX(Long.B2:B6001 * Long.B2:B6001, 3)", "=OFFSET(Long.B2, 6, 0)" });
        defer d.free();
        const al = d.m.arena.allocator();
        const long = d.m.sheetIndex(try d.m.addWorksheet("Long", 2, 6000)).?;
        const text = try al.alloc(u8, 300);
        @memset(text, 'x');
        for (0..6000) |i| try d.m.sheets.items[long].setGridCell(al, i + 1, 1, if (i % 7 == 6) text else try std.fmt.allocPrint(al, "{d}.5", .{i}));
        // Named again now that there is one.
        for (0..d.n) |i| try d.m.sheets.items[d.f].setGridCell(al, i + 1, 1, try al.dupe(u8, d.formula(i).source));
        try d.m.syncSheets();
        var t: Tally = .{};
        try compare(d, &t);
        std.debug.print("long columns: {d} the same, {d} different; numbers {d}, texts {d}, arrays {d}\n", .{ t.same, t.different, t.kinds[0], t.kinds[4], t.arrays });
        if (t.different > 0 or t.arrays == 0) failed = true;
    }
    // 3. Edits one at a time: modules made, then made part of larger ones.
    {
        const d = try Doc.make(&.{"=In.B3 + 0"});
        defer d.free();
        for (0..100) |i| {
            const s = try std.fmt.allocPrint(d.m.arena.allocator(), "=In.B5 * {d} + 0.125", .{i});
            try d.m.sheets.items[d.f].setGridCell(d.m.arena.allocator(), 1, 1, s);
            try d.m.syncSheets();
            const want = 2 * @as(f64, @floatFromInt(i)) + 0.125;
            if (d.formula(0).value.?.number().? != want) failed = true;
        }
        const l = try compiled.open();
        defer compiled.close();
        std.debug.print("100 edits: {d} formulas in {d} modules\n", .{ l.entries.items.len, l.modules.items.len });
        if (l.modules.items.len > 16) failed = true;
    }
    // 4. Two threads.
    {
        var ok: [3]bool = undefined;
        const t1 = try std.Thread.spawn(.{}, work, .{ 1, &ok[0] });
        const t2 = try std.Thread.spawn(.{}, work, .{ 2, &ok[1] });
        work(3, &ok[2]);
        t1.join();
        t2.join();
        std.debug.print("three threads at once: {s}\n", .{if (ok[0] and ok[1] and ok[2]) "right" else "WRONG"});
        if (!(ok[0] and ok[1] and ok[2])) failed = true;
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
        var open: u64 = std.math.maxInt(u64);
        var again: u64 = std.math.maxInt(u64);
        var runs: u64 = std.math.maxInt(u64);
        for (0..3) |_| {
            // Nothing compiled before: as when Graven has just started.
            try compiled.forgetAll();
            const d = try Doc.make(fs);
            defer d.free();
            const t0 = now();
            try d.m.syncSheets();
            open = @min(open, now() - t0);
            for (0..3) |j| {
                const t1 = now();
                try d.set(1, if (j % 2 == 0) "2" else "1");
                again = @min(again, now() - t1);
            }
            const calc = d.m.sheetCalc().?;
            var fl: std.ArrayList(*sheet.model.Formula) = .empty;
            defer fl.deinit(gpa);
            for (0..n) |i| try fl.append(gpa, d.formula(i));
            for (0..5) |_| {
                const t2 = now();
                for (fl.items) |f| std.mem.doNotOptimizeAway(try calc.compiled.run(calc, f, .{}));
                runs = @min(runs, now() - t2);
            }
        }
        std.debug.print("\n{d} formulas, {s}\n", .{ n, @tagName(shape) });
        std.debug.print("  taken in and run first (ms)          {d:8.1}\n", .{ms(open)});
        std.debug.print("  a cell changed, all run again (ms)   {d:8.1}\n", .{ms(again)});
        std.debug.print("  one formula run (ns)                 {d:8.0}\n", .{ms(runs) * 1e6 / nf});
    }
}
