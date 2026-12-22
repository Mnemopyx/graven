//! Formulas' typed trees to IR.
//!
//! A value is two locals: its tag and its number. Each operation is a
//! function (`operations`), the same ones first in every module, holding
//! the spreadsheet rules once: the first error is
//! passed on, booleans count as numbers, a plain number takes the other
//! operand's unit, a result that is not finite is `#NUM!`. No formula
//! can trap.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const tree = @import("tree.zig");
const wasm = @import("wasm.zig");
const engine = @import("engine.zig");
const Tag = engine.Tag;
const Slot = engine.Slot;
const Expr = ir.Expr;
const Tree = tree.Tree;

const Operation = union(enum) { neg, binary: tree.Binary };

const n_binary = std.enums.values(tree.Binary).len;

/// How many operations there are: functions 0 up to this in every
/// module, so a formula's code is the same in any.
pub const op_count = n_binary + 1;

fn indexOf(o: Operation) u32 {
    return switch (o) {
        .binary => |b| @intFromEnum(b),
        .neg => n_binary,
    };
}

/// The operations' code.
pub fn operations(a: Allocator) Allocator.Error![op_count]ir.Func {
    var out: [op_count]ir.Func = undefined;
    for (std.enums.values(tree.Binary)) |b| {
        const body = try binary(.{ .a = a }, b);
        out[indexOf(.{ .binary = b })] = .{ .type = body.type, .code = try wasm.bodyBytes(a, body) };
    }
    const body = try negate(.{ .a = a });
    out[indexOf(.neg)] = .{ .type = body.type, .code = try wasm.bodyBytes(a, body) };
    return out;
}

/// Formula `t`'s code, made in `a`.
pub fn formula(a: Allocator, t: *const Tree) Allocator.Error!ir.Body {
    var f: Formula = .{ .m = .{ .a = a }, .t = t };
    var code: std.ArrayList(*const Expr) = .empty;
    try f.value(&code, t.root, 0);
    try code.append(a, try f.m.e(.{ .store = .{ .type = .f64, .addr = 0, .x = try f.m.get(1) } }));
    try code.append(a, try f.m.e(.{ .store = .{ .type = .i32, .addr = 8, .x = try f.m.get(0) } }));
    const locals = try a.alloc(ir.Val, 2 * f.pairs);
    for (locals, 0..) |*x, i| x.* = if (i % 2 == 0) .i32 else .f64;
    return .{ .type = .formula, .locals = locals, .code = code.items };
}

const Formula = struct {
    m: ir.Make,
    t: *const Tree,
    /// How many values are held at once.
    pairs: u32 = 0,

    /// Code leaving node `n`'s value in pair `at` (locals 2·at, 2·at + 1).
    fn value(f: *Formula, out: *std.ArrayList(*const Expr), n: tree.NodeId, at: u32) Allocator.Error!void {
        f.pairs = @max(f.pairs, at + 1);
        const m = f.m;
        const a = m.a;
        const tag = 2 * at;
        const num = tag + 1;
        switch (f.t.at(n)) {
            .num => |x| try f.constant(out, at, .num, x),
            .len => |x| try f.constant(out, at, .len, x),
            .ang => |x| try f.constant(out, at, .ang, x),
            .bool => |x| try f.constant(out, at, .bool, if (x) 1 else 0),
            .input => |k| {
                const addr = Slot.size * (k + 1);
                try out.append(a, try m.set(num, try m.e(.{ .load = .{ .type = .f64, .addr = addr } })));
                try out.append(a, try m.set(tag, try m.e(.{ .load = .{ .type = .i32, .addr = addr + 8 } })));
            },
            .neg => |x| {
                try f.value(out, x, at);
                const args = try m.list(&.{ try m.get(tag), try m.get(num) });
                try f.call(out, at, .neg, args);
            },
            .binary => |b| {
                try f.value(out, b.x, at);
                try f.value(out, b.y, at + 1);
                const args = try m.list(&.{ try m.get(tag), try m.get(num), try m.get(tag + 2), try m.get(num + 2) });
                try f.call(out, at, .{ .binary = b.op }, args);
            },
            .select => |s| {
                try f.value(out, s.c, at);
                var x: std.ArrayList(*const Expr) = .empty;
                var y: std.ArrayList(*const Expr) = .empty;
                try f.value(&x, s.a, at);
                try f.value(&y, s.b, at);
                // An error as the condition is the result: left as it is.
                const chosen = try m.whenElse(try m.bin(.ne, try m.get(num), try m.num(0)), x.items, y.items);
                try out.append(a, try m.whenElse(try isError(m, tag), &.{}, &.{chosen}));
            },
        }
    }

    fn constant(f: *Formula, out: *std.ArrayList(*const Expr), at: u32, t: Tag, x: f64) Allocator.Error!void {
        // A number too large to hold (1e999) is no number.
        const ok = std.math.isFinite(x);
        try out.append(f.m.a, try f.m.set(2 * at, try f.m.int(@intFromEnum(if (ok) t else Tag.not_finite))));
        try out.append(f.m.a, try f.m.set(2 * at + 1, try f.m.num(if (ok) x else 0)));
    }

    fn call(f: *Formula, out: *std.ArrayList(*const Expr), at: u32, o: Operation, args: []const *const Expr) Allocator.Error!void {
        const m = f.m;
        try out.append(m.a, try m.set(2 * at + 1, try m.e(.{ .call = .{ .f = .{ .func = indexOf(o) }, .args = args } })));
        try out.append(m.a, try m.set(2 * at, try m.e(.get_tag)));
    }
};

fn isError(m: ir.Make, tag: u32) ir.Make.E {
    return m.bin(.ge_i, try m.get(tag), try m.int(@intFromEnum(Tag.err)));
}

fn isTag(m: ir.Make, local: u32, t: Tag) ir.Make.E {
    return m.bin(.eq_i, try m.get(local), try m.int(@intFromEnum(t)));
}

/// Returns `x` with tag `t`.
fn give(m: ir.Make, t: *const Expr, x: *const Expr) Allocator.Error![2]*const Expr {
    return .{ try m.e(.{ .set_tag = t }), try m.e(.{ .ret = x }) };
}

fn giveError(m: ir.Make, t: Tag) Allocator.Error![2]*const Expr {
    return give(m, try m.int(@intFromEnum(t)), try m.num(0));
}

/// An error in parameter `tag` returned; a boolean there made a number.
fn passError(m: ir.Make, tag: u32) ir.Make.E {
    return m.when(try isError(m, tag), &try give(m, try m.get(tag), try m.num(0)));
}
fn asNumber(m: ir.Make, tag: u32) ir.Make.E {
    return m.when(try isTag(m, tag, .bool), &.{try m.set(tag, try m.int(0))});
}

fn negate(m: ir.Make) Allocator.Error!ir.Body {
    const end = try give(m, try m.get(0), try m.e(.{ .un = .{ .op = .neg, .x = try m.get(1) } }));
    return .{ .type = .unary, .locals = &.{}, .code = try m.list(&.{ try passError(m, 0), try asNumber(m, 0), end[0], end[1] }) };
}

/// Parameters: x's tag 0 and number 1, y's tag 2 and number 3.
fn binary(m: ir.Make, op: tree.Binary) Allocator.Error!ir.Body {
    const a = m.a;
    var code: std.ArrayList(*const Expr) = .empty;
    try code.append(a, try passError(m, 0));
    try code.append(a, try passError(m, 2));
    const x = try m.get(1);
    const y = try m.get(3);
    const same = try m.bin(.eq_i, try m.get(0), try m.get(2));
    const x_plain = try isTag(m, 0, .num);
    const y_plain = try isTag(m, 2, .num);
    switch (op) {
        .eq, .ne, .lt, .le, .gt, .ge => {
            // Comparable: of one kind, or a plain number with a length or
            // an angle. Others are never equal and have no order.
            const x_bool = try isTag(m, 0, .bool);
            const y_bool = try isTag(m, 2, .bool);
            const no_bool = try m.bin(.eq_i, try m.bin(.or_i, x_bool, y_bool), try m.int(0));
            const mixed = try m.whenElse(try m.bin(.or_i, x_plain, y_plain), &.{
                try m.when(no_bool, &.{try m.set(4, try m.int(1))}),
            }, &.{});
            try code.append(a, try m.set(4, same));
            try code.append(a, mixed);
            const otherwise = switch (op) {
                .eq => try give(m, try m.int(@intFromEnum(Tag.bool)), try m.num(0)),
                .ne => try give(m, try m.int(@intFromEnum(Tag.bool)), try m.num(1)),
                else => try giveError(m, .value),
            };
            try code.append(a, try m.when(try m.bin(.eq_i, try m.get(4), try m.int(0)), &otherwise));
            const cmp: ir.Bin = switch (op) {
                .eq => .eq,
                .ne => .ne,
                .lt => .lt,
                .le => .le,
                .gt => .gt,
                .ge => .ge,
                else => unreachable,
            };
            const yes = try give(m, try m.int(@intFromEnum(Tag.bool)), try m.num(1));
            const no = try give(m, try m.int(@intFromEnum(Tag.bool)), try m.num(0));
            try code.append(a, try m.when(try m.bin(cmp, x, y), &yes));
            try code.appendSlice(a, &no);
            return .{ .type = .binary, .locals = &.{.i32}, .code = code.items };
        },
        else => {},
    }
    try code.append(a, try asNumber(m, 0));
    try code.append(a, try asNumber(m, 2));
    // The result's tag, into local 4.
    const t_x = try m.set(4, try m.get(0));
    const t_y = try m.set(4, try m.get(2));
    const t_num = try m.set(4, try m.int(0));
    const mismatch = try giveError(m, .value);
    try code.append(a, switch (op) {
        .add, .sub => try m.whenElse(x_plain, &.{t_y}, &.{
            try m.whenElse(try m.bin(.or_i, y_plain, same), &.{t_x}, &mismatch),
        }),
        .mul => try m.whenElse(x_plain, &.{t_y}, &.{try m.whenElse(y_plain, &.{t_x}, &mismatch)}),
        .div => try m.whenElse(y_plain, &.{t_x}, &.{try m.whenElse(same, &.{t_num}, &mismatch)}),
        .pow => try m.whenElse(try m.bin(.or_i, try m.get(0), try m.get(2)), &mismatch, &.{t_num}),
        else => unreachable,
    });
    if (op == .div) try code.append(a, try m.when(try m.bin(.eq, y, try m.num(0)), &try giveError(m, .div0)));
    const r = switch (op) {
        .add => try m.bin(.add, x, y),
        .sub => try m.bin(.sub, x, y),
        .mul => try m.bin(.mul, x, y),
        .div => try m.bin(.div, x, y),
        .pow => try m.e(.{ .call = .{ .f = .{ .import = .pow }, .args = try m.list(&.{ x, y }) } }),
        else => unreachable,
    };
    try code.append(a, try m.set(5, r));
    // Not finite: less itself it is not 0.
    const n = try m.get(5);
    try code.append(a, try m.when(try m.bin(.ne, try m.bin(.sub, n, n), try m.num(0)), &try giveError(m, .not_finite)));
    try code.appendSlice(a, &try give(m, try m.get(4), n));
    return .{ .type = .binary, .locals = &.{ .i32, .f64 }, .code = code.items };
}
