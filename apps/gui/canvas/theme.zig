//! Canvas themes: how what is drawn on the canvas is lit. The document is a
//! stack of translucent layers laid on a light table; a theme is the lamp
//! under them and the pigments its emphasis is drawn in. The window's
//! chrome (title bar, rulers, panes) follows the desktop instead, and
//! exports never see any of it.
//!
//! - Light Table: a white lamp; every colour shown as it is.
//! - Black Light Table: blacklight tubes under a sheet of film, drawn on
//!   with fluorescent pens (Mnemopyx, 2026-12-24; on the canvas too,
//!   2026-12-25). Lines and letters glow, in the pen nearest their own
//!   colour (`pen`, `print`); a filled area is film, which lets a little of
//!   the light through, more the lighter it is, tinted by its colour
//!   (`film`). What is chosen, aimed or wrong glows too (`glows`); the
//!   layout's own lines are pencil, which does not.
//!
//! A theme's colours are its file in `themes/`: one for each name.

const std = @import("std");

pub const Theme = enum {
    light_table,
    black_light_table,

    pub fn label(t: Theme) []const u8 {
        return switch (t) {
            .light_table => "Light Table",
            .black_light_table => "Black Light Table",
        };
    }

    pub fn next(t: Theme) Theme {
        return all[(@as(usize, @backingInt(t)) + 1) % all.len];
    }
};

pub const all = [_]Theme{ .light_table, .black_light_table };

pub var current: Theme = .light_table;

/// An sRGB colour with 8-bit channels, as `dvui.Color` is.
fn rgb(r: u8, g: u8, b: u8) struct { r: u8, g: u8, b: u8 } {
    return .{ .r = r, .g = g, .b = b };
}

/// Film under the Black Light Table's lamp: what passes no light, and what
/// passes all it can.
const film_dark = rgb(0x0c, 0x07, 0x1c);
const film_clear = rgb(0x46, 0x38, 0x8c);
/// The white pen, and the faintest it is drawn.
const pen_white = rgb(0xf6, 0xf2, 0xff);
const pen_faint = rgb(0x52, 0x34, 0xae);
/// A picture's white, as film passes it.
const picture_white = rgb(0xb4, 0xa6, 0xf4);

/// The names a theme gives colours to: every use of colour on the canvas
/// (`canvas/colours.zig`) and in the sketch editor (`sketch/colours.zig`).
fn Names(comptime Use: type) type {
    return std.enums.EnumFieldStruct(Use, []const u8, null);
}
pub const Palette = struct {
    canvas: Names(@import("colours.zig").Use),
    sketch: Names(@import("../sketch/colours.zig").Use),
};

/// Theme `t`'s palette: its file in `themes/`.
pub fn palette(comptime t: Theme) Palette {
    return switch (t) {
        .light_table => @import("themes/light_table.zon"),
        .black_light_table => @import("themes/black_light_table.zon"),
    };
}

/// `#rrggbb` or `#rrggbbaa` as its channels.
pub fn hex(comptime s: []const u8) [4]u8 {
    if (s.len != 7 and s.len != 9 or s[0] != '#') @compileError("not a colour: " ++ s);
    var out: [4]u8 = .{ 0, 0, 0, 255 };
    for (0..(s.len - 1) / 2) |i| out[i] = std.fmt.parseInt(u8, s[1 + 2 * i ..][0..2], 16) catch @compileError("not a colour: " ++ s);
    return out;
}

/// `names`' colours as `Set`, a colour by the same names.
pub fn parsed(comptime Set: type, comptime names: anytype) Set {
    @setEvalBranchQuota(40_000);
    var out: Set = undefined;
    for (std.meta.fieldNames(Set)) |n| {
        const c = hex(@field(names, n));
        @field(out, n) = .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
    }
    return out;
}

/// Set while a sketch is drawn in its editor: there everything the
/// document colours is drawn in pens, its areas too.
pub var in_sketch = false;

/// Whether emphasis glows (a soft halo round its strokes).
pub fn glows() bool {
    return current == .black_light_table;
}

/// A document's colour as the current lamp shows an area of it (alpha
/// kept).
pub fn area(c: anytype) @TypeOf(c) {
    return switch (current) {
        .light_table => c,
        .black_light_table => if (in_sketch) pen(c) else film(c),
    };
}

/// The same of a line or a letter.
pub fn line(c: anytype) @TypeOf(c) {
    return switch (current) {
        .light_table => c,
        .black_light_table => if (in_sketch) pen(c) else print(c),
    };
}

/// What a picture's white is shown as.
pub fn picture(c: anytype) @TypeOf(c) {
    if (current == .light_table) return c;
    var out = c;
    out.r = picture_white.r;
    out.g = picture_white.g;
    out.b = picture_white.b;
    return out;
}

/// sRGB luma, 0 to 1.
fn luma(c: anytype) f32 {
    return (0.2126 * @as(f32, @floatFromInt(c.r)) + 0.7152 * @as(f32, @floatFromInt(c.g)) + 0.0722 * @as(f32, @floatFromInt(c.b))) / 255;
}

/// How much of a hue a colour has, 0 (a neutral) to 1.
fn hue(c: anytype) f32 {
    const lo: f32 = @floatFromInt(@min(c.r, c.g, c.b));
    const hi: f32 = @floatFromInt(@max(c.r, c.g, c.b));
    return std.math.clamp(((hi - lo) / @max(hi, 1) - 0.12) / 0.3, 0, 1) * std.math.clamp((hi - lo) / 40, 0, 1);
}

/// A filled area as film: from dark to clear by its lightness, tinted by
/// its hue; always dark enough for a pen's line to show on it.
pub fn film(c: anytype) @TypeOf(c) {
    const y = luma(c);
    const s = 0.6 * hue(c);
    var out = c;
    inline for (.{ "r", "g", "b" }) |f| {
        const tone: f32 = @floatFromInt(mix(@field(film_dark, f), @field(film_clear, f), y));
        const tint = 0.45 * @as(f32, @floatFromInt(@field(c, f)));
        @field(out, f) = @intFromFloat(@round(tone + (tint - tone) * s));
    }
    return out;
}

/// The fluorescent pen for a colour: its hue at full strength; a neutral
/// one white the darker it is (ink on paper is what shows; under this lamp
/// it is what glows).
pub fn pen(c: anytype) @TypeOf(c) {
    return penOf(c, luma(c));
}

/// `pen` for what is printed on something of its own colour: light on dark
/// shows as well as dark on light, and only the greys between are fainter.
pub fn print(c: anytype) @TypeOf(c) {
    return penOf(c, 0.45 * (1 - @abs(2 * luma(c) - 1)));
}

fn penOf(c: anytype, faint: f32) @TypeOf(c) {
    const lo: f32 = @floatFromInt(@min(c.r, c.g, c.b));
    const hi: f32 = @floatFromInt(@max(c.r, c.g, c.b));
    const s = hue(c);
    var out = c;
    inline for (.{ "r", "g", "b" }) |f| {
        const vivid: f32 = if (hi > lo) 48 + (@as(f32, @floatFromInt(@field(c, f))) - lo) / (hi - lo) * 207 else 0;
        const neutral: f32 = @floatFromInt(mix(@field(pen_white, f), @field(pen_faint, f), faint));
        @field(out, f) = @intFromFloat(@round(neutral + (vivid - neutral) * s));
    }
    return out;
}

fn mix(a: u8, b: u8, t: f32) u8 {
    const v = @as(f32, @floatFromInt(a)) + (@as(f32, @floatFromInt(b)) - @as(f32, @floatFromInt(a))) * t;
    return @intFromFloat(@round(std.math.clamp(v, 0, 255)));
}

test "pens: black ink glows white, red ink red; white print glows as black does" {
    const C = struct { r: u8, g: u8, b: u8, a: u8 = 255 };
    const white: C = .{ .r = 0xf6, .g = 0xf2, .b = 0xff };
    try std.testing.expectEqual(white, pen(C{ .r = 0, .g = 0, .b = 0 }));
    try std.testing.expectEqual(C{ .r = 255, .g = 48, .b = 48 }, pen(C{ .r = 160, .g = 0, .b = 0 }));
    try std.testing.expectEqual(white, print(C{ .r = 0, .g = 0, .b = 0 }));
    try std.testing.expectEqual(white, print(C{ .r = 255, .g = 255, .b = 255 }));
}

test "light table leaves colours alone; black light shows areas as film" {
    const C = struct { r: u8, g: u8, b: u8, a: u8 = 255 };
    current = .light_table;
    try std.testing.expectEqual(C{ .r = 1, .g = 2, .b = 3 }, area(C{ .r = 1, .g = 2, .b = 3 }));
    current = .black_light_table;
    defer current = .light_table;
    try std.testing.expectEqual(C{ .r = film_clear.r, .g = film_clear.g, .b = film_clear.b, .a = 100 }, area(C{ .r = 255, .g = 255, .b = 255, .a = 100 }));
    try std.testing.expectEqual(C{ .r = film_dark.r, .g = film_dark.g, .b = film_dark.b }, area(C{ .r = 0, .g = 0, .b = 0 }));
}
