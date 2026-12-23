//! What runs a module Castle wrote, as its host sees it: values go in and
//! out through slots at the start of the module's memory.

const std = @import("std");

/// What a slot holds. An error is `err` plus its number (`#DIV/0!` 0,
/// `#VALUE!` 1, `#NUM!` 2, `#REF!` 3, `#N/A` 4), so one comparison tells
/// errors from values.
pub const Tag = enum(i32) {
    num = 0,
    len = 1,
    ang = 2,
    bool = 3,
    /// Its number is the text's address: its length, then its bytes.
    text = 4,
    err = 8,
    /// A result that is an array: its slots' address, rows and columns in
    /// the slot's other fields (`Slot.array`).
    array = -1,
    _,

    pub const div0: Tag = @enumFromInt(8);
    pub const value: Tag = @enumFromInt(9);
    pub const not_finite: Tag = @enumFromInt(10);
    pub const ref: Tag = @enumFromInt(11);
    pub const na: Tag = @enumFromInt(12);

    pub fn ofError(n: u8) Tag {
        return @enumFromInt(8 + @as(i32, n));
    }
    /// The error's number, if it is one.
    pub fn errorNumber(t: Tag) ?u8 {
        const i = @intFromEnum(t);
        return if (i >= 8) @intCast(i - 8) else null;
    }
};

/// A value as the host gives it and takes it (text borrowed).
pub const Value = union(enum) {
    num: f64,
    len: f64,
    ang: f64,
    bool: bool,
    text: []const u8,
    err: Tag,
};

/// A value in the module's memory. Slot 0 is the result, slot k + 1 the
/// formula's input k. A boolean is 0 or 1. A range's input is an array.
pub const Slot = extern struct {
    n: extern union { x: f64, array: extern struct { addr: u32, rows: u32 } } = .{ .x = 0 },
    tag: Tag = .num,
    cols: u32 = 0,

    pub const size = 16;
    /// Inputs a formula may have.
    pub const max_inputs = 64 * 1024 / size - 1;
};

/// What a formula asks of its host while it runs: the cells round the
/// ones INDEX and OFFSET name, and the ones INDIRECT does.
pub const Host = struct {
    ctx: *anyopaque,
    vt: *const VTable,

    pub const Extent = struct { rows: u32, cols: u32 };

    pub const VTable = struct {
        /// The shape of base `k` now (a cell: 1 by 1); null: gone.
        extent: *const fn (ctx: *anyopaque, k: u32) ?Extent,
        /// The cell that far from base `k`'s first; null: off the grid.
        at: *const fn (ctx: *anyopaque, k: u32, rows: i64, cols: i64) ?Value,
        /// The cell `name` names; null: none.
        named: *const fn (ctx: *anyopaque, name: []const u8) ?Value,
    };
};

/// A Wasm runtime, for one thread (`here`).
pub const Engine = struct {
    ctx: *anyopaque,
    vt: *const VTable,

    pub const Module = struct { handle: *anyopaque, mem: []align(8) u8 };

    pub const VTable = struct {
        /// Whether this is its thread.
        here: *const fn (ctx: *anyopaque) bool,
        /// `bytes` loaded (copied), or null when the runtime refuses it.
        load: *const fn (ctx: *anyopaque, bytes: []const u8) ?Module,
        unload: *const fn (ctx: *anyopaque, m: Module) void,
        /// Function `f` found once, to be called many times.
        func: *const fn (ctx: *anyopaque, m: Module, f: u32) ?*anyopaque,
        /// The module's memory at least `size` bytes, `m.mem` where it is
        /// now; false: it cannot be.
        grow: *const fn (ctx: *anyopaque, m: *Module, size: usize) bool,
        /// Runs it over `f`, what the host's functions work on. False: it
        /// trapped, or cannot run now.
        call: *const fn (ctx: *anyopaque, func: *anyopaque, f: *Frame) bool,
    };

    pub fn here(e: Engine) bool {
        return e.vt.here(e.ctx);
    }
    pub fn load(e: Engine, bytes: []const u8) ?Module {
        return e.vt.load(e.ctx, bytes);
    }
    pub fn unload(e: Engine, m: Module) void {
        e.vt.unload(e.ctx, m);
    }
    pub fn func(e: Engine, m: Module, f: u32) ?*anyopaque {
        return e.vt.func(e.ctx, m, f);
    }
};

/// One run of a formula: its module's memory, from the slots up. Whatever
/// a run puts there is gone with the next.
pub const Frame = struct {
    engine: Engine,
    module: *Engine.Module,
    func: *anyopaque,
    host: Host,
    /// The first byte not in use.
    top: usize,

    /// Room for `n` bytes: their address, or null for no memory.
    pub fn room(f: *Frame, n: usize) ?u32 {
        const at = std.mem.alignForward(usize, f.top, 8);
        const end = std.math.add(usize, at, n) catch return null;
        if (end > std.math.maxInt(i32)) return null;
        if (end > f.module.mem.len and !f.engine.vt.grow(f.engine.ctx, f.module, end)) return null;
        f.top = end;
        return @intCast(at);
    }

    /// The slots at `at` (until the next `room`).
    pub fn slots(f: *const Frame, at: u32, n: usize) []Slot {
        return @as([*]Slot, @ptrCast(@alignCast(f.module.mem[at..].ptr)))[0..n];
    }

    /// `v` put into the slot at `at`; false for no memory.
    pub fn put(f: *Frame, at: u32, v: Value) bool {
        const s: Slot = switch (v) {
            .num => |x| .{ .n = .{ .x = x } },
            .len => |x| .{ .n = .{ .x = x }, .tag = .len },
            .ang => |x| .{ .n = .{ .x = x }, .tag = .ang },
            .bool => |x| .{ .n = .{ .x = if (x) 1 else 0 }, .tag = .bool },
            .err => |t| .{ .tag = t },
            .text => |t| blk: {
                const a = f.room(4 + t.len) orelse return false;
                std.mem.writeInt(u32, f.module.mem[a..][0..4], @intCast(t.len), .little);
                @memcpy(f.module.mem[a + 4 ..][0..t.len], t);
                break :blk .{ .n = .{ .x = @floatFromInt(a) }, .tag = .text };
            },
        };
        f.slots(at, 1)[0] = s;
        return true;
    }

    /// The text at address `at`.
    pub fn text(f: *const Frame, at: f64) []const u8 {
        const a: usize = @intFromFloat(at);
        return f.module.mem[a + 4 ..][0..std.mem.readInt(u32, f.module.mem[a..][0..4], .little)];
    }

    /// The value in `s` (text until the next run).
    pub fn value(f: *const Frame, s: Slot) Value {
        return switch (s.tag) {
            .num => .{ .num = s.n.x },
            .len => .{ .len = s.n.x },
            .ang => .{ .ang = s.n.x },
            .bool => .{ .bool = s.n.x != 0 },
            .text => .{ .text = f.text(s.n.x) },
            else => .{ .err = s.tag },
        };
    }

    /// Where input `k` goes.
    pub fn input(k: usize) u32 {
        return @intCast(Slot.size * (k + 1));
    }

    /// Runs it: its result, or null when it did not run.
    pub fn run(f: *Frame) ?Slot {
        return if (f.engine.vt.call(f.engine.ctx, f.func, f)) f.slots(0, 1)[0] else null;
    }
};
