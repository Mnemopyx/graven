//! AssemblyScript's types, so far its numbers, and which goes where.
//!
//! Derived from AssemblyScript 0.28.21 (src/types.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.
//!
//! DRAFT (2026-12-24): not compiled or tested yet, and nothing imports it.

const std = @import("std");
const ir = @import("ir.zig");

pub const Type = enum {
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

    /// The type a name of asc's own stands for.
    pub fn named(name: []const u8) ?Type {
        if (std.mem.eql(u8, name, "auto")) return null;
        if (std.mem.eql(u8, name, "number")) return .f64;
        if (std.mem.eql(u8, name, "boolean")) return .bool;
        return std.meta.stringToEnum(Type, name);
    }

    pub fn text(t: Type) []const u8 {
        return if (t == .auto) "i32" else @tagName(t);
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
            .auto, .i32, .u32, .isize, .usize, .f32 => 32,
            .i64, .u64, .f64 => 64,
        };
    }

    pub fn isFloat(t: Type) bool {
        return t == .f32 or t == .f64;
    }
    pub fn isInteger(t: Type) bool {
        return t != .void and !t.isFloat();
    }
    pub fn isNumber(t: Type) bool {
        return t != .void;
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
        return if (t == .auto) .i32 else t;
    }

    /// What a bitwise operation is asked for where `t` is wanted.
    pub fn integer(t: Type) Type {
        return switch (t) {
            .bool, .f32, .void => .i32,
            .f64 => .i64,
            else => t,
        };
    }
    pub fn exceptVoid(t: Type) Type {
        return if (t == .void) .auto else t;
    }

    /// A value of this type may stand where `to` is wanted, no cast needed.
    /// A small integer may lose its sign, unless `signs` matter.
    pub fn assignable(t: Type, to: Type, signs: bool) bool {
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
        if (t.isInteger()) return to.isInteger() and to.size() == t.size();
        return t.sameKind(to);
    }

    /// The one of two operands' types that takes both.
    pub fn common(a: Type, b: Type, signs: bool) ?Type {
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
