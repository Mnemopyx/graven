//! Values as typed, on gom4z's units (Mnemopyx, 2026-12-20: each unit a
//! type, not a value in an enum; zparades' `Unit` enum retired from
//! Graven): what a person typed into a field that may be relative to the
//! property's reference ("+2pt", "120%"), a leading, a rule's weight, a
//! sheet column's unit. Measures that are only lengths or angles are
//! `measure.Length` / `measure.Angle`.

const std = @import("std");
const Allocator = std.mem.Allocator;
pub const gu = @import("gom4z").units;

pub const Unit = gu.Unit;
pub const mm = gu.mm;
pub const cm = gu.cm;
pub const inch = gu.inch;
pub const pt = gu.pt;
pub const pc = gu.pc;
pub const mil = gu.mil;
pub const deg = gu.deg;
pub const rad = gu.rad;
pub const percent = gu.percent;

pub const mm_per_in = 25.4;
pub const mm_per_pt = mm_per_in / 72.0;

/// What a typed value measures, for the fields that take one.
pub const Dimension = enum { length, angle };

/// A unit's dimension: null for a share (percent) or a plain number.
pub fn dimensionOf(u: Unit) ?Dimension {
    if (u.implements(.length)) return .length;
    if (u.implements(.angle)) return .angle;
    return null;
}

/// One of `u` in Graven's working units: mm for a length, degrees for an
/// angle, its factor for a share (0.01 for percent).
pub fn base(u: Unit) f64 {
    return switch (dimensionOf(u) orelse return u.def().factor) {
        .length => gu.Quantity.of(1, u).in(mm) catch 1,
        .angle => gu.Quantity.of(1, u).in(deg) catch 1,
    };
}

/// `b` (mm, degrees) in `u`.
pub fn fromBase(b: f64, u: Unit) f64 {
    return b / base(u);
}

/// The unit written `sym` (a symbol, an alias, a prefixed SI unit), if any.
pub fn bySymbol(sym: []const u8) ?Unit {
    return gu.bySymbol(sym) catch null;
}

/// The unit a field's label names after its comma ("Width, mm" → mm), if
/// one does.
pub fn ofLabel(label: []const u8) ?Unit {
    const comma = std.mem.lastIndexOfScalar(u8, label, ',') orelse return null;
    return bySymbol(std.mem.trim(u8, label[comma + 1 ..], " "));
}

/// Whether a field's label names its values in `u`, a layout's pitch
/// ("Width, u"): not a unit (Mnemopyx, 2026-12-20: scaling is code), a
/// number of pitches the field converts typed lengths into.
pub fn labelInU(label: []const u8) bool {
    const comma = std.mem.lastIndexOfScalar(u8, label, ',') orelse return false;
    return std.mem.eql(u8, std.mem.trim(u8, label[comma + 1 ..], " "), "u");
}

/// A value as typed: an amount in a unit, absolute or relative to the
/// property's reference (a sign typed in front). Saved as its number, its
/// unit's symbol and whether it is relative; older files' unit names
/// (zparades' enum: "pt", "percent", "deg") read as symbols.
pub const Quantity = struct {
    value: f64,
    unit: Unit = mm,
    /// Added to the reference: typed with a sign.
    relative: bool = false,

    pub const File = struct { value: f64 = 0, unit: []const u8 = "", relative: bool = false };
    pub fn toFile(q: Quantity, _: Allocator) Allocator.Error!File {
        return .{ .value = q.value, .unit = q.unit.symbol(), .relative = q.relative };
    }
    pub fn fromFile(f: File, _: Allocator) error{}!Quantity {
        // A unit this Graven cannot read (an old file's `u`): mm.
        return .{ .value = f.value, .unit = bySymbol(f.unit) orelse mm, .relative = f.relative };
    }

    /// Reads "12", "12pt", "+2 pt", "-1mm", "+10%", "120%", "1.5in",
    /// "45°". A bare number is in `default`. Null when it does not read
    /// as one, or its unit measures something else than `default`.
    pub fn parse(text: []const u8, default: Unit) ?Quantity {
        const t = std.mem.trim(u8, text, " \t");
        if (t.len == 0) return null;
        const relative = t[0] == '+' or t[0] == '-';
        const q = gu.Quantity.parse(t, default) catch return null;
        if (!std.math.isFinite(q.v)) return null;
        const dim = dimensionOf(q.unit);
        if (dim != null and dim != dimensionOf(default)) return null;
        if (dim == null and q.unit != percent) return null;
        return .{ .value = q.v, .unit = q.unit, .relative = relative };
    }

    /// Whether it needs the property's reference to be resolved.
    pub fn needsReference(q: Quantity) bool {
        return q.relative or dimensionOf(q.unit) == null;
    }

    /// In working units (mm, degrees), against `reference` (working
    /// units) for a relative or percent value; null when it needs one and
    /// there is none.
    pub fn resolve(q: Quantity, reference: ?f64) ?f64 {
        const amount = if (dimensionOf(q.unit) == null) (reference orelse return null) * q.value * base(q.unit) else q.value * base(q.unit);
        if (q.relative) return (reference orelse return null) + amount;
        return amount;
    }

    /// As typed: "+2pt", "12pt", "120%", "25.4mm".
    pub fn format(q: Quantity, buf: []u8) []const u8 {
        const sign: []const u8 = if (q.relative and q.value >= 0) "+" else "";
        return std.fmt.bufPrint(buf, "{s}{d}{s}", .{ sign, q.value, q.unit.symbol() }) catch "?";
    }
};

test "typed values: units, relative values and shares" {
    const t = std.testing;
    const em = 10 * mm_per_pt;
    try t.expectApproxEqAbs(12 * mm_per_pt, Quantity.parse("12pt", mm).?.resolve(null).?, 1e-12);
    try t.expectApproxEqAbs(em + 2 * mm_per_pt, Quantity.parse("+2pt", mm).?.resolve(em).?, 1e-12);
    try t.expectApproxEqAbs(em * 1.2, Quantity.parse("120%", mm).?.resolve(em).?, 1e-12);
    try t.expectApproxEqAbs(em * 1.1, Quantity.parse("+10%", mm).?.resolve(em).?, 1e-12);
    try t.expect(Quantity.parse("120%", mm).?.resolve(null) == null);
    try t.expectApproxEqAbs(25.4, Quantity.parse("1 in", mm).?.resolve(null).?, 1e-12);
    try t.expectApproxEqAbs(180, Quantity.parse("3.141592653589793rad", deg).?.resolve(null).?, 1e-9);
    try t.expect(Quantity.parse("1rad", mm) == null);
    try t.expectApproxEqAbs(0.002, Quantity.parse("2 µm", mm).?.resolve(null).?, 1e-15);
    try t.expectApproxEqAbs(5, Quantity.parse("5", mm).?.resolve(null).?, 1e-15);
    var buf: [32]u8 = undefined;
    try t.expectEqualStrings("+2pt", Quantity.parse("+2pt", mm).?.format(&buf));
    try t.expectEqualStrings("120%", Quantity.parse("120 %", mm).?.format(&buf));
    try t.expectEqual(mm, ofLabel("Width, mm").?);
    try t.expect(labelInU("Width, u"));
}
