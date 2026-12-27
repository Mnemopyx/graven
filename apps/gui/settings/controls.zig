const title_bar = @import("../title_bar.zig");
const std = @import("std");
const dvui = @import("dvui");
const app = @import("../main.zig");
const i18n = @import("../i18n.zig");
const words = @import("../words.zig");

/// A paragraph, wrapped; `faint` in the muted ink.
pub fn para(text: []const u8, id: usize, faint: bool) void {
    var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .id_extra = title_bar.nameId(text, @intCast(id)), .margin = .{ .y = 2, .h = 14 }, .padding = .all(0) });
    defer tl.deinit();
    tl.addText(i18n.text(text), .{ .color_text = .{ .color = if (faint) app.colors.chrome_muted else app.colors.chrome_ink } });
}

/// A group's heading, small caps as the panes' are.
pub fn heading(text: []const u8, id: usize) void {
    dvui.labelNoFmt(@src(), i18n.text(text), .{}, .{ .id_extra = title_bar.nameId(text, @intCast(id)), .font = words.font(.note).withWeight(.bold), .color_text = .{ .color = app.colors.chrome_muted }, .margin = .{ .y = 14, .h = 6 } });
}

/// A setting's row's direction: its name beside what sets it, or above it
/// where the page is too narrow for both (a view split in two), so a
/// choice is never cut to a few letters.
pub fn rowDir() dvui.enums.Direction {
    stacked = dvui.parentGet().data().contentRect().w < name_w + control_w + 8;
    return if (stacked) .vertical else .horizontal;
}

/// The last row's: names above their controls (no centring on the line,
/// which in a column would lay the name over the control).
var stacked = false;

/// Where a row's controls start: past the names' column, or at the edge
/// where names stand above them.
pub fn indent() f32 {
    return if (stacked) 0 else name_w;
}

/// A control's line placement in the last row: centred beside its name,
/// at the top under it.
pub fn rowGravity() f32 {
    return if (stacked) 0 else 0.5;
}

const name_w = 170;
const control_w = 220;

/// A setting's row: its name in the left column, then what sets it.
pub fn rowName(name: []const u8) void {
    app.tagParent(name);
    dvui.labelNoFmt(@src(), i18n.text(name), .{}, .{ .min_size_content = .{ .w = name_w }, .gravity_y = if (stacked) 0 else 0.5, .color_text = .{ .color = app.colors.chrome_ink.opacity(0.85) } });
}

/// A setting's note, under its row.
pub fn note(text: []const u8, id: usize) void {
    var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .id_extra = title_bar.nameId(text, @intCast(id)), .margin = .{ .x = 0, .y = 0, .h = 10 }, .padding = .all(0) });
    defer tl.deinit();
    tl.addText(i18n.text(text), .{ .font = words.font(.small), .color_text = .{ .color = app.colors.chrome_muted } });
}

pub fn choice(comptime T: type, name: []const u8, value: *T, labels: []const []const u8, id: usize) bool {
    var row = dvui.box(@src(), .{ .dir = rowDir() }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(id)), .margin = .{ .y = 3 } });
    defer row.deinit();
    rowName(name);
    const all = std.enums.values(T);
    var k: usize = 0;
    for (all, 0..) |e, j| if (e == value.*) {
        k = j;
    };
    if (app.tdropdown(@src(), labels, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 } }) and k < all.len) {
        value.* = all[k];
        return true;
    }
    return false;
}

// General ---------------------------------------------------------------------
