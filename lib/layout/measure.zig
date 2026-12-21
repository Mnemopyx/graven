//! Measurements kept in the unit they were given (gom4z's units, Mnemopyx
//! 2026-12-20): shorthands for Graven's working units, mm and degrees.

const gu = @import("gom4z").units;
const Allocator = @import("std").mem.Allocator;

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

/// The units new measurements are given (Mnemopyx 2026-12-21: Settings'
/// default units for length and angle): what the app sets from its
/// preferences; mm and degrees until it does.
pub const Fresh = struct { length: gu.Unit = gu.mm, angle: gu.Unit = gu.deg };
pub var fresh: Fresh = .{};

/// A space's own units (Mnemopyx 2026-12-21: a new canvas, frame or
/// sketch takes the default units, and its unit pop-ups start in them):
/// what its plain lengths and angles are shown in and new objects in it
/// are measured in. Null: not chosen (a space from an older file), the
/// part's units and degrees.
pub const SpaceUnits = struct {
    length: ?gu.Unit = null,
    angle: ?gu.Unit = null,

    pub const File = struct { length: []const u8 = "", angle: []const u8 = "" };
    pub fn toFile(su: SpaceUnits, _: Allocator) Allocator.Error!File {
        return .{
            .length = if (su.length) |u| u.symbol() else "",
            .angle = if (su.angle) |u| u.symbol() else "",
        };
    }
    pub fn fromFile(f: File, _: Allocator) error{}!SpaceUnits {
        return .{ .length = ofSymbol(f.length), .angle = ofSymbol(f.angle) };
    }
    fn ofSymbol(sym: []const u8) ?gu.Unit {
        if (sym.len == 0) return null;
        return gu.bySymbol(sym) catch null;
    }

    /// The default units now (Settings).
    pub fn ofFresh() SpaceUnits {
        return .{ .length = fresh.length, .angle = fresh.angle };
    }

    /// These units, `fallback`'s where none is chosen.
    pub fn orElse(su: SpaceUnits, fallback: Fresh) Fresh {
        return .{ .length = su.length orelse fallback.length, .angle = su.angle orelse fallback.angle };
    }
};

/// The measurements of new object `x` (a pointer) given in the default
/// units (`fresh`): each length still in mm and each angle still in
/// degrees, in fields, nested structs, arrays and optionals (nothing
/// behind a pointer), converted; one typed in another unit kept.
pub fn freshen(x: anytype) void {
    freshenIn(fresh, x);
}

pub fn freshenIn(f: Fresh, x: anytype) void {
    const T = @typeInfo(@TypeOf(x)).pointer.child;
    if (T == Length) {
        if (x.unit == gu.mm and f.length != gu.mm) x.* = .{ .v = x.in(f.length) catch return, .unit = f.length };
        return;
    }
    if (T == Angle) {
        if (x.unit == gu.deg and f.angle != gu.deg) x.* = .{ .v = x.in(f.angle) catch return, .unit = f.angle };
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |s| {
            // Lists and maps hold their items behind pointers: left alone.
            if (comptime @hasField(T, "items") or @hasField(T, "metadata")) return;
            inline for (s.field_names) |n| freshenIn(f, &@field(x, n));
        },
        .optional => if (x.*) |*v| freshenIn(f, v),
        .array => for (x) |*v| freshenIn(f, v),
        else => {},
    }
}

test "new measurements in the default units: mm and degrees converted, others kept" {
    const t = @import("std").testing;
    const S = struct { w: Length = mm(25.4), typed: Length = .{ .v = 2, .unit = gu.cm }, turn: Angle = deg(90), o: ?Length = mm(50.8), sides: [2]Length = .{ mm(0), mm(12.7) } };
    var s: S = .{};
    freshenIn(.{ .length = gu.inch, .angle = gu.pirad }, &s);
    try t.expectEqual(gu.inch, s.w.unit);
    try t.expectApproxEqAbs(1, s.w.v, 1e-12);
    try t.expectEqual(gu.cm, s.typed.unit);
    try t.expectApproxEqAbs(0.5, s.turn.v, 1e-12);
    try t.expectApproxEqAbs(2, s.o.?.v, 1e-12);
    try t.expectApproxEqAbs(0.5, s.sides[1].v, 1e-12);
}
