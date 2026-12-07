//! The interface's own look (the owner, 2026-12-05): light grey chrome,
//! hairlines rather than shading, one accent for "this one",
//! MediumSlateBlue since 2026-12-07 (was copper), (the
//! active view's tab, a chosen row, a tool that is on, the primary button),
//! flat surfaces with small corners. A dark scheme of the same, for a dark
//! desktop. Only the interface: what is drawn in a workspace keeps its own
//! colours (`Palette` in main.zig, canvas_theme.zig).
//!
//! Two surfaces: the app's window (bars, the desk round the views) and the
//! panes and pop-ups over it, a step lighter (`Surface`).

const std = @import("std");
const dvui = @import("dvui");

const Color = dvui.Color;

/// One scheme's colours.
pub const Scheme = struct {
    /// The window behind everything, and the bars (menu bar, tab strips,
    /// status bar), a step darker.
    window: Color,
    bar: Color,
    /// Panes, pop-ups, a shown tab: raised surfaces.
    surface: Color,
    /// Fields and lists inside a surface.
    field: Color,
    hairline: Color,
    ink: Color,
    muted: Color,
    accent: Color,
    accent_tint: Color,
    /// A control's fill, under the pointer, pressed.
    control: Color,
    hover: Color,
    press: Color,
};

pub const light: Scheme = .{
    .window = .{ .r = 0xef, .g = 0xf1, .b = 0xf3 },
    .bar = .{ .r = 0xe3, .g = 0xe6, .b = 0xea },
    .surface = .{ .r = 0xfa, .g = 0xfb, .b = 0xfc },
    .field = .{ .r = 0xff, .g = 0xff, .b = 0xff },
    .hairline = .{ .r = 0xc8, .g = 0xce, .b = 0xd6 },
    .ink = .{ .r = 0x25, .g = 0x30, .b = 0x3c },
    .muted = .{ .r = 0x61, .g = 0x6d, .b = 0x7a },
    .accent = .{ .r = 0x7b, .g = 0x68, .b = 0xee },
    .accent_tint = .{ .r = 0xe4, .g = 0xe0, .b = 0xfb },
    .control = .{ .r = 0xec, .g = 0xef, .b = 0xf2 },
    .hover = .{ .r = 0xe2, .g = 0xe6, .b = 0xea },
    .press = .{ .r = 0xd6, .g = 0xdb, .b = 0xe1 },
};

pub const dark: Scheme = .{
    .window = .{ .r = 0x1c, .g = 0x20, .b = 0x25 },
    .bar = .{ .r = 0x23, .g = 0x27, .b = 0x2d },
    .surface = .{ .r = 0x26, .g = 0x2b, .b = 0x31 },
    .field = .{ .r = 0x1a, .g = 0x1e, .b = 0x23 },
    .hairline = .{ .r = 0x3c, .g = 0x43, .b = 0x4c },
    .ink = .{ .r = 0xe4, .g = 0xe7, .b = 0xeb },
    .muted = .{ .r = 0x9a, .g = 0xa4, .b = 0xaf },
    .accent = .{ .r = 0x95, .g = 0x87, .b = 0xf2 },
    .accent_tint = .{ .r = 0x33, .g = 0x2d, .b = 0x52 },
    .control = .{ .r = 0x2d, .g = 0x33, .b = 0x3a },
    .hover = .{ .r = 0x35, .g = 0x3c, .b = 0x45 },
    .press = .{ .r = 0x3e, .g = 0x46, .b = 0x50 },
};

pub fn scheme(is_dark: bool) Scheme {
    return if (is_dark) dark else light;
}

/// Which surface a theme is for: the app's window, or a pane over it.
pub const Surface = enum { window, pane };

/// `base` (its fonts and sizes kept) in the interface's colours.
pub fn theme(base: dvui.Theme, surface: Surface) dvui.Theme {
    const c = scheme(base.dark);
    var t = base;
    t.focus = c.accent;
    t.fill = c.field;
    t.fill_hover = null;
    t.fill_press = null;
    t.text = c.ink;
    t.text_hover = null;
    t.text_press = null;
    t.text_select = c.accent_tint;
    t.border = c.hairline;
    t.control = .{
        .fill = c.control,
        .fill_hover = c.hover,
        .fill_press = c.press,
        .text = c.ink,
        .border = c.hairline,
    };
    t.window = .{
        .fill = if (surface == .pane) c.surface else c.window,
        .text = c.ink,
        .border = c.hairline,
    };
    t.highlight = .{
        .fill = c.accent_tint,
        .fill_hover = c.accent_tint,
        .fill_press = c.accent,
        .text = c.ink,
        .border = c.accent,
    };
    t.corner = .round(3);
    return t;
}
