//! The IR: Wasm's own operations as trees. Types are already checked and
//! names resolved; what is left is numbers, locals, memory and calls.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Val = enum { i32, f64 };

/// Wasm operations on two operands (`_i`: of i32, else f64).
pub const Bin = enum { add, sub, mul, div, eq, ne, lt, le, gt, ge, eq_i, ge_i, or_i };
pub const Un = enum { neg };

pub const Expr = union(enum) {
    i32: i32,
    f64: f64,
    get: u32,
    set: struct { local: u32, x: *const Expr },
    un: struct { op: Un, x: *const Expr },
    bin: struct { op: Bin, x: *const Expr, y: *const Expr },
    /// Memory at a fixed address.
    load: struct { type: Val, addr: u32 },
    store: struct { type: Val, addr: u32, x: *const Expr },
    /// The module's one global: the tag of the value a function returned.
    get_tag,
    set_tag: *const Expr,
    call: struct { f: Callee, args: []const *const Expr },
    /// Without a value.
    @"if": struct { c: *const Expr, then: []const *const Expr, @"else": []const *const Expr = &.{} },
    ret: *const Expr,
};

pub const Callee = union(enum) { import: Import, func: u32 };

/// The host's functions: what Wasm has no instruction for.
pub const Import = enum { pow };

/// The shapes functions have.
pub const FuncType = enum {
    /// () → nothing: reads its inputs' slots and writes the result's.
    formula,
    /// (tag, number) → number, the tag in the global.
    unary,
    /// (tag, number, tag, number) → number, the tag in the global.
    binary,
    /// (number, number) → number.
    host,

    pub fn params(t: FuncType) []const Val {
        return switch (t) {
            .formula => &.{},
            .unary => &.{ .i32, .f64 },
            .binary => &.{ .i32, .f64, .i32, .f64 },
            .host => &.{ .f64, .f64 },
        };
    }
    pub fn result(t: FuncType) ?Val {
        return if (t == .formula) null else .f64;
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
    pub fn bin(m: Make, op: Bin, x: *const Expr, y: *const Expr) E {
        return m.e(.{ .bin = .{ .op = op, .x = x, .y = y } });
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
};
