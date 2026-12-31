//! What a tool tells and asks that is not about one place: over the space it
//! works in, at its lower left (Mnemopyx, 2026-12-29: "Values and hotkeys
//! displayed near the pointer are those things that are position-specific.
//! Other tool info and options probably gets a HUD region more toward a
//! corner of the active space"; "This does need to be a HUD overlay of the
//! space"). One for sketches, the canvas, 3D views and extensions' tools:
//! the tool's name, what it asks next, its variants, how many it makes, its
//! other options, and what is offered while it draws. Away with no tool in
//! use, and while the list of a key choice's next keys stands there.
//!
//! By the pointer: the values being placed with their keys
//! (`sketch/draw.zig`) and the constraints offered there
//! (`sketch/sigils.zig`).
const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const title_bar = @import("title_bar.zig");
const doc = @import("doc.zig");
const elements = @import("elements.zig");
const ext_tools = @import("ext_tools.zig");
const i18n = @import("i18n.zig");
const icons = @import("icons.zig");
const keymap = @import("keymap.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const ui_labels = @import("labels.zig");
const words = @import("words.zig");
const canvas_run = @import("canvas/run.zig");
const canvas_transform = @import("canvas/transform.zig");
const sketch_place = @import("sketch/place.zig");
const sketch_ribbon = @import("sketch/ribbon.zig");
const sketch_run = @import("sketch/run.zig");
const sketch_tools = @import("sketch/tools.zig");

/// As wide as it is, natural pixels: it stays put as what it says changes.
const width = 290;

/// The tool in use: its name, and what it asks.
const Told = struct { name: []const u8, ask: []const u8, sketch: bool = false };

fn told() ?Told {
    if (doc.sketch_edit != null) {
        if (sketch_tools.sk_xf) return turning();
        const t = sketch_tools.sk_tool;
        if (t == .none) return null;
        return .{ .name = sketch_ribbon.toolTipName(t), .ask = if (sketch_run.asking()) |q| q.ask else "", .sketch = true };
    }
    const ask = canvas_run.asked();
    return switch (doc.state.tool) {
        .select => null,
        .transform => turning(),
        .extension => .{ .name = canvas_run.extensionTitle(), .ask = ask },
        .add_tracks => .{ .name = app.tracksToolName(), .ask = ask },
        inline else => |t| .{ .name = nameOf(comptime switch (t) {
            .construction => "tool.construction-line",
            .add_art => "tool.add-shape",
            .select_area => "tool.select-area",
            .constrain => "tool.constrain",
            .join => "track.flow.join-after",
            .insert_figure => "tool.insert-figure",
            .add_array => "tool.add-array",
            .hole => "tool.hole",
            .reference_plane => "tool.reference-plane",
            .project_plane => "tool.project-plane",
            .paste => "edit.paste",
            else => unreachable,
        }), .ask = ask },
    };
}

fn turning() Told {
    return switch (canvas_transform.xf_mode) {
        .rotate => .{ .name = "Transform: rotate", .ask = "Drag round the object's origin (Shift: 15° steps). M: skew, then scale. " },
        .skew => .{ .name = "Transform: skew", .ask = "Drag across to lean it along its own x (Shift: 5° steps). M: scale, then rotate. " },
        .scale => .{ .name = "Transform: scale", .ask = "Drag out or in along its axes (Shift: both alike). M: rotate, then skew. " },
    };
}

fn nameOf(comptime id: []const u8) []const u8 {
    const e = comptime elements.get(id);
    return ui_labels.of(id) orelse e.label;
}

/// Over the active view, `area` of the window.
pub fn draw(area: dvui.Rect.Physical) void {
    const t = told() orelse return;
    if (app.keyChoiceShown()) return;
    const ns = dvui.windowNaturalScale();
    const corner: dvui.Point.Physical = .{ .x = area.x + 12 * ns, .y = area.y + area.h - (app.footOver() + 12) * ns };
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .from = corner, .from_gravity_x = 1, .from_gravity_y = 0 }, .{
        .background = true,
        .border = .all(1),
        .color_border = .{ .color = app.colors.chrome_ink.opacity(0.22) },
        .corners = .all(7),
        .padding = .all(8),
        // Partly clear: what is under it still shows.
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill).opacity(0.86) },
    });
    defer fw.deinit();
    const was = ribbon_pane.in_ribbon;
    ribbon_pane.in_ribbon = true;
    defer ribbon_pane.in_ribbon = was;
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = width }, .max_size_content = .width(width) });
    defer col.deinit();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        dvui.labelNoFmt(@src(), i18n.text(t.name), .{}, .{ .font = words.font(.small).withWeight(.bold), .gravity_y = 0.5, .padding = .all(0), .expand = .horizontal });
        app.keyCap(@src(), "Esc", 0, false);
    }
    if (t.ask.len > 0) {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 2, .h = 2 }, .margin = .all(0) });
        defer tl.deinit();
        tl.addText(std.mem.trimEnd(u8, i18n.text(t.ask), " "), .{ .font = words.font(.small), .color_text = .{ .color = app.colors.chrome_ink.opacity(0.85) } });
    }
    if (!t.sketch) {
        if (canvas_run.counted()) |c| counted(c.what, c.n);
        if (canvas_run.extensionTool()) |x| {
            ext_tools.rows(x);
            if (canvas_run.suggestion()) |s| suggested(s);
        }
        return;
    }
    // (A tool is changed for another before its first click.)
    if (sketch_run.clicks().len == 0) sketch_ribbon.toolVariants();
    sketch_ribbon.toolSettings();
    offering();
}

/// What the tool offers to be set to, from what the pointer is on, and the
/// key that takes it.
fn suggested(text: []const u8) void {
    const id = "drawing.suggestion.take";
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = app.colors.accent_tint }, .corners = .all(5), .padding = .all(6), .margin = .{ .y = 4 } });
    defer col.deinit();
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .all(0), .margin = .all(0) });
        defer tl.deinit();
        tl.addText(text, .{ .font = words.font(.small) });
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    defer row.deinit();
    app.keyButton(@src(), id, 0, .{ .tag = app.uniqueTag(id), .gravity_y = 0.5 });
    app.keyCap(@src(), "S", 0, false);
}

/// `by` more of what the tool in use makes several of.
pub fn count(by: i32) void {
    _ = if (doc.sketch_edit != null) sketch_run.count(by) else canvas_run.count(by);
}

/// How many of something the tool makes: a field, and [ and ].
pub fn counted(what: []const u8, n: u32) void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.propName(what);
    // (What it may be is the tool's to say.)
    if (@import("fields.zig").numberField(@src(), f64, @floatFromInt(n), 1, 9999, .{ .min_size_content = .{ .w = 70 }, .max_size_content = .width(70), .gravity_y = 0.5 })) |v|
        count(@as(i32, @intFromFloat(@round(v))) - @as(i32, @intCast(n)));
    step("sketch.count.fewer", -1);
    step("sketch.count.more", 1);
}

fn step(comptime id: []const u8, by: i32) void {
    const e = comptime elements.get(id);
    const n = title_bar.nameId(id, 0);
    var wd: dvui.WidgetData = undefined;
    app.keyButtonText(@src(), if (by < 0) "[" else "]", by, .{ .tag = app.uniqueTag(id), .data_out = &wd, .id_extra = n, .gravity_y = 0.5, .margin = .{ .x = 3 }, .padding = .{ .x = 9, .y = 3, .w = 9, .h = 3 }, .corners = .all(5) });
    app.elementTipFor(@src(), wd.borderRectScale().r, e, false, n, null);
}

/// What is offered by the pointer while drawing, of each sort: off, offered,
/// or made without asking (lit). A press goes to the next.
const sorts = [_]struct { id: []const u8, field: enum { join, on_curve, level, relate }, icon: icons.GIcon }{
    .{ .id = "auto-constraints.join-to-points", .field = .join, .icon = .con_coincident },
    .{ .id = "auto-constraints.hold-on-curves", .field = .on_curve, .icon = .con_on_object },
    .{ .id = "auto-constraints.level-lines", .field = .level, .icon = .con_horizontal },
    .{ .id = "auto-constraints.relate-to-lines", .field = .relate, .icon = .con_parallel },
};

fn sortValue(k: usize) *sketch_place.Offering {
    return switch (sorts[k].field) {
        inline else => |f| &@field(sketch_place.sk_auto, @tagName(f)),
    };
}

pub fn onSort(k: usize) void {
    const v = sortValue(k);
    v.* = switch (v.*) {
        .off => .offer,
        .offer => .apply,
        .apply => .off,
    };
}

fn offering() void {
    const q = sketch_run.asking() orelse return;
    if (q.offers.on == .nothing and q.offers.lie == .nothing and !q.offers.meets) return;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    defer row.deinit();
    words.text(@src(), "Constraints", .{}, .{ .font = words.font(.small), .gravity_y = 0.5, .expand = .horizontal, .padding = .all(0), .color_text = .{ .color = words.ink(.quiet) } });
    for (sorts, 0..) |x, k| {
        const v = sortValue(k).*;
        var cell = dvui.box(@src(), .{}, .{ .id_extra = k });
        defer cell.deinit();
        const before = dvui.alpha(if (v == .off) 0.35 else 1);
        defer dvui.alphaSet(before);
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), x.id, icons.gravenAny(x.icon) orelse dvui.entypo.link, @intCast(k), .{ .tag = app.uniqueTag(x.id), .data_out = &wd, .id_extra = k, .color_fill = if (v == .apply) .{ .color = app.colors.accent_tint } else null });
        app.richTip(@src(), wd.borderRectScale().r, ui_labels.of(x.id) orelse x.id, null, switch (v) {
            .off => "Off: not offered. Press: offered by the pointer",
            .offer => "Offered by the pointer while drawing; its key accepts it. Press: applied without asking",
            .apply => "Applied without asking. Press: off",
        }, null, k);
    }
}
