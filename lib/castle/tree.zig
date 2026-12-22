//! A formula's typed tree: what it means, whatever syntax it came from.
//! Its maker adds operands before what uses them; each node's type is
//! worked out as it is added, and what can never have a value (a length
//! plus an angle) is refused there.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const NodeId = enum(u32) { _ };

/// `any`: known only when it runs (a cell).
pub const Type = enum { num, len, ang, bool, any };

pub const Binary = enum { add, sub, mul, div, pow, eq, ne, lt, le, gt, ge };

pub const Node = union(enum) {
    /// A number, or a length or angle in working units.
    num: f64,
    len: f64,
    ang: f64,
    bool: bool,
    /// The host's input of this number (a cell it reads).
    input: u32,
    neg: NodeId,
    binary: struct { op: Binary, x: NodeId, y: NodeId },
    /// IF: only the branch chosen is worked out.
    select: struct { c: NodeId, a: NodeId, b: NodeId },
};

pub const Tree = struct {
    nodes: std.MultiArrayList(struct { node: Node, type: Type }) = .empty,
    root: NodeId = undefined,

    pub const Error = Allocator.Error || error{TypeMismatch};

    pub fn deinit(t: *Tree, gpa: Allocator) void {
        t.nodes.deinit(gpa);
    }

    pub fn at(t: *const Tree, n: NodeId) Node {
        return t.nodes.items(.node)[@intFromEnum(n)];
    }

    pub fn typeOf(t: *const Tree, n: NodeId) Type {
        return t.nodes.items(.type)[@intFromEnum(n)];
    }

    pub fn add(t: *Tree, gpa: Allocator, n: Node) Error!NodeId {
        const ty = t.infer(n) orelse return error.TypeMismatch;
        try t.nodes.append(gpa, .{ .node = n, .type = ty });
        return @enumFromInt(t.nodes.len - 1);
    }

    fn infer(t: *const Tree, n: Node) ?Type {
        return switch (n) {
            .num => .num,
            .len => .len,
            .ang => .ang,
            .bool => .bool,
            .input => .any,
            // A boolean counts as a number in arithmetic.
            .neg => |x| number(t.typeOf(x)),
            .binary => |b| binaryType(b.op, t.typeOf(b.x), t.typeOf(b.y)),
            .select => |s| blk: {
                const a = t.typeOf(s.a);
                const b = t.typeOf(s.b);
                if (a == b) break :blk a;
                if (a == .num and (b == .len or b == .ang)) break :blk b;
                if (b == .num and (a == .len or a == .ang)) break :blk a;
                break :blk .any;
            },
        };
    }
};

fn number(t: Type) Type {
    return if (t == .bool) .num else t;
}

/// The type of `x op y`, or null where the kinds, known before it runs,
/// do not go together. A plain number takes the other's unit where one is
/// needed.
fn binaryType(op: Binary, x: Type, y: Type) ?Type {
    switch (op) {
        .eq, .ne, .lt, .le, .gt, .ge => {
            if (x == .any or y == .any) return .bool;
            // Two truths are equal or not, but have no order.
            if (x == y) return if (x == .bool and op != .eq and op != .ne) null else .bool;
            return if (x != .bool and y != .bool and (x == .num or y == .num)) .bool else null;
        },
        else => {},
    }
    if (x == .any or y == .any) return .any;
    const a = number(x);
    const b = number(y);
    return switch (op) {
        .add, .sub => if (a == b or b == .num) a else if (a == .num) b else null,
        .mul => if (a == .num) b else if (b == .num) a else null,
        .div => if (b == .num) a else if (a == b) .num else null,
        .pow => if (a == .num and b == .num) .num else null,
        else => unreachable,
    };
}
