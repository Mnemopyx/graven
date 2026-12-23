//! Castle's typed tree: what an expression means, whatever syntax it came
//! from. This is Castle's public interface for front ends (Mnemopyx,
//! 2026-12-22: "the internal AST is now a public API"): a parser makes one
//! with `Tree.add` and gives it to `Library.add`. What Castle makes of it
//! (the IR, the Wasm) is its own and may change at any time. The tree
//! itself may change until 1.0; from then on node kinds may be added, and
//! those there are keep their meaning.
//!
//!     var t: castle.Tree = .{};
//!     defer t.deinit(gpa);
//!     const x = try t.add(gpa, .{ .input = .{ .k = 0 } });
//!     const two = try t.add(gpa, .{ .num = 2 });
//!     try t.finish(try t.add(gpa, .{ .binary = .{ .op = .mul, .x = x, .y = two } }));
//!     const id = try library.add(&t);
//!
//! The rules, checked as nodes are added (`error.BadTree`):
//!   - operands are added before what uses them, each used once: a tree,
//!     not a graph;
//!   - `cells` stands only as a reduction's item, and a reduction has at
//!     least one;
//!   - OFFSET has two operands, INDIRECT one, INDEX either.
//! A tree has at most `max_nodes` nodes, `max_depth` deep, and
//! `max_inputs` inputs (`error.TooLarge`).
//!
//! Each node's type is Castle's to work out (`Tree.typeOf`), never the
//! caller's to say, but for an input's. An operation on kinds that never
//! go together (a length plus an angle) is no error of the tree: it is
//! `invalid`, `#VALUE!` where it stands, and an expression that is one
//! itself has no value (`error.NoValue` from `Library.add`).
//!
//! What the tree reads is the host's: inputs are numbers (`input`,
//! `range`, `cells`: 0, 1, 2 …) the host gives values to before a run, and
//! a lookup's `base` a number the host is asked about during one
//! (`Host`). The tree knows nothing of sheets, names or text.
//!
//! An operation on an array (a range, or an operation on one) works
//! element by element, and is an array itself: rows and columns pair up by
//! position, a single row, column or value is repeated, and what is past a
//! shorter one's end is `#N/A`.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// A node's place in its tree. Good only in the tree that gave it.
pub const NodeId = enum(u32) { _ };

pub const max_nodes = 1 << 16;
pub const max_depth = 2000;
pub const max_inputs = @import("engine.zig").Slot.max_inputs;

pub const Error = Allocator.Error || error{
    /// Against the tree's rules (above).
    BadTree,
    /// Past `max_nodes`, `max_depth` or `max_inputs`.
    TooLarge,
};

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
    /// formula. `type`: what is known of it; one given a kind must be
    /// that kind each run, never an error (`any`: it may be anything).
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
    /// host's number for a range or cell (null: something else was
    /// written there, `#REF!`). `c` null: not written.
    lookup: struct { kind: Lookup, base: ?u32 = null, a: NodeId, c: ?NodeId = null },
};

pub const Tree = struct {
    /// Read them with `at`, `typeOf` and `items`; only `add` and `finish`
    /// change them.
    nodes: std.MultiArrayList(struct { node: Node, type: Type, depth: u16, used: bool = false }) = .empty,
    lists: std.ArrayList(NodeId) = .empty,
    /// The whole expression (`finish`).
    root: ?NodeId = null,
    /// How many inputs the host gives: one more than the highest named.
    inputs: u32 = 0,

    pub fn deinit(t: *Tree, gpa: Allocator) void {
        t.nodes.deinit(gpa);
        t.lists.deinit(gpa);
        t.* = undefined;
    }

    /// A copy, its memory no more than it needs.
    pub fn clone(t: *const Tree, gpa: Allocator) Allocator.Error!Tree {
        var nodes = try t.nodes.clone(gpa);
        errdefer nodes.deinit(gpa);
        return .{ .nodes = nodes, .lists = try t.lists.clone(gpa), .root = t.root, .inputs = t.inputs };
    }

    pub fn at(t: *const Tree, n: NodeId) Node {
        return t.nodes.items(.node)[@intFromEnum(n)];
    }

    /// What is known of node `n`'s value before it runs.
    pub fn typeOf(t: *const Tree, n: NodeId) Type {
        return t.nodes.items(.type)[@intFromEnum(n)];
    }

    /// The items of reduction `r` (a node's `reduce`).
    pub fn items(t: *const Tree, r: @FieldType(Node, "reduce")) []const NodeId {
        return t.lists.items[r.start..][0..r.len];
    }

    /// Adds node `n`, its operands added before. Not a reduction: `reduce`.
    pub fn add(t: *Tree, gpa: Allocator, n: Node) Error!NodeId {
        switch (n) {
            .reduce => return error.BadTree,
            .lookup => |l| if (l.kind != .index and (l.c == null) != (l.kind == .indirect)) return error.BadTree,
            else => {},
        }
        return t.addNode(gpa, n);
    }

    pub fn reduce(t: *Tree, gpa: Allocator, op: Reduce, of: []const NodeId) Error!NodeId {
        if (of.len == 0) return error.BadTree;
        const start: u32 = @intCast(t.lists.items.len);
        try t.lists.appendSlice(gpa, of);
        errdefer t.lists.shrinkRetainingCapacity(start);
        return t.addNode(gpa, .{ .reduce = .{ .op = op, .start = start, .len = @intCast(of.len) } });
    }

    /// `root` is the whole expression. Nodes that are no part of it (an
    /// argument parsed, then not wanted) are left alone.
    pub fn finish(t: *Tree, root: NodeId) Error!void {
        if (t.root != null or @intFromEnum(root) >= t.nodes.len or t.at(root) == .cells) return error.BadTree;
        if (t.nodes.items(.used)[@intFromEnum(root)]) return error.BadTree;
        t.root = root;
    }

    fn addNode(t: *Tree, gpa: Allocator, n: Node) Error!NodeId {
        if (t.root != null) return error.BadTree;
        if (t.nodes.len >= max_nodes) return error.TooLarge;
        var buf: [3]NodeId = undefined;
        const of: []const NodeId = switch (n) {
            .num, .len, .ang, .bool, .input, .range, .cells => &.{},
            .unary => |u| blk: {
                buf[0] = u.x;
                break :blk buf[0..1];
            },
            .binary => |b| blk: {
                buf[0..2].* = .{ b.x, b.y };
                break :blk buf[0..2];
            },
            .select => |s| blk: {
                buf = .{ s.c, s.a, s.b };
                break :blk &buf;
            },
            .reduce => |r| t.items(r),
            .lookup => |l| blk: {
                buf[0..2].* = .{ l.a, l.c orelse l.a };
                break :blk buf[0..if (l.c == null) 1 else 2];
            },
        };
        const input: ?u32 = switch (n) {
            .input => |i| i.k,
            .range, .cells => |k| k,
            else => null,
        };
        if (input) |k| if (k >= max_inputs) return error.TooLarge;
        var depth: u16 = 0;
        for (of, 0..) |x, i| {
            if (@intFromEnum(x) >= t.nodes.len or t.nodes.items(.used)[@intFromEnum(x)]) return error.BadTree;
            if (n != .reduce and t.at(x) == .cells) return error.BadTree;
            // Named twice by this node.
            if (n != .reduce) for (of[0..i]) |y| if (x == y) return error.BadTree;
            depth = @max(depth, t.nodes.items(.depth)[@intFromEnum(x)]);
        }
        if (depth >= max_depth) return error.TooLarge;
        try t.nodes.append(gpa, .{ .node = n, .type = t.infer(n), .depth = depth + 1 });
        errdefer _ = t.nodes.pop();
        const used = t.nodes.items(.used);
        for (of, 0..) |x, i| {
            if (used[@intFromEnum(x)]) {
                for (of[0..i]) |y| used[@intFromEnum(y)] = false;
                return error.BadTree;
            }
            used[@intFromEnum(x)] = true;
        }
        if (input) |k| t.inputs = @max(t.inputs, k + 1);
        return @enumFromInt(t.nodes.len - 1);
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
            .reduce => |r| return reduceType(r.op, t, t.items(r)),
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

fn reduceType(op: Reduce, t: *const Tree, of: []const NodeId) Type {
    var unit: ?Type = null;
    var any = false;
    var bad = false;
    for (of) |i| switch (t.typeOf(i)) {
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
