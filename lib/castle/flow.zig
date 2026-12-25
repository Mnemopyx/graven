//! What is known at a place in a function: whether it goes on from there,
//! what its scopes hold, and what each local is known to be.
//!
//! Derived from AssemblyScript 0.28.21 (src/flow.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const Type = @import("types.zig").Type;
const Element = @import("program.zig").Element;
const Expr = ir.Expr;

/// The six come in pairs: always, or only down one of its branches.
pub const Flags = packed struct(u8) {
    returns: bool = false,
    may_return: bool = false,
    breaks: bool = false,
    may_break: bool = false,
    continues: bool = false,
    may_continue: bool = false,
    /// It returned or continued; a `break` is apart.
    terminates: bool = false,
    /// What it returns has nothing above its small type. As with asc, the
    /// last `return` decides for the ones before it.
    returns_wrapped: bool = false,
};

const pairs = .{ .{ "returns", "may_return" }, .{ "breaks", "may_break" }, .{ "continues", "may_continue" } };

pub const LocalFlags = packed struct(u8) {
    constant: bool = false,
    /// Nothing above its small type.
    wrapped: bool = false,
    initialized: bool = false,
    _: u5 = 0,
};

/// A name in a scope. One without an index is no local of Wasm's: a
/// constant whose value is known, or a variable being declared.
pub const Local = struct {
    name: []const u8,
    index: ?u32,
    type: Type,
    value: ?Expr = null,
    pending: bool = false,
};

/// What the code being compiled is written in: a function, which may be
/// made part of another (`Target`), or the top of a file.
pub const Source = struct {
    /// Where its names are looked up.
    scope: *Element,
    result: Type,
    /// What it returns is for the module's host.
    exported: bool = false,
    /// Made part of another: where `return` goes.
    label: ?ir.Label = null,
};

/// The function code is being made for: what of it flows need.
pub const Target = struct {
    /// Its locals' types, parameters first.
    locals: std.ArrayList(Type) = .empty,
    flow: *Flow,
};

pub const Flow = struct {
    a: Allocator,
    target: *Target,
    source: *Source,
    parent: ?*Flow = null,
    flags: Flags = .{},
    break_label: ?ir.Label = null,
    continue_label: ?ir.Label = null,
    scope: std.StringHashMapUnmanaged(*Local) = .empty,
    /// By index; what is past the end is unknown.
    locals: std.ArrayList(LocalFlags) = .empty,
    /// What is known besides where an expression turned out true or false.
    if_true: std.AutoHashMapUnmanaged(*const Expr, *Flow) = .empty,
    if_false: std.AutoHashMapUnmanaged(*const Expr, *Flow) = .empty,

    const Error = Allocator.Error;

    /// Which of `break` and `continue` mean something new inside.
    pub const Context = struct { breaks: bool = false, continues: bool = false };

    pub fn fork(f: *Flow, new: Context) Error!*Flow {
        const b = try f.a.create(Flow);
        b.* = .{ .a = f.a, .target = f.target, .source = f.source, .parent = f, .flags = f.flags, .locals = try f.locals.clone(f.a) };
        if (new.breaks) {
            b.flags.breaks = false;
            b.flags.may_break = false;
        } else b.break_label = f.break_label;
        if (new.continues) {
            b.flags.continues = false;
            b.flags.may_continue = false;
        } else b.continue_label = f.continue_label;
        return b;
    }

    /// Forked where `x` turned out true.
    pub fn forkThen(f: *Flow, x: *const Expr, new: Context) Error!*Flow {
        const b = try f.fork(new);
        if (f.if_true.get(x)) |known| try b.inherit(known);
        return b;
    }

    /// Forked where `x` turned out false.
    pub fn forkElse(f: *Flow, x: *const Expr) Error!*Flow {
        const b = try f.fork(.{});
        if (f.if_false.get(x)) |known| try b.inherit(known);
        return b;
    }

    pub fn lookup(f: *Flow, name: []const u8) ?*Local {
        var at: ?*Flow = f;
        while (at) |flow| : (at = flow.parent) if (flow.scope.get(name)) |l| return l;
        return null;
    }

    /// A new local without a name.
    pub fn temp(f: *Flow, t: Type) Error!u32 {
        const i: u32 = @intCast(f.target.locals.items.len);
        try f.target.locals.append(f.a, t);
        // One left behind by a loop compiled again may have had this place.
        try f.setLocal(i, .{});
        return i;
    }

    pub fn addLocal(f: *Flow, scope: *Flow, name: []const u8, t: Type) Error!*Local {
        const l = try f.a.create(Local);
        l.* = .{ .name = name, .index = try f.temp(t), .type = t };
        try scope.scope.put(f.a, name, l);
        return l;
    }

    pub fn local(f: *const Flow, i: u32) LocalFlags {
        return if (i < f.locals.items.len) f.locals.items[i] else .{};
    }

    pub fn setLocal(f: *Flow, i: u32, flags: LocalFlags) Error!void {
        if (i >= f.locals.items.len) try f.locals.appendNTimes(f.a, .{}, i + 1 - f.locals.items.len);
        f.locals.items[i] = flags;
    }

    /// A finished inner flow's, for all that follows.
    pub fn inherit(f: *Flow, other: *const Flow) Error!void {
        var o = other.flags;
        if (f.break_label != other.break_label) {
            if (o.breaks or o.may_break) o.terminates = false;
            o.breaks = false;
            o.may_break = false;
        }
        if (f.continue_label != other.continue_label) {
            o.continues = false;
            o.may_continue = false;
        }
        f.flags = @bitCast(@as(u8, @bitCast(f.flags)) | @as(u8, @bitCast(o)));
        f.locals = try other.locals.clone(f.a);
    }

    /// Only what a branch may have done, where it does not come back.
    pub fn mergeEffects(f: *Flow, other: *const Flow) void {
        const t = f.flags;
        const o = other.flags;
        var new: Flags = .{ .terminates = t.terminates, .returns_wrapped = t.returns_wrapped and o.returns_wrapped };
        inline for (pairs, .{ true, f.break_label == other.break_label, f.continue_label == other.continue_label }) |p, counts| {
            if (@field(t, p[0])) {
                @field(new, p[0]) = true;
            } else @field(new, p[1]) = @field(t, p[1]) or (counts and (@field(o, p[0]) or @field(o, p[1])));
        }
        f.flags = new;
    }

    /// A branch that joins again, as a `then` without an `else`.
    pub fn mergeBranch(f: *Flow, other: *const Flow) Error!void {
        f.mergeEffects(other);
        for (0..@max(f.locals.items.len, other.locals.items.len)) |i| {
            const k: u32 = @intCast(i);
            try f.setLocal(k, both(f.local(k), other.local(k)));
        }
    }

    /// Two branches, one of which was taken. Either may be `f` itself.
    pub fn inheritEither(f: *Flow, x: *const Flow, y: *const Flow) Error!void {
        const l = x.flags;
        const r = y.flags;
        var new: Flags = .{
            .terminates = l.terminates and r.terminates,
            .returns_wrapped = l.returns_wrapped and r.returns_wrapped,
        };
        inline for (pairs) |p| {
            if (@field(l, p[0]) and @field(r, p[0])) {
                @field(new, p[0]) = true;
            } else @field(new, p[1]) = @field(l, p[0]) or @field(r, p[0]) or @field(l, p[1]) or @field(r, p[1]);
        }
        f.flags = new;
        if (l.terminates and r.terminates) return;
        for (0..@max(x.locals.items.len, y.locals.items.len)) |i| {
            const k: u32 = @intCast(i);
            try f.setLocal(k, if (l.terminates) y.local(k) else if (r.terminates) x.local(k) else both(x.local(k), y.local(k)));
        }
    }

    fn both(x: LocalFlags, y: LocalFlags) LocalFlags {
        return @bitCast(@as(u8, @bitCast(x)) & @as(u8, @bitCast(y)));
    }

    /// Whether a loop's code relied on a small local having nothing above
    /// it which, `other` says, its next round may find with something. Then
    /// that is forgotten, with the locals made since there were `count`,
    /// and the loop is to be compiled again.
    pub fn mustRepeat(f: *Flow, other: *const Flow, count: usize) bool {
        var again = false;
        for (0..@min(f.locals.items.len, other.locals.items.len)) |i| {
            if (f.target.locals.items[i].isSmall() and f.locals.items[i].wrapped and !other.locals.items[i].wrapped) {
                f.locals.items[i].wrapped = false;
                again = true;
            }
        }
        if (again) {
            f.target.locals.shrinkRetainingCapacity(count);
            if (f.locals.items.len > count) f.locals.shrinkRetainingCapacity(count);
        }
        return again;
    }

    /// Whether `x`, of small type `t`, may have bits set above it. `known`:
    /// the module's globals and functions.
    pub fn canOverflow(f: *const Flow, x: *const Expr, t: Type, known: anytype) bool {
        if (!t.isSmall()) return false;
        return switch (x.*) {
            .get => |l| !f.local(l).wrapped or t.overflowsFrom(f.target.locals.items[l]),
            .tee => |s| f.canOverflow(s.x, t, known),
            .get_global => |g| t.overflowsFrom(known.globalType(g)),
            .bin => |b| switch (b.op) {
                .i32_mul => !(is(b.x, 0) or is(b.y, 0) or
                    (is(b.x, 1) and !f.canOverflow(b.y, t, known)) or
                    (is(b.y, 1) and !f.canOverflow(b.x, t, known))),
                .i32_and => !(within(b.x, t) or within(b.y, t) or
                    !f.canOverflow(b.x, t, known) or !f.canOverflow(b.y, t, known)),
                // The upper bits are shifted out.
                .i32_shl => (constant(b.y) orelse 0) < 32 - @as(i32, t.size()),
                .i32_shr_s => f.canOverflow(b.x, t, known) and (constant(b.y) orelse 0) < 32 - @as(i32, t.size()),
                .i32_shr_u => if (t.isSigned())
                    (constant(b.y) orelse 0) <= 32 - @as(i32, t.size())
                else
                    f.canOverflow(b.x, t, known) and (constant(b.y) orelse 0) < 32 - @as(i32, t.size()),
                .i32_div_u, .i32_rem_s, .i32_rem_u => f.canOverflow(b.x, t, known) or f.canOverflow(b.y, t, known),
                else => !b.op.compares(),
            },
            .un => |u| switch (u.op) {
                .i32_eqz, .i64_eqz => false,
                // Up to 32.
                .i32_clz, .i32_ctz, .i32_popcnt => t.size() < 7,
                .i32_extend8_s => t.size() < @as(u8, if (t.isSigned()) 8 else 32),
                .i32_extend16_s => t.size() < @as(u8, if (t.isSigned()) 16 else 32),
                else => true,
            },
            .i32 => |v| switch (t) {
                .bool => v & ~@as(i32, 1) != 0,
                .i8 => v != @as(i8, @truncate(v)),
                .i16 => v != @as(i16, @truncate(v)),
                else => v & ~t.mask() != 0,
            },
            .seq => |s| f.canOverflow(s.x, t, known),
            .pick => |p| f.canOverflow(p.x, t, known) or f.canOverflow(p.y, t, known),
            .select => |s| f.canOverflow(s.x, t, known) or f.canOverflow(s.y, t, known),
            .load => |l| t.overflowsFrom(switch (l.bytes orelse 4) {
                1 => if (l.signed) .i8 else .u8,
                2 => if (l.signed) .i16 else .u16,
                else => if (l.signed) .i32 else .u32,
            }),
            .call => |c| {
                if (c.f != .func) return true;
                const g = known.sourceOf(c.f.func);
                const flow = g.flow orelse return true;
                return !flow.flags.returns_wrapped or t.overflowsFrom(g.result);
            },
            .@"unreachable" => false,
            else => true,
        };
    }

    fn constant(x: *const Expr) ?i32 {
        return if (x.* == .i32) x.i32 else null;
    }
    fn is(x: *const Expr, v: i32) bool {
        return constant(x) == v;
    }
    /// A mask that lets nothing above `t` by. As with asc, a negative one
    /// is taken for such too, though it does.
    fn within(x: *const Expr, t: Type) bool {
        const v = constant(x) orelse return false;
        return v <= t.mask();
    }
};
