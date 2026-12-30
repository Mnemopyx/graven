//! The button for a key that several tools' keys begin with (Mnemopyx,
//! 2026-12-27: "For grouped tools sharing a common prefix, the G should have
//! its own leading button that indicates selection mode for its tools"). The
//! ribbon draws one before such tools (`ribbon_tiles.Group` finds them in the
//! keymap), and each tool then shows only the rest of its keys.
//!
//! It is lit while the keymap has that key typed (`keymap.choice`; nothing
//! is kept here), and a click does as the key does: it opens the choice, or
//! leaves it.

const std = @import("std");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const app = @import("main.zig");
const elements = @import("elements.zig");
const keymap = @import("keymap.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const ui_labels = @import("labels.zig");
const words = @import("words.zig");

const element = "ribbon.first-key";

/// The buttons drawn last, by their action's argument.
var shown: [8]keymap.FirstKey = undefined;
var n: usize = 0;

/// Before the ribbon is drawn.
pub fn begin() void {
    n = 0;
    keymap.choice_button = null;
}

pub fn draw(f: keymap.FirstKey) void {
    if (n == shown.len) return;
    const arg: i32 = @intCast(n);
    shown[n] = f;
    n += 1;
    var cb: [32]u8 = undefined;
    const text = keymap.chordText(&cb, f.key) orelse return;
    const e = comptime elements.get(element);
    var nb: [96]u8 = undefined;
    const name = ui_labels.fill(&nb, ui_labels.of(e.id) orelse e.label, .{text});
    const tag = app.uniqueTag(element);
    app.recordDrawn(tag, arg);
    const extra = title_bar.nameId(tag, arg);
    var wd: dvui.WidgetData = undefined;
    // Another key's choice open: faint, as the rest of the ribbon is.
    const other = !f.open() and (keymap.choiceAge() orelse 0) >= ribbon_pane.dwell_ms;
    const prev_a = dvui.alpha(if (other) chrome.faint() else 1);
    defer dvui.alphaSet(prev_a);
    if (ribbon_pane.ribbonKey(@src(), name, "", .{
        .tag = tag,
        .id_extra = extra,
        .color_fill = if (f.open()) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
    }, null, &wd)) app.pushButtonEvent(tag, arg);
    const r = wd.borderRectScale().r;
    if (f.open()) keymap.choice_button = r;
    keycap(r, text, f.open());
    var tb: [240]u8 = undefined;
    const parts = app.tipParts(ui_labels.fill(&tb, ui_labels.tipOf(e, false), .{text}), name);
    app.richTip(@src(), r, parts.name, text, parts.what, null, ribbon_pane.tipExtra(extra));
}

/// The key drawn as a key's cap with its letter, where the others have an
/// icon.
fn keycap(r: dvui.Rect.Physical, text: []const u8, on: bool) void {
    const s = dvui.windowNaturalScale();
    const k = ribbon_pane.ribbonPitch() * s;
    const ink = if (on) app.colors.accent else app.colors.chrome_ink;
    const font = words.font(.strong).withSize(k / s * 0.4);
    var ascent: f32 = 0;
    const size = font.textSizeEx(text, .{ .ascent_out = &ascent });
    const side = k * 0.62;
    const w = @min(@max(side, (size.w + 8) * s), r.w - 2 * s);
    const cap: dvui.Rect.Physical = .{ .x = r.x + (r.w - w) / 2, .y = r.y + (r.h - side) / 2, .w = w, .h = side };
    cap.stroke(.all(k * 0.12), .{ .thickness = 1.5 * s, .color = .{ .color = ink } });
    const cap_h = ascent * 0.74;
    dvui.renderText(.{
        .font = font,
        .text = text,
        .rs = .{ .r = r, .s = s },
        .p = .{ .x = r.x + (r.w - size.w * s) / 2, .y = cap.y + (side + cap_h * s) / 2 - ascent * s },
        .color = ink,
    }) catch {};
}

/// Button `arg` clicked: what its key alone runs, if anything.
pub fn toggle(arg: i32) ?keymap.Invocation {
    if (arg < 0 or arg >= n) return null;
    return shown[@intCast(arg)].toggle();
}

/// Keys `keys` ("G C 2") without `f`, shown on its own button ("C 2").
pub fn without(f: keymap.FirstKey, keys: []const u8) []const u8 {
    var cb: [32]u8 = undefined;
    const text = keymap.chordText(&cb, f.key) orelse return keys;
    if (keys.len <= text.len + 1 or !std.mem.startsWith(u8, keys, text) or keys[text.len] != ' ') return keys;
    return keys[text.len + 1 ..];
}
