//! Classes and interfaces as made for given type arguments, and what
//! functions take and give: what references refer to.
//!
//! Derived from AssemblyScript 0.28.21 (src/program.ts, src/types.ts),
//! Apache-2.0: see ../assemblyscript/LICENSE-asc.txt and
//! ../assemblyscript/NOTICE.md.

const std = @import("std");
const as = @import("graven_assemblyscript");
const program = @import("program.zig");
const types = @import("types.zig");
const Type = types.Type;
const Element = program.Element;
const Function = program.Function;

/// What type parameters stand for, by name.
pub const Given = std.StringArrayHashMapUnmanaged(Type);

/// What `@operator` may be given: how it is written.
pub const Operator = enum {
    @"[]",
    @"[]=",
    @"{}",
    @"{}=",
    @"+",
    @"-",
    @"*",
    @"/",
    @"%",
    @"**",
    @"&",
    @"|",
    @"^",
    @"==",
    @"!=",
    @">",
    @">=",
    @"<",
    @"<=",
    @"<<",
    @">>",
    @">>>",
    prefix_plus,
    prefix_minus,
    prefix_not,
    prefix_complement,
    prefix_increment,
    prefix_decrement,
    postfix_increment,
    postfix_decrement,

    pub fn binary(op: as.Kind) ?Operator {
        return switch (op) {
            .@"+", .@"+=" => .@"+",
            .@"-", .@"-=" => .@"-",
            .@"*", .@"*=" => .@"*",
            .@"/", .@"/=" => .@"/",
            .@"%", .@"%=" => .@"%",
            .@"**", .@"**=" => .@"**",
            .@"&", .@"&=" => .@"&",
            .@"|", .@"|=" => .@"|",
            .@"^", .@"^=" => .@"^",
            .@"<<", .@"<<=" => .@"<<",
            .@">>", .@">>=" => .@">>",
            .@">>>", .@">>>=" => .@">>>",
            .@"==", .@"===" => .@"==",
            .@"!=", .@"!==" => .@"!=",
            .@">" => .@">",
            .@">=" => .@">=",
            .@"<" => .@"<",
            .@"<=" => .@"<=",
            else => null,
        };
    }

    pub fn prefix(op: as.Kind) ?Operator {
        return switch (op) {
            .@"+" => .prefix_plus,
            .@"-" => .prefix_minus,
            .@"!" => .prefix_not,
            .@"~" => .prefix_complement,
            .@"++" => .prefix_increment,
            .@"--" => .prefix_decrement,
            else => null,
        };
    }

    pub fn postfix(op: as.Kind) ?Operator {
        return switch (op) {
            .@"++" => .postfix_increment,
            .@"--" => .postfix_decrement,
            else => null,
        };
    }

    pub const Decorated = enum { binary, prefix, postfix };

    /// By the text a decorator has.
    pub fn of(kind: Decorated, text: []const u8) ?Operator {
        switch (kind) {
            .binary => {
                const op = std.meta.stringToEnum(Operator, text) orelse return null;
                return if (@backingInt(op) < @backingInt(Operator.prefix_plus)) op else null;
            },
            .prefix, .postfix => {
                const op: as.Kind = std.meta.stringToEnum(as.Kind, text) orelse return null;
                return if (kind == .prefix) prefix(op) else postfix(op);
            },
        }
    }
};

pub const Classes = std.AutoArrayHashMapUnmanaged(*Class, void);

pub const Class = struct {
    /// Its members, those it inherits among them, each bound to it or to
    /// the class it comes from.
    self: Element,
    prototype: *Element,
    ref: types.Ref,
    /// Its own type arguments, and with those of what it extends.
    arguments: ?[]const Type,
    given: Given = .empty,
    base: ?*Class = null,
    interfaces: Classes = .empty,
    extenders: Classes = .empty,
    implementers: Classes = .empty,
    /// How many bytes its fields take.
    size: u32 = 0,
    constructor: ?*Function = null,
    operators: std.AutoArrayHashMapUnmanaged(Operator, *Function) = .empty,
    /// What `x[i]` is, where it is anything.
    index: ?Type = null,
    has_index: bool = false,
    /// 0 for one that is not managed.
    id: u32 = 0,
    rtti: u32 = 0,
    /// The number, or function, whose members these are.
    wraps: ?Type = null,
    checked_fields: bool = false,
    /// Whether being laid out.
    pending: bool = true,

    pub fn asType(c: *const Class) Type {
        return .of(&c.ref);
    }
    pub fn unmanaged(c: *const Class) bool {
        return c.prototype.decorators.contains(.unmanaged);
    }
    pub fn isInterface(c: *const Class) bool {
        return c.prototype.what.class.interface;
    }

    pub fn leastUpperBound(x: *Class, y: *Class) ?*Class {
        if (x == y) return x;
        // Each step up from one looks for it in the other.
        var a = x;
        var b = y;
        while (true) {
            const up_a = a.base;
            const up_b = b.base;
            if (up_a == null and up_b == null) return null;
            if (up_a) |u| {
                if (between(y, b, u) or between(x, a, u)) return u;
                a = u;
            }
            if (up_b) |u| {
                if (between(x, a, u) or between(y, b, u)) return u;
                b = u;
            }
        }
    }
    /// Whether `c` is one of those from `from` up to `to`.
    fn between(from: *Class, to: *Class, c: *const Class) bool {
        var at: ?*Class = from;
        while (at) |k| : (at = k.base) {
            if (k == c) return true;
            if (k == to) return false;
        }
        return false;
    }

    pub fn setBase(c: *Class, a: std.mem.Allocator, base: *Class) std.mem.Allocator.Error!void {
        c.base = base;
        for (base.given.keys(), base.given.values()) |k, v| if (!c.given.contains(k)) try c.given.put(a, k, v);
        try base.extendedBy(a, c);
        for (c.extenders.keys()) |e| try base.extendedBy(a, e);
        var at: ?*Class = base;
        while (at) |b| : (at = b.base) for (b.interfaces.keys()) |i| try c.implementsToo(a, i);
    }

    fn extendedBy(c: *Class, a: std.mem.Allocator, extender: *Class) std.mem.Allocator.Error!void {
        var at: ?*Class = c;
        while (at) |b| : (at = b.base) try b.extenders.put(a, extender, {});
    }

    fn implementsToo(c: *Class, a: std.mem.Allocator, interface: *Class) std.mem.Allocator.Error!void {
        var at: ?*Class = interface;
        while (at) |i| : (at = i.base) {
            try i.implementers.put(a, c, {});
            for (c.extenders.keys()) |e| try i.implementers.put(a, e, {});
        }
    }

    pub fn addInterface(c: *Class, a: std.mem.Allocator, interface: *Class) std.mem.Allocator.Error!void {
        try c.interfaces.put(a, interface, {});
        try c.implementsToo(a, interface);
    }

    pub fn extends(c: *const Class, other: *const Class) bool {
        return other.extenders.contains(@constCast(c));
    }
    pub fn implements(c: *const Class, other: *const Class) bool {
        return other.implementers.contains(@constCast(c));
    }

    pub fn assignable(c: *const Class, to: *const Class) bool {
        if (to.isInterface()) return if (c.isInterface()) c == to or c.extends(to) else c.implements(to);
        if (c.isInterface()) return to.isObject();
        return c == to or c.extends(to);
    }
    /// `Object`, which every managed class extends.
    pub fn isObject(c: *const Class) bool {
        return c.prototype.file.library and std.mem.eql(u8, c.prototype.file.path, "~lib/object");
    }

    pub fn anyBelowAssignable(c: *const Class, to: *const Class) bool {
        const below = if (c.isInterface()) &c.implementers else &c.extenders;
        if (!to.isInterface()) return below.contains(@constCast(to));
        for (below.keys()) |b| if (b.implements(to)) return true;
        return false;
    }

    pub fn operator(c: *const Class, op: Operator, unchecked: bool) ?*Function {
        if (unchecked) switch (op) {
            .@"[]" => if (c.operator(.@"{}", false)) |f| return f,
            .@"[]=" => if (c.operator(.@"{}=", false)) |f| return f,
            else => unreachable,
        };
        var at: ?*const Class = c;
        while (at) |k| : (at = k.base) if (k.operators.get(op)) |f| return f;
        return null;
    }

    /// The type arguments of what it is or extends that is made of
    /// `prototype`.
    pub fn argumentsTo(c: *const Class, prototype: *const Element) ?[]const Type {
        var at: ?*const Class = c;
        while (at) |k| : (at = k.base) if (k.prototype == prototype) return k.arguments;
        return null;
    }

    pub fn madeOf(c: *const Class, prototype: *const Element) bool {
        var at: ?*const Class = c;
        while (at) |k| : (at = k.base) if (k.prototype == prototype) return true;
        return false;
    }

    pub fn field(c: *const Class, name: []const u8) ?*program.Property {
        const e = c.self.member(name) orelse return null;
        if (e.what != .property or e.what.property.field == null) return null;
        return e.what.property.instance;
    }
};

pub const Signature = struct {
    ref: types.Ref,
    id: u32,
    params: []const Type,
    result: Type,
    this: ?Type = null,
    /// So many must be given.
    required: usize,
    /// The last takes all that are left, as an array.
    rest: bool = false,

    pub fn asType(s: *const Signature) Type {
        return .of(&s.ref);
    }

    /// `override`: whether a method with this one may stand for one with
    /// `to` in a class below.
    pub fn assignable(s: *const Signature, to: *const Signature, override: bool) bool {
        if (s.this) |a| {
            const b = to.this orelse return false;
            if (!(if (override) a.canExtendOrImplement(b) else b.assignable(a, false))) return false;
        } else if (to.this != null) return false;
        if (s.rest != to.rest) return false;
        if (s.result != to.result and !s.result.assignable(to.result, false)) return false;
        return std.mem.eql(Type, s.params, to.params);
    }

    /// As in problems, or as in names.
    pub fn text(s: *const Signature, a: std.mem.Allocator, key: bool) std.mem.Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(a, if (key) "%28" else "(");
        if (s.this) |t| {
            try out.appendSlice(a, if (key) "this:" else "this: ");
            try out.appendSlice(a, if (key) t.key() else t.text());
        }
        for (s.params, 0..) |t, i| {
            const last = s.rest and i == s.params.len - 1;
            if (i > 0 or s.this != null) try out.appendSlice(a, if (key) "%2C" else ", ");
            if (last) try out.appendSlice(a, "...");
            try out.appendSlice(a, if (key) t.key() else t.text());
            if (i >= s.required and !last) try out.append(a, '?');
        }
        try out.appendSlice(a, if (key) "%29=>" else ") => ");
        try out.appendSlice(a, if (key) s.result.key() else s.result.text());
        return out.items;
    }
};
