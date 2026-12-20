//! Measurements kept in the unit they were given (gom4z's units, Mnemopyx
//! 2026-12-20): shorthands for Graven's working units, mm and degrees.

const gu = @import("gom4z").units;

pub const Length = gu.Length;
pub const Angle = gu.Angle;

/// `v` millimetres (usable in a field's default).
pub fn mm(v: f64) Length {
    return .{ .v = v, .unit = gu.mm };
}

/// `v` degrees.
pub fn deg(v: f64) Angle {
    return .{ .v = v, .unit = gu.deg };
}

/// A length in mm, what geometry works in (a `u` with no size: its number).
pub fn mmOf(l: Length) f64 {
    return l.in(gu.mm) catch l.v;
}

/// An angle in degrees.
pub fn degOf(a: Angle) f64 {
    return a.in(gu.deg) catch a.v;
}

/// Each length of `ls` in mm.
pub fn mmsOf(comptime n: usize, ls: [n]Length) [n]f64 {
    var out: [n]f64 = undefined;
    for (ls, &out) |l, *o| o.* = mmOf(l);
    return out;
}

/// `T` with its measurements as plain numbers: lengths in mm, angles in
/// degrees (arrays and optionals of them too); other fields as they are.
/// What arithmetic over a settings struct reads (`plain(x)`).
pub fn Plain(comptime T: type) type {
    const s = @typeInfo(T).@"struct";
    var types: [s.field_names.len]type = undefined;
    for (s.field_types, 0..) |ft, i| types[i] = PlainOf(ft);
    return @Struct(.auto, null, s.field_names, &types, &@splat(.{}));
}

fn PlainOf(comptime F: type) type {
    if (F == Length or F == Angle) return f64;
    return switch (@typeInfo(F)) {
        .optional => |o| if (o.child == Length or o.child == Angle) ?f64 else F,
        .array => |a| if (a.child == Length or a.child == Angle) [a.len]f64 else F,
        else => F,
    };
}

fn plainOf(v: anytype) PlainOf(@TypeOf(v)) {
    const F = @TypeOf(v);
    if (F == Length) return mmOf(v);
    if (F == Angle) return degOf(v);
    switch (@typeInfo(F)) {
        .optional => |o| if (o.child == Length or o.child == Angle) return if (v) |x| plainOf(x) else null,
        .array => |a| if (a.child == Length or a.child == Angle) {
            var out: [a.len]f64 = undefined;
            for (v, &out) |x, *o| o.* = plainOf(x);
            return out;
        },
        else => {},
    }
    return v;
}

/// `x` with its measurements as plain numbers (see `Plain`).
pub fn plain(x: anytype) Plain(@TypeOf(x)) {
    var out: Plain(@TypeOf(x)) = undefined;
    inline for (@typeInfo(@TypeOf(x)).@"struct".field_names) |n| @field(out, n) = plainOf(@field(x, n));
    return out;
}
