//! Boxes sized by what they hold (Mnemopyx, 2026-12-30: "Why is layout not
//! sizing to hold its content? This is a fundamental requirement of UI that
//! some containers be required to not clip content.").
//!
//! DVUI sizes a widget by its content only while its height and width are
//! left open: an `Options.rect` with a height given holds that height, and
//! what does not fit is cut. So a box that stands somewhere of its own (by a
//! dimension, over the canvas, at the caret) is made here, by the point it
//! stands at, and nowhere is its height worked out by hand:
//!
//! - `float`: over everything, a subwindow (a hint, a list, a strip).
//! - `box`: in the view, where the keyboard stays the main window's.
//! - `label`: one line of text.
//!
//! And a text entry is made with `entry`: DVUI's own has the height of a
//! line of the body font, whatever font it is in.
//!
//! `clipped.zig` finds text given less height than it needs, wherever it is.

const std = @import("std");
const dvui = @import("dvui");

/// Where a box stands.
pub const Place = struct {
    /// Window pixels.
    at: dvui.Point.Physical,
    /// Which way it goes from there: 1 right (down), 0 left (up), 0.5 with
    /// its middle there.
    x: f32 = 1,
    y: f32 = 1,
    /// Where it stands instead, the other way up, when there is no room
    /// (window pixels).
    other_y: ?f32 = null,
};

/// What a box needed when last drawn, natural; null: not drawn yet.
pub fn needed(src: std.builtin.SourceLocation, opts: dvui.Options) ?dvui.Size {
    return dvui.minSizeGet(dvui.parentGet().extendId(src, opts.idExtra()));
}

/// `p`, turned the other way up if it does not fit within `room`.
fn turned(p: Place, h: f32, room: dvui.Rect.Physical) Place {
    const other = p.other_y orelse return p;
    const tall = h * dvui.windowNaturalScale();
    const fits = if (p.y > 0.5) p.at.y + tall <= room.y + room.h else p.at.y - tall >= room.y;
    if (fits) return p;
    return .{ .at = .{ .x = p.at.x, .y = other }, .x = p.x, .y = 1 - p.y };
}

/// A subwindow over everything, kept within the window. `fw` is the
/// caller's, to `deinit`. A least size: `opts.min_size_content`.
pub fn float(src: std.builtin.SourceLocation, fw: *dvui.FloatingWidget, place: Place, how: struct { mouse_events: bool = true, stay_above_parent: bool = true }, opts: dvui.Options) void {
    std.debug.assert(opts.rect == null);
    const p = turned(place, (needed(src, opts) orelse dvui.Size{}).h, dvui.windowRectPixels());
    fw.init(src, .{ .from = p.at, .from_gravity_x = p.x, .from_gravity_y = p.y, .mouse_events = how.mouse_events, .stay_above_parent = how.stay_above_parent }, opts);
}

/// A box in the widget being drawn, which covers `area`; kept within it.
pub fn box(src: std.builtin.SourceLocation, area: dvui.Rect.Physical, place: Place, opts: dvui.Options) *dvui.BoxWidget {
    std.debug.assert(opts.rect == null);
    const ns = dvui.windowNaturalScale();
    const size = needed(src, opts) orelse dvui.Size{};
    const p = turned(place, size.h, area);
    const x = (p.at.x - area.x) / ns - size.w * (1 - p.x);
    const y = (p.at.y - area.y) / ns - size.h * (1 - p.y);
    var o = opts;
    // (No width or height given: DVUI takes what it needs.)
    o.rect = .{ .x = @max(0, @min(x, area.w / ns - size.w)), .y = @max(0, @min(y, area.h / ns - size.h)) };
    return dvui.box(src, .{}, o);
}

/// One line of text standing at `place` in the widget being drawn, which
/// covers `area`: as wide and tall as it is, with its padding and border.
pub fn label(src: std.builtin.SourceLocation, area: dvui.Rect.Physical, place: Place, text: []const u8, opts: dvui.Options) void {
    std.debug.assert(opts.rect == null);
    const ns = dvui.windowNaturalScale();
    var o = dvui.LabelWidget.defaults.override(opts);
    o.margin = .{};
    const f = o.fontGet();
    const t = f.textSize(text);
    // (A hair more, so that rounding never cuts the last glyph.)
    const size = o.padSize(.{ .w = t.w + 1, .h = @max(t.h, f.lineHeight()) });
    o.rect = .{
        .x = (place.at.x - area.x) / ns - size.w * (1 - place.x),
        .y = (place.at.y - area.y) / ns - size.h * (1 - place.y),
        .w = size.w,
        .h = size.h,
    };
    dvui.labelNoFmt(src, text, .{}, o);
}

/// A text entry with room for a line of the font it is in. Nothing else
/// makes one (`zig build checks`).
pub fn entry(src: std.builtin.SourceLocation, init_opts: dvui.TextEntryWidget.InitOptions, opts: dvui.Options) *dvui.TextEntryWidget {
    return entryBy(src, init_opts, opts, dvui.TextEntryWidget.processEvents);
}

/// `entry`, its keys and typing taken by `events`.
pub fn entryBy(src: std.builtin.SourceLocation, init_opts: dvui.TextEntryWidget.InitOptions, opts: dvui.Options, events: *const fn (*dvui.TextEntryWidget) void) *dvui.TextEntryWidget {
    const f = dvui.TextEntryWidget.defaults.override(opts).fontGet();
    const line = f.sizeM(dvui.TextEntryWidget.defaultMWidth, 1);
    var o = opts;
    const least = opts.min_size_content orelse line;
    o.min_size_content = .{ .w = least.w, .h = @max(least.h, line.h) };
    const te = dvui.widgetAlloc(dvui.TextEntryWidget);
    te.init(src, init_opts, o);
    events(te);
    te.draw();
    return te;
}
