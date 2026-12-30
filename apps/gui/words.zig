//! What the interface writes on its surfaces: words in the interface's
//! language, in named looks.
//!
//! - A label is written `words.text` or `words.label` (with values in it),
//!   never `dvui.label…` with words in it: those would stay US English.
//!   What a button, menu item or key says is its element's (`labels.zig`);
//!   one that only acts on what is beside it may be a `words.button`.
//! - A message is `app.tell`, or `app.tellFmt` with values in it.
//! - A look is `font(.small)` and `ink(.quiet)`, never a size or an opacity
//!   worked out where it is drawn, so all of a kind change together.
//!
//! The words are US English and the key they are translated by
//! (`i18n.zig`, `[texts]`). `zig build checks` refuses what goes round
//! this (`scripts/check-words.py`).

const std = @import("std");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const i18n = @import("i18n.zig");

/// The interface's text styles beside the theme's own four (`.body`,
/// `.heading`, `.title`, `.mono`).
pub const Style = enum {
    /// A whole page's name (a Settings section).
    page,
    /// A window's or a question's title, large.
    banner,
    /// A pane's own title, over its headings.
    pane,
    /// A card's title.
    card,
    /// A group's heading in a list.
    group,
    /// What stands out in running text.
    strong,
    /// What stands for something not there, or not kept.
    emphasis,
    /// What explains, under or beside what it explains.
    note,
    /// Less than that: a value's origin, a hint.
    small,
    /// The least: a badge, a count.
    fine,
    /// Code, a path or a key, at a note's size.
    code_note,
    /// And at small's.
    code_small,
};

pub fn font(style: Style) dvui.Font {
    return switch (style) {
        .page => dvui.Font.theme(.title).larger(4),
        .banner => dvui.Font.theme(.title).larger(2),
        .pane => dvui.Font.theme(.heading).larger(2),
        .card => dvui.Font.theme(.heading).larger(-1),
        .group => dvui.Font.theme(.heading).larger(-2),
        .strong => dvui.Font.theme(.body).withWeight(.bold),
        .emphasis => dvui.Font.theme(.body).withStyle(.italic),
        .note => dvui.Font.theme(.body).larger(-1),
        .small => dvui.Font.theme(.body).larger(-2),
        .fine => dvui.Font.theme(.body).larger(-3),
        .code_note => dvui.Font.theme(.mono).larger(-1),
        .code_small => dvui.Font.theme(.mono).larger(-2),
    };
}

/// How much text on a window or pane holds back.
pub const Ink = enum {
    /// Read after what is beside it.
    soft,
    /// An explanation, a hint, what is not set.
    quiet,
    /// What cannot be used now.
    faint,
};

pub fn ink(i: Ink) dvui.Color {
    return dvui.themeGet().color(.window, .text).opacity(switch (i) {
        .soft => 0.9,
        .quiet => chrome.quiet(),
        .faint => chrome.faint(),
    });
}

/// `us` in the interface's language, as a label.
pub fn text(src: std.builtin.SourceLocation, us: []const u8, init: dvui.LabelWidget.InitOptions, opts: dvui.Options) void {
    dvui.labelNoFmt(src, i18n.text(us), init, opts);
}

/// `text` with values in it.
pub fn label(src: std.builtin.SourceLocation, comptime us: []const u8, args: anytype, opts: dvui.Options) void {
    dvui.labelNoFmt(src, i18n.allocPrint(dvui.currentWindow().arena(), us, args) catch return, .{}, opts);
}

pub fn button(src: std.builtin.SourceLocation, us: []const u8, init: dvui.ButtonWidget.InitOptions, opts: dvui.Options) bool {
    return dvui.button(src, i18n.text(us), init, opts);
}

pub fn checkbox(src: std.builtin.SourceLocation, on: *bool, us: []const u8, opts: dvui.Options) bool {
    return dvui.checkbox(src, on, i18n.text(us), opts);
}

/// `us` with `args` in it, for this frame: a label's words where they are
/// chosen before it is drawn.
pub fn fmt(comptime us: []const u8, args: anytype) []const u8 {
    return i18n.allocPrint(dvui.currentWindow().arena(), us, args) catch us;
}
