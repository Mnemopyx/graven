//! Sketches' expressions, for zparades' `expr.reader` (Mnemopyx,
//! 2026-12-23: Graven compiles them and hands zparades the values): read
//! as formulas are (`graven_sheet.formula`) and compiled by Castle. A name
//! here is the sketch's: a parameter, a dimension, `Sheet.Row.Column`.
//!
//! Texts are kept as read, for the whole program: a sketch solved again
//! works out the same few.

const std = @import("std");
const expr = @import("zparades_constraint").expr;
const sheet = @import("graven_sheet");
const formula = sheet.formula;
const compiled = sheet.compiled;
const values = sheet.values;
const Allocator = std.mem.Allocator;

/// Hands the reader to zparades: every document does as it is made, so
/// that none is solved without it.
pub fn install() void {
    if (expr.reader == null) expr.reader = .{ .eval = eval };
}

/// A text as read, its references indices in `names`.
const Text = struct {
    arena: std.heap.ArenaAllocator,
    names: []const []const u8 = &.{},
    parsed: expr.Error!formula.Parsed,
    code: compiled.Code = .none,
    /// Evaluations using it now, and one while it is among `texts`.
    uses: usize = 1,
};

/// Past this many texts all are dropped: a dimension dragged leaves one
/// for each place it passed.
const most = 4096;

var lock: std.atomic.Mutex = .unlocked;
var texts: std.StringHashMapUnmanaged(*Text) = .empty;
const gpa = std.heap.smp_allocator;
/// This thread's runs: the last one's text is good until the next.
threadlocal var runs: compiled.Formulas = .{ .al = gpa };

fn eval(_: ?*anyopaque, text: []const u8, names: expr.Names) expr.Error!expr.Value {
    const t = take(text) catch return error.Domain;
    defer drop(t);
    const p = if (t.parsed) |*p| p else |e| return e;
    // The names' values first: working one out may come back here.
    var few: [16]values.Value = undefined;
    const vals = if (t.names.len <= few.len) few[0..t.names.len] else gpa.alloc(values.Value, t.names.len) catch return error.Domain;
    defer if (t.names.len > few.len) gpa.free(vals);
    for (t.names, vals) |n, *v| v.* = fromExpr(try names.get(names.ctx, n) orelse return error.UnknownName);
    const Given = struct {
        fn read(ctx: *anyopaque, r: values.Ref) values.Value {
            const vs: *const []const values.Value = @ptrCast(@alignCast(ctx));
            return vs.*[@intCast(@intFromEnum(r))];
        }
    };
    var given: []const values.Value = vals;
    var vt = Names.vt;
    vt.read = Given.read;
    const got = runs.again(&t.code, p, .{ .ctx = @ptrCast(&given), .vt = &vt }) catch return error.Domain;
    return toExpr((got orelse return error.Domain).value);
}

fn take(text: []const u8) Allocator.Error!*Text {
    while (!lock.tryLock()) std.Thread.yield() catch {};
    defer lock.unlock();
    if (texts.get(text)) |t| {
        t.uses += 1;
        return t;
    }
    if (texts.count() >= most) {
        var it = texts.valueIterator();
        while (it.next()) |t| release(t.*);
        texts.clearRetainingCapacity();
    }
    const t = try gpa.create(Text);
    errdefer gpa.destroy(t);
    t.* = .{ .arena = .init(gpa), .parsed = error.Syntax };
    errdefer t.arena.deinit();
    const a = t.arena.allocator();
    const own = try a.dupe(u8, text);
    var n: Names = .{ .a = a };
    t.parsed = if (formula.parse(a, own, .{ .provider = .{ .ctx = &n, .vt = &Names.vt }, .unit = sheet.model.litUnit })) |p| p else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Syntax => error.Syntax,
        error.UnknownName => error.UnknownName,
        else => error.Domain,
    };
    if (n.full) return error.OutOfMemory;
    t.names = n.list.items;
    try texts.put(gpa, own, t);
    t.uses += 1;
    return t;
}

fn drop(t: *Text) void {
    while (!lock.tryLock()) std.Thread.yield() catch {};
    defer lock.unlock();
    release(t);
}

fn release(t: *Text) void {
    t.uses -= 1;
    if (t.uses > 0) return;
    t.arena.deinit();
    gpa.destroy(t);
}

/// What a text's names are as it is read: each its place in `list`.
const Names = struct {
    a: Allocator,
    list: std.ArrayList([]const u8) = .empty,
    full: bool = false,

    const vt: values.Provider.VTable = .{ .resolve = resolve, .print = print, .read = read, .isRange = isRange, .extent = extent, .items = items, .step = step };

    fn resolve(ctx: *anyopaque, s: []const u8) ?values.Provider.Found {
        const n: *Names = @ptrCast(@alignCast(ctx));
        var end: usize = 0;
        while (end < s.len and expr.nameChar(s, end)) end += 1;
        if (end == 0) return null;
        const at = for (n.list.items, 0..) |x, i| {
            if (std.mem.eql(u8, x, s[0..end])) break i;
        } else n.list.items.len;
        if (at == n.list.items.len) n.list.append(n.a, s[0..end]) catch {
            n.full = true;
            return null;
        };
        return .{ .ref = @enumFromInt(at), .len = end };
    }

    // A name is one value: no ranges, nothing to print.
    fn print(_: *anyopaque, _: values.Ref, _: values.RefFlags, _: *std.ArrayList(u8), _: Allocator) Allocator.Error!void {}
    fn read(_: *anyopaque, _: values.Ref) values.Value {
        return .{ .err = .ref };
    }
    fn isRange(_: *anyopaque, _: values.Ref) bool {
        return false;
    }
    fn extent(_: *anyopaque, r: values.Ref) ?values.Extent {
        return .{ .origin = r, .rows = 1, .cols = 1 };
    }
    fn items(_: *anyopaque, r: values.Ref, out: *std.ArrayList(values.Ref), a: Allocator) Allocator.Error!void {
        try out.append(a, r);
    }
    fn step(_: *anyopaque, r: values.Ref, rows: i64, cols: i64) ?values.Ref {
        return if (rows == 0 and cols == 0) r else null;
    }
};

fn fromExpr(v: expr.Value) values.Value {
    return switch (v) {
        .err => |e| .{ .err = switch (e) {
            inline else => |x| @field(values.ErrorValue, @tagName(x)),
        } },
        inline else => |x, tag| @unionInit(values.Value, @tagName(tag), x),
    };
}

fn toExpr(v: values.Value) expr.Value {
    return switch (v) {
        .err => |e| .{ .err = switch (e) {
            inline else => |x| @field(expr.Fault, @tagName(x)),
        } },
        inline else => |x, tag| @unionInit(expr.Value, @tagName(tag), x),
    };
}

const known = @embedFile("sketch_exprs_known.tsv");

// 600 generated sketches, worked out by zliveval on 2026-12-23, the last
// day zparades had it. A line: parameters p0 to p3 and an expression, then
// what each gives, a number or an error. Six values are Castle's: zliveval
// refused an IF of a length and a number used with an angle whichever way
// the IF went; now it is an error only when it goes the wrong way.
test "sketches' expressions have their known values" {
    const sk = @import("zparades_sketch");
    const gt = std.testing.allocator;
    install();
    var lines = std.mem.tokenizeScalar(u8, known, '\n');
    var wrong: usize = 0;
    var n: usize = 0;
    while (lines.next()) |line| : (n += 1) {
        var arena: std.heap.ArenaAllocator = .init(gt);
        defer arena.deinit();
        const a = arena.allocator();
        var s: sk.Sketch = try .init(a);
        const p = try s.addPoint(a, .{ .x = 0, .y = 0 }, false);
        const q = try s.addPoint(a, .{ .x = 30, .y = 40 }, false);
        const l1 = try s.addSegment(a, .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 }, false);
        const l2 = try s.addSegment(a, .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 10 }, false);
        _ = try s.addConstraint(a, .{ .kind = .{ .distance = .{ .a = .{ .geom = p }, .b = .{ .geom = q }, .value = 50 } }, .driving = false, .name = "span" });
        _ = try s.addConstraint(a, .{ .kind = .{ .angle = .{ .a = l1, .b = l2, .value = 1 } }, .driving = false, .name = "turn" });
        try s.outside.append(a, .{ .name = "S.a.b", .value = 7.25 });
        try s.outside.append(a, .{ .name = "Sheet_1.M3.Clearance", .value = 3.4 });
        var part = std.mem.splitScalar(u8, line, '\t');
        const names = [_][]const u8{ "p0", "p1", "p2", "p3" };
        for (names) |name| try s.setParam(a, name, part.next().?);
        const text = part.next().?;
        for (names) |name| if (!same(s.paramValue(name), part.next().?)) {
            wrong += 1;
            std.debug.print("{s}\n  {s}: {any}\n", .{ line, name, s.paramValue(name) });
        };
        if (!same(s.evalExpr(text), part.next().?)) {
            wrong += 1;
            std.debug.print("{s}\n  {any}\n", .{ line, s.evalExpr(text) });
        }
    }
    try std.testing.expectEqual(600, n);
    try std.testing.expectEqual(0, wrong);
}

/// `got` is `want`; two errors are the same whichever they are (a text with
/// several gives the first met).
fn same(got: expr.Error!f64, want: []const u8) bool {
    const y = std.fmt.parseFloat(f64, want) catch return if (got) |_| false else |_| true;
    const x = got catch return false;
    return x == y or @abs(x - y) <= 1e-12 * @abs(y);
}
