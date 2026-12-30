//! Formulas run as Wasm (Mnemopyx, 2026-12-22: Castle's stages 1 and 2):
//! the tree read from a formula's text (`formula.zig`) compiled by Castle,
//! run by Wasmtime, its inputs filled from the sheets for each run. Sketches'
//! expressions run the same way (`layout/sketch_exprs.zig`).
//!
//! A program has one library of compiled expressions, whatever documents
//! and threads it has: `open` takes it for this thread, `close` gives it
//! back. It is held for one run, and nothing that a run asks for may take
//! it again.

const std = @import("std");
const castle = @import("castle");
const castle_run = @import("castle_run");
const values = @import("values.zig");
const model = @import("model.zig");
const formula = @import("formula.zig");
const Allocator = std.mem.Allocator;
const Formula = model.Formula;
const Calc = @import("calc.zig").Calc;

var lock: std.atomic.Mutex = .unlocked;
var runner: castle_run.Runner = .{};
var library: ?castle.Library = null;

pub fn open() Allocator.Error!*castle.Library {
    while (!lock.tryLock()) std.Thread.yield() catch {};
    errdefer lock.unlock();
    if (library == null) library = try .init(std.heap.smp_allocator, runner.engine());
    return &library.?;
}

pub fn close() void {
    lock.unlock();
}

/// Everything compiled so far dropped, as when the program starts (to time
/// it). No document that ran a formula before may run one after.
pub fn forgetAll() Allocator.Error!void {
    const l = try open();
    defer close();
    l.deinit();
    library = null;
}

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
    bases: []const values.Ref = &.{},
};

/// An expression's place among the compiled ones.
pub const Code = union(enum) {
    /// Not compiled yet.
    none,
    /// It never has one.
    no_value,
    id: castle.Library.Id,
};

/// A formula's value, and its array if it stands alone (texts and the
/// array good until the next run).
pub const Result = struct { value: values.Value, spill: ?values.Spilled = null };

/// A document's formulas, each with its compiled code.
pub const Formulas = struct {
    /// The document's (nothing is freed).
    al: Allocator,
    of: std.AutoHashMapUnmanaged(*const Formula, Compiled) = .empty,
    /// Runs so far.
    ran: usize = 0,
    /// Used by a run: a range's cells, an array's values.
    cells: std.ArrayList(values.Ref) = .empty,
    vals: std.ArrayList(values.Value) = .empty,
    /// The last run's texts.
    texts: ?std.heap.ArenaAllocator = null,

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
        const l = try open();
        defer close();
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

    /// Formula `f`'s value now, read through `c`'s sheets, its names (a
    /// binding's) as `scope` says; null: it has none.
    pub fn run(s: *Formulas, c: *Calc, f: *const Formula, scope: Scope) Allocator.Error!?Result {
        if (!f.kept()) return null;
        if (if (s.of.get(f)) |x| x.of != f.parsed else true) try s.take(c, &.{f});
        const x = s.of.get(f).?;
        const l = try open();
        defer close();
        return s.runIt(l, x.id orelse return null, x.reads, x.bases, c.books.provider(), scope);
    }

    /// `p` run once and not kept, its references `pv`'s.
    pub fn once(s: *Formulas, p: *const formula.Parsed, pv: values.Provider) Allocator.Error!?Result {
        var code: Code = .none;
        return s.again(&code, p, pv);
    }

    /// `p` run, its references `pv`'s, its code kept in `code` for the
    /// next time.
    pub fn again(s: *Formulas, code: *Code, p: *const formula.Parsed, pv: values.Provider) Allocator.Error!?Result {
        const l = try open();
        defer close();
        if (code.* == .none) {
            code.* = if (l.add(&p.tree)) |id| .{ .id = id } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.NoValue => .no_value,
                error.BadTree => unreachable,
            };
            try l.load();
        }
        return if (code.* == .id) s.runIt(l, code.id, p.reads, p.bases, pv, .{}) else null;
    }

    fn runIt(s: *Formulas, l: *castle.Library, id: castle.Library.Id, reads: []const formula.Read, bases: []const values.Ref, pv: values.Provider, scope: Scope) Allocator.Error!?Result {
        // A name not given: the tree was compiled for a value of its kind.
        for (reads) |r| if (r == .name) switch (r.name) {
            .n => if (scope.n == null) return null,
            .u => if (scope.u == null) return .{ .value = .{ .err = .num } },
            .em => if (scope.em == null) return .{ .value = .{ .err = .num } },
        };
        var asked: Asked = .{ .pv = pv, .bases = bases };
        var fr = l.frame(id, asked.host()) orelse return null;
        for (reads, 0..) |r, i| if (!try s.give(&fr, castle.Frame.input(i), r, pv, scope)) return error.OutOfMemory;
        const got = fr.run() orelse return null;
        s.ran += 1;
        if (s.texts == null) s.texts = .init(s.al);
        _ = s.texts.?.reset(.retain_capacity);
        if (got.tag != .array) return .{ .value = try s.keep(fr.value(got)) };
        const a = got.n.array;
        s.vals.clearRetainingCapacity();
        for (fr.slots(a.addr, @as(usize, a.rows) * got.cols)) |v| try s.vals.append(s.al, try s.keep(fr.value(v)));
        return .{ .value = s.vals.items[0], .spill = .{ .rows = a.rows, .cols = got.cols, .v = s.vals.items } };
    }

    /// `v`, its text copied: the next run, maybe another thread's, writes
    /// over the module's memory.
    fn keep(s: *Formulas, v: castle.Value) Allocator.Error!values.Value {
        const x = fromValue(v);
        return if (x == .text) .{ .text = try s.texts.?.allocator().dupe(u8, x.text) } else x;
    }

    /// What `r` reads now put in the slot at `at`; false: no memory.
    fn give(s: *Formulas, fr: *castle.Frame, at: u32, r: formula.Read, pv: values.Provider, scope: Scope) Allocator.Error!bool {
        switch (r) {
            .cell => |x| return fr.put(at, toValue(pv.read(x))),
            .text => |t| return fr.put(at, .{ .text = t }),
            .name => |n| return fr.put(at, switch (n) {
                .n => .{ .num = scope.n.? },
                .u => .{ .len = scope.u.? },
                .em => .{ .len = scope.em.? },
            }),
            .cells => |x| {
                if (pv.extent(x) == null) return fr.put(at, .{ .err = .ref });
                s.cells.clearRetainingCapacity();
                try pv.items(x, &s.cells, s.al);
                const n = s.cells.items.len;
                const first = fr.room(n * castle.Slot.size) orelse return false;
                fr.slots(at, 1)[0] = .{ .n = .{ .array = .{ .addr = first, .rows = @intCast(n) } }, .tag = .array, .cols = 1 };
                for (s.cells.items, 0..) |c, i| {
                    const v = toValue(pv.read(c));
                    const to: u32 = @intCast(first + i * castle.Slot.size);
                    // A reduction skips texts: only that it is one matters.
                    if (v == .text) fr.slots(to, 1)[0] = .{ .tag = .text } else _ = fr.put(to, v);
                }
                return true;
            },
            .range => |x| {
                const ext: values.Extent = pv.extent(x) orelse .{ .origin = undefined, .rows = 0, .cols = 0 };
                // One gone is a single `#REF!`.
                const rows = @max(ext.rows, 1);
                const cols = @max(ext.cols, 1);
                const first = fr.room(@as(usize, rows) * cols * castle.Slot.size) orelse return false;
                fr.slots(at, 1)[0] = .{ .n = .{ .array = .{ .addr = first, .rows = rows } }, .tag = .array, .cols = cols };
                if (ext.rows == 0) return fr.put(first, .{ .err = .ref });
                for (0..rows) |i| for (0..cols) |j| {
                    const v: castle.Value = if (pv.step(ext.origin, @intCast(i), @intCast(j))) |c| toValue(pv.read(c)) else .{ .err = .ref };
                    if (!fr.put(@intCast(first + (i * cols + j) * castle.Slot.size), v)) return false;
                };
                return true;
            },
        }
    }
};

/// What a formula's lookups ask while it runs.
const Asked = struct {
    pv: values.Provider,
    bases: []const values.Ref,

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

    fn read(x: *Asked, r: values.Ref) castle.Value {
        return toValue(x.pv.read(r));
    }
};

/// A cell's value as Castle takes it (a number that is none: `#NUM!`).
pub fn toValue(v: values.Value) castle.Value {
    if (v.number()) |x| if (std.math.isNan(x)) return .{ .err = .not_finite };
    return switch (v) {
        .num => |x| .{ .num = x },
        .len => |x| .{ .len = x },
        .ang => |x| .{ .ang = x },
        .bool => |x| .{ .bool = x },
        .text => |x| .{ .text = x },
        .err => |x| .{ .err = .ofError(@intFromEnum(x)) },
    };
}

pub fn fromValue(v: castle.Value) values.Value {
    return switch (v) {
        .num => |x| .{ .num = x },
        .len => |x| .{ .len = x },
        .ang => |x| .{ .ang = x },
        .bool => |x| .{ .bool = x },
        .text => |x| .{ .text = x },
        .err => |t| .{ .err = @enumFromInt(t.errorNumber().?) },
    };
}
