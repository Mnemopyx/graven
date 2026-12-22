//! What runs a module Castle wrote, as its host sees it: values go in and
//! out through slots at the start of the module's memory.

/// What a slot holds. An error is `err` plus its number (`#DIV/0!` 0,
/// `#VALUE!` 1, `#NUM!` 2, `#REF!` 3, `#N/A` 4), so one comparison tells
/// errors from values.
pub const Tag = enum(i32) {
    num = 0,
    len = 1,
    ang = 2,
    bool = 3,
    err = 8,
    _,

    pub const div0: Tag = @enumFromInt(8);
    pub const value: Tag = @enumFromInt(9);
    pub const not_finite: Tag = @enumFromInt(10);

    pub fn ofError(n: u8) Tag {
        return @enumFromInt(8 + @as(i32, n));
    }
    /// The error's number, if it is one.
    pub fn errorNumber(t: Tag) ?u8 {
        const i = @intFromEnum(t);
        return if (i >= 8) @intCast(i - 8) else null;
    }
};

/// A value in the module's memory. Slot 0 is the result, slot k + 1 the
/// formula's input k. A boolean is 0 or 1.
pub const Slot = extern struct {
    n: f64 = 0,
    tag: Tag = .num,
    pad: u32 = 0,

    pub const size = 16;
    /// Inputs a formula may have: what one page holds beside the result.
    pub const max_inputs = 64 * 1024 / size - 1;
};

/// A Wasm runtime, for one thread (`here`).
pub const Engine = struct {
    ctx: *anyopaque,
    vt: *const VTable,

    pub const Module = struct { handle: *anyopaque, slots: [*]Slot };

    pub const VTable = struct {
        /// Whether this is its thread.
        here: *const fn (ctx: *anyopaque) bool,
        /// `bytes` loaded (copied), or null when the runtime refuses it.
        load: *const fn (ctx: *anyopaque, bytes: []const u8) ?Module,
        unload: *const fn (ctx: *anyopaque, m: Module) void,
        /// Function `f` found once, to be called many times.
        func: *const fn (ctx: *anyopaque, m: Module, f: u32) ?*anyopaque,
        /// False: it trapped, or cannot run now.
        call: *const fn (ctx: *anyopaque, m: Module, f: *anyopaque) bool,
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
    pub fn call(e: Engine, m: Module, f: *anyopaque) bool {
        return e.vt.call(e.ctx, m, f);
    }
};
