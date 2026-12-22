//! Formulas run as Wasm (Mnemopyx, 2026-12-22: Castle's stage 1). A
//! formula of numbers, single cells, arithmetic, comparisons and IF is
//! turned from zliveval's graph into Castle's typed tree and compiled;
//! any other, and one reading a cell that holds text, is left to zliveval
//! (`calc.Snippet`). Without an engine (the command-line tools) all are.

const std = @import("std");
const live = @import("zparades").zliveval;
const castle = @import("graven_castle");
const model = @import("model.zig");
const Allocator = std.mem.Allocator;
const Formula = model.Formula;
const Calc = @import("calc.zig").Calc;

/// What compiles and runs them: set once by a program that has a Wasm
/// runtime.
pub var library: ?*castle.Library = null;

/// A formula of more nodes than this stays with zliveval.
const max_nodes = 4000;

const Compiled = struct {
    /// Its code as it was compiled (made again when that changes).
    code: []const u8,
    /// Null: not one for Castle.
    id: ?castle.Library.Id = null,
    /// The cells of its inputs, in order.
    reads: []const live.Ref = &.{},
};

/// A document's formulas, each with its compiled code.
pub const Formulas = struct {
    /// The document's (nothing is freed).
    al: Allocator,
    of: std.AutoHashMapUnmanaged(*const Formula, Compiled) = .empty,
    /// Runs so far as Wasm, and by zliveval.
    ran: usize = 0,
    ran_elsewhere: usize = 0,

    /// Formula `f` is going away.
    pub fn forget(s: *Formulas, f: *const Formula) void {
        _ = s.of.remove(f);
    }

    /// How many of the formulas taken in are compiled.
    pub fn count(s: *const Formulas) usize {
        var n: usize = 0;
        var it = s.of.valueIterator();
        while (it.next()) |x| n += @intFromBool(x.id != null);
        return n;
    }

    /// Every formula there is, `all`: those new or changed since the last
    /// call compiled together. `c`: the sheets' calc.
    pub fn take(s: *Formulas, c: *Calc, all: []const *const Formula) Allocator.Error!void {
        const l = library orelse return;
        if (!l.engine.here()) return;
        var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer scratch.deinit();
        for (all) |f| {
            if (!f.kept()) continue;
            if (s.of.get(f)) |x| if (same(x.code, f.code)) continue;
            _ = scratch.reset(.retain_capacity);
            const a = scratch.allocator();
            var b: Bridge = .{ .a = a, .b = .init(a) };
            b.b.provider = c.books.provider();
            var x: Compiled = .{ .code = f.code };
            if (b.tree(try c.withHandles(f))) |t| {
                x.id = try l.add(&t);
                x.reads = try s.al.dupe(live.Ref, b.reads.items);
            } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
            try s.of.put(s.al, f, x);
        }
        try l.load();
    }

    /// Formula `f`'s value now, read through `pv`; null: zliveval's to run.
    pub fn run(s: *Formulas, f: *const Formula, pv: live.Provider) ?live.Value {
        const v = s.tryRun(f, pv);
        if (v == null) s.ran_elsewhere += 1 else s.ran += 1;
        return v;
    }

    fn tryRun(s: *Formulas, f: *const Formula, pv: live.Provider) ?live.Value {
        const l = library orelse return null;
        if (!l.engine.here()) return null;
        const x = s.of.get(f) orelse return null;
        if (!same(x.code, f.code)) return null;
        const id = x.id orelse return null;
        const slots = l.inputs(id) orelse return null;
        for (x.reads, 0..) |ref, i| slots[i] = toSlot(pv.read(ref)) orelse return null;
        return fromSlot(l.call(id) orelse return null);
    }

    fn same(a: []const u8, b: []const u8) bool {
        return a.ptr == b.ptr and a.len == b.len;
    }
};

/// A cell's value as Castle takes it; null for text, or a number that is
/// not finite.
pub fn toSlot(v: live.Value) ?castle.Slot {
    return switch (v) {
        .num => |x| finite(x, .num),
        .len => |x| finite(x, .len),
        .ang => |x| finite(x, .ang),
        .bool => |x| .{ .n = if (x) 1 else 0, .tag = .bool },
        .err => |x| .{ .tag = .ofError(@intFromEnum(x)) },
        .text => null,
    };
}

fn finite(x: f64, t: castle.Tag) ?castle.Slot {
    return if (std.math.isFinite(x)) .{ .n = x, .tag = t } else null;
}

pub fn fromSlot(s: castle.Slot) live.Value {
    if (s.tag.errorNumber()) |n| return .{ .err = @enumFromInt(n) };
    return switch (s.tag) {
        .len => .{ .len = s.n },
        .ang => .{ .ang = s.n },
        .bool => .{ .bool = s.n != 0 },
        else => .{ .num = s.n },
    };
}

/// zliveval's graph of a formula made Castle's tree.
pub const Bridge = struct {
    a: Allocator,
    b: live.Builder,
    t: castle.Tree = .{},
    reads: std.ArrayList(live.Ref) = .empty,

    pub const Error = Allocator.Error || error{NotYet};

    /// The tree of the formula kept as `code`; error.NotYet for one that
    /// stage 1 does not take.
    pub fn tree(x: *Bridge, code: []const u8) Error!castle.Tree {
        const e = x.b.loadExpr(code) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.NotYet;
        return x.treeOf(e);
    }

    pub fn treeOf(x: *Bridge, e: live.Expr) Error!castle.Tree {
        x.t.root = try x.node(e.id);
        return x.t;
    }

    fn node(x: *Bridge, id: live.NodeId) Error!castle.tree.NodeId {
        if (x.t.nodes.len >= max_nodes) return error.NotYet;
        const n: castle.tree.Node = switch (x.b.nodes.items[@intFromEnum(id)]) {
            .num => |v| .{ .num = v },
            .len => |v| .{ .len = v },
            .ang => |v| .{ .ang = v },
            .bool => |v| .{ .bool = v },
            .param => |p| .{ .input = try x.input(x.b.refOf(p) orelse return error.NotYet) },
            .unary => |u| if (u.op == .neg) .{ .neg = try x.node(u.x) } else return error.NotYet,
            .binary => |b| .{ .binary = .{
                .op = switch (b.op) {
                    inline .add, .sub, .mul, .div, .pow, .eq, .ne, .lt, .le, .gt, .ge => |op| @field(castle.tree.Binary, @tagName(op)),
                    else => return error.NotYet,
                },
                .x = try x.node(b.x),
                .y = try x.node(b.y),
            } },
            .select => |s| .{ .select = .{ .c = try x.node(s.c), .a = try x.node(s.a), .b = try x.node(s.b) } },
            else => return error.NotYet,
        };
        return x.t.add(x.a, n) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.TypeMismatch => error.NotYet,
        };
    }

    fn input(x: *Bridge, r: live.Ref) Error!u32 {
        if (std.mem.indexOfScalar(live.Ref, x.reads.items, r)) |i| return @intCast(i);
        if (x.reads.items.len == castle.Slot.max_inputs) return error.NotYet;
        try x.reads.append(x.a, r);
        return @intCast(x.reads.items.len - 1);
    }
};
