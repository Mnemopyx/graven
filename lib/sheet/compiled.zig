//! Formulas run as Wasm (Mnemopyx, 2026-12-22: Castle's stages 1 and 2).
//! A sheet's formula is turned from zliveval's graph into Castle's typed
//! tree and compiled; without an engine (the command-line tools) all are
//! left to zliveval (`calc.Snippet`), as are the few `Bridge` refuses.

const std = @import("std");
pub const live = @import("zparades").zliveval;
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

/// What goes into one of a formula's inputs.
const Read = union(enum) {
    cell: live.Ref,
    /// A text written in the formula.
    text: []const u8,
    /// A range: every cell of it, or only those with something in them.
    range: live.Ref,
    cells: live.Ref,
};

const Compiled = struct {
    /// Its code as it was compiled (made again when that changes).
    code: []const u8,
    /// Null: not one for Castle.
    id: ?castle.Library.Id = null,
    /// Its inputs, in order.
    reads: []const Read = &.{},
    /// What its lookups start from (`castle.Host`).
    bases: []const live.Ref = &.{},
};

/// A formula's value, and its array if it stands alone (texts and the
/// array good until the next run).
pub const Result = struct { value: live.Value, spill: ?live.Spilled = null };

/// A document's formulas, each with its compiled code.
pub const Formulas = struct {
    /// The document's (nothing is freed).
    al: Allocator,
    of: std.AutoHashMapUnmanaged(*const Formula, Compiled) = .empty,
    /// Runs so far as Wasm, and by zliveval.
    ran: usize = 0,
    ran_elsewhere: usize = 0,
    /// Used by a run: a range's cells, an array's values.
    cells: std.ArrayList(live.Ref) = .empty,
    vals: std.ArrayList(live.Value) = .empty,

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
                x.reads = try s.al.dupe(Read, b.reads.items);
                for (@constCast(x.reads)) |*r| if (r.* == .text) {
                    r.text = try s.al.dupe(u8, r.text);
                };
                x.bases = try s.al.dupe(live.Ref, b.bases.items);
            } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
            try s.of.put(s.al, f, x);
        }
        try l.load();
    }

    /// Formula `f`'s value now, read through `pv`; null: zliveval's to run.
    pub fn run(s: *Formulas, f: *const Formula, pv: live.Provider) Allocator.Error!?Result {
        const v = try s.tryRun(f, pv);
        if (v == null) s.ran_elsewhere += 1 else s.ran += 1;
        return v;
    }

    fn tryRun(s: *Formulas, f: *const Formula, pv: live.Provider) Allocator.Error!?Result {
        const l = library orelse return null;
        if (!l.engine.here()) return null;
        const x = s.of.get(f) orelse return null;
        if (!same(x.code, f.code)) return null;
        var asked: Asked = .{ .pv = pv, .bases = x.bases };
        var fr = l.frame(x.id orelse return null, asked.host()) orelse return null;
        for (x.reads, 0..) |r, i| if (!try s.give(&fr, castle.Frame.input(i), r, pv)) return null;
        const got = fr.run() orelse return null;
        if (got.tag != .array) return .{ .value = fromValue(fr.value(got)) };
        const a = got.n.array;
        s.vals.clearRetainingCapacity();
        for (fr.slots(a.addr, @as(usize, a.rows) * got.cols)) |v| try s.vals.append(s.al, fromValue(fr.value(v)));
        return .{ .value = s.vals.items[0], .spill = .{ .rows = a.rows, .cols = got.cols, .v = s.vals.items } };
    }

    /// What `r` reads now put in the slot at `at`; false: not to be run
    /// here.
    fn give(s: *Formulas, fr: *castle.Frame, at: u32, r: Read, pv: live.Provider) Allocator.Error!bool {
        switch (r) {
            .cell => |x| return fr.put(at, toValue(pv.read(x)) orelse return false),
            .text => |t| return fr.put(at, .{ .text = t }),
            .cells => |x| {
                if (pv.extent(x) == null) return fr.put(at, .{ .err = .ref });
                s.cells.clearRetainingCapacity();
                try pv.items(x, &s.cells, s.al);
                const n = s.cells.items.len;
                const first = fr.room(n * castle.Slot.size) orelse return false;
                fr.slots(at, 1)[0] = .{ .n = .{ .array = .{ .addr = first, .rows = @intCast(n) } }, .tag = .array, .cols = 1 };
                for (s.cells.items, 0..) |c, i| {
                    const v = toValue(pv.read(c)) orelse return false;
                    const to: u32 = @intCast(first + i * castle.Slot.size);
                    // A reduction skips texts: only that it is one matters.
                    if (v == .text) fr.slots(to, 1)[0] = .{ .tag = .text } else _ = fr.put(to, v);
                }
                return true;
            },
            .range => |x| {
                const ext: live.Extent = pv.extent(x) orelse .{ .origin = undefined, .rows = 0, .cols = 0 };
                // One gone is a single `#REF!`.
                const rows = @max(ext.rows, 1);
                const cols = @max(ext.cols, 1);
                const first = fr.room(@as(usize, rows) * cols * castle.Slot.size) orelse return false;
                fr.slots(at, 1)[0] = .{ .n = .{ .array = .{ .addr = first, .rows = rows } }, .tag = .array, .cols = cols };
                if (ext.rows == 0) return fr.put(first, .{ .err = .ref });
                for (0..rows) |i| for (0..cols) |j| {
                    const v: castle.Value = if (pv.step(ext.origin, @intCast(i), @intCast(j))) |c| toValue(pv.read(c)) orelse return false else .{ .err = .ref };
                    if (!fr.put(@intCast(first + (i * cols + j) * castle.Slot.size), v)) return false;
                };
                return true;
            },
        }
    }

    fn same(a: []const u8, b: []const u8) bool {
        return a.ptr == b.ptr and a.len == b.len;
    }
};

/// What a formula's lookups ask while it runs.
const Asked = struct {
    pv: live.Provider,
    bases: []const live.Ref,

    fn host(x: *Asked) castle.Host {
        return .{ .ctx = x, .vt = &.{ .extent = extent, .at = at, .named = named } };
    }

    fn of(ctx: *anyopaque) *Asked {
        return @ptrCast(@alignCast(ctx));
    }

    fn extent(ctx: *anyopaque, k: u32) ?castle.Host.Extent {
        const x = of(ctx);
        const e = x.pv.extent(x.bases[k]) orelse return null;
        return .{ .rows = e.rows, .cols = e.cols };
    }

    fn at(ctx: *anyopaque, k: u32, rows: i64, cols: i64) ?castle.Value {
        const x = of(ctx);
        const b = x.bases[k];
        const from = if (x.pv.isRange(b)) (x.pv.extent(b) orelse return null).origin else b;
        return x.read(x.pv.step(from, rows, cols) orelse return null);
    }

    fn named(ctx: *anyopaque, name: []const u8) ?castle.Value {
        const x = of(ctx);
        const f = x.pv.resolve(name) orelse return null;
        if (f.len != name.len or x.pv.isRange(f.ref)) return null;
        return x.read(f.ref);
    }

    fn read(x: *Asked, r: live.Ref) castle.Value {
        return toValue(x.pv.read(r)) orelse .{ .err = .not_finite };
    }
};

/// A cell's value as Castle takes it; null for a number that is none.
fn toValue(v: live.Value) ?castle.Value {
    if (v.number()) |x| if (std.math.isNan(x)) return null;
    return switch (v) {
        .num => |x| .{ .num = x },
        .len => |x| .{ .len = x },
        .ang => |x| .{ .ang = x },
        .bool => |x| .{ .bool = x },
        .text => |x| .{ .text = x },
        .err => |x| .{ .err = .ofError(@intFromEnum(x)) },
    };
}

fn fromValue(v: castle.Value) live.Value {
    return switch (v) {
        .num => |x| .{ .num = x },
        .len => |x| .{ .len = x },
        .ang => |x| .{ .ang = x },
        .bool => |x| .{ .bool = x },
        .text => |x| .{ .text = x },
        .err => |t| .{ .err = @enumFromInt(t.errorNumber().?) },
    };
}

/// zliveval's graph of a formula made Castle's tree.
pub const Bridge = struct {
    a: Allocator,
    b: live.Builder,
    t: castle.Tree = .{},
    reads: std.ArrayList(Read) = .empty,
    bases: std.ArrayList(live.Ref) = .empty,

    pub const Error = Allocator.Error || error{NotOurs};

    /// The tree of the formula kept as `code`; error.NotOurs for one with
    /// no value (kinds that never go together), a name that is no cell (a
    /// binding's `n`), or more nodes than `max_nodes`.
    pub fn tree(x: *Bridge, code: []const u8) Error!castle.Tree {
        const e = x.b.loadExpr(code) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.NotOurs;
        // Kept as an array by itself: Castle's trees are that as they are.
        const root = switch (x.b.nodes.items[@intFromEnum(e.id)]) {
            .reduce => |r| if (r.op == .spill) x.b.lists.items[r.start] else e.id,
            else => e.id,
        };
        x.t.root = try x.node(root);
        x.t.inputs = @intCast(x.reads.items.len);
        return if (x.t.typeOf(x.t.root) == .invalid) error.NotOurs else x.t;
    }

    fn node(x: *Bridge, id: live.NodeId) Error!castle.tree.NodeId {
        if (x.t.nodes.len >= max_nodes) return error.NotOurs;
        const n: castle.tree.Node = switch (x.b.nodes.items[@intFromEnum(id)]) {
            .num => |v| .{ .num = v },
            .len => |v| .{ .len = v },
            .ang => |v| .{ .ang = v },
            .bool => |v| .{ .bool = v },
            .text => |i| .{ .input = .{ .k = try x.input(.{ .text = x.b.texts.items[i] }), .type = .text } },
            .param => |p| .{ .input = .{
                .k = try x.input(.{ .cell = x.b.refOf(p) orelse return error.NotOurs }),
                .type = switch (x.b.typeOf(.{ .id = id })) {
                    inline else => |t| @field(castle.tree.Type, @tagName(t)),
                },
            } },
            .range => |r| .{ .range = try x.input(.{ .range = r }) },
            .unary => |u| try x.unary(u.op, u.x),
            .binary => |b| try x.binary(b.op, b.x, b.y),
            .select => |s| try x.select(s.c, s.a, s.b),
            .elem => |e| switch (e.k) {
                .unary => try x.unary(@enumFromInt(e.op), e.x),
                .binary => try x.binary(@enumFromInt(e.op), e.x, e.y),
                .select => try x.select(e.x, e.y, e.z),
            },
            .reduce => |r| {
                const op: castle.tree.Reduce = switch (r.op) {
                    .spill => return error.NotOurs,
                    inline else => |o| @field(castle.tree.Reduce, @tagName(o)),
                };
                const items = try x.a.alloc(castle.tree.NodeId, r.len);
                for (x.b.lists.items[r.start..][0..r.len], items) |i, *to| to.* = switch (x.b.nodes.items[@intFromEnum(i)]) {
                    .range => |rr| try x.t.add(x.a, .{ .cells = try x.input(.{ .cells = rr }) }),
                    else => try x.node(i),
                };
                return x.t.reduce(x.a, op, items);
            },
            .lookup => |l| blk: {
                const base: ?u32 = if (l.base) |r| b: {
                    try x.bases.append(x.a, r);
                    break :b @intCast(x.bases.items.len - 1);
                } else null;
                const a = try x.node(l.a);
                break :blk .{ .lookup = .{
                    .kind = switch (l.kind) {
                        inline else => |k| @field(castle.tree.Lookup, @tagName(k)),
                    },
                    .base = base,
                    .a = a,
                    .c = if (l.n == 3) try x.node(l.c) else a,
                    .n = l.n,
                } };
            },
        };
        return x.t.add(x.a, n);
    }

    fn unary(x: *Bridge, op: live.Unary, a: live.NodeId) Error!castle.tree.Node {
        return .{ .unary = .{ .op = switch (op) {
            inline else => |o| @field(castle.tree.Unary, @tagName(o)),
        }, .x = try x.node(a) } };
    }

    fn binary(x: *Bridge, op: live.Binary, a: live.NodeId, b: live.NodeId) Error!castle.tree.Node {
        return .{ .binary = .{ .op = switch (op) {
            inline else => |o| @field(castle.tree.Binary, @tagName(o)),
        }, .x = try x.node(a), .y = try x.node(b) } };
    }

    fn select(x: *Bridge, c: live.NodeId, a: live.NodeId, b: live.NodeId) Error!castle.tree.Node {
        return .{ .select = .{ .c = try x.node(c), .a = try x.node(a), .b = try x.node(b) } };
    }

    /// The input for `r`: one for each thing read, however often.
    fn input(x: *Bridge, r: Read) Error!u32 {
        for (x.reads.items, 0..) |have, i| if (switch (r) {
            .text => |t| have == .text and std.mem.eql(u8, t, have.text),
            inline else => |v, k| have == k and @field(have, @tagName(k)) == v,
        }) return @intCast(i);
        if (x.reads.items.len == castle.Slot.max_inputs) return error.NotOurs;
        try x.reads.append(x.a, r);
        return @intCast(x.reads.items.len - 1);
    }
};
