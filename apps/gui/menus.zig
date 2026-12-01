//! Menus as a layer (the owner, 2026-12-01): an open menu (a menu bar's,
//! a drop-down's, a popup) is the focus until it is dismissed. While one
//! is open the system pointer shows everywhere, a click on another menu or
//! control works as usual, and a click elsewhere (the canvas) only closes
//! the menu and gives that place the focus.
//!
//! Every menu Graven opens goes through `floatingMenu` or `dropdown` here,
//! which name the menu's layer (its DVUI subwindow); `open` reads whether
//! any of those layers is still on screen, from DVUI's own list of
//! subwindows, so nothing is set or cleared when a menu closes.

const std = @import("std");
const dvui = @import("dvui");

/// The layers menus were drawn in lately (a menu's id is the same each time
/// it opens, so a few suffice); which of them are open is DVUI's to say.
var layers: [32]dvui.Id = @splat(.zero);
var next: usize = 0;

/// Names the subwindow being drawn now as a menu's.
fn mark() void {
    const id = dvui.subwindowCurrentId();
    for (layers) |m| if (m == id) return;
    layers[next] = id;
    next = (next + 1) % layers.len;
}

/// Whether a menu is open: one of the menu layers is among the window's
/// subwindows (last frame's, and this frame's so far).
pub fn open() bool {
    for (dvui.currentWindow().subwindows.stack.items) |sw| {
        for (layers) |m| if (m != .zero and sw.id == m) return true;
    }
    return false;
}

/// `dvui.floatingMenu`, its layer a menu's.
pub fn floatingMenu(src: std.builtin.SourceLocation, init_opts: dvui.FloatingMenuWidget.InitOptions, opts: dvui.Options) *dvui.FloatingMenuWidget {
    const fm = dvui.floatingMenu(src, init_opts, opts);
    mark();
    return fm;
}

/// `dvui.dropdown` (a choice of `entries`), its list's layer a menu's.
pub fn dropdown(src: std.builtin.SourceLocation, entries: []const []const u8, choice: *usize, opts: dvui.Options) bool {
    var dd: dvui.DropdownWidget = undefined;
    dd.init(src, .{ .selected_index = choice.*, .label = entries[choice.*] }, opts);
    defer dd.deinit();
    var picked = false;
    if (dd.dropped()) {
        mark();
        for (entries, 0..) |e, i| if (dd.addChoiceLabel(e)) {
            choice.* = i;
            picked = true;
        };
    }
    return picked;
}
