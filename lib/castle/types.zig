//! AssemblyScript's types: its numbers, and references to the instances of
//! classes and to functions; and which goes where.
//!
//! Derived from AssemblyScript 0.28.21 (src/types.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const ir = @import("ir.zig");
const Class = @import("class.zig").Class;
const Signature = @import("class.zig").Signature;

/// What a reference is to. There is one of each, so that types are the same
/// where their numbers are.
pub const Ref = struct {
    to: union(enum) { class: *Class, signature: *Signature },
    /// As problems name it, and as names of instances have it; each also
    /// for where it may be null.
    names: Names,

    pub const Names = struct { text: []const u8, nullable: []const u8, key: []const u8, nullable_key: []const u8 };
};

/// One of the numbers, or the address of a `Ref`, its lowest bit set where
/// it may be null.
pub const Type = enum(usize) {
    /// Not said: what the expression makes of itself. For a number written
    /// without a point it is as i32.
    auto,
    void,
    bool,
    i8,
    u8,
    i16,
    u16,
    i32,
    u32,
    i64,
    u64,
    isize,
    usize,
    f32,
    f64,
    _,

    pub fn of(r: *const Ref) Type {
        return @fromBackingInt(@intFromPtr(r));
    }

    pub fn ref(t: Type) ?*const Ref {
        const n = @backingInt(t);
        if (n <= @backingInt(Type.f64)) return null;
        return @ptrFromInt(n & ~@as(usize, 1));
    }
    pub fn class(t: Type) ?*Class {
        const r = t.ref() orelse return null;
        return if (r.to == .class) r.to.class else null;
    }
    pub fn signature(t: Type) ?*Signature {
        const r = t.ref() orelse return null;
        return if (r.to == .signature) r.to.signature else null;
    }
    pub fn isReference(t: Type) bool {
        return t.ref() != null;
    }
    /// A reference that may be null.
    pub fn isNullable(t: Type) bool {
        return t.isReference() and @backingInt(t) & 1 != 0;
    }
    pub fn nullable(t: Type) Type {
        return if (t.isReference()) @fromBackingInt(@backingInt(t) | 1) else t;
    }
    pub fn nonNull(t: Type) Type {
        return if (t.isReference()) @fromBackingInt(@backingInt(t) & ~@as(usize, 1)) else t;
    }
    /// Kept by the memory manager. Functions are.
    pub fn isManaged(t: Type) bool {
        const r = t.ref() orelse return false;
        return switch (r.to) {
            .class => |c| !c.unmanaged(),
            .signature => true,
        };
    }
    pub fn isUnmanaged(t: Type) bool {
        return if (t.class()) |c| c.unmanaged() else false;
    }

    /// The type a name of asc's own stands for.
    pub fn named(name: []const u8) ?Type {
        if (std.mem.eql(u8, name, "auto")) return null;
        if (std.mem.eql(u8, name, "number")) return .f64;
        if (std.mem.eql(u8, name, "boolean")) return .bool;
        return std.meta.stringToEnum(Type, name);
    }

    pub fn text(t: Type) []const u8 {
        if (t.ref()) |r| return if (t.isNullable()) r.names.nullable else r.names.text;
        return if (t == .auto) "auto" else @tagName(t);
    }
    /// As in the name of what was made for it.
    pub fn key(t: Type) []const u8 {
        if (t.ref()) |r| return if (t.isNullable()) r.names.nullable_key else r.names.key;
        return t.text();
    }

    /// What holds it in Wasm.
    pub fn val(t: Type) ir.Val {
        return switch (t) {
            .i64, .u64 => .i64,
            .f32 => .f32,
            .f64 => .f64,
            else => .i32,
        };
    }

    /// In bits.
    pub fn size(t: Type) u8 {
        return switch (t) {
            .void => 0,
            .bool => 1,
            .i8, .u8 => 8,
            .i16, .u16 => 16,
            .i64, .u64, .f64 => 64,
            else => 32,
        };
    }
    pub fn bytes(t: Type) u8 {
        return (t.size() + 7) / 8;
    }

    pub fn isFloat(t: Type) bool {
        return t == .f32 or t == .f64;
    }
    /// A number without a fraction, not a reference.
    pub fn isInteger(t: Type) bool {
        return t.isWhole() and !t.isReference();
    }
    /// A number without a fraction, or a reference.
    pub fn isWhole(t: Type) bool {
        return t != .void and !t.isFloat();
    }
    pub fn isNumber(t: Type) bool {
        return t != .void and !t.isReference();
    }
    pub fn isSigned(t: Type) bool {
        return switch (t) {
            .auto, .i8, .i16, .i32, .i64, .isize, .f32, .f64 => true,
            else => false,
        };
    }
    /// An integer smaller than the i32 that holds it, whose upper bits may
    /// be anything until they are needed (`Flow.canOverflow`).
    pub fn isSmall(t: Type) bool {
        return t.isInteger() and t.size() < 32;
    }

    /// The same, whatever they are called: `auto` is as i32.
    pub fn sameKind(a: Type, b: Type) bool {
        return a.basic() == b.basic();
    }
    fn basic(t: Type) Type {
        return if (t == .auto) .i32 else if (t.isReference()) .usize else t;
    }
    pub fn eql(a: Type, b: Type) bool {
        if (a.isReference() or b.isReference()) return a == b;
        return a.sameKind(b);
    }

    /// What a bitwise operation is asked for where `t` is wanted.
    pub fn integer(t: Type) Type {
        return switch (t) {
            .bool, .f32, .void => .i32,
            .f64 => .i64,
            else => if (t.isReference()) .usize else t,
        };
    }
    pub fn exceptVoid(t: Type) Type {
        return if (t == .void) .auto else t;
    }

    /// A value of this type may stand where `to` is wanted, no cast needed.
    /// A small integer may lose its sign, unless `signs` matter.
    pub fn assignable(t: Type, to: Type, signs: bool) bool {
        if (t.isReference()) {
            if (!to.isReference() or (t.isNullable() and !to.isNullable())) return false;
            if (t.class()) |c| if (to.class()) |d| return c.assignable(d);
            if (t.signature()) |c| if (to.signature()) |d| return c.assignable(d, false);
            return false;
        }
        if (to.isReference()) return false;
        if (t.isInteger()) {
            if (to.isInteger()) return (!signs or t == .bool or t.isSigned() == to.isSigned()) and t.size() <= to.size();
            // As many bits as its fraction has.
            if (to == .f32) return t.size() <= 23;
            if (to == .f64) return t.size() <= 52;
        } else if (t.isFloat()) return to.isFloat() and t.size() <= to.size();
        return false;
    }

    /// The same, without conversion.
    pub fn strictlyAssignable(t: Type, to: Type) bool {
        if (t.isReference()) return t.assignable(to, false);
        if (to.isReference()) return false;
        if (t.isInteger()) return to.isInteger() and to.size() == t.size();
        return t.sameKind(to);
    }

    /// The same bits may be taken for the other.
    pub fn changeable(t: Type, to: Type) bool {
        if (t.isWhole() and to.isWhole()) return t.size() == to.size() and (t.size() >= 32 or t.isSigned() == to.isSigned());
        return t.sameKind(to);
    }

    /// Its class or one below it may stand where `to` is wanted.
    pub fn below(t: Type, to: Type) bool {
        const c = t.class() orelse return false;
        return c.anyBelowAssignable(to.class() orelse return false);
    }

    pub fn canExtendOrImplement(t: Type, base: Type) bool {
        return t.class() != null and base.class() != null and t.isManaged() == base.isManaged();
    }

    /// The one of two operands' types that takes both. `want`: what is
    /// wanted of them.
    pub fn common(a: Type, b: Type, want: Type, signs: bool) ?Type {
        if (a.isReference() != b.isReference()) return null;
        if (a.isReference()) {
            if (want != .void and a.assignable(want, false) and b.assignable(want, false)) return want;
            if (a.class()) |c| if (b.class()) |d| if (Class.leastUpperBound(c, d)) |l|
                return if (a.isNullable() or b.isNullable()) l.asType().nullable() else l.asType();
        }
        if (b.assignable(a, signs)) return a;
        if (a.assignable(b, signs)) return b;
        return null;
    }

    /// Whether a value of type `from` with nothing above it may have
    /// something above this small type.
    pub fn overflowsFrom(t: Type, from: Type) bool {
        return t.isSmall() and (!from.isInteger() or from.size() > t.size() or from.isSigned() != t.isSigned());
    }

    /// Of a small type: the largest value both it and an i32 without other
    /// bits hold.
    pub fn mask(t: Type) i32 {
        const bits = t.size() - @intFromBool(t.isSigned());
        return @intCast((@as(u32, 1) << @intCast(bits)) - 1);
    }
};
