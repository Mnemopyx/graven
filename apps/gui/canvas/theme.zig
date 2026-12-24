//! Canvas themes: how what is drawn on the canvas is lit. The document is a
//! stack of translucent layers laid on a light table; a theme is the lamp
//! under them and the pigments its emphasis is drawn in. The window's
//! chrome (title bar, rulers, panes) follows the desktop instead, and
//! exports never see any of it.
//!
//! - Light Table: a white lamp; every colour shown as it is.
//! - Black Light Table: a near-UV lamp. Ordinary materials do not
//!   fluoresce, so a colour is shown by how much of the lamp it passes:
//!   its lightness on a ramp from near-black to the lamp's violet (`lit`).
//!   Paper and tile faces glow violet, ink and edges are dark against them.
//!   What is emphasised (selection, cursor, guides, construction, warnings)
//!   is drawn in fluorescent pigments, which glow (`glows`). A sketch is
//!   what you draw yourself, in fluorescent pens on dark film: its page is
//!   near black, its geometry, marks and ink glow (`pen`).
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

/// The Black Light Table's ramp: what passes no light, and the lamp itself
/// seen through clear film.
pub const uv_dark = rgb(0x08, 0x05, 0x12);
pub const uv_lamp = rgb(0x52, 0x34, 0xae);

/// The names a theme gives colours to: the canvas's emphasis, and every
/// use of colour in the sketch editor (`sketch/colours.zig`).
pub const CanvasNames = struct {
    /// The selection, the flow cursor, shapes being drawn.
    select: []const u8,
    /// Guides and names: annotation that is not content.
    guide: []const u8,
    construction: []const u8,
    /// What fails a check.
    overflow: []const u8,
    /// The ground of a tile missing a glyph.
    missing: []const u8,
};
pub const SketchNames = std.enums.EnumFieldStruct(@import("../sketch/colours.zig").Use, []const u8, null);
pub const Palette = struct { canvas: CanvasNames, sketch: SketchNames };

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

/// Set while a sketch is drawn in its editor: there what the document
/// colours is drawn in pens, not lit from under.
pub var in_sketch = false;

/// Whether emphasis glows (a soft halo round its strokes).
pub fn glows() bool {
    return current == .black_light_table;
}

/// A document colour as the current lamp shows it (alpha kept).
pub fn lit(c: anytype) @TypeOf(c) {
    return switch (current) {
        .light_table => c,
        .black_light_table => if (in_sketch) pen(c) else uv(c),
    };
}

/// Under near-UV: the colour's lightness (sRGB luma) on the dark-to-lamp
/// ramp, slightly eased so mid greys keep apart.
pub fn uv(c: anytype) @TypeOf(c) {
    const r: f32 = @floatFromInt(c.r);
    const g: f32 = @floatFromInt(c.g);
    const b: f32 = @floatFromInt(c.b);
    const y = std.math.clamp((0.2126 * r + 0.7152 * g + 0.0722 * b) / 255, 0, 1);
    const t = std.math.pow(f32, y, 1.15);
    var out = c;
    out.r = mix(uv_dark.r, uv_lamp.r, t);
    out.g = mix(uv_dark.g, uv_lamp.g, t);
    out.b = mix(uv_dark.b, uv_lamp.b, t);
    return out;
}

/// The fluorescent pen for a colour: its hue at full strength; a neutral
/// one white the darker it is (ink on paper is what shows; under this lamp
/// it is what glows).
pub fn pen(c: anytype) @TypeOf(c) {
    const lo: f32 = @floatFromInt(@min(c.r, c.g, c.b));
    const hi: f32 = @floatFromInt(@max(c.r, c.g, c.b));
    const luma = (0.2126 * @as(f32, @floatFromInt(c.r)) + 0.7152 * @as(f32, @floatFromInt(c.g)) + 0.0722 * @as(f32, @floatFromInt(c.b))) / 255;
    const s = std.math.clamp(((hi - lo) / @max(hi, 1) - 0.12) / 0.3, 0, 1) * std.math.clamp((hi - lo) / 40, 0, 1);
    var out = c;
    inline for (.{ "r", "g", "b" }, .{ rgb(0xf6, 0xf2, 0xff).r, rgb(0xf6, 0xf2, 0xff).g, rgb(0xf6, 0xf2, 0xff).b }, .{ uv_lamp.r, uv_lamp.g, uv_lamp.b }) |f, white, dim| {
        const vivid: f32 = if (hi > lo) 48 + (@as(f32, @floatFromInt(@field(c, f))) - lo) / (hi - lo) * 207 else 0;
        const neutral: f32 = @floatFromInt(mix(white, dim, luma));
        @field(out, f) = @intFromFloat(@round(neutral + (vivid - neutral) * s));
    }
    return out;
}

fn mix(a: u8, b: u8, t: f32) u8 {
    const v = @as(f32, @floatFromInt(a)) + (@as(f32, @floatFromInt(b)) - @as(f32, @floatFromInt(a))) * t;
    return @intFromFloat(@round(std.math.clamp(v, 0, 255)));
}

test "pens: black ink glows white, red ink red" {
    const C = struct { r: u8, g: u8, b: u8, a: u8 = 255 };
    try std.testing.expectEqual(C{ .r = 0xf6, .g = 0xf2, .b = 0xff }, pen(C{ .r = 0, .g = 0, .b = 0 }));
    try std.testing.expectEqual(C{ .r = 255, .g = 48, .b = 48 }, pen(C{ .r = 160, .g = 0, .b = 0 }));
}

test "light table leaves colours alone; black light maps by lightness" {
    const C = struct { r: u8, g: u8, b: u8, a: u8 = 255 };
    current = .light_table;
    try std.testing.expectEqual(C{ .r = 1, .g = 2, .b = 3 }, lit(C{ .r = 1, .g = 2, .b = 3 }));
    current = .black_light_table;
    defer current = .light_table;
    const w = lit(C{ .r = 255, .g = 255, .b = 255, .a = 100 });
    try std.testing.expectEqual(C{ .r = uv_lamp.r, .g = uv_lamp.g, .b = uv_lamp.b, .a = 100 }, w);
    const k = lit(C{ .r = 0, .g = 0, .b = 0 });
    try std.testing.expectEqual(C{ .r = uv_dark.r, .g = uv_dark.g, .b = uv_dark.b }, k);
}
