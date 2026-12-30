//! Colours (`graven_colour`): sRGB colours, colour values as written, and colour names matched loosely (the owner,
//! 2026-11-29: blueprint "Named colours for ink and fills").
//!
//! A colour is written in CSS Color 4 notation, one documented syntax for
//! both of Graven's colour spaces: `#rgb`, `#rrggbb` and `rgb(r g b)` are
//! sRGB, uncorrected (additive: screen colour); `lab(L a b)` is CIELAB
//! under D50, as CSS defines it (subtractive: a made colour). A colour
//! carries no alpha. Names are compared ignoring case, spaces, hyphens and
//! underscores, so "Steel Blue" finds `steelblue`.

const std = @import("std");

/// Perceptual contrast (APCA) of text on a solid ground, and a review log.
pub const contrast = @import("contrast.zig");

/// How well a thing drawn can be seen, from its pixels.
pub const visibility = @import("visibility.zig");

/// The CSS named colours (`data/`), as a table: name, value.
pub const css_named_csv = @embedFile("data/css-named-colours.csv");

/// sRGB, with straight (not premultiplied) alpha.
pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    /// From "#rrggbb".
    pub fn hex(comptime s: []const u8) Color {
        const v: u24 = comptime blk: {
            if (s.len != 7 or s[0] != '#') @compileError("expected #rrggbb");
            break :blk std.fmt.parseInt(u24, s[1..], 16) catch @compileError("expected #rrggbb");
        };
        return .{ .r = @truncate(v >> 16), .g = @truncate(v >> 8), .b = @truncate(v) };
    }

    /// From "#rrggbb" (or "rrggbb") typed at run time; null when it is not
    /// one.
    pub fn parse(text: []const u8) ?Color {
        const t = std.mem.trimStart(u8, std.mem.trim(u8, text, " "), "#");
        if (t.len != 6) return null;
        const v = std.fmt.parseInt(u24, t, 16) catch return null;
        return .{ .r = @truncate(v >> 16), .g = @truncate(v >> 8), .b = @truncate(v) };
    }

    /// "#rrggbb" (alpha is not written).
    pub fn format(c: Color, buf: *[7]u8) []const u8 {
        return std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b }) catch unreachable;
    }

    /// The colour `t` of the way from `a` to `b`, t in 0..1.
    pub fn mix(a: Color, b: Color, t: f64) Color {
        const k = std.math.clamp(t, 0, 1);
        const f = struct {
            fn ch(x: u8, y: u8, u: f64) u8 {
                return @intFromFloat(@round(@as(f64, @floatFromInt(x)) * (1 - u) + @as(f64, @floatFromInt(y)) * u));
            }
        }.ch;
        return .{ .r = f(a.r, b.r, k), .g = f(a.g, b.g, k), .b = f(a.b, b.b, k), .a = f(a.a, b.a, k) };
    }
};

pub const Lab = struct { l: f64, a: f64, b: f64 };

pub const Value = union(enum) {
    /// sRGB, uncorrected: shown as it is.
    srgb: Color,
    /// CIELAB under D50.
    lab: Lab,

    pub fn additive(v: Value) bool {
        return v == .srgb;
    }

    /// As written in a sheet's cell: "#rrggbb", or "lab(L a b)" to two
    /// places.
    pub fn format(v: Value, buf: []u8) []const u8 {
        return switch (v) {
            .srgb => |c| std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b }) catch "",
            .lab => |l| std.fmt.bufPrint(buf, "lab({d} {d} {d})", .{ round2(l.l), round2(l.a), round2(l.b) }) catch "",
        };
    }

    /// Its sRGB value, clipped to sRGB's gamut: a Lab colour by the CSS
    /// Color 4 conversion (Lab D50 → XYZ D50 → Bradford → XYZ D65 → sRGB).
    /// For swatches until subtractive colours go to the screen through its
    /// profile.
    pub fn toSrgb(v: Value) Color {
        return switch (v) {
            .srgb => |c| c,
            .lab => |l| labToSrgb(l),
        };
    }
};

fn round2(x: f64) f64 {
    const r = @round(x * 100) / 100;
    return if (r == 0) 0 else r; // no "-0"
}

/// The colour `text` writes (`parse`), or a CSS colour name's (from the
/// built-in catalogue's list), or null.
pub fn parseNamed(text: []const u8) ?Value {
    if (parse(text)) |v| return v;
    const t = std.mem.trim(u8, text, " \t");
    if (t.len == 0) return null;
    var lines = std.mem.tokenizeAny(u8, css_named_csv, "\r\n");
    while (lines.next()) |line| {
        const comma = std.mem.indexOfScalar(u8, line, ',') orelse continue;
        if (sameName(line[0..comma], t)) return parse(line[comma + 1 ..]);
    }
    return null;
}

/// The colour `text` writes, or null when it is not one.
pub fn parse(text: []const u8) ?Value {
    const t = std.mem.trim(u8, text, " \t");
    if (t.len == 0) return null;
    if (t[0] == '#') return hex(t[1..]);
    if (func(t, "rgb")) |args| {
        var v: [3]f64 = undefined;
        if (!numbers(args, &v)) return null;
        var c: [3]u8 = undefined;
        for (args_pct(args), 0..) |pct, i| {
            const x = if (pct) v[i] * 2.55 else v[i];
            if (!(x >= 0 and x <= 255)) return null;
            c[i] = @intFromFloat(@round(x));
        }
        return .{ .srgb = .{ .r = c[0], .g = c[1], .b = c[2] } };
    }
    if (func(t, "lab")) |args| {
        var v: [3]f64 = undefined;
        if (!numbers(args, &v)) return null;
        if (!(v[0] >= 0 and v[0] <= 100)) return null; // L, a percentage or not: 100 % is 100
        return .{ .lab = .{ .l = v[0], .a = v[1], .b = v[2] } };
    }
    return null;
}

fn hex(h: []const u8) ?Value {
    var c: [3]u8 = undefined;
    switch (h.len) {
        3 => for (0..3) |i| {
            const d = std.fmt.charToDigit(h[i], 16) catch return null;
            c[i] = d * 17;
        },
        6 => for (0..3) |i| {
            c[i] = std.fmt.parseInt(u8, h[2 * i .. 2 * i + 2], 16) catch return null;
        },
        else => return null,
    }
    return .{ .srgb = .{ .r = c[0], .g = c[1], .b = c[2] } };
}

/// The arguments of `name(…)`, matched ignoring case, or null.
fn func(t: []const u8, name: []const u8) ?[]const u8 {
    if (t.len < name.len + 2 or !std.ascii.eqlIgnoreCase(t[0..name.len], name)) return null;
    const rest = std.mem.trimStart(u8, t[name.len..], " ");
    if (rest.len < 2 or rest[0] != '(' or rest[rest.len - 1] != ')') return null;
    return rest[1 .. rest.len - 1];
}

/// Exactly three numbers, separated by spaces or commas, each perhaps a
/// percentage (its sign dropped here; `args_pct` says which). No alpha.
fn numbers(args: []const u8, out: *[3]f64) bool {
    var it = std.mem.tokenizeAny(u8, args, " ,\t");
    var n: usize = 0;
    while (it.next()) |tok| : (n += 1) {
        if (n == 3) return false;
        const s = if (std.mem.endsWith(u8, tok, "%")) tok[0 .. tok.len - 1] else tok;
        out[n] = std.fmt.parseFloat(f64, s) catch return false;
        if (!std.math.isFinite(out[n])) return false;
    }
    return n == 3;
}

fn args_pct(args: []const u8) [3]bool {
    var r = [3]bool{ false, false, false };
    var it = std.mem.tokenizeAny(u8, args, " ,\t");
    var n: usize = 0;
    while (it.next()) |tok| : (n += 1) {
        if (n < 3) r[n] = std.mem.endsWith(u8, tok, "%");
    }
    return r;
}

/// `name` as names are compared: ASCII letters lowered, spaces, hyphens
/// and underscores left out. Into `buf`; cut at its length.
pub fn normalName(name: []const u8, buf: []u8) []const u8 {
    var n: usize = 0;
    for (name) |ch| {
        if (ch == ' ' or ch == '-' or ch == '_' or ch == '\t') continue;
        if (n == buf.len) break;
        buf[n] = std.ascii.toLower(ch);
        n += 1;
    }
    return buf[0..n];
}

/// Whether `a` and `b` name the same colour.
pub fn sameName(a: []const u8, b: []const u8) bool {
    var ba: [128]u8 = undefined;
    var bb: [128]u8 = undefined;
    const na = normalName(a, &ba);
    return na.len > 0 and std.mem.eql(u8, na, normalName(b, &bb));
}

/// Lab to XYZ under D50 (CSS Color 4's white: 0.3457/0.3585): what a
/// screen's ICC profile takes.
pub fn labToXyz(l: Lab) [3]f64 {
    const wd50 = [3]f64{ 0.3457 / 0.3585, 1.0, (1.0 - 0.3457 - 0.3585) / 0.3585 };
    const k: f64 = 24389.0 / 27.0;
    const e: f64 = 216.0 / 24389.0;
    const fy = (l.l + 16) / 116;
    const fx = l.a / 500 + fy;
    const fz = fy - l.b / 200;
    const xyz50 = [3]f64{
        wd50[0] * (if (fx * fx * fx > e) fx * fx * fx else (116 * fx - 16) / k),
        wd50[1] * (if (l.l > k * e) fy * fy * fy else l.l / k),
        wd50[2] * (if (fz * fz * fz > e) fz * fz * fz else (116 * fz - 16) / k),
    };
    return xyz50;
}

fn labToSrgb(l: Lab) Color {
    const xyz50 = labToXyz(l);
    // Bradford D50 → D65, then XYZ → linear sRGB (CSS Color 4's matrices).
    const d50_to_d65 = [3][3]f64{
        .{ 0.955473421488075, -0.02309845494876471, 0.06325924320057072 },
        .{ -0.0283697093338637, 1.0099953980813041, 0.021041441191917323 },
        .{ 0.012314014864481998, -0.020507649298898964, 1.330365926242124 },
    };
    const to_srgb = [3][3]f64{
        .{ 3.2409699419045226, -1.537383177570094, -0.4986107602930034 },
        .{ -0.9692436362808796, 1.8759675015077202, 0.04155505740717559 },
        .{ 0.05563007969699366, -0.20397695888897652, 1.0569715142428786 },
    };
    const xyz65 = mul(d50_to_d65, xyz50);
    const lin = mul(to_srgb, xyz65);
    var c: [3]u8 = undefined;
    for (lin, 0..) |v, i| {
        const x = std.math.clamp(v, 0, 1);
        const g = if (x <= 0.0031308) 12.92 * x else 1.055 * std.math.pow(f64, x, 1.0 / 2.4) - 0.055;
        c[i] = @intFromFloat(@round(g * 255));
    }
    return .{ .r = c[0], .g = c[1], .b = c[2] };
}

fn mul(m: [3][3]f64, v: [3]f64) [3]f64 {
    var r: [3]f64 = undefined;
    for (0..3) |i| r[i] = m[i][0] * v[0] + m[i][1] * v[1] + m[i][2] * v[2];
    return r;
}

const testing = std.testing;

test {
    _ = contrast;
    _ = visibility;
}

test "CSS colour text: hex, rgb() and lab(); no alpha, nothing else" {
    try testing.expectEqual(Color{ .r = 0x46, .g = 0x82, .b = 0xb4 }, parse("#4682b4").?.srgb);
    try testing.expectEqual(Color{ .r = 0xff, .g = 0x00, .b = 0x99 }, parse(" #f09 ").?.srgb);
    try testing.expectEqual(Color{ .r = 70, .g = 130, .b = 180 }, parse("rgb(70, 130, 180)").?.srgb);
    try testing.expectEqual(Color{ .r = 255, .g = 128, .b = 0 }, parse("RGB(100% 50.2% 0%)").?.srgb);
    const l = parse("lab(51.99 -8.36 -32.83)").?.lab;
    try testing.expectApproxEqAbs(@as(f64, -8.36), l.a, 1e-9);
    for ([_][]const u8{ "", "#12", "#gggggg", "rgb(1 2)", "rgb(1 2 3 / 0.5)", "rgb(300 0 0)", "lab(120 0 0)", "steelblue", "hsl(0 0% 0%)" }) |bad|
        try testing.expect(parse(bad) == null);
    var buf: [40]u8 = undefined;
    try testing.expectEqualStrings("#4682b4", parse("rgb(70 130 180)").?.format(&buf));
    try testing.expectEqualStrings("lab(51.99 -8.36 -32.83)", parse("lab(51.99 -8.36 -32.83)").?.format(&buf));
}

test "Lab to sRGB: steelblue's Lab comes back as #4682b4; white and black exact" {
    try testing.expectEqual(Color{ .r = 0x46, .g = 0x82, .b = 0xb4 }, parse("lab(51.99 -8.36 -32.83)").?.toSrgb());
    try testing.expectEqual(Color{ .r = 255, .g = 255, .b = 255 }, parse("lab(100 0 0)").?.toSrgb());
    try testing.expectEqual(Color{ .r = 0, .g = 0, .b = 0 }, parse("lab(0 0 0)").?.toSrgb());
}

test "names match ignoring case, spaces, hyphens and underscores" {
    try testing.expect(sameName("Steel Blue", "steelblue"));
    try testing.expect(sameName("rebecca-purple", "RebeccaPurple"));
    try testing.expect(!sameName("steelblue", "lightsteelblue"));
    try testing.expect(!sameName("", " "));
}
