//! A tree row's look, shared by the Browser's two trees (the document's,
//! and the inspector's): the indent, the chevron, the name's padding, the
//! muted kind after the name, the figure at the right, and how the chosen
//! row is marked (the accent's tint across the row, its bar at the name's
//! left). The owner, 2026-12-05: the document tree takes the inspector's
//! look, so both draw their rows from here and cannot drift apart.

const dvui = @import("dvui");
const chrome = @import("chrome.zig");

/// Each level's indent, logical pixels.
pub const indent: f32 = 14;

/// The row's box: indented, tinted when chosen (or `tint` given).
pub fn rowOptions(depth: usize, id_extra: usize, tint: ?dvui.Color) dvui.Options {
    return .{
        .expand = .horizontal,
        .id_extra = id_extra,
        .margin = .{ .x = @as(f32, @floatFromInt(depth)) * indent },
        .background = tint != null,
        .color_fill = if (tint) |c| .{ .color = c } else null,
    };
}

/// The chevron's options (its button), before any tag.
pub const chevron: dvui.Options = .{
    .min_size_content = .{ .w = 12, .h = 12 },
    .padding = .all(1),
    .margin = .all(1),
    .gravity_y = 0.5,
    .background = false,
    .border = .all(0),
};

/// Where a row without children has its chevron.
pub fn noChevron() void {
    _ = dvui.spacer(@src(), .{ .min_size_content = .{ .w = 16 } });
}

/// The name's padding.
pub const name_padding: dvui.Rect = .{ .x = 6, .w = 6, .y = 2, .h = 2 };

/// What the row is, muted, after its name.
pub fn kind(text: []const u8) void {
    if (text.len == 0) return;
    const ink = dvui.themeGet().color(.control, .text);
    dvui.labelNoFmt(@src(), text, .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(chrome.quiet()) }, .padding = .{ .x = 4, .w = 4 } });
}

/// The row's figure (a count, a size), muted, at the right.
pub fn figure(text: []const u8) void {
    if (text.len == 0) return;
    const ink = dvui.themeGet().color(.control, .text);
    dvui.labelNoFmt(@src(), text, .{}, .{ .gravity_x = 1, .gravity_y = 0.5, .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(chrome.quiet()) }, .padding = .{ .x = 4, .w = 6 } });
}

/// The chosen row's bar, at the left of its name (`name`: the name's
/// widget data, once drawn).
pub fn chosenBar(name: *const dvui.WidgetData, accent: dvui.Color) void {
    const lr = name.borderRectScale().r;
    const sc = dvui.windowNaturalScale();
    (dvui.Rect.Physical{ .x = lr.x, .y = lr.y, .w = 3 * sc, .h = lr.h }).fill(.{}, .{ .color = .{ .color = accent } });
}
