//! What is known at a place in a function: whether it goes on from there,
//! what its scopes hold, and what each local is known to be.
//!
//! Derived from AssemblyScript 0.28.21 (src/flow.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const Type = @import("types.zig").Type;
const program = @import("program.zig");
const Element = program.Element;
const Given = @import("class.zig").Given;
const Expr = ir.Expr;

/// The six come in pairs: always, or only down one of its branches.
pub const Flags = packed struct(u16) {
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
    /// Never null.
    returns_nonnull: bool = false,
    accesses_this: bool = false,
    may_access_this: bool = false,
    calls_super: bool = false,
    /// Of a constructor: it may return another than `this`.
    may_return_other: bool = false,
    /// `x[i]` goes without looking whether there is such an `i`.
    unchecked: bool = false,
    /// In what stands for a constructor's parameters left out.
    parameters: bool = false,
    /// Within `inline.always`.
    inlines: bool = false,

    /// Those that hold for a place, not for what has been done.
    fn place(f: Flags) Flags {
        return .{ .unchecked = f.unchecked, .parameters = f.parameters, .inlines = f.inlines };
    }
};

const pairs = .{ .{ "returns", "may_return" }, .{ "breaks", "may_break" }, .{ "continues", "may_continue" } };

pub const LocalFlags = packed struct(u8) {
    constant: bool = false,
    /// Nothing above its small type.
    wrapped: bool = false,
    initialized: bool = false,
    /// Not null, though its type says it may be.
    nonnull: bool = false,
    _: u4 = 0,
};

/// A name in a scope. One without an index is no local of Wasm's: a
/// constant whose value is known, or a variable being declared.
pub const Local = struct {
    name: []const u8,
    index: ?u32,
    type: Type,
    value: ?Expr = null,
    pending: bool = false,
    /// The function whose local it is.
    of: ?*const Target = null,
};

/// The fields of `this` that have their values.
pub const Fields = std.AutoArrayHashMapUnmanaged(*const program.Property, void);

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
    /// Null for the top of a file.
    function: ?*program.Function = null,
    /// What its type parameters stand for.
    given: *const Given = &nothing_given,
};

const nothing_given: Given = .empty;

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
    /// Where a function in another is written.
    outer: ?*Flow = null,
    flags: Flags = .{},
    break_label: ?ir.Label = null,
    continue_label: ?ir.Label = null,
    scope: std.StringHashMapUnmanaged(*Local) = .empty,
    /// By index; what is past the end is unknown.
    locals: std.ArrayList(LocalFlags) = .empty,
    /// Types named in a function.
    types: std.StringHashMapUnmanaged(*Element) = .empty,
    /// Of a constructor.
    fields: Fields = .empty,
    /// What is known besides where an expression turned out true or false.
    if_true: std.AutoHashMapUnmanaged(*const Expr, *Flow) = .empty,
    if_false: std.AutoHashMapUnmanaged(*const Expr, *Flow) = .empty,

    const Error = Allocator.Error;

    /// Which of `break` and `continue` mean something new inside.
    pub const Context = struct { breaks: bool = false, continues: bool = false };

    pub fn fork(f: *Flow, new: Context) Error!*Flow {
        const b = try f.a.create(Flow);
        b.* = .{ .a = f.a, .target = f.target, .source = f.source, .parent = f, .outer = f.outer, .flags = f.flags, .locals = try f.locals.clone(f.a), .fields = try f.fields.clone(f.a) };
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
    pub fn forkThen(f: *Flow, x: *const Expr, new: Context, known: anytype) Error!*Flow {
        const b = try f.fork(new);
        if (f.if_true.get(x)) |then| try b.inherit(then);
        try b.nonnullWhere(x, true, known);
        return b;
    }

    /// Forked where `x` turned out false.
    pub fn forkElse(f: *Flow, x: *const Expr, known: anytype) Error!*Flow {
        const b = try f.fork(.{});
        if (f.if_false.get(x)) |then| try b.inherit(then);
        try b.nonnullWhere(x, false, known);
        return b;
    }

    pub fn lookup(f: *Flow, name: []const u8) ?*Local {
        var at: ?*Flow = f;
        while (at) |flow| : (at = flow.parent) if (flow.scope.get(name)) |l| return l;
        return null;
    }

    /// One of a function around this one, which cannot be used here.
    pub fn outerLocal(f: *Flow, name: []const u8) ?*Local {
        var at = f.outer;
        while (at) |flow| : (at = flow.outer) if (flow.lookup(name)) |l| return l;
        return null;
    }

    pub fn scopedType(f: *Flow, name: []const u8) ?*Element {
        var at: ?*Flow = f;
        while (at) |flow| : (at = flow.parent) if (flow.types.get(name)) |e| return e;
        return null;
    }

    /// One named in this function, or in one around it.
    pub fn lookupType(f: *Flow, name: []const u8) ?*Element {
        if (f.scopedType(name)) |e| return e;
        var around = (f.source.function orelse return null).self.parent.?;
        // One only compiled in where it is called has no flow of its own.
        while (around.what == .body) : (around = around.parent.?)
            if (around.what.body.flow) |g| return g.lookupType(name);
        return null;
    }

    pub fn isInline(f: *const Flow) bool {
        return f.source.label != null;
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
        l.* = .{ .name = name, .index = try f.temp(t), .type = t, .of = f.target };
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
        f.flags = @bitCast(@as(u16, @bitCast(f.flags)) | @as(u16, @bitCast(o)));
        f.locals = try other.locals.clone(f.a);
        f.fields = try other.fields.clone(f.a);
    }

    /// Only what a branch may have done, where it does not come back.
    pub fn mergeEffects(f: *Flow, other: *const Flow) void {
        const t = f.flags;
        const o = other.flags;
        var new = t.place();
        new.terminates = t.terminates;
        new.returns_wrapped = t.returns_wrapped and o.returns_wrapped;
        new.returns_nonnull = t.returns_nonnull and o.returns_nonnull;
        new.calls_super = t.calls_super and o.calls_super;
        new.may_return_other = t.may_return_other or o.may_return_other;
        // As with asc, that it only may have been is forgotten.
        new.accesses_this = t.accesses_this and o.accesses_this;
        new.may_access_this = t.accesses_this != o.accesses_this;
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
        var new = f.flags.place();
        new.terminates = l.terminates and r.terminates;
        new.returns_wrapped = l.returns_wrapped and r.returns_wrapped;
        new.returns_nonnull = l.returns_nonnull and r.returns_nonnull;
        new.calls_super = l.calls_super and r.calls_super;
        new.may_return_other = l.may_return_other or r.may_return_other;
        new.accesses_this = l.accesses_this and r.accesses_this;
        new.may_access_this = !new.accesses_this and (l.accesses_this or r.accesses_this or l.may_access_this or r.may_access_this);
        inline for (pairs) |p| {
            if (@field(l, p[0]) and @field(r, p[0])) {
                @field(new, p[0]) = true;
            } else @field(new, p[1]) = @field(l, p[0]) or @field(r, p[0]) or @field(l, p[1]) or @field(r, p[1]);
        }
        f.flags = new;
        var fields: Fields = .empty;
        for (x.fields.keys()) |k| if (y.fields.contains(k)) try fields.put(f.a, k, {});
        f.fields = fields;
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
    /// it, or on one not being null, which, `other` says, its next round
    /// may find otherwise. Then
    /// that is forgotten, with the locals made since there were `count`,
    /// and the loop is to be compiled again.
    pub fn mustRepeat(f: *Flow, other: *const Flow, count: usize) bool {
        var again = false;
        for (0..@min(f.locals.items.len, other.locals.items.len)) |i| {
            const t = f.target.locals.items[i];
            const l = &f.locals.items[i];
            const o = other.locals.items[i];
            if (t.isSmall() and l.wrapped and !o.wrapped) {
                l.wrapped = false;
                again = true;
            }
            if (t.isNullable() and l.nonnull and !o.nonnull) {
                l.nonnull = false;
                again = true;
            }
        }
        if (again) {
            f.target.locals.shrinkRetainingCapacity(count);
            if (f.locals.items.len > count) f.locals.shrinkRetainingCapacity(count);
        }
        return again;
    }

    /// Whether `x`, of type `t`, is known not to be null.
    pub fn isNonnull(f: *const Flow, x: *const Expr, t: Type) bool {
        if (!t.isNullable()) return true;
        const l = switch (x.*) {
            .get => |l| l,
            .tee => |s| s.local,
            else => return false,
        };
        return !f.target.locals.items[l].isNullable() or f.local(l).nonnull;
    }

    fn setNonnull(f: *Flow, l: u32) Error!void {
        var flags = f.local(l);
        flags.nonnull = true;
        try f.setLocal(l, flags);
    }

    /// Marks the locals that cannot be null where `x` turned out so.
    fn nonnullWhere(f: *Flow, x: *const Expr, yes: bool, known: anytype) Error!void {
        const Same = enum { eq, ne, not };
        var same: Same = undefined;
        var a: *const Expr = undefined;
        var b: *const Expr = undefined;
        switch (x.*) {
            .tee => |s| {
                if (!yes) return;
                try f.setNonnull(s.local);
                return f.nonnullWhere(s.x, true, known);
            },
            .get => |l| return if (yes) f.setNonnull(l),
            .hold => |y| return f.nonnullWhere(y, yes, known),
            .pick => |p| {
                if (yes and isZero(p.y)) {
                    try f.nonnullWhere(p.c, true, known);
                    try f.nonnullWhere(p.x, true, known);
                } else if (!yes and isNotZero(p.x)) {
                    try f.nonnullWhere(p.c, false, known);
                    try f.nonnullWhere(p.y, false, known);
                }
                return;
            },
            .un => |u| {
                if (u.op == .i32_eqz or u.op == .i64_eqz) try f.nonnullWhere(u.x, !yes, known);
                return;
            },
            .bin => |v| {
                same = switch (v.op) {
                    .i32_eq, .i64_eq => .eq,
                    .i32_ne, .i64_ne => .ne,
                    else => return,
                };
                a = v.x;
                b = v.y;
            },
            .call => |c| {
                if (c.f != .func) return;
                same = switch (known.comparing(c.f.func) orelse return) {
                    .eq => .eq,
                    .ne => .ne,
                    .not => return f.nonnullWhere(c.args[0], !yes, known),
                };
                a = c.args[0];
                b = c.args[1];
            },
            else => return,
        }
        const zero = (same == .ne) == yes;
        if (if (zero) isZero(a) else isNotZero(a)) {
            try f.nonnullWhere(b, true, known);
        } else if (if (zero) isZero(b) else isNotZero(b)) try f.nonnullWhere(a, true, known);
    }

    fn isZero(x: *const Expr) bool {
        return switch (x.*) {
            inline .i32, .i64, .f32, .f64 => |v| v == 0,
            else => false,
        };
    }
    fn isNotZero(x: *const Expr) bool {
        return switch (x.*) {
            .i32, .i64, .f32, .f64 => !isZero(x),
            else => false,
        };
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
                // As with asc, one the compiler made is taken not to.
                const g = known.sourceOf(c.f.func) orelse return false;
                const flow = g.flow orelse return true;
                return !flow.flags.returns_wrapped or t.overflowsFrom(g.signature.result);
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
