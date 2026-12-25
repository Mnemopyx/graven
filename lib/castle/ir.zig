//! The IR: Wasm's own operations as trees. Types are already checked and
//! names resolved; what is left is numbers, locals, memory, loops and
//! calls.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Val = enum {
    i32,
    i64,
    f32,
    f64,

    pub fn zero(v: Val) Expr {
        return switch (v) {
            inline else => |t| @unionInit(Expr, @tagName(t), 0),
        };
    }
};

/// Wasm's operations on one operand or two, by its names; the values are
/// its opcodes. The three groups: comparisons, arithmetic, conversions.
pub const Op = enum(u16) {
    i32_eqz = 0x45,
    i32_eq = 0x46,
    i32_ne = 0x47,
    i32_lt_s = 0x48,
    i32_lt_u = 0x49,
    i32_gt_s = 0x4a,
    i32_gt_u = 0x4b,
    i32_le_s = 0x4c,
    i32_le_u = 0x4d,
    i32_ge_s = 0x4e,
    i32_ge_u = 0x4f,
    i64_eqz = 0x50,
    i64_eq = 0x51,
    i64_ne = 0x52,
    i64_lt_s = 0x53,
    i64_lt_u = 0x54,
    i64_gt_s = 0x55,
    i64_gt_u = 0x56,
    i64_le_s = 0x57,
    i64_le_u = 0x58,
    i64_ge_s = 0x59,
    i64_ge_u = 0x5a,
    f32_eq = 0x5b,
    f32_ne = 0x5c,
    f32_lt = 0x5d,
    f32_gt = 0x5e,
    f32_le = 0x5f,
    f32_ge = 0x60,
    f64_eq = 0x61,
    f64_ne = 0x62,
    f64_lt = 0x63,
    f64_gt = 0x64,
    f64_le = 0x65,
    f64_ge = 0x66,

    i32_clz = 0x67,
    i32_ctz = 0x68,
    i32_popcnt = 0x69,
    i32_add = 0x6a,
    i32_sub = 0x6b,
    i32_mul = 0x6c,
    i32_div_s = 0x6d,
    i32_div_u = 0x6e,
    i32_rem_s = 0x6f,
    i32_rem_u = 0x70,
    i32_and = 0x71,
    i32_or = 0x72,
    i32_xor = 0x73,
    i32_shl = 0x74,
    i32_shr_s = 0x75,
    i32_shr_u = 0x76,
    i32_rotl = 0x77,
    i32_rotr = 0x78,
    i64_clz = 0x79,
    i64_ctz = 0x7a,
    i64_popcnt = 0x7b,
    i64_add = 0x7c,
    i64_sub = 0x7d,
    i64_mul = 0x7e,
    i64_div_s = 0x7f,
    i64_div_u = 0x80,
    i64_rem_s = 0x81,
    i64_rem_u = 0x82,
    i64_and = 0x83,
    i64_or = 0x84,
    i64_xor = 0x85,
    i64_shl = 0x86,
    i64_shr_s = 0x87,
    i64_shr_u = 0x88,
    i64_rotl = 0x89,
    i64_rotr = 0x8a,

    f32_abs = 0x8b,
    f32_neg = 0x8c,
    f32_ceil = 0x8d,
    f32_floor = 0x8e,
    f32_trunc = 0x8f,
    f32_nearest = 0x90,
    f32_sqrt = 0x91,
    f32_add = 0x92,
    f32_sub = 0x93,
    f32_mul = 0x94,
    f32_div = 0x95,
    f32_min = 0x96,
    f32_max = 0x97,
    f32_copysign = 0x98,
    f64_abs = 0x99,
    f64_neg = 0x9a,
    f64_ceil = 0x9b,
    f64_floor = 0x9c,
    f64_trunc = 0x9d,
    f64_nearest = 0x9e,
    f64_sqrt = 0x9f,
    f64_add = 0xa0,
    f64_sub = 0xa1,
    f64_mul = 0xa2,
    f64_div = 0xa3,
    f64_min = 0xa4,
    f64_max = 0xa5,
    f64_copysign = 0xa6,

    i32_wrap_i64 = 0xa7,
    i32_trunc_f32_s = 0xa8,
    i32_trunc_f32_u = 0xa9,
    i32_trunc_f64_s = 0xaa,
    i32_trunc_f64_u = 0xab,
    i64_extend_i32_s = 0xac,
    i64_extend_i32_u = 0xad,
    i64_trunc_f32_s = 0xae,
    i64_trunc_f32_u = 0xaf,
    i64_trunc_f64_s = 0xb0,
    i64_trunc_f64_u = 0xb1,
    f32_convert_i32_s = 0xb2,
    f32_convert_i32_u = 0xb3,
    f32_convert_i64_s = 0xb4,
    f32_convert_i64_u = 0xb5,
    f32_demote_f64 = 0xb6,
    f64_convert_i32_s = 0xb7,
    f64_convert_i32_u = 0xb8,
    f64_convert_i64_s = 0xb9,
    f64_convert_i64_u = 0xba,
    f64_promote_f32 = 0xbb,
    i32_reinterpret_f32 = 0xbc,
    i64_reinterpret_f64 = 0xbd,
    f32_reinterpret_i32 = 0xbe,
    f64_reinterpret_i64 = 0xbf,
    i32_extend8_s = 0xc0,
    i32_extend16_s = 0xc1,
    i64_extend8_s = 0xc2,
    i64_extend16_s = 0xc3,
    i64_extend32_s = 0xc4,

    // Two bytes: 0xfc, then which.
    i32_trunc_sat_f32_s = 0xfc00,
    i32_trunc_sat_f32_u = 0xfc01,
    i32_trunc_sat_f64_s = 0xfc02,
    i32_trunc_sat_f64_u = 0xfc03,
    i64_trunc_sat_f32_s = 0xfc04,
    i64_trunc_sat_f32_u = 0xfc05,
    i64_trunc_sat_f64_s = 0xfc06,
    i64_trunc_sat_f64_u = 0xfc07,

    /// Whether the result is 0 or 1: a comparison.
    pub fn compares(op: Op) bool {
        return @backingInt(op) <= @backingInt(Op.f64_ge);
    }
};

/// A place `br` can go: the end of its block, or its loop's start.
pub const Label = enum(u32) { _ };

pub const Expr = union(enum) {
    i32: i32,
    i64: i64,
    f32: f32,
    f64: f64,
    get: u32,
    set: struct { local: u32, x: *const Expr },
    /// `set`, with the value for its own.
    tee: struct { local: u32, x: *const Expr },
    un: struct { op: Op, x: *const Expr },
    bin: struct { op: Op, x: *const Expr, y: *const Expr },
    /// Memory at `at` (none: 0) plus a fixed offset.
    /// `bytes`: only so many of it, the rest its sign or 0.
    load: struct { type: Val, at: ?*const Expr = null, offset: u32, bytes: ?u8 = null, signed: bool = false },
    /// One byte of it, as an i32.
    load_byte: struct { at: *const Expr, offset: u32 },
    /// `bytes`: only the lowest of it.
    store: struct { type: Val, at: ?*const Expr = null, offset: u32, x: *const Expr, bytes: ?u8 = null },
    get_global: u32,
    set_global: struct { global: u32, x: *const Expr },
    call: struct { f: Callee, args: []const *const Expr },
    /// Of the function with number `f` in the program's table.
    call_indirect: struct { params: []const Val, result: ?Val, f: *const Expr, args: []const *const Expr },
    drop: *const Expr,
    /// `code`, then the value of `x`.
    seq: struct { code: []const *const Expr, x: *const Expr },
    /// The value of `x` or of `y`: only that one is worked out.
    pick: struct { type: Val, c: *const Expr, x: *const Expr, y: *const Expr },
    /// The value of `x` or of `y`, both worked out, then `c`.
    select: struct { x: *const Expr, y: *const Expr, c: *const Expr },
    /// Without a value, as are the next three, but a block with a type:
    /// `br_value` gives it one.
    @"if": struct { c: *const Expr, then: []const *const Expr, @"else": []const *const Expr = &.{} },
    block: struct { label: Label, code: []const *const Expr, type: ?Val = null },
    loop: struct { label: Label, code: []const *const Expr },
    br: Label,
    br_value: struct { label: Label, x: *const Expr },
    br_if: struct { label: Label, c: *const Expr },
    /// To `labels[x]`, or `other` where there is none.
    br_table: struct { labels: []const Label, other: Label, x: *const Expr },
    ret: ?*const Expr,
    /// A trap: a place never reached. It stands for a value of any type.
    @"unreachable",
    /// An object, held in the local it is put in or by the call it is an
    /// argument of: the collector must find it. `stack.zig` replaces these.
    hold: *const Expr,
    /// The memory larger by that many pages (its old size, or -1).
    grow: *const Expr,
    /// The memory's size in pages.
    pages,
    /// `n` bytes from `x` on put at `at`.
    copy: Bytes,
    /// `n` bytes at `at` made `x`.
    fill: Bytes,

    pub const Bytes = struct { at: *const Expr, x: *const Expr, n: *const Expr };
};

pub const Callee = union(enum) {
    /// One of a formula's.
    import: Import,
    func: u32,
    /// One of `Program.imports`.
    host: u32,
};

/// The one global of a formulas' module: the tag of the value a function
/// returned.
pub const tag = 0;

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

/// The shapes the functions of formulas have.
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

/// A module of its own, for `wasm.programBytes`: functions and globals are
/// called by their places here.
pub const Program = struct {
    /// Functions of the host's.
    imports: []const Host = &.{},
    functions: []const Function,
    /// Where calls find each among these; null: at its number.
    places: ?[]const u32 = null,
    globals: []const Global = &.{},
    exports: []const Export = &.{},
    /// Run when the module is made ready.
    start: ?u32 = null,
    /// Its size at first.
    pages: u32 = 0,
    /// Its memory may be another module's too.
    shared: bool = false,
    data: []const Data = &.{},
    /// What `call_indirect` calls by number, from 1 on.
    table: []const Callee = &.{},

    pub const Name = struct { module: []const u8, name: []const u8 };
    pub const Host = struct { from: Name, params: []const Val, result: ?Val };
    pub const Data = struct { at: u32, bytes: []const u8 };
    pub const Function = struct {
        params: []const Val,
        result: ?Val,
        /// After the parameters.
        locals: []const Val,
        code: []const *const Expr,
    };
    /// `init`: a constant, or an immutable global of the host's; null for
    /// one of the host's, or not known yet. `at`: its place in memory, for one
    /// that is no global of the module.
    pub const Global = struct { type: Val, mutable: bool, init: ?*const Expr, from: ?Name = null, at: ?u32 = null };
    pub const Export = struct { name: []const u8, what: union(enum) { func: u32, global: u32, host: u32 } };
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
    pub fn un(m: Make, op: Op, x: *const Expr) E {
        return m.e(.{ .un = .{ .op = op, .x = x } });
    }
    pub fn bin(m: Make, op: Op, x: *const Expr, y: *const Expr) E {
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
