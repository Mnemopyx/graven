//! The IR: Wasm's own operations as trees. Types are already checked and
//! names resolved; what is left is numbers, locals, memory, loops and
//! calls.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Val = enum { i32, f64 };

/// Wasm operations on two operands (`_i`: of i32, `_u`: of i32 without a
/// sign, else f64).
pub const Bin = enum { add, sub, mul, div, copysign, eq, ne, lt, le, gt, ge, eq_i, ne_i, lt_i, ge_i, lt_u, ge_u, add_i, mul_i, and_i, or_i };
/// `to_i32`: of an f64 that is a whole number an i32 without a sign holds
/// (a text's address); `to_f64` its reverse; `to_f64_s` of an i32 with a
/// sign.
pub const Un = enum { neg, abs, ceil, floor, trunc, sqrt, to_i32, to_f64, to_f64_s };

/// A place `br` can go: the end of its block, or its loop's start.
pub const Label = enum(u32) { _ };

pub const Expr = union(enum) {
    i32: i32,
    f64: f64,
    get: u32,
    set: struct { local: u32, x: *const Expr },
    un: struct { op: Un, x: *const Expr },
    bin: struct { op: Bin, x: *const Expr, y: *const Expr },
    /// Memory at `at` (none: 0) plus a fixed offset.
    load: struct { type: Val, at: ?*const Expr = null, offset: u32 },
    /// One byte of it, as an i32.
    load_byte: struct { at: *const Expr, offset: u32 },
    store: struct { type: Val, at: ?*const Expr = null, offset: u32, x: *const Expr },
    /// The module's one global: the tag of the value a function returned.
    get_tag,
    set_tag: *const Expr,
    call: struct { f: Callee, args: []const *const Expr },
    /// Without a value, as are the next three.
    @"if": struct { c: *const Expr, then: []const *const Expr, @"else": []const *const Expr = &.{} },
    block: struct { label: Label, code: []const *const Expr },
    loop: struct { label: Label, code: []const *const Expr },
    br: Label,
    ret: *const Expr,
    /// The memory larger by that many pages (its old size, or -1).
    grow: *const Expr,
};

pub const Callee = union(enum) { import: Import, func: u32 };

/// The host's functions (`host.zig`): what Wasm has no instruction for,
/// and what only the host knows.
pub const Import = enum {
    sin,
    cos,
    tan,
    asin,
    acos,
    atan,
    exp,
    ln,
    pow,
    atan2,
    mod,
    /// The number a text (its address) writes, into slot 0.
    number,
    /// Room for so many bytes: their address.
    room,
    /// A cell found by position or text, its value into slot 0: which
    /// function (`tree.Lookup`), its base's number (-1: none), how many
    /// arguments were written, then two values.
    lookup,

    pub fn @"type"(i: Import) FuncType {
        return switch (i) {
            .sin, .cos, .tan, .asin, .acos, .atan, .exp, .ln => .host1,
            .pow, .atan2, .mod => .host2,
            .number => .number,
            .room => .grow,
            .lookup => .lookup,
        };
    }
};

/// The shapes functions have.
pub const FuncType = enum {
    /// () → nothing: reads its inputs' slots and writes the result's.
    formula,
    /// (tag, number) → number, the tag in the global.
    unary,
    /// (tag, number, tag, number) → number, the tag in the global.
    binary,
    /// Two texts' addresses → -1, 0 or 1.
    order,
    /// i32 → i32.
    grow,
    host1,
    host2,
    number,
    lookup,

    pub fn params(t: FuncType) []const Val {
        return switch (t) {
            .formula => &.{},
            .unary => &.{ .i32, .f64 },
            .binary => &.{ .i32, .f64, .i32, .f64 },
            .order => &.{ .i32, .i32 },
            .grow => &.{.i32},
            .host1, .number => &.{.f64},
            .host2 => &.{ .f64, .f64 },
            .lookup => &.{ .i32, .i32, .i32, .i32, .f64, .i32, .f64 },
        };
    }
    pub fn result(t: FuncType) ?Val {
        return switch (t) {
            .formula, .number, .lookup => null,
            .order, .grow => .i32,
            else => .f64,
        };
    }
};

pub const Body = struct {
    type: FuncType,
    /// After the parameters.
    locals: []const Val,
    code: []const *const Expr,
};

/// A function as written: its locals and code (`wasm.bodyBytes`).
pub const Func = struct { type: FuncType, code: []const u8 };

/// Makes expressions in an arena.
pub const Make = struct {
    a: Allocator,

    pub const E = Allocator.Error!*const Expr;
    pub const List = std.ArrayList(*const Expr);

    pub fn e(m: Make, x: Expr) E {
        const p = try m.a.create(Expr);
        p.* = x;
        return p;
    }
    pub fn int(m: Make, x: i32) E {
        return m.e(.{ .i32 = x });
    }
    pub fn num(m: Make, x: f64) E {
        return m.e(.{ .f64 = x });
    }
    pub fn get(m: Make, l: u32) E {
        return m.e(.{ .get = l });
    }
    pub fn set(m: Make, l: u32, x: *const Expr) E {
        return m.e(.{ .set = .{ .local = l, .x = x } });
    }
    pub fn un(m: Make, op: Un, x: *const Expr) E {
        return m.e(.{ .un = .{ .op = op, .x = x } });
    }
    pub fn bin(m: Make, op: Bin, x: *const Expr, y: *const Expr) E {
        return m.e(.{ .bin = .{ .op = op, .x = x, .y = y } });
    }
    pub fn load(m: Make, t: Val, at: ?*const Expr, offset: u32) E {
        return m.e(.{ .load = .{ .type = t, .at = at, .offset = offset } });
    }
    pub fn store(m: Make, t: Val, at: ?*const Expr, offset: u32, x: *const Expr) E {
        return m.e(.{ .store = .{ .type = t, .at = at, .offset = offset, .x = x } });
    }
    pub fn call(m: Make, f: Callee, args: []const *const Expr) E {
        return m.e(.{ .call = .{ .f = f, .args = try m.list(args) } });
    }
    pub fn list(m: Make, xs: []const *const Expr) Allocator.Error![]const *const Expr {
        return m.a.dupe(*const Expr, xs);
    }
    pub fn when(m: Make, c: *const Expr, then: []const *const Expr) E {
        return m.e(.{ .@"if" = .{ .c = c, .then = try m.list(then) } });
    }
    pub fn whenElse(m: Make, c: *const Expr, then: []const *const Expr, other: []const *const Expr) E {
        return m.e(.{ .@"if" = .{ .c = c, .then = try m.list(then), .@"else" = try m.list(other) } });
    }
    pub fn block(m: Make, l: Label, code: []const *const Expr) E {
        return m.e(.{ .block = .{ .label = l, .code = try m.list(code) } });
    }
    pub fn loop(m: Make, l: Label, code: []const *const Expr) E {
        return m.e(.{ .loop = .{ .label = l, .code = try m.list(code) } });
    }
    pub fn br(m: Make, l: Label) E {
        return m.e(.{ .br = l });
    }
};
