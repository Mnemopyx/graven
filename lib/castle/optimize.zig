//! A program made faster and smaller, doing what it did: small functions put
//! in where they are called, then what is known, never used or never reached
//! taken out. Meant for WAMR's Fast JIT, which does none of this itself; what
//! it does do (registers, common operands) is left to it.
//!
//! `program` goes through the functions, those that are called before those
//! that call them. Each goes through `rounds`: `Tidy` (peepholes, dead code,
//! blocks nothing leaves), `Webs` (each value of a local a local of its own),
//! `Known` (locals that are a constant or another local), `Forward` (a value
//! used once put where it is used); then once more with its calls put in.
//! `Slots` at the end has values share locals again.
//!
//! Expressions are never changed in place: they may stand in several
//! functions.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const fold = @import("fold.zig");
const Expr = ir.Expr;
const Label = ir.Label;
const Val = ir.Val;
const List = ir.Make.List;
const E = ir.Make.E;
const Error = Allocator.Error;

/// A function no larger than this is put in wherever it is called.
const small = 14;
/// One that only one place calls, at most this large.
const once = 600;
/// None is put into a function that has grown past this.
const large = 6000;

/// The same program, `a` for what is made of it.
pub fn program(a: Allocator, p: ir.Program) Error!ir.Program {
    std.debug.assert(p.places == null);
    var o: Optimizer = .{
        .a = a,
        .m = .{ .a = a },
        .p = &p,
        .state = try a.alloc(State, p.functions.len),
        .uses = try a.alloc(u32, p.functions.len),
    };
    @memset(o.state, .new);
    @memset(o.uses, 0);
    // From outside: as if from many places.
    for (p.exports) |e| if (e.what == .func) o.reach(e.what.func, 2);
    for (p.table) |f| if (f == .func) o.reach(f.func, 2);
    if (p.start) |f| o.reach(f, 1);
    var roots: Kept = .{ .a = a, .places = try a.alloc(u32, p.functions.len) };
    @memset(roots.places, std.math.maxInt(u32));
    for (p.exports) |e| if (e.what == .func) try roots.add(e.what.func);
    for (p.table) |f| if (f == .func) try roots.add(f.func);
    if (p.start) |f| try roots.add(f);
    var functions: std.ArrayList(ir.Program.Function) = .empty;
    var done: usize = 0;
    while (done < roots.list.items.len) : (done += 1) {
        const f = try o.function(roots.list.items[done]);
        for (f.code) |x| try roots.of(x);
        try functions.append(a, try finished(a, f.*));
    }
    var ends: Ends = .{ .m = o.m, .first = @intCast(p.functions.len) };
    for (functions.items) |f| for (f.code) |x| try ends.look(x);
    for (functions.items) |*f| f.code = try ends.list(f.code);
    for (ends.made.items) |call| try functions.append(a, .{
        .params = &.{},
        .result = null,
        .locals = &.{},
        .code = try o.m.list(&.{ call, try o.m.e(.@"unreachable") }),
    });
    const places = try a.alloc(u32, p.functions.len + ends.made.items.len);
    @memcpy(places[0..p.functions.len], roots.places);
    for (places[p.functions.len..], roots.list.items.len..) |*to, i| to.* = @intCast(i);
    var q = p;
    q.functions = functions.items;
    q.places = places;
    return q;
}

/// Telling the host what went wrong, before the end: a function for each
/// thing told in several places. In each of them it is only a call then,
/// which matters for the check that every function starts with.
const Ends = struct {
    m: ir.Make,
    /// The number of the first function made.
    first: u32,
    calls: std.StringHashMapUnmanaged(Told) = .empty,
    made: std.ArrayList(*const Expr) = .empty,

    const Told = struct { n: u32 = 0, f: ?u32 = null };
    /// In how many places it is worth it.
    const several = 3;

    /// What is called with what; null: `x` is not such a call.
    fn key(k: *Ends, x: *const Expr) Error!?[]const u8 {
        if (x.* != .call or x.call.f != .host) return null;
        const words = try k.m.a.alloc(u32, x.call.args.len + 1);
        words[0] = x.call.f.host;
        for (x.call.args, words[1..]) |y, *b| b.* = if (y.* == .i32) @bitCast(y.i32) else return null;
        return std.mem.sliceAsBytes(words);
    }

    fn look(k: *Ends, x: *const Expr) Error!void {
        if (try k.key(x)) |s| {
            const to = try k.calls.getOrPut(k.m.a, s);
            if (!to.found_existing) to.value_ptr.* = .{};
            to.value_ptr.n += 1;
        }
        try each(x, k, look);
    }

    fn list(k: *Ends, xs: []const *const Expr) Error![]const *const Expr {
        const out = try k.m.a.alloc(*const Expr, xs.len);
        for (xs, out, 1..) |x, *y, next| {
            y.* = try k.at(x);
            if (next == xs.len or xs[next].* != .@"unreachable") continue;
            const told = k.calls.getPtr(try k.key(x) orelse continue).?;
            if (told.n < several) continue;
            if (told.f == null) {
                told.f = k.first + @as(u32, @intCast(k.made.items.len));
                try k.made.append(k.m.a, x);
            }
            y.* = try k.m.call(.{ .func = told.f.? }, &.{});
        }
        return out;
    }

    fn at(k: *Ends, x: *const Expr) E {
        return switch (x.*) {
            .get, .i32, .i64, .f32, .f64, .pages, .br, .@"unreachable" => x,
            else => mapped(k.m, x, k),
        };
    }
};

const State = union(enum) { new, working, done: struct { f: *const ir.Program.Function, size: usize } };

/// Functions that are still called.
const Kept = struct {
    a: Allocator,
    places: []u32,
    list: std.ArrayList(u32) = .empty,

    fn add(k: *Kept, f: u32) Error!void {
        if (k.places[f] != std.math.maxInt(u32)) return;
        k.places[f] = @intCast(k.list.items.len);
        try k.list.append(k.a, f);
    }

    fn of(k: *Kept, x: *const Expr) Error!void {
        if (x.* == .call and x.call.f == .func) try k.add(x.call.f.func);
        try each(x, k, Kept.of);
    }
};

const Optimizer = struct {
    a: Allocator,
    m: ir.Make,
    p: *const ir.Program,
    state: []State,
    /// From how many places each is called, in the program as it came.
    uses: []u32,
    /// For blocks made here: no others have these.
    labels: u32 = 1 << 30,

    fn reach(o: *Optimizer, f: u32, n: u32) void {
        const first = o.uses[f] == 0;
        o.uses[f] += n;
        if (first) for (o.p.functions[f].code) |x| o.calls(x);
    }

    fn calls(o: *Optimizer, x: *const Expr) void {
        if (x.* == .call and x.call.f == .func) o.reach(x.call.f.func, 1);
        each(x, o, struct {
            fn at(q: *Optimizer, y: *const Expr) error{}!void {
                q.calls(y);
            }
        }.at) catch unreachable;
    }

    fn label(o: *Optimizer) Label {
        o.labels += 1;
        return @fromBackingInt(o.labels);
    }

    /// The function at its best, but for `finished`.
    fn function(o: *Optimizer, i: u32) Error!*const ir.Program.Function {
        if (o.state[i] == .done) return o.state[i].done.f;
        o.state[i] = .working;
        const was = o.p.functions[i];
        var w: Work = .{ .o = o, .m = o.m, .params = @intCast(was.params.len), .result = was.result, .code = was.code };
        try w.locals.appendSlice(o.a, was.params);
        try w.locals.appendSlice(o.a, was.locals);
        try w.rounds();
        var in: Inline = .{ .w = &w, .size = sizeOf(w.code) };
        w.code = try in.list(w.code);
        if (in.any) try w.rounds();
        const f = try o.a.create(ir.Program.Function);
        f.* = .{ .params = was.params, .result = was.result, .locals = w.locals.items[was.params.len..], .code = w.code };
        o.state[i] = .{ .done = .{ .f = f, .size = sizeOf(w.code) } };
        return f;
    }
};

/// A function as it is worked on.
const Work = struct {
    o: *Optimizer,
    m: ir.Make,
    params: u32,
    result: ?Val,
    /// The parameters first.
    locals: std.ArrayList(Val) = .empty,
    code: []const *const Expr,

    fn rounds(w: *Work) Error!void {
        for (0..4) |_| {
            const before = sizeOf(w.code);
            const n = w.locals.items.len;
            var tidy: Tidy = .{ .w = w, .m = w.m };
            w.code = try tidy.list(w.code);
            try webs(w);
            try known(w);
            var forward: Forward = .{ .w = w, .m = w.m, .counts = try countsOf(w) };
            w.code = try forward.list(w.code);
            w.code = try tidy.list(w.code);
            if (sizeOf(w.code) == before and w.locals.items.len == n) break;
        }
    }
};

// Going through trees

/// `at(o, y)` for each expression directly in `x`, in the order they are
/// worked out.
fn each(x: *const Expr, o: anytype, comptime at: anytype) !void {
    switch (x.*) {
        .call_indirect => |c| {
            for (c.args) |y| try at(o, y);
            try at(o, c.f);
        },
        inline else => |y| try eachIn(y, o, at),
    }
}

fn eachIn(y: anytype, o: anytype, comptime at: anytype) !void {
    const T = @TypeOf(y);
    if (T == *const Expr) {
        try at(o, y);
    } else if (T == ?*const Expr) {
        if (y) |x| try at(o, x);
    } else if (T == []const *const Expr) {
        for (y) |x| try at(o, x);
    } else if (@typeInfo(T) == .@"struct") {
        inline for (comptime std.meta.fieldNames(T)) |f| try eachIn(@field(y, f), o, at);
    }
}

/// `x` with `o.at(y)` for each expression in it, and `o.list(ys)` for its
/// statements.
fn mapped(m: ir.Make, x: *const Expr, o: anytype) E {
    var new = x.*;
    switch (new) {
        .call_indirect => |*c| {
            c.args = try mapArgs(m, c.args, o);
            c.f = try o.at(c.f);
        },
        inline else => |*y| try mapIn(m, y, o),
    }
    return m.e(new);
}

fn mapArgs(m: ir.Make, args: []const *const Expr, o: anytype) Error![]const *const Expr {
    const out = try m.a.alloc(*const Expr, args.len);
    for (args, out) |x, *y| y.* = try o.at(x);
    return out;
}

fn mapIn(m: ir.Make, y: anytype, o: anytype) Error!void {
    const T = @TypeOf(y.*);
    if (T == *const Expr) {
        y.* = try o.at(y.*);
    } else if (T == ?*const Expr) {
        if (y.*) |x| y.* = try o.at(x);
    } else if (@typeInfo(T) == .@"struct") {
        inline for (comptime std.meta.fieldNames(T)) |f| {
            if (@TypeOf(@field(y, f)) == []const *const Expr) {
                @field(y, f) = if (comptime std.mem.eql(u8, f, "args")) try mapArgs(m, @field(y, f), o) else try o.list(@field(y, f));
            } else try mapIn(m, &@field(y, f), o);
        }
    }
}

/// About how much there is to do, and to write.
fn sizeOf(code: []const *const Expr) usize {
    var n: usize = 0;
    for (code) |x| count(&n, x) catch unreachable;
    return n;
}

fn count(n: *usize, x: *const Expr) error{}!void {
    switch (x.*) {
        .get, .i32, .i64, .f32, .f64, .seq => {},
        // Where it is told what went wrong: small to write, and rare.
        .call => |c| if (c.f == .host) {
            n.* += 1;
            return;
        } else {
            n.* += 1;
        },
        else => n.* += 1,
    }
    try each(x, n, count);
}

/// Whether what follows `x` is never reached.
fn leaves(x: *const Expr) bool {
    return switch (x.*) {
        .br, .br_value, .br_table, .ret, .@"unreachable" => true,
        .@"if" => |i| endless(i.then) and endless(i.@"else"),
        .block => |b| b.type == null and endless(b.code) and uses(b.code, b.label) == 0,
        .loop => |b| endless(b.code),
        else => false,
    };
}

fn endless(code: []const *const Expr) bool {
    return code.len > 0 and leaves(code[code.len - 1]);
}

/// How many times `code` goes to `label`, at most: another block in it may
/// have the same.
fn uses(code: []const *const Expr, label: Label) usize {
    var u: Uses = .{ .label = label };
    for (code) |x| u.at(x) catch unreachable;
    return u.n;
}

const Uses = struct {
    label: Label,
    n: usize = 0,

    fn at(u: *Uses, x: *const Expr) error{}!void {
        switch (x.*) {
            .br => |l| u.n += @intFromBool(l == u.label),
            .br_value => |b| u.n += @intFromBool(b.label == u.label),
            .br_if => |b| u.n += @intFromBool(b.label == u.label),
            .br_table => |b| {
                for (b.labels) |l| u.n += @intFromBool(l == u.label);
                u.n += @intFromBool(b.other == u.label);
            },
            else => {},
        }
        try each(x, u, at);
    }
};

// Peepholes

const Tidy = struct {
    w: *const Work,
    m: ir.Make,

    fn list(t: *Tidy, xs: []const *const Expr) Error![]const *const Expr {
        var out: List = .empty;
        for (xs) |x| {
            try t.emit(&out, try t.at(x));
            if (endless(out.items)) break;
        }
        return out.items;
    }

    fn all(t: *Tidy, out: *List, xs: []const *const Expr) Error!void {
        for (xs) |x| {
            if (endless(out.items)) return;
            try t.emit(out, x);
        }
    }

    /// Statement `x`, its parts tidy, onto the others.
    fn emit(t: *Tidy, out: *List, x: *const Expr) Error!void {
        const m = t.m;
        const a = m.a;
        switch (x.*) {
            .seq => |s| {
                try t.all(out, s.code);
                if (!endless(out.items)) try t.emit(out, s.x);
            },
            .drop => |y| try t.dropped(out, y),
            .set => |s| {
                if (s.x.* == .get and s.x.get == s.local) return;
                if (s.x.* == .@"unreachable") return out.append(a, s.x);
                try out.append(a, x);
            },
            .block => |b| {
                if (b.type != null) return out.append(a, x);
                const code = try t.tail(b.code, b.label) orelse return out.append(a, x);
                try t.all(out, code);
            },
            .loop => |b| if (uses(b.code, b.label) == 0) try t.all(out, b.code) else try out.append(a, x),
            .@"if" => |i| {
                if (i.c.* == .i32) return t.all(out, if (i.c.i32 != 0) i.then else i.@"else");
                if (i.then.len == 0 and i.@"else".len == 0) return t.dropped(out, i.c);
                if (i.then.len == 0) {
                    return out.append(a, try m.e(.{ .@"if" = .{ .c = try t.condition(try m.un(.i32_eqz, i.c)), .then = i.@"else" } }));
                }
                if (i.c.* == .un and i.c.un.op == .i32_eqz and i.@"else".len > 0) {
                    return out.append(a, try m.e(.{ .@"if" = .{ .c = try t.condition(i.c.un.x), .then = i.@"else", .@"else" = i.then } }));
                }
                try out.append(a, x);
            },
            .br_if => |b| {
                if (b.c.* == .i32) {
                    if (b.c.i32 != 0) try out.append(a, try m.br(b.label));
                } else try out.append(a, x);
            },
            else => try out.append(a, x),
        }
    }

    /// `x` without its value.
    fn dropped(t: *Tidy, out: *List, x: *const Expr) Error!void {
        const m = t.m;
        if (fold.pure(x)) return;
        switch (x.*) {
            .seq => |s| {
                try t.all(out, s.code);
                if (!endless(out.items)) try t.dropped(out, s.x);
            },
            .tee => |s| try t.emit(out, try m.set(s.local, s.x)),
            .un => |u| if (traps(u.op)) try out.append(m.a, try m.e(.{ .drop = x })) else try t.dropped(out, u.x),
            .bin => |b| if (traps(b.op)) try out.append(m.a, try m.e(.{ .drop = x })) else {
                try t.dropped(out, b.x);
                try t.dropped(out, b.y);
            },
            .pick => |p| {
                var then: List = .empty;
                var other: List = .empty;
                try t.dropped(&then, p.x);
                try t.dropped(&other, p.y);
                try t.emit(out, try m.e(.{ .@"if" = .{ .c = p.c, .then = then.items, .@"else" = other.items } }));
            },
            .@"unreachable" => try out.append(m.a, x),
            else => try out.append(m.a, try m.e(.{ .drop = x })),
        }
    }

    /// The statements of a block without a value, without the block; null:
    /// it is needed.
    fn tail(t: *Tidy, code: []const *const Expr, l: Label) Error!?[]const *const Expr {
        const m = t.m;
        if (code.len > 0 and code[code.len - 1].* == .br and code[code.len - 1].br == l) return t.tail(code[0 .. code.len - 1], l);
        for (code, 0..) |x, i| {
            if (uses(code[i..][0..1], l) == 0) continue;
            if (x.* != .@"if") return null;
            const then = x.@"if".then;
            const other = x.@"if".@"else";
            const rest = code[i + 1 ..];
            // Past the `if`, only one side may go on.
            const one = if (rest.len == 0 or uses(then, l) == 0) null else if (leftBy(then)) true else if (uses(other, l) > 0 and leftBy(other)) false else return null;
            if (one == null and rest.len > 0 and !leftBy(other)) return null;
            const goes_on = if (one orelse false) other else then;
            const longer = try std.mem.concat(m.a, *const Expr, &.{ goes_on, rest });
            const x_then = try t.tail(if (rest.len > 0 and !(one orelse false)) longer else then, l) orelse return null;
            const x_other = try t.tail(if (rest.len > 0 and (one orelse false)) longer else other, l) orelse return null;
            return try std.mem.concat(m.a, *const Expr, &.{ code[0..i], &.{try m.e(.{ .@"if" = .{ .c = x.@"if".c, .then = x_then, .@"else" = x_other } })} });
        }
        return code;
    }

    fn leftBy(code: []const *const Expr) bool {
        return endless(code);
    }

    /// The value of a block of type `v`, without the block; null: it is
    /// needed.
    fn valued(t: *Tidy, code: []const *const Expr, l: Label, v: Val) Error!?*const Expr {
        const m = t.m;
        for (code, 0..) |x, i| {
            if (uses(code[i..][0..1], l) == 0) continue;
            const before = code[0..i];
            if (x.* == .br_value) {
                if (uses(&.{x.br_value.x}, l) > 0) return null;
                return try t.sequence(before, x.br_value.x);
            }
            if (x.* != .@"if") return null;
            const then = x.@"if".then;
            const other = x.@"if".@"else";
            const rest = code[i + 1 ..];
            if (rest.len > 0 and !endless(then) and !endless(other)) return null;
            const y = try t.valued(if (endless(then)) then else try std.mem.concat(m.a, *const Expr, &.{ then, rest }), l, v) orelse return null;
            const z = try t.valued(if (endless(then)) try std.mem.concat(m.a, *const Expr, &.{ other, rest }) else other, l, v) orelse return null;
            return try t.sequence(before, try m.e(.{ .pick = .{ .type = v, .c = x.@"if".c, .x = y, .y = z } }));
        }
        return try t.sequence(code, try m.e(.@"unreachable"));
    }

    fn sequence(t: *Tidy, code: []const *const Expr, x: *const Expr) E {
        if (code.len == 0) return x;
        if (x.* != .seq) return t.m.e(.{ .seq = .{ .code = code, .x = x } });
        return t.m.e(.{ .seq = .{ .code = try std.mem.concat(t.m.a, *const Expr, &.{ code, x.seq.code }), .x = x.seq.x } });
    }

    /// `x` where only whether it is 0 matters.
    fn condition(t: *Tidy, x: *const Expr) E {
        switch (x.*) {
            .un => |u| if (u.op == .i32_eqz) {
                const y = u.x;
                if (y.* == .un and y.un.op == .i32_eqz) return t.condition(y.un.x);
                if (y.* == .bin) if (opposite(y.bin.op)) |op| return t.m.bin(op, y.bin.x, y.bin.y);
            },
            .bin => |b| if (b.op == .i32_ne and b.y.* == .i32 and b.y.i32 == 0) return t.condition(b.x),
            .seq => |s| return t.m.e(.{ .seq = .{ .code = s.code, .x = try t.condition(s.x) } }),
            else => {},
        }
        return x;
    }

    /// 1 where `x` is 0, else 0.
    fn not(t: *Tidy, x: *const Expr) E {
        const y = try t.condition(x);
        if (y.* == .bin) if (opposite(y.bin.op)) |op| return t.m.bin(op, y.bin.x, y.bin.y);
        if (y.* == .un and y.un.op == .i32_eqz) {
            const z = y.un.x;
            if (z.* == .un and z.un.op.compares() or z.* == .bin and z.bin.op.compares()) return z;
        }
        return t.m.un(.i32_eqz, y);
    }

    fn at(t: *Tidy, x: *const Expr) E {
        const m = t.m;
        switch (x.*) {
            .i32, .i64, .f32, .f64, .get, .pages, .br, .@"unreachable" => return x,
            else => {},
        }
        const y = try t.simple(try mapped(m, x, t));
        return t.lifted(y);
    }

    /// `x` with what it does before anything else before it.
    fn lifted(t: *Tidy, x: *const Expr) E {
        const m = t.m;
        switch (x.*) {
            .seq, .block, .loop => return x,
            .@"if" => |i| {
                if (i.c.* != .seq) return x;
                return t.sequence(i.c.seq.code, try m.e(.{ .@"if" = .{ .c = i.c.seq.x, .then = i.then, .@"else" = i.@"else" } }));
            },
            .pick => |p| {
                if (p.c.* != .seq) return x;
                return t.sequence(p.c.seq.code, try m.e(.{ .pick = .{ .type = p.type, .c = p.c.seq.x, .x = p.x, .y = p.y } }));
            },
            else => {},
        }
        var l: Lift = .{ .m = m };
        const y = try mapped(m, x, &l);
        return if (l.code.items.len == 0) x else t.sequence(l.code.items, y);
    }

    /// One whose parts are simple.
    fn simple(t: *Tidy, x: *const Expr) E {
        const m = t.m;
        switch (x.*) {
            .seq => |s| {
                if (s.code.len == 0) return s.x;
                if (endless(s.code) and s.x.* != .@"unreachable") return m.e(.{ .seq = .{ .code = s.code, .x = try m.e(.@"unreachable") } });
                if (s.x.* == .seq) return t.sequence(s.code, s.x);
                // What was just put there.
                const last = s.code[s.code.len - 1];
                if (last.* == .set and s.x.* == .get and last.set.local == s.x.get)
                    return t.sequence(s.code[0 .. s.code.len - 1], try m.e(.{ .tee = .{ .local = s.x.get, .x = last.set.x } }));
            },
            .block => |b| if (b.type) |v| return try t.valued(b.code, b.label, v) orelse x,
            .@"if" => |i| return m.e(.{ .@"if" = .{ .c = try t.condition(i.c), .then = i.then, .@"else" = i.@"else" } }),
            .br_if => |b| return m.e(.{ .br_if = .{ .label = b.label, .c = try t.condition(b.c) } }),
            .tee => |s| if (s.x.* == .get and s.x.get == s.local) return s.x,
            .pick => |p| {
                if (p.c.* == .i32) return if (p.c.i32 != 0) p.x else p.y;
                if (p.c.* == .un and p.c.un.op == .i32_eqz) return m.e(.{ .pick = .{ .type = p.type, .c = try t.condition(p.c.un.x), .x = p.y, .y = p.x } });
                return m.e(.{ .pick = .{ .type = p.type, .c = try t.condition(p.c), .x = p.x, .y = p.y } });
            },
            .select => |s| if (s.c.* == .i32) {
                if (s.c.i32 != 0 and fold.pure(s.y)) return s.x;
                if (s.c.i32 == 0 and fold.pure(s.x)) return s.y;
            },
            .get_global => |g| {
                const global = t.w.o.p.globals[g];
                if (!global.mutable) if (global.init) |i| if (constant(i)) return i;
            },
            .un => |u| {
                if (constant(u.x)) return t.folded(x);
                if (u.op == .i32_eqz) return t.not(u.x);
            },
            .bin => |b| return t.binary(x, b.op, b.x, b.y),
            else => {},
        }
        return x;
    }

    fn folded(t: *Tidy, x: *const Expr) E {
        const v = fold.run(x, &.{}) orelse return x;
        // The bits of no number may show, and are the machine's.
        switch (v) {
            .f32 => |f| if (f != f) return x,
            .f64 => |f| if (f != f) return x,
            else => {},
        }
        return t.m.e(v);
    }

    fn binary(t: *Tidy, whole: *const Expr, op: ir.Op, x: *const Expr, y: *const Expr) E {
        const m = t.m;
        if (constant(x) and constant(y)) return t.folded(whole);
        if (constant(x)) switch (op) {
            .i32_add, .i32_mul, .i32_and, .i32_or, .i32_xor, .i32_eq, .i32_ne, .i64_add, .i64_mul, .i64_and, .i64_or, .i64_xor, .i64_eq, .i64_ne => return t.binary(try m.bin(op, y, x), op, y, x),
            else => return whole,
        };
        const n: i64 = switch (y.*) {
            .i32 => |i| i,
            .i64 => |i| i,
            else => return whole,
        };
        const wide = y.* == .i64;
        switch (op) {
            .i32_add, .i64_add => {
                if (n == 0) return x;
                if (x.* == .bin and x.bin.op == op and constant(x.bin.y)) return m.bin(op, x.bin.x, try t.folded(try m.bin(op, x.bin.y, y)));
            },
            .i32_sub, .i64_sub, .i32_or, .i64_or, .i32_xor, .i64_xor => if (n == 0) return x,
            .i32_shl, .i64_shl, .i32_shr_s, .i64_shr_s, .i32_shr_u, .i64_shr_u => if (n & @as(i64, if (wide) 63 else 31) == 0) return x,
            .i32_and, .i64_and => {
                if (n == -1) return x;
                if (n == 0 and fold.pure(x)) return y;
                if (x.* == .bin and x.bin.op == op and constant(x.bin.y)) return t.binary(whole, op, x.bin.x, try t.folded(try m.bin(op, x.bin.y, y)));
                if (whole.bin.x != x or whole.bin.y != y) return m.bin(op, x, y);
            },
            .i32_mul, .i64_mul => {
                if (n == 1) return x;
                if (n == 0 and fold.pure(x)) return y;
                if (n > 0 and std.math.isPowerOfTwo(n)) {
                    const by = std.math.log2_int(u64, @intCast(n));
                    return if (wide) m.bin(.i64_shl, x, try m.e(.{ .i64 = by })) else m.bin(.i32_shl, x, try m.int(by));
                }
            },
            .i32_div_s, .i64_div_s, .i32_div_u, .i64_div_u => if (n == 1) return x,
            .i32_eq => if (n == 0) return t.condition(try m.un(.i32_eqz, x)),
            .i64_eq => if (n == 0) return m.un(.i64_eqz, x),
            else => {},
        }
        return whole;
    }
};

/// Takes out what is done first in each part, as long as the parts before
/// give the same after it.
const Lift = struct {
    m: ir.Make,
    code: List = .empty,
    before: std.ArrayList(*const Expr) = .empty,
    over: bool = false,

    fn at(l: *Lift, x: *const Expr) E {
        if (l.over) return x;
        var y = x;
        if (x.* == .seq) {
            for (l.before.items) |b| if (b.* == .get) for (x.seq.code) |s| if (writes(s, b.get)) {
                l.over = true;
                return x;
            };
            try l.code.appendSlice(l.m.a, x.seq.code);
            y = x.seq.x;
        }
        if (constant(y) or y.* == .get) try l.before.append(l.m.a, y) else l.over = true;
        return y;
    }

    fn list(l: *Lift, xs: []const *const Expr) Error![]const *const Expr {
        l.over = true;
        return xs;
    }
};

fn constant(x: *const Expr) bool {
    return switch (x.*) {
        .i32, .i64, .f32, .f64 => true,
        else => false,
    };
}

fn traps(op: ir.Op) bool {
    return switch (op) {
        .i32_div_s, .i32_div_u, .i32_rem_s, .i32_rem_u, .i64_div_s, .i64_div_u, .i64_rem_s, .i64_rem_u => true,
        .i32_trunc_f32_s, .i32_trunc_f32_u, .i32_trunc_f64_s, .i32_trunc_f64_u, .i64_trunc_f32_s, .i64_trunc_f32_u, .i64_trunc_f64_s, .i64_trunc_f64_u => true,
        else => false,
    };
}

/// The comparison that is true where `op` is not. Of floating point ones
/// only those that say so of what is no number too.
fn opposite(op: ir.Op) ?ir.Op {
    return switch (op) {
        .i32_eq => .i32_ne,
        .i32_ne => .i32_eq,
        .i32_lt_s => .i32_ge_s,
        .i32_lt_u => .i32_ge_u,
        .i32_gt_s => .i32_le_s,
        .i32_gt_u => .i32_le_u,
        .i32_le_s => .i32_gt_s,
        .i32_le_u => .i32_gt_u,
        .i32_ge_s => .i32_lt_s,
        .i32_ge_u => .i32_lt_u,
        .i64_eq => .i64_ne,
        .i64_ne => .i64_eq,
        .i64_lt_s => .i64_ge_s,
        .i64_lt_u => .i64_ge_u,
        .i64_gt_s => .i64_le_s,
        .i64_gt_u => .i64_le_u,
        .i64_le_s => .i64_gt_s,
        .i64_le_u => .i64_gt_u,
        .i64_ge_s => .i64_lt_s,
        .i64_ge_u => .i64_lt_u,
        .f32_eq => .f32_ne,
        .f32_ne => .f32_eq,
        .f64_eq => .f64_ne,
        .f64_ne => .f64_eq,
        else => null,
    };
}

fn writes(x: *const Expr, local: u32) bool {
    var w: struct {
        local: u32,
        found: bool = false,

        fn at(s: *@This(), y: *const Expr) error{}!void {
            switch (y.*) {
                inline .set, .tee => |t| s.found = s.found or t.local == s.local,
                else => {},
            }
            if (!s.found) try each(y, s, @This().at);
        }
    } = .{ .local = local };
    w.at(x) catch unreachable;
    return w.found;
}

// Locals

/// Each value of a local, with those it may be instead where two ways
/// meet and it is read after, a local of its own; what is 0 because nothing
/// was written, written at the start. From then on nothing is read that was
/// not written.
fn webs(w: *Work) Error!void {
    var s: Webs = .{ .w = w, .m = w.m, .now = try w.m.a.alloc(u32, w.locals.items.len) };
    const a = w.m.a;
    for (w.locals.items, s.now, 0..) |v, *n, i| {
        n.* = @intCast(i);
        try s.values.append(a, .{ .up = @intCast(i), .type = v });
    }
    const code = try s.list(w.code);
    try s.met();
    // Numbers for those that are read.
    var locals: std.ArrayList(Val) = .empty;
    try locals.appendSlice(a, w.locals.items[0..w.params]);
    const numbers = try a.alloc(?u32, s.values.items.len);
    @memset(numbers, null);
    for (0..w.params) |i| numbers[s.root(@intCast(i))] = @intCast(i);
    var out: List = .empty;
    for (s.values.items, 0..) |x, i| {
        const r = s.root(@intCast(i));
        if (numbers[r] == null) {
            if (x.place != null and !x.read) continue;
            numbers[r] = @intCast(locals.items.len);
            try locals.append(a, x.type);
        }
        if (i >= w.params and i < w.locals.items.len and x.read) try out.append(a, try w.m.set(numbers[r].?, try w.m.e(x.type.zero())));
    }
    var n: Renumber = .{ .m = w.m, .s = &s, .numbers = numbers };
    try out.appendSlice(a, try n.list(code));
    w.code = out.items;
    w.locals = locals;
}

const Webs = struct {
    w: *const Work,
    m: ir.Make,
    /// What each place that writes a local writes, those from before the
    /// start first; and what it is where ways meet.
    values: std.ArrayList(Value) = .empty,
    /// Which each local has now.
    now: []u32,
    reached: bool = true,
    places: std.ArrayList(Place) = .empty,
    /// Of places where ways meet.
    n: u32 = 0,

    const Value = struct {
        up: u32,
        type: Val,
        read: bool = false,
        /// Where ways meet: which place, and what it may be.
        place: ?u32 = null,
        of: std.ArrayList(u32) = .empty,
    };
    const Place = struct { label: Label, n: u32, at: ?[]u32 };

    fn root(s: *Webs, i: u32) u32 {
        const x = &s.values.items[i];
        if (x.up == i) return i;
        x.up = s.root(x.up);
        return x.up;
    }

    /// Those that are read where ways meet are one with what they may be.
    fn met(s: *Webs) Error!void {
        var left: std.ArrayList(u32) = .empty;
        for (s.values.items, 0..) |x, i| if (x.read and x.place != null) try left.append(s.m.a, @intCast(i));
        while (left.pop()) |i| for (s.values.items[i].of.items) |j| {
            const x = &s.values.items[j];
            if (!x.read) {
                x.read = true;
                if (x.place != null) try left.append(s.m.a, j);
            }
            const p = s.root(i);
            const q = s.root(j);
            s.values.items[@max(p, q)].up = @min(p, q);
        };
    }

    fn copy(s: *Webs) Error![]u32 {
        return s.m.a.dupe(u32, s.now);
    }

    fn place(s: *Webs) u32 {
        s.n += 1;
        return s.n;
    }

    fn meeting(s: *Webs, local: usize, n: u32, first: u32) Error!u32 {
        const i: u32 = @intCast(s.values.items.len);
        try s.values.append(s.m.a, .{ .up = i, .type = s.w.locals.items[local], .place = n });
        try s.values.items[i].of.append(s.m.a, first);
        return i;
    }

    /// Comes from here to place `n`, where `to` holds.
    fn meet(s: *Webs, n: u32, to: []u32) Error!void {
        for (s.now, to, 0..) |x, *y, local| {
            if (x == y.*) continue;
            if (s.values.items[y.*].place != n) y.* = try s.meeting(local, n, y.*);
            try s.values.items[y.*].of.append(s.m.a, x);
        }
    }

    fn goes(s: *Webs, label: Label) Error!void {
        if (!s.reached) return;
        var i = s.places.items.len;
        while (i > 0) {
            i -= 1;
            const p = &s.places.items[i];
            if (p.label != label) continue;
            if (p.at) |to| try s.meet(p.n, to) else p.at = try s.copy();
            return;
        }
        unreachable;
    }

    /// After what went on from here, and what came with `other`.
    fn after(s: *Webs, n: u32, other: ?[]u32) Error!void {
        const o = other orelse return;
        if (s.reached) try s.meet(n, o);
        s.now = o;
        s.reached = true;
    }

    fn list(s: *Webs, xs: []const *const Expr) Error![]const *const Expr {
        return mapArgs(s.m, xs, s);
    }

    fn write(s: *Webs, local: u32) Error!u32 {
        const i: u32 = @intCast(s.values.items.len);
        try s.values.append(s.m.a, .{ .up = i, .type = s.w.locals.items[local] });
        s.now[local] = i;
        return i;
    }

    fn written(ls: *std.AutoArrayHashMapUnmanaged(u32, void), a: Allocator, x: *const Expr) Error!void {
        switch (x.*) {
            inline .set, .tee => |t| try ls.put(a, t.local, {}),
            else => {},
        }
        var all: struct {
            ls: *std.AutoArrayHashMapUnmanaged(u32, void),
            a: Allocator,

            fn at(w: *@This(), y: *const Expr) Error!void {
                try written(w.ls, w.a, y);
            }
        } = .{ .ls = ls, .a = a };
        try each(x, &all, @TypeOf(all).at);
    }

    fn at(s: *Webs, x: *const Expr) E {
        const m = s.m;
        switch (x.*) {
            .get => |l| {
                s.values.items[s.now[l]].read = true;
                return m.get(s.now[l]);
            },
            .set => |t| {
                const y = try s.at(t.x);
                return m.set(try s.write(t.local), y);
            },
            .tee => |t| {
                const y = try s.at(t.x);
                const i = try s.write(t.local);
                return m.e(.{ .tee = .{ .local = i, .x = y } });
            },
            .@"if" => |i| {
                const c = try s.at(i.c);
                const before = try s.copy();
                const reached = s.reached;
                const then = try s.list(i.then);
                const one: ?[]u32 = if (s.reached) s.now else null;
                s.now = before;
                s.reached = reached;
                const other = try s.list(i.@"else");
                try s.after(s.place(), one);
                return m.e(.{ .@"if" = .{ .c = c, .then = then, .@"else" = other } });
            },
            .pick => |p| {
                const c = try s.at(p.c);
                const before = try s.copy();
                const reached = s.reached;
                const y = try s.at(p.x);
                const one: ?[]u32 = if (s.reached) s.now else null;
                s.now = before;
                s.reached = reached;
                const z = try s.at(p.y);
                try s.after(s.place(), one);
                return m.e(.{ .pick = .{ .type = p.type, .c = c, .x = y, .y = z } });
            },
            .block => |b| {
                try s.places.append(m.a, .{ .label = b.label, .n = s.place(), .at = null });
                const code = try s.list(b.code);
                const p = s.places.pop().?;
                try s.after(p.n, p.at);
                return m.e(.{ .block = .{ .label = b.label, .code = code, .type = b.type } });
            },
            .loop => |b| {
                const n = s.place();
                var ls: std.AutoArrayHashMapUnmanaged(u32, void) = .empty;
                try written(&ls, m.a, x);
                for (ls.keys()) |l| s.now[l] = try s.meeting(l, n, s.now[l]);
                try s.places.append(m.a, .{ .label = b.label, .n = n, .at = try s.copy() });
                const code = try s.list(b.code);
                _ = s.places.pop();
                return m.e(.{ .loop = .{ .label = b.label, .code = code } });
            },
            .br, .br_value, .br_if, .br_table, .ret, .@"unreachable" => {
                const y = try mapped(m, x, s);
                switch (y.*) {
                    .br => |l| try s.goes(l),
                    .br_value => |b| try s.goes(b.label),
                    .br_if => |b| {
                        try s.goes(b.label);
                        return y;
                    },
                    .br_table => |b| {
                        for (b.labels) |l| try s.goes(l);
                        try s.goes(b.other);
                    },
                    else => {},
                }
                s.reached = false;
                return y;
            },
            else => return mapped(m, x, s),
        }
    }
};

const Renumber = struct {
    m: ir.Make,
    s: *Webs,
    numbers: []const ?u32,

    fn list(n: *Renumber, xs: []const *const Expr) Error![]const *const Expr {
        return mapArgs(n.m, xs, n);
    }

    fn at(n: *Renumber, x: *const Expr) E {
        return switch (x.*) {
            .get => |l| n.m.get(n.numbers[n.s.root(l)].?),
            .set => |t| n.m.set(n.numbers[n.s.root(t.local)].?, try n.at(t.x)),
            .tee => |t| n.m.e(.{ .tee = .{ .local = n.numbers[n.s.root(t.local)].?, .x = try n.at(t.x) } }),
            .i32, .i64, .f32, .f64, .pages, .br, .@"unreachable" => x,
            else => mapped(n.m, x, n),
        };
    }
};

const Counts = struct { gets: u32 = 0, sets: u32 = 0, x: ?*const Expr = null };

fn countsOf(w: *const Work) Error![]Counts {
    const counts = try w.m.a.alloc(Counts, w.locals.items.len);
    @memset(counts, .{});
    for (w.code) |x| counted(counts, x) catch unreachable;
    return counts;
}

fn counted(counts: []Counts, x: *const Expr) error{}!void {
    switch (x.*) {
        .get => |l| counts[l].gets += 1,
        inline .set, .tee => |s| {
            counts[s.local].sets += 1;
            counts[s.local].x = s.x;
        },
        else => {},
    }
    try each(x, counts, counted);
}

/// Locals written once with a constant, or with a local that is written
/// once itself, are that; those never read are not written.
fn known(w: *Work) Error!void {
    const counts = try countsOf(w);
    var k: Known = .{ .m = w.m, .counts = counts, .is = try w.m.a.alloc(?*const Expr, counts.len) };
    for (counts, k.is, 0..) |c, *is, i| {
        is.* = null;
        if (i < w.params or c.sets != 1) continue;
        const x = c.x.?;
        if (constant(x)) is.* = x;
        if (x.* == .get and x.get != i and counts[x.get].sets == @intFromBool(x.get >= w.params)) is.* = x;
    }
    w.code = try k.list(w.code);
}

const Known = struct {
    m: ir.Make,
    counts: []const Counts,
    is: []?*const Expr,

    fn list(k: *Known, xs: []const *const Expr) Error![]const *const Expr {
        return mapArgs(k.m, xs, k);
    }

    fn value(k: *const Known, x: *const Expr) *const Expr {
        var y = x;
        while (y.* == .get) y = k.is[y.get] orelse break;
        return y;
    }

    fn at(k: *Known, x: *const Expr) E {
        const m = k.m;
        switch (x.*) {
            .get => return k.value(x),
            .set => |s| if (k.counts[s.local].gets == 0 or k.is[s.local] != null) return m.e(.{ .drop = try k.at(s.x) }),
            .tee => |s| if (k.counts[s.local].gets == 0 or k.is[s.local] != null) return k.at(s.x),
            .i32, .i64, .f32, .f64, .pages, .br, .@"unreachable" => return x,
            else => {},
        }
        return mapped(m, x, k);
    }
};

/// What is written to a local that is read once goes where it is read, if
/// nothing done between them minds.
const Forward = struct {
    w: *const Work,
    m: ir.Make,
    counts: []const Counts,

    /// How far it is looked for.
    const far = 200;

    fn list(f: *Forward, xs: []const *const Expr) Error![]const *const Expr {
        return (try f.statements(xs, null))[0];
    }

    fn statements(f: *Forward, xs: []const *const Expr, last: ?*const Expr) Error!struct { []const *const Expr, ?*const Expr } {
        const a = f.m.a;
        const code = try a.alloc(*const Expr, xs.len + @intFromBool(last != null));
        @memcpy(code[0..xs.len], xs);
        if (last) |x| code[xs.len] = x;
        var out: List = .empty;
        next: for (0..code.len) |i| {
            const x = code[i];
            if (i < xs.len and x.* == .set and f.counts[x.set.local].gets == 1 and f.counts[x.set.local].sets == 1 and x.set.local >= f.w.params) {
                var move: Move = .{ .m = f.m, .local = x.set.local, .x = x.set.x };
                if (try move.of(x.set.x)) for (code[i + 1 ..]) |*y| switch (try move.at(y.*)) {
                    .put => |new| {
                        y.* = new;
                        continue :next;
                    },
                    .stopped => break,
                    .past => {},
                };
            }
            try out.append(a, try f.at(x));
        }
        if (last == null) return .{ out.items, null };
        return .{ out.items[0 .. out.items.len - 1], out.items[out.items.len - 1] };
    }

    fn at(f: *Forward, x: *const Expr) E {
        switch (x.*) {
            .seq => |s| {
                const code, const y = try f.statements(s.code, s.x);
                return if (code.len == 0) y.? else f.m.e(.{ .seq = .{ .code = code, .x = y.? } });
            },
            .get, .i32, .i64, .f32, .f64, .pages, .br, .@"unreachable" => return x,
            else => return mapped(f.m, x, f),
        }
    }
};

/// A value on its way to where it is read.
const Move = struct {
    m: ir.Make,
    local: u32,
    x: *const Expr,
    doing: Does = .{},
    /// Locals it reads and writes.
    reads: std.ArrayList(u32) = .empty,
    writes: std.ArrayList(u32) = .empty,
    left: u32 = Forward.far,

    const Does = struct {
        reads: bool = false,
        writes: bool = false,
        global: bool = false,
        sets_global: bool = false,
        traps: bool = false,
        goes: bool = false,
    };

    const Found = union(enum) { put: *const Expr, stopped, past };

    /// Takes note of what it does; false: it stays.
    fn of(v: *Move, x: *const Expr) Error!bool {
        const d = does(x);
        if (d.goes) return false;
        inline for (comptime std.meta.fieldNames(Does)) |f| @field(v.doing, f) = @field(v.doing, f) or @field(d, f);
        switch (x.*) {
            .get => |l| try v.reads.append(v.m.a, l),
            inline .set, .tee => |s| try v.writes.append(v.m.a, s.local),
            else => {},
        }
        if (v.reads.items.len + v.writes.items.len > 40) return false;
        var all: struct {
            v: *Move,
            fine: bool = true,

            fn at(s: *@This(), y: *const Expr) Error!void {
                if (s.fine) s.fine = try s.v.of(y);
            }
        } = .{ .v = v };
        try each(x, &all, @TypeOf(all).at);
        return all.fine;
    }

    /// Whether `y`, for itself, may not change places with it.
    fn minds(v: *const Move, y: *const Expr) bool {
        const d = does(y);
        const x = v.doing;
        switch (y.*) {
            .get => |l| if (std.mem.indexOfScalar(u32, v.writes.items, l) != null) return true,
            inline .set, .tee => |s| for ([_][]const u32{ v.reads.items, v.writes.items }) |ls| {
                if (std.mem.indexOfScalar(u32, ls, s.local) != null) return true;
            },
            else => {},
        }
        const effects = x.writes or x.sets_global;
        return x.reads and d.writes or x.writes and (d.reads or d.writes) or
            x.global and d.sets_global or x.sets_global and (d.global or d.sets_global) or
            d.traps and effects or x.traps and (d.writes or d.sets_global) or
            d.goes and (effects or x.traps);
    }

    fn mindsAny(v: *const Move, y: *const Expr) bool {
        var all: struct {
            v: *const Move,
            any: bool = false,

            fn at(s: *@This(), z: *const Expr) error{}!void {
                if (s.any) return;
                if (z.* == .get and z.get == s.v.local or s.v.minds(z)) {
                    s.any = true;
                } else try each(z, s, @This().at);
            }
        } = .{ .v = v };
        all.at(y) catch unreachable;
        return all.any;
    }

    /// Past `y`, or into it.
    fn at(v: *Move, y: *const Expr) Error!Found {
        const m = v.m;
        if (v.left == 0) return .stopped;
        v.left -= 1;
        switch (y.*) {
            .get => |l| if (l == v.local) return .{ .put = v.x },
            .@"if" => |i| switch (try v.at(i.c)) {
                .put => |c| return .{ .put = try m.e(.{ .@"if" = .{ .c = c, .then = i.then, .@"else" = i.@"else" } }) },
                .stopped => return .stopped,
                .past => {
                    for ([_][]const *const Expr{ i.then, i.@"else" }) |xs| for (xs) |x| if (v.mindsAny(x)) return .stopped;
                    return .past;
                },
            },
            .pick => |p| switch (try v.at(p.c)) {
                .put => |c| return .{ .put = try m.e(.{ .pick = .{ .type = p.type, .c = c, .x = p.x, .y = p.y } }) },
                .stopped => return .stopped,
                .past => return if (v.mindsAny(p.x) or v.mindsAny(p.y)) .stopped else .past,
            },
            .loop => return if (v.mindsAny(y)) .stopped else .past,
            else => {
                var into: Into = .{ .v = v };
                const new = try mapped(m, y, &into);
                if (into.found) |f| return if (f == .put) .{ .put = new } else .stopped;
            },
        }
        return if (v.minds(y)) .stopped else .past;
    }

    const Into = struct {
        v: *Move,
        found: ?std.meta.Tag(Found) = null,

        fn at(i: *Into, x: *const Expr) E {
            if (i.found != null) return x;
            switch (try i.v.at(x)) {
                .put => |y| {
                    i.found = .put;
                    return y;
                },
                .stopped => i.found = .stopped,
                .past => {},
            }
            return x;
        }

        fn list(i: *Into, xs: []const *const Expr) Error![]const *const Expr {
            return mapArgs(i.v.m, xs, i);
        }
    };

    /// What `x` does, but for its parts.
    fn does(x: *const Expr) Does {
        return switch (x.*) {
            .load, .load_byte => .{ .reads = true, .traps = true },
            .store, .fill => .{ .writes = true, .traps = true },
            .copy => .{ .reads = true, .writes = true, .traps = true },
            .grow => .{ .reads = true, .writes = true },
            .pages => .{ .reads = true },
            .get_global => .{ .global = true },
            .set_global => .{ .sets_global = true },
            .call, .call_indirect => .{ .reads = true, .writes = true, .global = true, .sets_global = true, .traps = true },
            .un => |u| .{ .traps = traps(u.op) },
            .bin => |b| .{ .traps = traps(b.op) },
            .@"unreachable" => .{ .traps = true, .goes = true },
            .br, .br_value, .br_if, .br_table, .ret => .{ .goes = true },
            else => .{},
        };
    }
};

// Functions where they are called

const Inline = struct {
    w: *Work,
    size: usize,
    any: bool = false,

    fn list(n: *Inline, xs: []const *const Expr) Error![]const *const Expr {
        return mapArgs(n.w.m, xs, n);
    }

    fn at(n: *Inline, x: *const Expr) E {
        const y = try mapped(n.w.m, x, n);
        if (y.* != .call or y.call.f != .func) return y;
        const o = n.w.o;
        const i = y.call.f.func;
        // One that calls itself, by whatever way, has a call left in it.
        if (o.state[i] == .working) return y;
        const f = try o.function(i);
        const size = o.state[i].done.size;
        if (n.size > large or size > small and (o.uses[i] != 1 or size > once)) return y;
        n.size += size;
        n.any = true;
        return n.body(f, y.call.args);
    }

    fn body(n: *Inline, f: *const ir.Program.Function, args: []const *const Expr) E {
        const w = n.w;
        const m = w.m;
        var b: Body = .{ .m = m, .first = @intCast(w.locals.items.len), .label = w.o.label() };
        try w.locals.appendSlice(m.a, f.params);
        try w.locals.appendSlice(m.a, f.locals);
        var code: List = .empty;
        for (args, 0..) |x, i| try code.append(m.a, try m.set(b.first + @as(u32, @intCast(i)), x));
        const block = try m.e(.{ .block = .{ .label = b.label, .code = try b.list(f.code), .type = f.result } });
        if (f.result == null) {
            try code.append(m.a, block);
            return m.e(.{ .block = .{ .label = w.o.label(), .code = code.items } });
        }
        return if (code.items.len == 0) block else m.e(.{ .seq = .{ .code = code.items, .x = block } });
    }
};

/// A function's code as part of another: its locals from `first` on.
/// Nothing in it reads a local it has not written (`webs`).
const Body = struct {
    m: ir.Make,
    first: u32,
    label: Label,

    fn list(b: *Body, xs: []const *const Expr) Error![]const *const Expr {
        return mapArgs(b.m, xs, b);
    }

    fn at(b: *Body, x: *const Expr) E {
        const m = b.m;
        return switch (x.*) {
            .get => |l| m.get(b.first + l),
            .set => |s| m.set(b.first + s.local, try b.at(s.x)),
            .tee => |s| m.e(.{ .tee = .{ .local = b.first + s.local, .x = try b.at(s.x) } }),
            .ret => |y| if (y) |z| m.e(.{ .br_value = .{ .label = b.label, .x = try b.at(z) } }) else m.br(b.label),
            .i32, .i64, .f32, .f64, .pages, .br, .@"unreachable" => x,
            else => mapped(m, x, b),
        };
    }
};

// Written

/// `f` with fewer locals: those of a type whose values are not needed at
/// the same time are one.
fn finished(a: Allocator, f: ir.Program.Function) Error!ir.Program.Function {
    const params = f.params.len;
    // Locals are 0 at the start.
    var from: usize = 0;
    while (from < f.code.len and f.code[from].* == .set and isZero(f.code[from].set.x)) from += 1;
    var s: Slots = .{ .a = a, .spans = try a.alloc(Slots.Span, params + f.locals.len) };
    @memset(s.spans, .{});
    for (f.code[0..from]) |x| s.spans[x.set.local] = .{ .from = 0, .to = 0 };
    for (f.code[from..]) |x| try s.at(x);
    const order = try a.alloc(u32, f.locals.len);
    for (order, 0..) |*o, i| o.* = @intCast(params + i);
    std.mem.sort(u32, order, s.spans, struct {
        fn less(spans: []const Slots.Span, x: u32, y: u32) bool {
            return if (spans[x].from != spans[y].from) spans[x].from < spans[y].from else x < y;
        }
    }.less);
    const numbers = try a.alloc(u32, params + f.locals.len);
    for (numbers, 0..) |*n, i| n.* = @intCast(i);
    var made: std.ArrayList(struct { type: Val, to: u32 }) = .empty;
    for (order) |i| {
        const span = s.spans[i];
        if (span.from > span.to) continue;
        const v = f.locals[i - params];
        // One that ends where this begins, best the one it is a copy of.
        const near = if (span.copy) |c| if (c >= params) numbers[c] - params else null else null;
        const to = for (made.items, 0..) |x, j| {
            if (x.type == v and x.to < span.from and (near == null or near == j)) break j;
        } else for (made.items, 0..) |x, j| {
            if (x.type == v and x.to < span.from) break j;
        } else new: {
            try made.append(a, .{ .type = v, .to = 0 });
            break :new made.items.len - 1;
        };
        made.items[to].to = span.to;
        numbers[i] = @intCast(params + to);
    }
    // Those of a type together are written as how many.
    const locals = try a.alloc(Val, made.items.len);
    const places = try a.alloc(u32, made.items.len);
    var n: u32 = 0;
    for (std.enums.values(Val)) |v| for (made.items, places) |x, *place| if (x.type == v) {
        locals[n] = v;
        place.* = @intCast(params + n);
        n += 1;
    };
    for (order) |i| if (s.spans[i].from <= s.spans[i].to) {
        numbers[i] = places[numbers[i] - params];
    };
    var p: Placed = .{ .m = .{ .a = a }, .numbers = numbers };
    return .{ .params = f.params, .result = f.result, .locals = locals, .code = try p.list(f.code[from..]) };
}

fn isZero(x: *const Expr) bool {
    return switch (x.*) {
        .i32 => |i| i == 0,
        .i64 => |i| i == 0,
        .f32 => |f| @as(u32, @bitCast(f)) == 0,
        .f64 => |f| @as(u64, @bitCast(f)) == 0,
        else => false,
    };
}

/// From where to where in a function each local is needed.
const Slots = struct {
    a: Allocator,
    spans: []Span,
    n: u32 = 1,
    loops: std.ArrayList(struct { from: u32, touched: std.AutoArrayHashMapUnmanaged(u32, void) = .empty }) = .empty,

    const Span = struct {
        from: u32 = std.math.maxInt(u32),
        to: u32 = 0,
        /// The local that is first written to it.
        copy: ?u32 = null,
    };

    fn touch(s: *Slots, local: u32) Error!void {
        const x = &s.spans[local];
        x.from = @min(x.from, s.n);
        x.to = s.n;
        s.n += 1;
        if (s.loops.items.len > 0) try s.loops.items[s.loops.items.len - 1].touched.put(s.a, local, {});
    }

    fn at(s: *Slots, x: *const Expr) Error!void {
        if (x.* == .loop) {
            const from = s.n;
            try s.loops.append(s.a, .{ .from = from });
            try each(x, s, at);
            const l = s.loops.pop().?;
            const to = s.n;
            s.n += 1;
            for (l.touched.keys()) |i| {
                // One from before is needed each time round. One that is
                // needed after is, as far as this knows.
                if (s.spans[i].from < from) s.spans[i].to = to;
                if (s.loops.items.len > 0) try s.loops.items[s.loops.items.len - 1].touched.put(s.a, i, {});
            }
            return;
        }
        try each(x, s, at);
        switch (x.*) {
            .get => |l| try s.touch(l),
            inline .set, .tee => |t| {
                if (t.x.* == .get and s.spans[t.local].from == std.math.maxInt(u32)) s.spans[t.local].copy = t.x.get;
                try s.touch(t.local);
            },
            else => {},
        }
    }
};

const Placed = struct {
    m: ir.Make,
    numbers: []const u32,

    fn list(p: *Placed, xs: []const *const Expr) Error![]const *const Expr {
        var out: List = .empty;
        for (xs) |x| {
            const y = try p.at(x);
            if (y.* == .set and y.set.x.* == .get and y.set.x.get == y.set.local) continue;
            try out.append(p.m.a, y);
        }
        return out.items;
    }

    fn at(p: *Placed, x: *const Expr) E {
        return switch (x.*) {
            .get => |l| p.m.get(p.numbers[l]),
            .set => |t| p.m.set(p.numbers[t.local], try p.at(t.x)),
            .tee => |t| p.m.e(.{ .tee = .{ .local = p.numbers[t.local], .x = try p.at(t.x) } }),
            .i32, .i64, .f32, .f64, .pages, .br, .@"unreachable" => x,
            else => mapped(p.m, x, p),
        };
    }
};
