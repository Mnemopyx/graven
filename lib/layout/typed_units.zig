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

/// What a number typed over a value makes it.
pub const Typed = struct {
    v: f64,
    /// The unit typed, else the value's own; null for a plain number.
    unit: ?Unit,
};

/// Reads what was typed where a number is asked for: the one reader for
/// every field, dimension and values box, so the same text means the same
/// everywhere. `now` is the value it replaces, in `unit` (null: a plain
/// number, a count; or no value yet, for `now`).
///
/// - "12", "12,5": that number, in `unit`; "12pt", "1.5 in": in that unit,
///   which must measure what `unit` does.
/// - "+2", "+2pt": added to the value; "-2" is taken from it where nothing
///   negative is allowed (`negative` false), else is a negative number.
/// - "120%": that share of the value; "+10%", "-10%": that much more or
///   less of it. (Of a value in percent, % is its unit.)
///
/// What is worked out from the value keeps its unit. Null: not one of
/// these.
pub fn read(text: []const u8, now: ?f64, unit: ?Unit, negative: bool) ?Typed {
    var buf: [64]u8 = undefined;
    var t = std.mem.trim(u8, text, " \t");
    if (t.len == 0 or t.len > buf.len) return null;
    // A comma for the decimal point.
    if (std.mem.indexOfScalar(u8, t, '.') == null and std.mem.count(u8, t, ",") == 1) {
        @memcpy(buf[0..t.len], t);
        std.mem.replaceScalar(u8, buf[0..t.len], ',', '.');
        t = buf[0..t.len];
    }
    const own_percent = unit == percent;
    if (t[t.len - 1] == '%') {
        t = std.mem.trimEnd(u8, t[0 .. t.len - 1], " ");
        if (t.len == 0) return null;
        if (!own_percent) {
            const share = (number(t) orelse return null) / 100;
            const was = now orelse return null;
            const more = t[0] == '+' or t[0] == '-';
            return .{ .v = if (more) was * (1 + share) else was * share, .unit = unit };
        }
    }
    const relative = t[0] == '+' or (t[0] == '-' and !negative);
    const q: Typed = if (number(t)) |v| .{ .v = v, .unit = unit } else blk: {
        const x = gu.Quantity.parse(t, unit orelse return null) catch return null;
        if (!std.math.isFinite(x.v)) return null;
        // (It measures the same.)
        _ = x.in(unit.?) catch return null;
        break :blk .{ .v = x.v, .unit = x.unit };
    };
    if (!relative) return q;
    const was = now orelse return null;
    const by = if (q.unit == unit) q.v else gu.Quantity.of(q.v, q.unit.?).in(unit.?) catch return null;
    return .{ .v = was + by, .unit = unit };
}

/// A plain number, finite, written with digits.
fn number(t: []const u8) ?f64 {
    for (t) |c| if (!std.ascii.isDigit(c) and std.mem.indexOfScalar(u8, "+-.eE", c) == null) return null;
    const v = std.fmt.parseFloat(f64, t) catch return null;
    return if (std.math.isFinite(v)) v else null;
}

test "read: the same text means the same wherever a number is typed" {
    const t = std.testing;
    const Case = struct { []const u8, ?f64, ?Unit, bool, ?f64, ?Unit };
    for ([_]Case{
        .{ "12", 10, mm, true, 12, mm },
        .{ " 12,5 ", 10, mm, true, 12.5, mm },
        .{ "1 in", 10, mm, true, 1, inch },
        .{ "+2", 10, mm, true, 12, mm },
        .{ "+1in", 10, mm, true, 35.4, mm },
        .{ "-2", 10, mm, true, -2, mm },
        .{ "-2", 10, mm, false, 8, mm },
        .{ "-1in", 30, mm, false, 4.6, mm },
        .{ "50%", 10, mm, true, 5, mm },
        .{ "+10%", 10, mm, true, 11, mm },
        .{ "-10%", 10, mm, true, 9, mm },
        .{ "15%", 10, percent, false, 15, percent },
        .{ "+5%", 10, percent, false, 15, percent },
        .{ "3", 2, null, false, 3, null },
        .{ "+3", 2, null, false, 5, null },
        .{ "200%", 2, null, false, 4, null },
        .{ "3mm", 2, null, false, null, null },
        .{ "3rad", 2, mm, false, null, null },
        .{ "+3", null, mm, true, null, null },
        .{ "3", null, mm, true, 3, mm },
        .{ "", 2, mm, true, null, null },
        .{ "%", 2, mm, true, null, null },
        .{ "inf", 2, mm, true, null, null },
        .{ "3 mmm", 2, mm, true, null, null },
    }) |c| {
        const got = read(c[0], c[1], c[2], c[3]);
        errdefer std.debug.print("\"{s}\"\n", .{c[0]});
        if (c[4]) |want| {
            try t.expectApproxEqAbs(want, got.?.v, 1e-9);
            try t.expectEqual(c[5], got.?.unit);
        } else try t.expect(got == null);
    }
    try t.expectApproxEqAbs(90, gu.Quantity.of(read("π/2", 0, deg, true).?.v, read("π/2", 0, deg, true).?.unit.?).in(deg) catch 0, 1e-9);
}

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
