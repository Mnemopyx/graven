//! Formulas run as Wasm (Mnemopyx, 2026-12-22: Castle's stages 1 and 2):
//! the tree read from a formula's text (`formula.zig`) compiled by Castle,
//! its inputs filled from the sheets for each run. Without an engine
//! zliveval runs the same tree (`calc.Snippet`).

const std = @import("std");
pub const live = @import("zparades").zliveval;
const castle = @import("graven_castle");
const model = @import("model.zig");
const formula = @import("formula.zig");
const Allocator = std.mem.Allocator;
const Formula = model.Formula;
const Calc = @import("calc.zig").Calc;

/// What compiles and runs them: set once by a program that has a Wasm
/// runtime.
pub var library: ?*castle.Library = null;

/// A binding's names for a run (`formula.Name`; null: not given).
pub const Scope = struct { n: ?f64 = null, u: ?f64 = null, em: ?f64 = null };

const Compiled = struct {
    /// Its tree as it was compiled (made again when that changes).
    of: *const formula.Parsed,
    /// Null: it has no value.
    id: ?castle.Library.Id = null,
    /// Its inputs, in order, their references the calc's.
    reads: []const formula.Read = &.{},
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
            const p = f.parsed.?;
            if (s.of.get(f)) |x| if (x.of == p) continue;
            _ = scratch.reset(.retain_capacity);
            var x: Compiled = .{ .of = p };
            if (l.add(&p.tree)) |id| {
                const here = try (try c.withHandles(f, scratch.allocator())).copyReads(s.al);
                x = .{ .of = p, .id = id, .reads = here.reads, .bases = here.bases };
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.NoValue => {},
                error.BadTree => unreachable,
            }
            try s.of.put(s.al, f, x);
        }
        try l.load();
    }

    /// Formula `f`'s value now, read through `pv`, its names (a binding's)
    /// as `scope` says; null: zliveval's to run.
    pub fn run(s: *Formulas, f: *const Formula, pv: live.Provider, scope: Scope) Allocator.Error!?Result {
        const v = try s.tryRun(f, pv, scope);
        if (v == null) s.ran_elsewhere += 1 else s.ran += 1;
        return v;
    }

    fn tryRun(s: *Formulas, f: *const Formula, pv: live.Provider, scope: Scope) Allocator.Error!?Result {
        const l = library orelse return null;
        if (!l.engine.here()) return null;
        const x = s.of.get(f) orelse return null;
        if (x.of != f.parsed) return null;
        var asked: Asked = .{ .pv = pv, .bases = x.bases };
        var fr = l.frame(x.id orelse return null, asked.host()) orelse return null;
        for (x.reads, 0..) |r, i| if (!try s.give(&fr, castle.Frame.input(i), r, pv, scope)) return null;
        const got = fr.run() orelse return null;
        if (got.tag != .array) return .{ .value = fromValue(fr.value(got)) };
        const a = got.n.array;
        s.vals.clearRetainingCapacity();
        for (fr.slots(a.addr, @as(usize, a.rows) * got.cols)) |v| try s.vals.append(s.al, fromValue(fr.value(v)));
        return .{ .value = s.vals.items[0], .spill = .{ .rows = a.rows, .cols = got.cols, .v = s.vals.items } };
    }

    /// What `r` reads now put in the slot at `at`; false: not to be run
    /// here.
    fn give(s: *Formulas, fr: *castle.Frame, at: u32, r: formula.Read, pv: live.Provider, scope: Scope) Allocator.Error!bool {
        switch (r) {
            .cell => |x| return fr.put(at, toValue(pv.read(x)) orelse return false),
            .text => |t| return fr.put(at, .{ .text = t }),
            .name => |n| return fr.put(at, switch (n) {
                .n => .{ .num = scope.n orelse return false },
                .u => .{ .len = scope.u orelse return false },
                .em => .{ .len = scope.em orelse return false },
            }),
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
