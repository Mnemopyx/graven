//! The formulas compiled so far, for a whole program: a formula's code
//! depends on no document, so one opened again, or a formula filled down
//! a column, finds its code here. What differs is only the values put in
//! the slots.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const lower = @import("lower.zig");
const wasm = @import("wasm.zig");
const engine = @import("engine.zig");
const tree = @import("tree.zig");
const Tree = tree.Tree;
const Engine = engine.Engine;
const Slot = engine.Slot;

pub const Library = struct {
    gpa: Allocator,
    engine: Engine,
    /// The code of every formula, and its operations'.
    arena: std.heap.ArenaAllocator,
    ops: [lower.op_count]ir.Func,
    seen: std.StringHashMapUnmanaged(Id) = .empty,
    entries: std.ArrayList(Entry) = .empty,
    /// Entries from here on are in no module yet.
    loaded: usize = 0,
    /// In order, each holding the entries from its `from` to the next's.
    modules: std.ArrayList(Engine.Module) = .empty,
    from: std.ArrayList(usize) = .empty,

    /// A formula's place in the library: good for the library's life.
    pub const Id = enum(u32) { _ };

    /// `run`: null while it is in no module, or when it could not be put
    /// in one.
    const Entry = struct { code: []const u8, inputs: usize, run: ?struct { module: u32, func: *anyopaque } = null };

    pub fn init(gpa: Allocator, e: Engine) Allocator.Error!Library {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const ops = try lower.operations(arena.allocator());
        return .{ .gpa = gpa, .engine = e, .arena = arena, .ops = ops };
    }

    pub fn deinit(l: *Library) void {
        for (l.modules.items) |m| l.engine.unload(m);
        l.modules.deinit(l.gpa);
        l.from.deinit(l.gpa);
        l.entries.deinit(l.gpa);
        l.seen.deinit(l.gpa);
        l.arena.deinit();
    }

    pub const AddError = Allocator.Error || error{
        /// The tree was never finished (`Tree.finish`).
        BadTree,
        /// It can never have a value: its kinds do not go together.
        NoValue,
    };

    /// Takes the expression `t` in (kept by copy); it can run after the
    /// next `load`.
    pub fn add(l: *Library, t: *const Tree) AddError!Id {
        if (t.typeOf(t.root orelse return error.BadTree) == .invalid) return error.NoValue;
        var scratch: std.heap.ArenaAllocator = .init(l.gpa);
        defer scratch.deinit();
        const a = scratch.allocator();
        const code = try wasm.bodyBytes(a, try lower.formula(a, t));
        if (l.seen.get(code)) |id| {
            const e = &l.entries.items[@intFromEnum(id)];
            e.inputs = @max(e.inputs, t.inputs);
            return id;
        }
        const id: Id = @enumFromInt(l.entries.items.len);
        const kept = try l.arena.allocator().dupe(u8, code);
        try l.entries.append(l.gpa, .{ .code = kept, .inputs = t.inputs });
        errdefer _ = l.entries.pop();
        try l.seen.put(l.gpa, kept, id);
        return id;
    }

    /// Everything added since the last call loaded, as one module. The last
    /// modules that hold no more than it does are made part of it: a
    /// formula typed makes a module of its own, yet there are never more
    /// than a few, and none is made again often.
    pub fn load(l: *Library) Allocator.Error!void {
        const n = l.entries.items.len;
        if (l.loaded == n) return;
        var from = l.loaded;
        var keep = l.modules.items.len;
        while (keep > 0 and from - l.from.items[keep - 1] <= n - from) : (keep -= 1) from = l.from.items[keep - 1];
        var scratch: std.heap.ArenaAllocator = .init(l.gpa);
        defer scratch.deinit();
        const a = scratch.allocator();
        const new = l.entries.items[from..];
        const fs = try a.alloc(ir.Func, l.ops.len + new.len);
        @memcpy(fs[0..l.ops.len], &l.ops);
        for (new, fs[l.ops.len..]) |e, *f| f.* = .{ .type = .formula, .code = e.code };
        try l.modules.ensureUnusedCapacity(l.gpa, 1);
        try l.from.ensureUnusedCapacity(l.gpa, 1);
        const bytes = try wasm.moduleBytes(a, fs);
        l.loaded = n;
        const m = l.engine.load(bytes) orelse return;
        for (l.modules.items[keep..]) |old| l.engine.unload(old);
        l.modules.shrinkRetainingCapacity(keep);
        l.from.shrinkRetainingCapacity(keep);
        l.modules.appendAssumeCapacity(m);
        l.from.appendAssumeCapacity(from);
        for (new, l.ops.len..) |*e, i| e.run = if (l.engine.func(m, @intCast(i))) |f| .{ .module = @intCast(keep), .func = f } else null;
    }

    /// A run of formula `id` made ready: its inputs to be put at
    /// `Frame.input(k)`. Null: it cannot run.
    pub fn frame(l: *Library, id: Id, host: engine.Host) ?engine.Frame {
        const e = l.entries.items[@intFromEnum(id)];
        const r = e.run orelse return null;
        return .{ .engine = l.engine, .module = &l.modules.items[r.module], .func = r.func, .host = host, .top = Slot.size * (e.inputs + 1) };
    }
};
