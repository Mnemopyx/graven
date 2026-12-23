//! A formula's typed tree: what it means, whatever syntax it came from.
//! Its maker adds operands before what uses them; each node's type is
//! worked out as it is added. An operation on kinds that never go together
//! (a length plus an angle) is `invalid`: `#VALUE!` where it stands, and a
//! formula that is one itself has no value.
//!
//! An operation on an array (a range, or an operation on one) works
//! element by element, and is an array itself: rows and columns pair up by
//! position, a single row, column or value is repeated, and what is past a
//! shorter one's end is `#N/A`.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const NodeId = enum(u32) { _ };

/// `any`: known only when it runs (a cell).
pub const Type = enum { num, len, ang, bool, text, any, array, invalid };

pub const Unary = enum { neg, sqrt, abs, sin, cos, tan, asin, acos, atan, exp, ln, floor, ceil, round, not };
pub const Binary = enum { add, sub, mul, div, pow, min, max, atan2, mod, eq, ne, lt, le, gt, ge, @"and", @"or" };

/// Reductions over a list: text and truths in it are skipped, the first
/// error is passed on.
pub const Reduce = enum { sum, product, min, max, average, count };

/// The functions that find a cell when they run, by position or by text.
pub const Lookup = enum(u8) { index, offset, indirect };

pub const Node = union(enum) {
    /// A number, or a length or angle in working units.
    num: f64,
    len: f64,
    ang: f64,
    bool: bool,
    /// The host's input `k`: a cell it reads, or a text written in the
    /// formula. `type`: what is known of it.
    input: struct { k: u32, type: Type = .any },
    /// Input `k`, a range: every cell of it, row by row.
    range: u32,
    /// Input `k`, a range as a reduction's item: only its cells with
    /// something in them, in order.
    cells: u32,
    unary: struct { op: Unary, x: NodeId },
    binary: struct { op: Binary, x: NodeId, y: NodeId },
    /// IF: only the branch chosen is worked out.
    select: struct { c: NodeId, a: NodeId, b: NodeId },
    /// Over `lists[start..][0..len]`.
    reduce: struct { op: Reduce, start: u32, len: u32 },
    /// `INDEX(base, a, c)`, `OFFSET(base, a, c)`, `INDIRECT(a)`: `base` the
    /// host's number for a range or cell, `n` the arguments written.
    lookup: struct { kind: Lookup, base: ?u32, a: NodeId, c: NodeId, n: u8 },
};

pub const Tree = struct {
    nodes: std.MultiArrayList(struct { node: Node, type: Type }) = .empty,
    lists: std.ArrayList(NodeId) = .empty,
    root: NodeId = undefined,
    /// How many inputs the host gives.
    inputs: u32 = 0,

    pub fn deinit(t: *Tree, gpa: Allocator) void {
        t.nodes.deinit(gpa);
        t.lists.deinit(gpa);
    }

    pub fn at(t: *const Tree, n: NodeId) Node {
        return t.nodes.items(.node)[@intFromEnum(n)];
    }

    pub fn typeOf(t: *const Tree, n: NodeId) Type {
        return t.nodes.items(.type)[@intFromEnum(n)];
    }

    pub fn add(t: *Tree, gpa: Allocator, n: Node) Allocator.Error!NodeId {
        try t.nodes.append(gpa, .{ .node = n, .type = t.infer(n) });
        return @enumFromInt(t.nodes.len - 1);
    }

    pub fn reduce(t: *Tree, gpa: Allocator, op: Reduce, items: []const NodeId) Allocator.Error!NodeId {
        const start: u32 = @intCast(t.lists.items.len);
        try t.lists.appendSlice(gpa, items);
        return t.add(gpa, .{ .reduce = .{ .op = op, .start = start, .len = @intCast(items.len) } });
    }

    fn infer(t: *const Tree, n: Node) Type {
        switch (n) {
            .num => return .num,
            .len => return .len,
            .ang => return .ang,
            .bool => return .bool,
            .input => |i| return i.type,
            .range => return .array,
            .cells, .lookup => return .any,
            .unary => |u| {
                const x = t.typeOf(u.x);
                return if (x == .array) .array else known(unaryType(u.op, x), u.op != .not, x, .num);
            },
            .binary => |b| {
                const x = t.typeOf(b.x);
                const y = t.typeOf(b.y);
                if (x == .array or y == .array) return .array;
                return known(binaryType(b.op, x, y), isArithmetic(b.op), x, y);
            },
            .select => |s| return selectType(t.typeOf(s.c), t.typeOf(s.a), t.typeOf(s.b)),
            .reduce => |r| return reduceType(r.op, t, t.lists.items[r.start..][0..r.len]),
        }
    }
};

pub fn numeric(t: Type) bool {
    return t == .num or t == .len or t == .ang;
}

fn isArithmetic(op: Binary) bool {
    return switch (op) {
        .eq, .ne, .lt, .le, .gt, .ge, .@"and", .@"or" => false,
        else => true,
    };
}

/// The type of an operation on `x` and `y`, `t` what its rule says of
/// them (null: they do not go together).
fn known(t: ?Type, arithmetic: bool, x: Type, y: Type) Type {
    if (x == .invalid or y == .invalid) return .invalid;
    if (x == .any or y == .any) return .any;
    // Text and truths in arithmetic are numbers, if they can be, when it
    // runs.
    if (arithmetic and !(numeric(x) and numeric(y))) return .any;
    return t orelse .invalid;
}

fn unaryType(op: Unary, x: Type) ?Type {
    return switch (op) {
        .neg, .abs, .floor, .ceil, .round => x,
        .sqrt, .exp, .ln => if (x == .num) .num else null,
        .sin, .cos, .tan => if (x == .ang or x == .num) .num else null,
        .asin, .acos, .atan => if (x == .num) .ang else null,
        .not => if (x == .bool or numeric(x)) .bool else null,
    };
}

/// The type of `x op y`, or null where the kinds do not go together. A
/// plain number takes the other's unit where one is needed.
fn binaryType(op: Binary, x: Type, y: Type) ?Type {
    return switch (op) {
        .eq, .ne => .bool,
        .lt, .le, .gt, .ge => if (x == y and x != .bool) .bool else if (numeric(x) and numeric(y) and (x == .num or y == .num)) .bool else null,
        .@"and", .@"or" => if (x != .text and y != .text) .bool else null,
        .add, .sub, .min, .max, .mod => if (x == y or y == .num) x else if (x == .num) y else null,
        .mul => if (x == .num) y else if (y == .num) x else null,
        .div => if (y == .num) x else if (x == y) .num else null,
        .pow => if (x == .num and y == .num) .num else null,
        .atan2 => if (x != .ang and y != .ang) .ang else null,
    };
}

fn selectType(c: Type, a: Type, b: Type) Type {
    if (c == .array or a == .array or b == .array) return .array;
    if (c == .invalid or a == .invalid or b == .invalid or c == .text) return .invalid;
    if (a == b) return a;
    if (numeric(a) and numeric(b)) {
        if (a == .num) return b;
        if (b == .num) return a;
    }
    // Branches of different kinds: the value says.
    return .any;
}

fn reduceType(op: Reduce, t: *const Tree, items: []const NodeId) Type {
    var unit: ?Type = null;
    var any = false;
    var bad = false;
    for (items) |i| switch (t.typeOf(i)) {
        .invalid => bad = true,
        .any, .array => any = true,
        .text, .bool, .num => {},
        .len, .ang => |x| if (op == .product) {
            bad = true;
        } else if (op != .count) {
            if (unit) |u| {
                if (u != x) bad = true;
            } else unit = x;
        },
    };
    if (bad) return .invalid;
    if (op == .count) return .num;
    return if (any) .any else unit orelse .num;
}
