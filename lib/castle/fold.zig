//! The value of an expression known when it is compiled.

const std = @import("std");
const ir = @import("ir.zig");
const Expr = ir.Expr;

/// One of `Expr`'s four constants, or null: only known when it runs (or
/// it would trap). `globals`: of the module, so far.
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
            .get_global => |g| if (r.globals[g].mutable) r.assigned(true, g) else r.at(r.globals[g].init),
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
                for (s.code) |y| switch (y.*) {
                    .drop, .set, .set_global => _ = r.at(y) orelse return null,
                    else => return null,
                };
                return r.at(s.x);
            },
            .select => |s| {
                const y = r.at(s.x) orelse return null;
                const z = r.at(s.y) orelse return null;
                return if ((r.at(s.c) orelse return null).i32 != 0) y else z;
            },
            else => null,
        };
    }
};

fn truth(b: bool) Expr {
    return .{ .i32 = @intFromBool(b) };
}

fn unary(op: ir.Op, x: Expr) ?Expr {
    return switch (op) {
        .i32_eqz => truth(x.i32 == 0),
        .i64_eqz => truth(x.i64 == 0),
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
    else
        return null;
    return @unionInit(Expr, @tagName(v), r);
}
