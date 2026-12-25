//! The value of an expression known when it is compiled.

const std = @import("std");
const ir = @import("ir.zig");
const Expr = ir.Expr;

/// One of `Expr`'s four constants, or null: only known when it runs (or
/// it would trap).
pub fn run(x: *const Expr, globals: []const ir.Program.Global) ?Expr {
    var r: Run = .{ .globals = globals, .any = false };
    return r.at(x);
}

/// The same where only the value matters: what is assigned on the way may
/// be passed over, and is known to what follows.
pub fn value(x: *const Expr, globals: []const ir.Program.Global) ?Expr {
    var r: Run = .{ .globals = globals, .any = true };
    return r.at(x);
}

/// As asc works values out, with Binaryen's runner and its limits.
const Run = struct {
    globals: []const ir.Program.Global,
    any: bool,
    depth: u32 = 0,
    set: [64]struct { global: bool, i: u32, x: Expr } = undefined,
    set_len: usize = 0,

    const deepest = 50;

    fn assigned(r: *Run, global: bool, i: u32) ?Expr {
        for (r.set[0..r.set_len]) |s| if (s.global == global and s.i == i) return s.x;
        return null;
    }

    fn assign(r: *Run, global: bool, i: u32, x: *const Expr) ?Expr {
        if (!r.any) return null;
        const v = r.at(x) orelse return null;
        for (r.set[0..r.set_len]) |*s| if (s.global == global and s.i == i) {
            s.x = v;
            return v;
        };
        if (r.set_len == r.set.len) return null;
        r.set[r.set_len] = .{ .global = global, .i = i, .x = v };
        r.set_len += 1;
        return v;
    }

    fn at(r: *Run, x: *const Expr) ?Expr {
        if (r.depth == deepest) return null;
        r.depth += 1;
        defer r.depth -= 1;
        return switch (x.*) {
            .i32, .i64, .f32, .f64 => x.*,
            .get => |i| r.assigned(false, i),
            .get_global => |g| if (r.globals[g].mutable or r.globals[g].init == null) r.assigned(true, g) else r.at(r.globals[g].init.?),
            .tee => |s| r.assign(false, s.local, s.x),
            .set => |s| r.assign(false, s.local, s.x),
            .set_global => |s| r.assign(true, s.global, s.x),
            .drop => |y| r.at(y),
            .un => |u| unary(u.op, r.at(u.x) orelse return null),
            .bin => |b| {
                const y = r.at(b.x) orelse return null;
                return binary(b.op, y, r.at(b.y) orelse return null);
            },
            .pick => |p| r.at(if ((r.at(p.c) orelse return null).i32 != 0) p.x else p.y),
            .seq => |s| {
                if (r.go(s.code) != .past) return null;
                return r.at(s.x);
            },
            .block => |b| if (b.type == null) null else switch (r.go(b.code)) {
                .left => |l| if (l.label == b.label) l.x else null,
                else => null,
            },
            .select => |s| {
                const y = r.at(s.x) orelse return null;
                const z = r.at(s.y) orelse return null;
                return if ((r.at(s.c) orelse return null).i32 != 0) y else z;
            },
            else => null,
        };
    }

    /// How statements ended: past the last, or by going elsewhere, maybe
    /// with a value.
    const Ended = union(enum) {
        unknown,
        past,
        left: struct { label: ir.Label, x: ?Expr },
    };

    fn go(r: *Run, code: []const *const Expr) Ended {
        for (code) |x| switch (x.*) {
            .drop, .set, .set_global => _ = r.at(x) orelse return .unknown,
            .br => |l| return .{ .left = .{ .label = l, .x = null } },
            .br_value => |b| return .{ .left = .{ .label = b.label, .x = r.at(b.x) orelse return .unknown } },
            .@"if" => |i| {
                const ended = r.go(if ((r.at(i.c) orelse return .unknown).i32 != 0) i.then else i.@"else");
                if (ended != .past) return ended;
            },
            .block => |b| {
                if (b.type != null) return .unknown;
                const ended = r.go(b.code);
                if (ended != .past and !(ended == .left and ended.left.label == b.label)) return ended;
            },
            else => return .unknown,
        };
        return .past;
    }
};

/// Whether working `x` out does nothing but give its value.
pub fn pure(x: *const Expr) bool {
    return switch (x.*) {
        .i32, .i64, .f32, .f64, .get, .get_global, .pages => true,
        .un => |u| pure(u.x),
        .bin => |b| switch (b.op) {
            .i32_div_u, .i64_div_u, .i32_rem_s, .i64_rem_s, .i32_rem_u, .i64_rem_u => divides(b.y, false),
            .i32_div_s, .i64_div_s => divides(b.y, true),
            else => pure(b.y),
        } and pure(b.x),
        .pick => |p| pure(p.c) and pure(p.x) and pure(p.y),
        .select => |s| pure(s.c) and pure(s.x) and pure(s.y),
        else => false,
    };
}

/// Something in `x` itself sets a global; what it calls may too.
pub fn setsGlobal(x: *const Expr) bool {
    if (x.* == .set_global) return true;
    return switch (x.*) {
        inline else => |y| setsGlobalIn(y),
    };
}

fn setsGlobalIn(y: anytype) bool {
    const T = @TypeOf(y);
    if (T == *const Expr) return setsGlobal(y);
    if (T == ?*const Expr) return if (y) |x| setsGlobal(x) else false;
    if (T == []const *const Expr) {
        for (y) |x| if (setsGlobal(x)) return true;
        return false;
    }
    if (@typeInfo(T) == .@"struct") inline for (comptime std.meta.fieldNames(T)) |f| {
        if (setsGlobalIn(@field(y, f))) return true;
    };
    return false;
}

/// One that asc evaluates in any order with others.
pub fn trivial(x: *const Expr) bool {
    return switch (x.*) {
        .get, .get_global, .i32, .i64, .f32, .f64, .pages, .@"unreachable" => true,
        else => false,
    };
}

/// A constant that anything can be divided by without a trap.
fn divides(x: *const Expr, signed: bool) bool {
    const v: i64 = switch (x.*) {
        .i32 => |i| i,
        .i64 => |i| i,
        else => return false,
    };
    return v != 0 and !(signed and v == -1);
}

fn truth(b: bool) Expr {
    return .{ .i32 = @intFromBool(b) };
}

fn unary(op: ir.Op, x: Expr) ?Expr {
    return switch (op) {
        .i32_eqz => truth(x.i32 == 0),
        .i64_eqz => truth(x.i64 == 0),
        .i32_clz => .{ .i32 = @clz(x.i32) },
        .i32_ctz => .{ .i32 = @ctz(x.i32) },
        .i32_popcnt => .{ .i32 = @popCount(x.i32) },
        .i64_clz => .{ .i64 = @clz(x.i64) },
        .i64_ctz => .{ .i64 = @ctz(x.i64) },
        .i64_popcnt => .{ .i64 = @popCount(x.i64) },
        .f32_abs => .{ .f32 = @abs(x.f32) },
        .f64_abs => .{ .f64 = @abs(x.f64) },
        .f32_ceil => .{ .f32 = quiet(@ceil(x.f32)) },
        .f64_ceil => .{ .f64 = quiet(@ceil(x.f64)) },
        .f32_floor => .{ .f32 = quiet(@floor(x.f32)) },
        .f64_floor => .{ .f64 = quiet(@floor(x.f64)) },
        .f32_trunc => .{ .f32 = quiet(@trunc(x.f32)) },
        .f64_trunc => .{ .f64 = quiet(@trunc(x.f64)) },
        .f32_nearest => .{ .f32 = nearest(x.f32) },
        .f64_nearest => .{ .f64 = nearest(x.f64) },
        .f32_sqrt => .{ .f32 = @sqrt(x.f32) },
        .f64_sqrt => .{ .f64 = @sqrt(x.f64) },
        .f32_reinterpret_i32 => .{ .f32 = @bitCast(x.i32) },
        .f64_reinterpret_i64 => .{ .f64 = @bitCast(x.i64) },
        .i64_extend8_s => .{ .i64 = @as(i8, @truncate(x.i64)) },
        .i64_extend16_s => .{ .i64 = @as(i16, @truncate(x.i64)) },
        .i64_extend32_s => .{ .i64 = @as(i32, @truncate(x.i64)) },
        .f32_neg => .{ .f32 = @bitCast(@as(u32, @bitCast(x.f32)) ^ 0x8000_0000) },
        .f64_neg => .{ .f64 = @bitCast(@as(u64, @bitCast(x.f64)) ^ 0x8000_0000_0000_0000) },
        .i32_wrap_i64 => .{ .i32 = @truncate(x.i64) },
        .i64_extend_i32_s => .{ .i64 = x.i32 },
        .i64_extend_i32_u => .{ .i64 = @as(u32, @bitCast(x.i32)) },
        .f32_convert_i32_s => .{ .f32 = @floatFromInt(x.i32) },
        .f32_convert_i32_u => .{ .f32 = @floatFromInt(@as(u32, @bitCast(x.i32))) },
        .f32_convert_i64_s => .{ .f32 = @floatFromInt(x.i64) },
        .f32_convert_i64_u => .{ .f32 = @floatFromInt(@as(u64, @bitCast(x.i64))) },
        .f64_convert_i32_s => .{ .f64 = @floatFromInt(x.i32) },
        .f64_convert_i32_u => .{ .f64 = @floatFromInt(@as(u32, @bitCast(x.i32))) },
        .f64_convert_i64_s => .{ .f64 = @floatFromInt(x.i64) },
        .f64_convert_i64_u => .{ .f64 = @floatFromInt(@as(u64, @bitCast(x.i64))) },
        .f32_demote_f64 => .{ .f32 = @floatCast(x.f64) },
        .f64_promote_f32 => .{ .f64 = x.f32 },
        .i32_reinterpret_f32 => .{ .i32 = @bitCast(x.f32) },
        .i64_reinterpret_f64 => .{ .i64 = @bitCast(x.f64) },
        .i32_extend8_s => .{ .i32 = @as(i8, @truncate(x.i32)) },
        .i32_extend16_s => .{ .i32 = @as(i16, @truncate(x.i32)) },
        .i32_trunc_sat_f32_s => .{ .i32 = std.math.lossyCast(i32, x.f32) },
        .i32_trunc_sat_f32_u => .{ .i32 = @bitCast(std.math.lossyCast(u32, x.f32)) },
        .i32_trunc_sat_f64_s => .{ .i32 = std.math.lossyCast(i32, x.f64) },
        .i32_trunc_sat_f64_u => .{ .i32 = @bitCast(std.math.lossyCast(u32, x.f64)) },
        .i64_trunc_sat_f32_s => .{ .i64 = std.math.lossyCast(i64, x.f32) },
        .i64_trunc_sat_f32_u => .{ .i64 = @bitCast(std.math.lossyCast(u64, x.f32)) },
        .i64_trunc_sat_f64_s => .{ .i64 = std.math.lossyCast(i64, x.f64) },
        .i64_trunc_sat_f64_u => .{ .i64 = @bitCast(std.math.lossyCast(u64, x.f64)) },
        else => null,
    };
}

fn quiet(x: anytype) @TypeOf(x) {
    return if (x == x) x else x + x;
}

/// The nearest whole number, of two as near the even one.
fn nearest(x: anytype) @TypeOf(x) {
    const T = @TypeOf(x);
    // From here on there are only whole ones.
    const whole: T = if (T == f32) 0x1p23 else 0x1p52;
    if (!(@abs(x) < whole)) return quiet(x);
    return std.math.copysign((@abs(x) + whole) - whole, x);
}

/// The smaller (`less`) or larger; -0 is less than 0, and no number is
/// none of them.
fn extreme(x: anytype, y: @TypeOf(x), less: bool) @TypeOf(x) {
    if (x != x or y != y) return x + y;
    if (x == y) return if (std.math.signbit(x) == less) x else y;
    return if ((x < y) == less) x else y;
}

fn binary(op: ir.Op, x: Expr, y: Expr) ?Expr {
    @setEvalBranchQuota(100_000);
    return switch (op) {
        inline else => |o| comptime_op: {
            const name = @tagName(o);
            const what = comptime name[@min(4, name.len)..];
            if (comptime std.mem.startsWith(u8, name, "i32_")) break :comptime_op integer(.i32, what, x.i32, y.i32);
            if (comptime std.mem.startsWith(u8, name, "i64_")) break :comptime_op integer(.i64, what, x.i64, y.i64);
            if (comptime std.mem.startsWith(u8, name, "f32_")) break :comptime_op float(.f32, what, x.f32, y.f32);
            break :comptime_op float(.f64, what, x.f64, y.f64);
        },
    };
}

fn integer(comptime v: ir.Val, comptime op: []const u8, x: anytype, y: @TypeOf(x)) ?Expr {
    const S = @TypeOf(x);
    const U = @Int(.unsigned, @bitSizeOf(S));
    const a: U = @bitCast(x);
    const b: U = @bitCast(y);
    const by: std.math.Log2Int(U) = @truncate(b);
    const is = struct {
        fn f(comptime name: []const u8) bool {
            return comptime std.mem.eql(u8, op, name);
        }
    }.f;
    if (is("eq")) return truth(x == y);
    if (is("ne")) return truth(x != y);
    if (is("lt_s")) return truth(x < y);
    if (is("lt_u")) return truth(a < b);
    if (is("gt_s")) return truth(x > y);
    if (is("gt_u")) return truth(a > b);
    if (is("le_s")) return truth(x <= y);
    if (is("le_u")) return truth(a <= b);
    if (is("ge_s")) return truth(x >= y);
    if (is("ge_u")) return truth(a >= b);
    if ((is("div_s") or is("div_u") or is("rem_s") or is("rem_u")) and y == 0) return null;
    if (is("div_s") and x == std.math.minInt(S) and y == -1) return null;
    const r: S = if (is("add"))
        x +% y
    else if (is("sub"))
        x -% y
    else if (is("mul"))
        x *% y
    else if (is("div_s"))
        @divTrunc(x, y)
    else if (is("div_u"))
        @bitCast(a / b)
    else if (is("rem_s"))
        if (y == -1) 0 else @rem(x, y)
    else if (is("rem_u"))
        @bitCast(a % b)
    else if (is("and"))
        x & y
    else if (is("or"))
        x | y
    else if (is("xor"))
        x ^ y
    else if (is("shl"))
        @bitCast(a << by)
    else if (is("shr_s"))
        x >> by
    else if (is("shr_u"))
        @bitCast(a >> by)
    else if (is("rotl"))
        @bitCast(std.math.rotl(U, a, by))
    else if (is("rotr"))
        @bitCast(std.math.rotr(U, a, by))
    else
        return null;
    return @unionInit(Expr, @tagName(v), r);
}

fn float(comptime v: ir.Val, comptime op: []const u8, x: anytype, y: @TypeOf(x)) ?Expr {
    const is = struct {
        fn f(comptime name: []const u8) bool {
            return comptime std.mem.eql(u8, op, name);
        }
    }.f;
    if (is("eq")) return truth(x == y);
    if (is("ne")) return truth(x != y);
    if (is("lt")) return truth(x < y);
    if (is("gt")) return truth(x > y);
    if (is("le")) return truth(x <= y);
    if (is("ge")) return truth(x >= y);
    const r = if (is("add"))
        x + y
    else if (is("sub"))
        x - y
    else if (is("mul"))
        x * y
    else if (is("div"))
        x / y
    else if (is("min"))
        extreme(x, y, true)
    else if (is("max"))
        extreme(x, y, false)
    else if (is("copysign"))
        std.math.copysign(x, y)
    else
        return null;
    return @unionInit(Expr, @tagName(v), r);
}
