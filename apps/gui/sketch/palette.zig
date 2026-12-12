const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const icons = @import("../icons.zig");
const canvas_theme = @import("../canvas_theme.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const i18n = @import("../i18n.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const sketch_draw = @import("draw.zig");
const sketch_mode = @import("mode.zig");
const sketch_ops = @import("ops.zig");
const canvas_grids = @import("../canvas_grids.zig");

pub fn sketchPalette() void {
    // The sketch editor's ribbon, in groups (the owner, 2026-11-25: one
    // editor, its tools in the ribbon): Geometry, Constrain, Ink; Update
    // and Finish at the far right.
    const on_fill = dvui.themeGet().focus.opacity(0.35);
    var bar = ribbon_pane.keyRow(@src(), .{ .expand = .horizontal, .padding = .{ .x = 2, .w = 2 }, .gravity_y = 0.5 });
    defer bar.deinit();
    // The key the tool's options hang from.
    var below: dvui.Rect.Physical = .{};
    {
        const saved_group = app.pushGroup("sketch.palette");
        defer app.popGroup(saved_group);
        var geo = ribbon_pane.keyRow(@src(), .{ .gravity_y = 0.5 });
        defer geo.deinit();
        // No Select key: selecting is what the sketch does when no tool is
        // on (Travis, 2026-12-01); Esc (or S) leaves a tool.
        {
            // Its state: the selection's tag, else new geometry's.
            const shown = sketch_mode.skConstructionShown();
            const kr = skPaletteKey(@src(), "sketch.palette.construction", icons.graven(.construction_line) orelse dvui.entypo.flow_line, 0, 1, shown == .construction);
            if (shown == .mixed) skMixedMark(kr);
        }
        const names = [_][]const u8{ "sketch.palette.point", "sketch.palette.line", "sketch.palette.polyline", "sketch.palette.arc", "sketch.palette.circle", "sketch.palette.polygon", "sketch.palette.array", "sketch.palette.tessellate", "sketch.palette.dial", "sketch.palette.round-rect", "sketch.palette.slot", "sketch.palette.fillet" };
        inline for (names, 0..) |name, gi| {
            const on = if (sketch_mode.skGeoOf(sketch_mode.sk_tool)) |x| @backingInt(x) == gi else false;
            // The icon of the variant it places next.
            const tvg = icons.gravenAny(sketch_mode.skToolIcon(sketch_mode.sk_geo_last[gi])) orelse dvui.entypo.dot_single;
            // A tool with variants: a ▾ in its corner for their strip.
            if (sketch_mode.sk_geo_tools[gi].len > 1) {
                ribbon_pane.ribbon_next_drop = .sketch_tool;
                ribbon_pane.ribbon_next_drop_arg = gi;
            }
            const variant: ?[]const u8 = if (sketch_mode.sk_geo_tools[gi].len > 1) skToolName(sketch_mode.sk_geo_last[gi]) else null;
            const kr = skPaletteKeyV(@src(), name, tvg, @intCast(gi), 10 + gi, on, variant);
            sk_key_rects[gi] = kr.toNatural();
            if (on) below = kr;
        }
    }
    ribbon_pane.ribbonGap(@src());
    sketchConstrainKeys();
    ribbon_pane.ribbonGap(@src());
    sketchInkKeys();
    _ = dvui.spacer(@src(), .{ .expand = .horizontal });
    {
        const saved_group = app.pushGroup("sketch.end");
        defer app.popGroup(saved_group);
        {
            const pending = sketch_mode.skPending();
            const prev_a = app.faintUnless(pending);
            defer dvui.alphaSet(prev_a);
            var uwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "update", icons.graven(.sketch_update) orelse dvui.entypo.cycle, 0, .{ .data_out = &uwd, .color_fill = if (pending) .{ .color = app.colors.overflow.opacity(0.25) } else null });
            app.elementTip(@src(), uwd.borderRectScale().r, "sketch.end.update", !(pending), 0);
        }
        {
            const pending = sketch_mode.skPending();
            const prev_a = app.faintUnless(pending);
            defer dvui.alphaSet(prev_a);
            var dwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "discard", icons.graven(.sketch_discard) orelse dvui.entypo.back_in_time, 0, .{ .data_out = &dwd });
            app.elementTip(@src(), dwd.borderRectScale().r, "sketch.end.discard", !(pending), 0);
        }
        // Its key as a ribbon key's fade shows it: Enter as ↵, to fit.
        var fkb: [48]u8 = undefined;
        const fk = keymap.shortcutPreferring(&fkb, kmode("sketch"), kact("sketch.finish"), 0, false);
        ribbon_pane.ribbon_next_badge = if (fk != null and std.mem.eql(u8, fk.?, "Enter")) "\u{21B5}" else fk;
        var fwd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "finish", icons.graven(.sketch_finish) orelse dvui.entypo.check, 0, .{ .data_out = &fwd });
        app.elementTip(@src(), fwd.borderRectScale().r, "sketch.end.finish", false, 0);
    }
    _ = on_fill;
    const g = sketch_mode.skGeoOf(sketch_mode.sk_tool) orelse return;
    skToolOverlay(g, below);
}

/// Where each Geometry key was last drawn (natural): a variant strip
/// hangs from its key.
pub var sk_key_rects: [sketch_mode.sk_geo_tools.len]dvui.Rect.Natural = @splat(.{});

/// Which sketch tool's variants the open `.sketch_tool` drop shows.
pub var drop_sk_group: usize = 0;

/// One key of a variant strip: its element tag, icon, tip and the
/// argument its action takes.
pub const StripItem = struct { tag: []const u8, icon: []const u8, tip: []const u8, arg: i32, on: bool, allowed: bool = true };

/// A tool's variants as a strip of keys (the owner, 2026-11-29): each its
/// icon, its number (1, 2, … chooses it while the strip has the keyboard)
/// and a tip. Choosing one runs its action, which shuts the strip and
/// starts that variant (the tool's key shows it from then on).
pub fn variantStrip(items: []const StripItem) void {
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .key) continue;
        const k = e.evt.key;
        if (k.action != .down) continue;
        const n: ?usize = switch (k.code) {
            .one, .kp_1 => 0,
            .two, .kp_2 => 1,
            .three, .kp_3 => 2,
            .four, .kp_4 => 3,
            .five, .kp_5 => 4,
            .six, .kp_6 => 5,
            .seven, .kp_7 => 6,
            .eight, .kp_8 => 7,
            else => null,
        };
        const i = n orelse continue;
        if (i >= items.len or !items[i].allowed) continue;
        e.handle(@src(), dvui.currentWindow().data());
        app.pushButtonEvent(items[i].tag, items[i].arg);
        return;
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .padding = .all(4) });
    defer row.deinit();
    const was = ribbon_pane.in_ribbon;
    ribbon_pane.in_ribbon = true;
    defer ribbon_pane.in_ribbon = was;
    for (items, 0..) |it, i| {
        var cell = dvui.box(@src(), .{}, .{ .id_extra = i });
        defer cell.deinit();
        const prev_a = app.faintUnless(it.allowed);
        defer dvui.alphaSet(prev_a);
        var nb: [4]u8 = undefined;
        ribbon_pane.ribbon_next_badge = std.fmt.bufPrint(&nb, "{d}", .{i + 1}) catch null;
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), it.tag, it.icon, it.arg, .{ .tag = it.tag, .data_out = &wd, .id_extra = i, .color_fill = if (it.on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        dvui.tooltip(@src(), .{ .active_rect = wd.borderRectScale().r }, "{s} ({d})", .{ it.tip, i + 1 }, .{ .id_extra = i });
    }
}

/// A sketch tool's variants (`variantStrip`).
pub fn skVariantStrip() void {
    const g = drop_sk_group;
    if (g >= sketch_mode.sk_geo_tools.len) return;
    const tools = sketch_mode.sk_geo_tools[g];
    const tool_name = switch (g) {
        inline 0...sk_palette_ids.len - 1 => |k| ui_labels.get(sk_palette_ids[k]),
        else => "",
    };
    const ar = dvui.currentWindow().arena();
    var items: [8]StripItem = undefined;
    for (tools, 0..) |t, i| {
        const allowed = sketch_mode.skToolAllowed(t);
        const id = std.fmt.allocPrint(ar, "sketch.tool.{s}", .{skToolId(t)}) catch return;
        app.recordDrawn(id, @backingInt(t));
        items[i] = .{
            .tag = app.uniqueTag(id),
            .icon = icons.gravenAny(sketch_mode.skToolIcon(t)) orelse dvui.entypo.dot_single,
            .tip = std.fmt.allocPrint(ar, "{s}: {s}{s}", .{ tool_name, skToolName(t), if (allowed) "" else " (construction only: G N first)" }) catch "",
            .arg = @backingInt(t),
            .on = sketch_mode.sk_tool == t,
            .allowed = allowed,
        };
    }
    variantStrip(items[0..tools.len]);
}

/// The Geometry keys' element ids, by tool.
const sk_palette_ids = [_][]const u8{ "sketch.palette.point", "sketch.palette.line", "sketch.palette.polyline", "sketch.palette.arc", "sketch.palette.circle", "sketch.palette.polygon", "sketch.palette.array", "sketch.palette.tessellate", "sketch.palette.dial", "sketch.palette.round-rect", "sketch.palette.slot", "sketch.palette.fillet" };

/// A key of the sketch ribbon's Geometry group, tinted while on.
fn skPaletteKey(src: std.builtin.SourceLocation, comptime id: []const u8, tvg: []const u8, arg: i32, id_extra: usize, on: bool) dvui.Rect.Physical {
    return skPaletteKeyV(src, id, tvg, arg, id_extra, on, null);
}

/// A key's mixed state (a tri-state's dash): half its fill, a bar across
/// its foot.
fn skMixedMark(r: dvui.Rect.Physical) void {
    const focus = dvui.themeGet().focus;
    r.fill(.all(3 * dvui.windowNaturalScale()), .{ .color = .{ .color = focus.opacity(0.15) } });
    const k = dvui.windowNaturalScale();
    const y = r.y + r.h - 4 * k;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = r.x + r.w * 0.3, .y = y }, .{ .x = r.x + r.w * 0.7, .y = y } } }, .{ .thickness = 2 * k, .color = .{ .color = focus } });
}

/// The same, a tool with variants naming the one it places next.
fn skPaletteKeyV(src: std.builtin.SourceLocation, comptime id: []const u8, tvg: []const u8, arg: i32, id_extra: usize, on: bool, variant: ?[]const u8) dvui.Rect.Physical {
    // Its own parent, so its tooltip's ID is its own.
    var b = dvui.box(src, .{}, .{ .id_extra = id_extra, .gravity_y = 0.5 });
    defer b.deinit();
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), id, tvg, arg, .{ .data_out = &wd, .tag = app.uniqueTag(id), .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
    const r = wd.borderRectScale().r;
    const e = comptime elements.get(id);
    if (variant) |v|
        dvui.tooltip(@src(), .{ .active_rect = r }, "{s}: {s}", .{ ui_labels.get(id), v }, .{})
    else if (e.tip.len > 0) app.elementTip(@src(), r, id, false, 0) else dvui.tooltip(@src(), .{ .active_rect = r }, "{s}", .{ui_labels.get(id)}, .{});
    return r;
}

/// The sketch's constraint kinds as the ribbon shows them: each its
/// button and the action its keys are bound to.
pub const sk_constrain_kinds = [_]struct { k: sketch_ops.SkKind, id: []const u8, key_action: ?[]const u8 = null, icon: icons.GIcon }{
    .{ .k = .coincident, .id = "sketch.constrain.coincident", .key_action = "sketch.constraint.coincident", .icon = .con_coincident },
    .{ .k = .horizontal, .id = "sketch.constrain.horizontal", .key_action = "sketch.constraint.horizontal", .icon = .con_horizontal },
    .{ .k = .vertical, .id = "sketch.constrain.vertical", .key_action = "sketch.constraint.vertical", .icon = .con_vertical },
    .{ .k = .point_on, .id = "sketch.constrain.on-object", .key_action = "sketch.constraint.point-on", .icon = .con_on_object },
    .{ .k = .tangent, .id = "sketch.constrain.tangent", .key_action = "sketch.constraint.tangent", .icon = .con_tangent },
    .{ .k = .perpendicular, .id = "sketch.constrain.perpendicular", .key_action = "sketch.constraint.perpendicular", .icon = .con_perpendicular },
    .{ .k = .parallel, .id = "sketch.constrain.parallel", .key_action = "sketch.constraint.parallel", .icon = .con_parallel },
    .{ .k = .equal, .id = "sketch.constrain.equal", .key_action = "sketch.constraint.equal", .icon = .con_equal },
    .{ .k = .symmetric, .id = "sketch.constrain.symmetric", .key_action = "sketch.constraint.symmetric", .icon = .con_symmetric },
    .{ .k = .distance, .id = "sketch.constrain.distance", .key_action = "sketch.constraint.distance", .icon = .con_distance },
    .{ .k = .distance_x, .id = "sketch.constrain.horizontal-distance", .key_action = "sketch.constraint.distance-x", .icon = .con_distance_x },
    .{ .k = .distance_y, .id = "sketch.constrain.vertical-distance", .key_action = "sketch.constraint.distance-y", .icon = .con_distance_y },
    .{ .k = .radius, .id = "sketch.constrain.radius", .key_action = "sketch.constraint.radius", .icon = .con_radius },
    .{ .k = .diameter, .id = "sketch.constrain.diameter", .key_action = "sketch.constraint.diameter", .icon = .con_diameter },
    .{ .k = .angle, .id = "sketch.constrain.angle", .key_action = "sketch.constraint.angle", .icon = .con_angle },
    .{ .k = .fixed, .id = "sketch.constrain.lock", .key_action = "sketch.constraint.lock", .icon = .con_locked },
};

/// The sketch ribbon's Constrain group: a key for each kind, its single
/// key in its fade, faint where the selection does not suit it.
fn sketchConstrainKeys() void {
    const saved_group = app.pushGroup("sketch.constrain");
    defer app.popGroup(saved_group);
    const kinds = sk_constrain_kinds;
    var row = ribbon_pane.keyRow(@src(), .{ .gravity_y = 0.5 });
    defer row.deinit();
    inline for (kinds, 0..) |k, i| {
        var buf: [8]skl.Constraint = undefined;
        const fits = sketch_ops.skConstraintsFor(k.k, &buf) > 0;
        const prev_a = app.faintUnless(fits);
        defer dvui.alphaSet(prev_a);
        // Its key: the keymap's for the constraint, in the sketch's keys.
        var kb: [48]u8 = undefined;
        ribbon_pane.ribbon_next_badge = if (k.key_action) |ka| keymap.shortcutPreferring(&kb, kmode("sketch"), kact(ka), 0, false) else null;
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), k.id, icons.gravenAny(k.icon) orelse dvui.entypo.link, @backingInt(k.k), .{ .id_extra = 100 + i, .data_out = &wd, .tag = app.uniqueTag(k.id) });
        var tb: [96]u8 = undefined;
        dvui.tooltip(@src(), .{ .active_rect = wd.borderRectScale().r }, "{s}", .{ui_labels.fill(&tb, ui_labels.get("sketch.constrain.tip"), .{ui_labels.get(k.id)})}, .{ .id_extra = 100 + i });
    }
}

/// The sketch ribbon's Ink group: ink the selection in the current stroke
/// style, fill the area it closes in the current fill style.
fn sketchInkKeys() void {
    var buf: [256]skl.pieces.Found = undefined;
    const gs = sketch_mode.skFound(&buf);
    var row = ribbon_pane.keyRow(@src(), .{ .gravity_y = 0.5 });
    defer row.deinit();
    skDrawingChoice();
    {
        // Stroke (the owner, 2026-12-01): one key, as Fill. With curves
        // chosen it strokes them (or takes their stroke off), tinted while
        // every one is stroked; with none, the stroke tool, tinted while on.
        const saved_group = app.pushGroup("ink");
        defer app.popGroup(saved_group);
        const on = (sketch_mode.sk_ink_tool == .stroke and sketch_mode.sk_tool == .none) or (gs.len > 0 and sketch_mode.skAllStroked(gs));
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "stroke-tool", icons.graven(.stroke_tool) orelse dvui.entypo.pencil, 0, .{ .data_out = &wd, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        app.elementTip(@src(), wd.borderRectScale().r, "ink.stroke-tool", on, 0);
    }
    {
        // Fill (the owner, 2026-12-01): one key. With a closed path chosen
        // it is a toggle, tinted while that path is filled; with none, the
        // fill tool, tinted while on.
        const saved_group = app.pushGroup("fill");
        defer app.popGroup(saved_group);
        const on = (sketch_mode.sk_ink_tool == .fill and sketch_mode.sk_tool == .none) or (sketch_mode.skSelEncloses(gs) and sketch_mode.skFillOf(gs) != null);
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "fill-selection", icons.graven(.fill_area) orelse dvui.entypo.drop, 0, .{ .data_out = &wd, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        app.elementTip(@src(), wd.borderRectScale().r, "fill.fill-selection", on, 0);
    }
    {
        const saved_group = app.pushGroup("caption");
        defer app.popGroup(saved_group);
        const prev_a = app.faintUnless(sketch_mode.skCaptionFrom() != null);
        defer dvui.alphaSet(prev_a);
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "add-caption", icons.graven(.add_caption) orelse dvui.entypo.message, 0, .{ .data_out = &wd });
        app.elementTip(@src(), wd.borderRectScale().r, "caption.add-caption", false, 0);
        dvui.alphaSet(prev_a);
        var wj: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "connect", icons.graven(.connect) orelse dvui.entypo.flow_line, 0, .{ .data_out = &wj });
        app.elementTip(@src(), wj.borderRectScale().r, "caption.connect", false, 0);
    }
    {
        const saved_group = app.pushGroup("wire");
        defer app.popGroup(saved_group);
        var fbuf: [256]skl.pieces.Found = undefined;
        const prev_a = app.faintUnless(sketch_mode.skFound(&fbuf).len > 0);
        defer dvui.alphaSet(prev_a);
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "divide-path", icons.graven(.divide_path) orelse dvui.entypo.dots_three_horizontal, 0, .{ .data_out = &wd });
        app.elementTip(@src(), wd.borderRectScale().r, "wire.divide-path", false, 0);
    }
    {
        // Ink only: the sketch's layer shows its ink alone (`layout.tags`),
        // tinted while it does.
        const saved_group = app.pushGroup("sketch.show");
        defer app.popGroup(saved_group);
        const on = if (sketch_mode.skItem()) |it| it.hidden.eql(layout.tags.Preset.ink_only.hidden()) else false;
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "ink-only", icons.graven(.ink_only) orelse dvui.entypo.eye, 0, .{ .data_out = &wd, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        app.elementTip(@src(), wd.borderRectScale().r, "sketch.show.ink-only", on, 0);
    }
}

/// Several drawings (ink contexts) over one sketch, in the interface: off
/// for the first release (Travis, 2026-11-26), one drawing per sketch shown.
/// The model and library keep several (`addDrawing`, `Panel.drawing`), and
/// documents holding several still open and draw; only the Ink group's New
/// drawing and drawing choice, and a sketch panel's Drawing, are hidden.
const several_drawings_ui = false;

/// The Ink group's drawing: which of the sketch's drawings (ink
/// contexts) ink and fills go into, and New drawing.
fn skDrawingChoice() void {
    if (!several_drawings_ui) return;
    const r = doc.sketch_edit orelse return;
    const saved_group = app.pushGroup("ink");
    defer app.popGroup(saved_group);
    const ar = dvui.currentWindow().arena();
    const sid = doc.state.model.sketches.items[r.sketch].id;
    var names: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(layout.model.ObjectId) = .empty;
    for (doc.state.model.figures.items) |f| if (f.sketch == sid) {
        names.append(ar, f.name) catch return;
        ids.append(ar, f.id) catch return;
    };
    if (names.items.len > 1) {
        var col = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_y = 0.5, .min_size_content = .{ .w = 130 } });
        defer col.deinit();
        app.tagParent("Drawing");
        var choice: usize = 0;
        if (doc.state.model.sketchFigure(sid)) |fi| for (ids.items, 0..) |id, k| {
            if (id == doc.state.model.figures.items[fi].id) choice = k;
        };
        if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .gravity_y = 0.5 })) {
            app.actV(.setSketchDrawing, .{ r.sketch, ids.items[choice] });
        }
    }
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), "new-drawing", icons.graven(.new_drawing) orelse dvui.entypo.add_to_list, 0, .{ .data_out = &wd });
    app.elementTip(@src(), wd.borderRectScale().r, "ink.new-drawing", false, 0);
}

/// The drop below the geometry buttons for the active tool: only for a
/// tool with something to choose before it is placed (a polygon's sides,
/// an array's counts, a tessellation's tile). Drawing tools otherwise hang
/// nothing in the way of drawing (Travis, 2026-12-02): variants are in the
/// strip its key's ▾ opens (M still steps through them), and what a
/// step wants shows on the canvas as it is placed.
fn skToolOverlay(g: sketch_mode.SkGeo, key: dvui.Rect.Physical) void {
    const has_options = (g == .array and sketch_mode.sk_tool != .polar_grid) or g == .polygon or g == .tessellate;
    if (!has_options) return;
    const saved_group = app.pushGroup("sketch.tool");
    defer app.popGroup(saved_group);
    // Hanging from the tool's key, as every drop does; it stays while the
    // tool is on.
    var hp = ribbon_pane.hangBegin(@src(), key, ribbon_pane.hang_sketch_tool, false);
    defer hp.end();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 300 }, .padding = .all(6) });
    defer body.deinit();
    switch (g) {
        .array => skArrayCounts(),
        .polygon => skPolygonSides(),
        .tessellate => skTessOptions(),
        else => {},
    }
}

/// The array macro's counts (the array tool's, shared): a polar array's
/// columns round, rings and sweep; a rectangular one's columns and rows.
fn skArrayCounts() void {
    const saved = app.pushGroup("array");
    defer app.popGroup(saved);
    const polar = false;
    const labels: [3][]const u8 = if (polar) .{ "Around", "Rings", "Sweep, °" } else .{ "Columns", "Rows", "" };
    inline for (0..3) |i| if (i < 2 or polar) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i });
        defer row.deinit();
        app.propName(labels[i]);
        if (i == 2) {
            if (accepted.numberField(@src(), f64, app.array_tool.sweep, 1, 360, .{ .id_extra = i, .expand = .horizontal })) |v| app.array_tool.sweep = v;
        } else {
            const cur: *u32 = if (polar) (if (i == 0) &app.array_tool.around else &app.array_tool.rings) else (if (i == 0) &app.array_tool.cols else &app.array_tool.rows);
            if (accepted.numberField(@src(), f64, @floatFromInt(cur.*), 1, 999, .{ .id_extra = i, .expand = .horizontal })) |v| cur.* = @intFromFloat(@round(v));
        }
    };
}

/// The tessellate tool's tile, and whether only whole tiles are kept.
pub const tess_names = [_][]const u8{ "triangles", "squares", "hexagons" };

pub const tess_tile_sides = [_]u32{ 3, 4, 6 };

fn skTessOptions() void {
    const saved = app.pushGroup("tessellate");
    defer app.popGroup(saved);
    const pad: dvui.Rect = .{ .x = 6, .w = 6, .y = 3, .h = 3 };
    {
        var flex = dvui.flexbox(@src(), .{ .justify_content = .start }, .{ .expand = .horizontal });
        defer flex.deinit();
        for (tess_names, tess_tile_sides, 0..) |name, n, i| {
            const on = sketch_mode.tess_sides == n;
            app.keyButton(@src(), name, @intCast(n), .{ .id_extra = i, .margin = .all(1), .padding = pad, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        }
    }
    _ = app.tcheckbox(@src(), &sketch_mode.tess_whole, "Whole tiles only", .{});
}

/// The polygon tool's sides: the common ones by name, or any number.
const polygon_names = [_][]const u8{ "triangle", "square", "pentagon", "hexagon", "heptagon", "octagon" };

fn skPolygonSides() void {
    const saved = app.pushGroup("polygon");
    defer app.popGroup(saved);
    const pad: dvui.Rect = .{ .x = 6, .w = 6, .y = 3, .h = 3 };
    {
        var flex = dvui.flexbox(@src(), .{ .justify_content = .start }, .{ .expand = .horizontal });
        defer flex.deinit();
        for (polygon_names, 3..) |name, n| {
            const on = sketch_mode.polygon_sides == n;
            app.keyButton(@src(), name, @intCast(n), .{ .id_extra = n, .margin = .all(1), .padding = pad, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        }
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.propName("Sides");
    if (accepted.numberField(@src(), f64, @floatFromInt(sketch_mode.polygon_sides), 3, 360, .{ .expand = .horizontal })) |v| sketch_mode.polygon_sides = @intFromFloat(@round(v));
}

/// A sketch tool's label (its element, `sketch.tool.<name>`).
pub fn skToolName(t: SkTool) []const u8 {
    return switch (t) {
        inline else => |x| ui_labels.get("sketch.tool." ++ comptime title_bar.kebabName(@tagName(x))),
    };
}

/// A sketch tool's element id's last part.
fn skToolId(t: SkTool) []const u8 {
    return switch (t) {
        inline else => |x| comptime title_bar.kebabName(@tagName(x)),
    };
}

/// How many typed values the step being placed has (see `skStepFields`).
fn skStepFieldCount() usize {
    const n = doc.sk_nclicks;
    const arc_end = sketch_mode.sk_tool == .arc_centre and n == 2;
    const from_prev = n > 0 and switch (sketch_mode.sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
    return 2 + @as(usize, if (from_prev) 2 else if (arc_end) 1 else 0);
}

/// The typed values of the step being placed: where it goes (x, y), and,
/// from the point before, how far and at what angle (a circle's or an
/// arc's radius); an arc's end, at what angle from its centre. Shown live
/// from the pointer; Enter in one places the step there.
var sk_step_text: [4][24]u8 = undefined;

/// Values typed for the step being placed: kept, not followed live, until
/// it is placed (or the tool changes).
pub var sk_step_typed = [4]?f64{ null, null, null, null };

pub var sk_step_of: struct { tool: SkTool, n: usize } = .{ .tool = .none, .n = 0 };

fn skStepFields() void {
    const saved_group = app.pushGroup("sketch.step");
    defer app.popGroup(saved_group);
    const p = sketch_mode.skClickPoint() orelse geom.Point{ .x = 0, .y = 0 };
    const n = doc.sk_nclicks;
    const prev: ?geom.Point = if (n > 0) doc.sk_clicks[n - 1] else null;
    const arc_end = sketch_mode.sk_tool == .arc_centre and n == 2;
    const from_prev = prev != null and switch (sketch_mode.sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
    const base: geom.Point = if (arc_end) doc.sk_clicks[0] else prev orelse p;
    const live_len = sketch_mode.skDist(base, p);
    const live_ang = std.math.atan2(p.y - base.y, p.x - base.x) * 180 / std.math.pi;
    const radius_word = sketch_mode.sk_tool == .circle or sketch_mode.sk_tool == .arc_centre;
    // A new step (or tool) forgets what was typed for the last.
    const new_step = sk_step_of.tool != sketch_mode.sk_tool or sk_step_of.n != n;
    if (new_step) {
        sk_step_typed = .{ null, null, null, null };
        sk_step_of = .{ .tool = sketch_mode.sk_tool, .n = n };
    }
    var vals = [4]f64{ p.x, p.y, live_len, live_ang };
    for (&vals, sk_step_typed) |*v, t| if (t) |x| {
        v.* = x;
    };
    var entered: ?usize = null;
    const labels = [4][]const u8{ "x, mm", "y, mm", if (radius_word) "Radius, mm" else "Length, mm", if (arc_end) "End angle, °" else "Angle, °" };
    for (0..4) |k| {
        if (k == 2 and !from_prev) continue;
        if (k == 3 and !from_prev and !arc_end) continue;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = k });
        defer row.deinit();
        app.prop_plain = true;
        app.propName(labels[k]);
        const live = std.fmt.bufPrint(&sk_step_text[k], "{d:.2}", .{vals[k]}) catch "";
        // Typed values are drawn bold: they hold until the step is placed.
        var te = dvui.textEntry(@src(), .{}, .{ .expand = .horizontal, .id_extra = 7700 + k, .font = if (sk_step_typed[k] != null) dvui.Font.theme(.body).withWeight(.bold) else null });
        const focused = te.data().id == dvui.focusedWidgetId();
        // A new step shows its live values, the field with the keyboard
        // too (what was typed went to the step placed).
        if ((new_step or !focused) and sk_step_typed[k] == null and !std.mem.eql(u8, te.textGet(), live)) te.textSet(live, new_step and focused);
        if (te.text_changed and focused and !new_step) {
            sk_step_typed[k] = std.fmt.parseFloat(f64, std.mem.trim(u8, te.textGet(), " ")) catch null;
        }
        if (std.fmt.parseFloat(f64, std.mem.trim(u8, te.textGet(), " "))) |v| vals[k] = v else |_| {}
        if (focused and te.enter_pressed) entered = k;
        te.deinit();
    }
    const k = entered orelse return;
    const target: geom.Point = switch (k) {
        0, 1 => .{ .x = vals[0], .y = vals[1] },
        else => blk: {
            const r = if (arc_end) sketch_mode.skDist(doc.sk_clicks[0], doc.sk_clicks[1]) else vals[2];
            const a = vals[3] * std.math.pi / 180;
            break :blk .{ .x = base.x + r * @cos(a), .y = base.y + r * @sin(a) };
        },
    };
    sketch_ops.skToolClick(target, skGivenNow(false));
}

/// What the step being placed is given now: the values typed for it, and
/// (`locked`: placed by a click) what the pointer is locked onto.
pub fn skGivenNow(locked: bool) sketch_ops.SkClickGiven {
    var g: sketch_ops.SkClickGiven = .{};
    if (sk_step_of.tool == sketch_mode.sk_tool and sk_step_of.n == doc.sk_nclicks) g.typed = sk_step_typed;
    if (locked) if (doc.sk_lock) |l| {
        g.on = l.pick;
    };
    // What the auto-constraint modes found (`skAutoPoint`).
    if (locked and g.on == null) {
        g.on = sketch_mode.sk_auto_on;
        if (sketch_mode.sk_auto_level) |deg| if (g.typed[3] == null) {
            g.typed[3] = deg;
        };
    }
    return g;
}

/// The canvas area in physical pixels, from the last frame.
pub fn canvasArea() dvui.Rect.Physical {
    const ns = dvui.windowNaturalScale();
    return .{ .x = doc.canvas_rect.x * ns, .y = doc.canvas_rect.y * ns, .w = doc.canvas_rect.w * ns, .h = doc.canvas_rect.h * ns };
}

/// The sketch being edited: its readout and its constraints.
pub fn sketchModeProperties() void {
    const saved_group = app.pushGroup("sketch-mode");
    defer app.popGroup(saved_group);
    const it = sketch_mode.skItem() orelse return;
    app.propText("Sketch", "{s}", .{it.name}, 1);
    if (sketch_mode.skAnalysis()) |x| {
        if (x.fully_constrained) app.propText("State", "{s}", .{"fully constrained"}, 2) else app.propText("Freedom", "{d} left", .{x.dof}, 2);
        if (x.conflicting.len > 0) app.propText("Conflicts", "{d}", .{x.conflicting.len}, 3);
        if (x.redundant.len > 0) app.propText("Redundant", "{d}", .{x.redundant.len}, 4);
    }
    if (app.skSelectedConnection(it)) |ci| app.connectionProperties(doc.sketch_edit.?.sketch, ci);
    if (app.skSelectedObject(it)) |obj| app.objectProperties(it, obj);
    sketch_draw.skPathProperties(it);
    sketch_mode.sketchInkProperties();
    sketch_mode.sketchFillProperties();
    skAutoProperties();
    skExternalProperties();
    skConstraintList(it);
    sketchPhysicalWhen(it);
    sketchParameters(it);
}

/// 3D references' faces, z up (as the 3D view shows them), by file and
/// up axis: read once, when a sketch first asks (a STEP file reads in a
/// fraction of a second). Null: it could not be read.
var ref_faces: std.StringHashMapUnmanaged(?[]const occt3d.Face) = .empty;

var ref_faces_arena: std.heap.ArenaAllocator = .init(std.heap.c_allocator);

fn upToZ(up: layout.model.Up3d, p: [3]f64) [3]f64 {
    return switch (up) {
        .z => p,
        .y => .{ p[0], -p[2], p[1] },
        .x => .{ p[1], p[2], p[0] },
    };
}

/// 3D reference `ri`'s faces, z up, centred as tiles carry it: the middle
/// of its footprint at x = y = 0, its foot at z = 0.
pub fn refFaces(ri: usize) ?[]const occt3d.Face {
    const m = &doc.state.model;
    if (ri >= m.references3d.items.len) return null;
    const ref = m.references3d.items[ri];
    const a = ref_faces_arena.allocator();
    const path = mesh_jobs.refFile(dvui.currentWindow().arena(), ref);
    var kb: [1100]u8 = undefined;
    const key = std.fmt.bufPrint(&kb, "{s}|{s}", .{ @tagName(ref.up), path }) catch return null;
    if (ref_faces.get(key)) |got| return got;
    const k = a.dupe(u8, key) catch return null;
    const read = occt3d.stepFaces(a, path, 0.02) catch null;
    var got: ?[]const occt3d.Face = null;
    if (read) |faces| {
        var lo: [3]f64 = @splat(std.math.inf(f64));
        var hi: [3]f64 = @splat(-std.math.inf(f64));
        for (faces) |f| for (f.polys) |pl| for (pl) |q| {
            const p = upToZ(ref.up, q);
            for (0..3) |i| {
                lo[i] = @min(lo[i], p[i]);
                hi[i] = @max(hi[i], p[i]);
            }
        };
        const mid: [3]f64 = .{ (lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, lo[2] };
        const out = a.alloc(occt3d.Face, faces.len) catch return null;
        for (faces, out) |f, *o| {
            const polys = a.alloc([]const [3]f64, f.polys.len) catch return null;
            for (f.polys, polys) |pl, *op| {
                const pts = a.alloc([3]f64, pl.len) catch return null;
                for (pl, pts) |q, *d| {
                    const p = upToZ(ref.up, q);
                    d.* = .{ p[0] - mid[0], p[1] - mid[1], p[2] - mid[2] };
                }
                op.* = pts;
            }
            const c = upToZ(ref.up, f.centroid);
            o.* = .{ .surface = f.surface, .area = f.area, .centroid = .{ c[0] - mid[0], c[1] - mid[1], c[2] - mid[2] }, .normal = upToZ(ref.up, f.normal), .polys = polys };
        }
        got = out;
    }
    ref_faces.put(a, k, got) catch return null;
    return got;
}

/// The 3D reference whose faces the sketch editor offers (an index).
pub var sk_ext_ref: usize = 0;

/// The faces of `faces` that face up or down (seen from above, they are
/// not edge-on), highest first, as indices.
pub fn upFaces(a: std.mem.Allocator, faces: []const occt3d.Face) []usize {
    var out: std.ArrayList(usize) = .empty;
    for (faces, 0..) |f, i| if (@abs(f.normal[2]) > 0.5 and f.area > 0.5) out.append(a, i) catch return out.items;
    std.mem.sort(usize, out.items, faces, struct {
        fn lt(fs: []const occt3d.Face, x: usize, y: usize) bool {
            return fs[x].centroid[2] > fs[y].centroid[2];
        }
    }.lt);
    return out.items;
}

/// External geometry for the sketch being edited (the owner, 2026-12-01):
/// a 3D reference's faces that face up or down, each added as its edges
/// seen from above (fixed, construction), centred as tiles carry the part.
fn skExternalProperties() void {
    const m = &doc.state.model;
    skPlaneSections();
    if (m.references3d.items.len == 0) return;
    const saved_group = app.pushGroup("external");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"External geometry"}, 8401);
    const ar = dvui.currentWindow().arena();
    if (sk_ext_ref >= m.references3d.items.len) sk_ext_ref = 0;
    const names = ar.alloc([]const u8, m.references3d.items.len) catch return;
    for (m.references3d.items, names) |r, *n| n.* = r.name;
    if (app.choiceRow("From", names, sk_ext_ref, 8403)) |k| sk_ext_ref = k;
    const faces = refFaces(sk_ext_ref) orelse {
        app.propText("Faces", "{s}", .{"its file could not be read"}, 8404);
        return;
    };
    // The part's footprint: faces much smaller across (a stem's ribs)
    // are left out.
    var span: f64 = 0;
    for (faces) |f| for (f.polys) |pl| for (pl) |p| {
        span = @max(span, @max(@abs(p[0]), @abs(p[1])));
    };
    var small: usize = 0;
    var k: usize = 0;
    for (upFaces(ar, faces)) |fi| {
        const f = faces[fi];
        var lo: [2]f64 = @splat(std.math.inf(f64));
        var hi: [2]f64 = @splat(-std.math.inf(f64));
        for (f.polys) |pl| for (pl) |p| for (0..2) |i| {
            lo[i] = @min(lo[i], p[i]);
            hi[i] = @max(hi[i], p[i]);
        };
        if (@max(hi[0] - lo[0], hi[1] - lo[1]) < 0.5 * span) {
            small += 1;
            continue;
        }
        defer k += 1;
        const label = std.fmt.allocPrint(ar, "{s} {s} {d:.1} × {d:.1}, z {d:.1} mm", .{ surfaceName(f.surface), if (f.normal[2] > 0) "↑" else "↓", hi[0] - lo[0], hi[1] - lo[1], f.centroid[2] }) catch continue;
        const key = std.fmt.allocPrint(ar, "{d}", .{fi + 1}) catch continue;
        app.keyButtonText(@src(), label, @intCast(fi), .{ .tag = app.listTag("external.face", key), .expand = .horizontal, .id_extra = 8410 + k, .margin = .{ .y = 2 } });
    }
    if (small > 0) app.propText("Left out", "{d} small faces", .{small}, 8405);
}

/// Reference planes as cut planes (the owner, 2026-12-09): each plane's
/// section through its space's 3D objects, added to the sketch being
/// edited as external geometry (fixed), in the plane's own x and y.
fn skPlaneSections() void {
    const m = &doc.state.model;
    var any = false;
    for (m.spaces.items) |sp| any = any or sp.ref_planes.items.len > 0;
    if (!any) return;
    app.heading("{s}", .{"Sections by reference planes"}, 8420);
    var k: usize = 0;
    for (m.spaces.items) |sp| for (sp.ref_planes.items) |p| {
        defer k += 1;
        const ar = dvui.currentWindow().arena();
        const label = std.fmt.allocPrint(ar, "Section by {s}", .{p.name}) catch continue;
        if (dvui.button(@src(), label, .{}, .{ .expand = .horizontal, .id_extra = 8421 + k, .margin = .{ .y = 2 } })) {
            const curves = ref_planes.sectionCurves(ar, p.id);
            if (curves.len == 0) {
                app.tell("That plane cuts nothing shown in 3D (give the canvas depth first: 3). ");
            } else if (sketch_mode.skEdit(.{ .external = .{ .curves = curves, .reference = p.id, .face = 0, .construction = sketch_mode.sk_construction } }) != null) {
                app.tell("Section added as external geometry: fixed, in the plane's x and y; constrain to it, ink it or trace it. ");
                app.refreshProblems();
            }
        }
    };
}

fn surfaceName(sf: occt3d.Surface) []const u8 {
    return switch (sf) {
        .plane => "Plane",
        .cylinder => "Cylinder",
        .cone => "Cone",
        .sphere => "Sphere",
        .torus => "Torus",
        .bspline => "Freeform",
        .other => "Surface",
    };
}

/// Face `fi` of the 3D reference chosen in the sketch editor, added to
/// the sketch as external geometry: its edges seen from above.
pub fn skAddExternalFace(fi: usize) void {
    const m = &doc.state.model;
    const faces = refFaces(sk_ext_ref) orelse return;
    if (fi >= faces.len) return;
    const a = dvui.currentWindow().arena();
    const curves = a.alloc([]const geom.Point, faces[fi].polys.len) catch return;
    for (faces[fi].polys, curves) |pl, *c| {
        const pts = a.alloc(geom.Point, pl.len) catch return;
        for (pl, pts) |p, *q| q.* = .{ .x = p[0], .y = p[1] };
        c.* = pts;
    }
    // Construction or not as new geometry is (the construction key): not,
    // its closed paths are the sketch's profiles, a tile's outline.
    if (sketch_mode.skEdit(.{ .external = .{ .curves = curves, .reference = m.references3d.items[sk_ext_ref].id, .face = @intCast(fi), .construction = sketch_mode.sk_construction } }) != null) {
        app.tell(if (sketch_mode.sk_construction) "Face added as external geometry: fixed, construction; constrain to it, ink it or trace it. " else "Face added as external geometry: fixed; its closed paths are the sketch's profiles. ");
        app.refreshProblems();
    }
}

/// The auto-constraint modes (`SkAuto`), for every sketch.
fn skAutoProperties() void {
    const saved_group = app.pushGroup("auto-constraints");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Auto constraints"}, 8301);
    _ = app.tcheckbox(@src(), &sketch_mode.sk_auto.coincide, "Join points that land on points", .{ .id_extra = 8302 });
    _ = app.tcheckbox(@src(), &sketch_mode.sk_auto.on_curve, "Hold points placed on curves", .{ .id_extra = 8303 });
    _ = app.tcheckbox(@src(), &sketch_mode.sk_auto.level, "Level lines near horizontal or vertical", .{ .id_extra = 8304 });
    if (sketch_mode.sk_auto.level) if (canvas_grids.numberProp("Within slope, %", sketch_mode.sk_auto.level_pct, 0, 50, 8305)) |v| {
        sketch_mode.sk_auto.level_pct = @floatCast(v);
    };
}

/// What a constraint's object picked in Properties is drawn in: a pigment
/// of its own, apart from the selection's.
pub const flash_colour: dvui.Color = .{ .r = canvas_theme.fluor_construction.r, .g = canvas_theme.fluor_construction.g, .b = canvas_theme.fluor_construction.b };

var sk_flash_sel: usize = 0;

/// The constraints of the selected geometry (all of them when nothing is
/// selected), one a line: its kind's icon (choosing the constraint), then
/// a button for each primitive it names, its icon the primitive's kind
/// (showing it on the canvas), a dimension's value, drive or reference,
/// and remove.
fn skConstraintList(it: sketch_mode.SkPlace) void {
    const s = it.sketch;
    // The selected geometry.
    var picked: [32]skl.GeomId = undefined;
    var np: usize = 0;
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |c| c,
            .point => |r| r.geom,
            .constraint => continue,
            .piece => |f| f.geom,
            .crossing, .wire => continue,
        };
        if (np < picked.len) {
            picked[np] = g;
            np += 1;
        }
    }
    // A highlight lasts while the selection it was made for does.
    if (doc.sk_flash != null and sk_flash_sel != selHash()) doc.sk_flash = null;
    if (np == 0) app.heading("{s}", .{"Constraints"}, 8200) else app.heading("Constraints of the selection", .{}, 8200);
    const an = sketch_mode.skAnalysis();
    var shown: usize = 0;
    for (s.constraints.items, 0..) |c, ci| {
        if (np > 0) {
            var hit = false;
            for (picked[0..np]) |g| if (skl.refersTo(c, g)) {
                hit = true;
            };
            if (!hit) continue;
        }
        // External geometry's own joins: part of what it is, not a choice.
        if (sketch_draw.skExternalOwn(s, c)) continue;
        shown += 1;
        var flagged: ?dvui.Color = null;
        if (an) |x| {
            for (x.conflicting) |k| if (k == ci) {
                flagged = app.colors.overflow;
            };
            for (x.redundant) |k| if (k == ci) {
                flagged = app.colors.overflow.opacity(0.7);
            };
        }
        const sel = sketch_draw.skSelected(.{ .constraint = @intCast(ci) });
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
            .expand = .horizontal,
            .id_extra = ci,
            .margin = .{ .y = 1 },
            .background = sel or flagged != null,
            .color_fill = if (sel) .{ .color = dvui.themeGet().focus.opacity(0.3) } else if (flagged) |f| .{ .color = f.opacity(0.18) } else null,
            .corners = .all(4),
        });
        defer row.deinit();
        var tb: [96]u8 = undefined;
        const text = sketch_ops.skConstraintText(&tb, c);
        const pad: dvui.Rect = .all(2);
        app.keyIcon(@src(), "constraint", icons.gravenAny(skConstraintIcon(c)) orelse dvui.entypo.link, @intCast(ci), .{ .id_extra = 0, .gravity_y = 0.5, .padding = pad, .min_size_content = .{ .w = 22, .h = 22 }, .label = .{ .text = text } });
        var rb: [4]skl.Ref = undefined;
        for (skl.refs(c, &rb), 0..) |r, k| {
            var nb: [64]u8 = undefined;
            const on = doc.sk_flash != null and std.meta.eql(doc.sk_flash.?, r);
            app.keyIcon(@src(), "constraint-object", icons.gravenAny(skRefIcon(s, r)) orelse dvui.entypo.dot_single, @intCast(ci * 4 + k), .{
                .id_extra = 1 + k,
                .gravity_y = 0.5,
                .padding = pad,
                .min_size_content = .{ .w = 22, .h = 22 },
                .label = .{ .text = skRefName(&nb, s, r) },
                .color_fill = if (on) .{ .color = flash_colour.opacity(0.45) } else null,
                .background = true,
                .border = if (on) .all(1) else null,
                .color_border = if (on) .{ .color = flash_colour } else null,
            });
        }
        // A dimension's value (in parentheses: reference only).
        if (sketch_ops.skShownValue(c)) |v| {
            var vb: [48]u8 = undefined;
            const u = if (sketch_ops.skIsAngle(c)) "°" else app.docUnits().symbol();
            const vt = if (c.driving) std.fmt.bufPrint(&vb, "{d:.3}{s}", .{ @abs(v), u }) catch "" else std.fmt.bufPrint(&vb, "({d:.3}{s})", .{ @abs(v), u }) catch "";
            dvui.labelNoFmt(@src(), vt, .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 6 }, .color_text = if (flagged) |f| .{ .color = f } else null });
        }
        _ = dvui.spacer(@src(), .{ .expand = .horizontal });
        // A dimension drives, or (in parentheses) only reports.
        if (c.isDimension()) {
            app.keyButton(@src(), if (c.driving) "drive" else "ref", @intCast(ci), .{ .gravity_y = 0.5, .padding = .{ .x = 5, .w = 5, .y = 2, .h = 2 } });
        }
        app.keyIcon(@src(), "remove-constraint", dvui.entypo.cross, @intCast(ci), .{ .gravity_y = 0.5 });
    }
    if (shown == 0) dvui.labelNoFmt(@src(), if (np == 0) "None yet." else "None on the selection.", .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
}

/// A hash of the selection, to tell when it changed.
fn selHash() usize {
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(doc.sk_sel.items));
}

/// Choosing a constraint from its icon: selected; a dimension opens for
/// its value.
pub fn skPickConstraint(ci: skl.ConstraintId) void {
    const it = sketch_mode.skItem() orelse return;
    if (ci >= it.sketch.constraints.items.len) return;
    const c = it.sketch.constraints.items[ci];
    // Keep the geometry the list is for selected; the constraint joins it.
    if (!sketch_draw.skSelected(.{ .constraint = ci })) doc.sk_sel.append(doc.state.gpa, .{ .constraint = ci }) catch {};
    sk_flash_sel = selHash();
    if (sketch_ops.skShownValue(c) != null) {
        const at = sketch_ops.skDimAnchor(canvasArea(), ci) orelse dvui.Point.Physical{ .x = 0, .y = 0 };
        doc.sk_dim = .{ .c = ci, .at = at };
    }
}

/// Showing (or no longer showing) one primitive a constraint names.
pub fn skFlashRef(arg: i32) void {
    const it = sketch_mode.skItem() orelse return;
    const ci: usize = @intCast(@divTrunc(arg, 4));
    const k: usize = @intCast(@mod(arg, 4));
    if (ci >= it.sketch.constraints.items.len) return;
    var rb: [4]skl.Ref = undefined;
    const rs = skl.refs(it.sketch.constraints.items[ci], &rb);
    if (k >= rs.len) return;
    doc.sk_flash = if (doc.sk_flash != null and std.meta.eql(doc.sk_flash.?, rs[k])) null else rs[k];
    sk_flash_sel = selHash();
}

fn skConstraintIcon(c: skl.Constraint) icons.GIcon {
    return switch (c.kind) {
        .coincident => .con_coincident,
        .horizontal => .con_horizontal,
        .vertical => .con_vertical,
        .point_on => .con_on_object,
        .fixed => .con_locked,
        .distance => .con_distance,
        .distance_x => .con_distance_x,
        .distance_y => .con_distance_y,
        .line_distance => .con_line_distance,
        .radius => .con_radius,
        .diameter => .con_diameter,
        .angle => .con_angle,
        .parallel => .con_parallel,
        .perpendicular => .con_perpendicular,
        .tangent => .con_tangent,
        .equal => .con_equal,
        .equal_angle => .con_angle,
        .equal_distance => .con_equal_distance,
        .symmetric => .con_symmetric,
        .normal => .con_tangent,
        .direction => .con_angle,
        .path_length => .con_distance,
        .joint_angle => |j| if (j.value == 0) .con_tangent else .con_angle,
    };
}

fn skRefIcon(s: *const skl.Sketch, r: skl.Ref) icons.GIcon {
    const g = switch (r) {
        .point => return .geo_point,
        .geom => |g| g,
    };
    if (g >= s.geometry.items.len) return .geo_point;
    return switch (s.geometry.items[g].kind) {
        .point, .affine => .geo_point,
        .polar_grid => .geo_circle,
        .tessellation => .geo_segment,
        .segment => .geo_segment,
        .circle => .geo_circle,
        .arc => .geo_arc,
        .ellipse => |e| if (e.ends != null) .geo_arc else .geo_circle,
        .bezier => .geo_bezier,
        .line => .geo_line,
        .ray => .geo_ray,
    };
}

/// "Segment 4", "End of segment 4", "Centre of circle 2": a primitive as
/// its button's tooltip names it (numbered from 1, as drawn).
fn skRefName(buf: []u8, s: *const skl.Sketch, r: skl.Ref) []const u8 {
    const g: skl.GeomId = switch (r) {
        .point => |p| p.geom,
        .geom => |g| g,
    };
    if (g >= s.geometry.items.len) return "(removed)";
    const geo = s.geometry.items[g];
    const kind: []const u8 = if (geo.reference) (if (g == 0) "origin" else if (g == 1) "horizontal axis" else "vertical axis") else switch (geo.kind) {
        .point, .affine => "point",
        .segment => if (geo.construction) "construction segment" else "segment",
        .circle => if (geo.construction) "construction circle" else "circle",
        .arc => if (geo.construction) "construction arc" else "arc",
        .ellipse => |e| if (e.ends != null) (if (geo.construction) "construction elliptical arc" else "elliptical arc") else if (geo.construction) "construction ellipse" else "ellipse",
        .bezier => if (geo.construction) "construction Bézier curve" else "Bézier curve",
        .line => "construction line",
        .ray => "ray",
        .polar_grid => "polar grid",
        .tessellation => "tessellation",
    };
    var nb: [48]u8 = undefined;
    const role: []const u8 = switch (r) {
        .geom => "",
        .point => |p| switch (p.role) {
            .point => "",
            .start => "start of ",
            .end => "end of ",
            .centre => i18n.text("center of "),
            .origin => "origin of ",
            .node => skNodeName(&nb, p),
            .major => "first axis end of ",
            .minor => "second axis end of ",
            .control1 => "start's handle of ",
            .control2 => "end's handle of ",
            .through => "third point of ",
        },
    };
    const text = if (geo.reference) std.fmt.bufPrint(buf, "{s}{s}", .{ role, kind }) catch kind else std.fmt.bufPrint(buf, "{s}{s} {d}", .{ role, kind, g }) catch kind;
    if (text.len > 0) buf[0] = std.ascii.toUpper(buf[0]);
    return text;
}

/// A bind point named by where it is: "side 1, ring 2 of ", "last side,
/// last ring of ".
fn skNodeName(buf: []u8, p: skl.PointRef) []const u8 {
    var ib: [16]u8 = undefined;
    var jb: [16]u8 = undefined;
    const i = if (p.i == skl.geometry.last) "last side" else std.fmt.bufPrint(&ib, "side {d}", .{p.i + 1}) catch "side";
    const j = if (p.j == skl.geometry.last) "last ring" else std.fmt.bufPrint(&jb, "ring {d}", .{p.j + 1}) catch "ring";
    return std.fmt.bufPrint(buf, "{s}, {s} of ", .{ i, j }) catch "bind point of ";
}

pub var sk_pw_text: [64]u8 = @splat(0);

/// For one selected construction geometry: the parameter that makes it
/// output while not 0 (a tile switches it on).
fn sketchPhysicalWhen(it: sketch_mode.SkPlace) void {
    const saved_group = app.pushGroup("sketch.physical");
    defer app.popGroup(saved_group);
    if (doc.sk_sel.items.len != 1) return;
    const g: skl.GeomId = switch (doc.sk_sel.items[0]) {
        .curve => |c| c,
        .point => |r| if (r.role == .point) r.geom else return,
        .constraint => return,
        .piece => return,
        .crossing, .wire => return,
    };
    const geo = it.sketch.geometry.items[g];
    if (!geo.construction or geo.kind == .line or geo.kind == .ray) return;
    if (doc.sk_pw_for == null or doc.sk_pw_for.? != g) {
        doc.sk_pw_for = g;
        @memset(&sk_pw_text, 0);
        @memcpy(sk_pw_text[0..@min(geo.physical_when.len, 63)], geo.physical_when[0..@min(geo.physical_when.len, 63)]);
    }
    app.heading("{s}", .{"Output while a parameter is on"}, 8250);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8251 });
    defer row.deinit();
    var te = dvui.textEntry(@src(), .{ .text = .{ .buffer = sk_pw_text[0..63] }, .placeholder = "parameter (empty: never)" }, .{ .expand = .horizontal, .font = .theme(.mono) });
    const enter = te.enter_pressed;
    te.deinit();
    app.keyButton(@src(), "set", 0, .{ .gravity_y = 0.5 });
    if (enter) app.skSetPhysicalWhen();
}

/// What the parameter entry holds: "name = expression".
pub var sk_param_text: [128]u8 = @splat(0);

/// The sketch's parameters: each with its expression and value; a line to
/// add or change one ("name = expression"), Enter or Set to apply.
fn sketchParameters(it: sketch_mode.SkPlace) void {
    const saved_group = app.pushGroup("sketch.parameters");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Parameters"}, 8300);
    for (it.sketch.params.items, 0..) |p, pi| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = pi });
        defer row.deinit();
        var tb: [160]u8 = undefined;
        const text = if (it.sketch.paramValue(p.name)) |v|
            (std.fmt.bufPrint(&tb, "{s} = {s}  ({d:.3})", .{ p.name, p.expr, v }) catch p.name)
        else |_|
            (std.fmt.bufPrint(&tb, "{s} = {s} (no value)", .{ p.name, p.expr }) catch p.name);
        // A click puts it in the entry, to change.
        if (dvui.labelClick(@src(), "{s}", .{text}, .{}, .{ .expand = .horizontal })) {
            const line = std.fmt.bufPrint(sk_param_text[0 .. sk_param_text.len - 1], "{s} = {s}", .{ p.name, p.expr }) catch "";
            sk_param_text[line.len] = 0;
            sk_param_reset = true;
        }
        app.keyIcon(@src(), "remove-parameter", dvui.entypo.cross, @intCast(pi), .{ .gravity_y = 0.5 });
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9999 });
    defer row.deinit();
    var enter = false;
    var te = dvui.textEntry(@src(), .{ .text = .{ .buffer = sk_param_text[0 .. sk_param_text.len - 1] }, .placeholder = "name = expression" }, .{ .expand = .horizontal, .font = .theme(.mono) });
    if (sk_param_reset) {
        sk_param_reset = false;
        te.textLayout.selection.moveCursor(std.mem.indexOfScalar(u8, &sk_param_text, 0) orelse 0, false);
    }
    enter = te.enter_pressed;
    te.deinit();
    app.keyButton(@src(), "set", 0, .{ .gravity_y = 0.5 });
    if (enter) app.skSetParam();
}

var sk_param_reset = false;

/// A sketch's properties, outside sketch mode.
pub fn sketchProperties(space: usize, index: usize) void {
    const saved_group = app.pushGroup("sketch-inset");
    defer app.popGroup(saved_group);
    const it = sketch_mode.viewPlace(space, index) orelse return;
    app.propText("Sketch", "{s}", .{it.name}, 1);
    app.propText("Origin", "({d:.2}, {d:.2}) {s}", .{ it.at.x * app.docUnits().perMm(), it.at.y * app.docUnits().perMm(), app.docUnits().symbol() }, 2);
    if (sketch_mode.sketchExtent(it)) |b| app.propText("Extent", "{d:.2} × {d:.2} {s}", .{ b.width() * app.docUnits().perMm(), b.height() * app.docUnits().perMm(), app.docUnits().symbol() }, 3);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    if (it.sketch.analyse(doc.state.gpa, arena.allocator())) |x| {
        app.propText("Constrained", "{s}", .{if (x.fully_constrained) "fully" else "not fully"}, 4);
    } else |_| {}
    app.keyButton(@src(), "edit-sketch", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    // An enclosed sketch may be made a panel (or part) here.
    app.keyButton(@src(), "make-panel", 0, .{ .expand = .horizontal });
}

/// A sketch of the document (from the tree): its views, and where to place
/// one.
/// The document's sketches: how many, and New sketch (in its own space).
pub fn sketchesProperties() void {
    const saved_group = app.pushGroup("sketches");
    defer app.popGroup(saved_group);
    app.propText("Sketches", "{d}", .{doc.state.model.sketches.items.len}, 1);
    app.keyButton(@src(), "new-sketch", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    // Their captions' texts as a sheet: a row a caption, by name; the
    // default text, then a column a language.
    var captions: usize = 0;
    for (doc.state.model.sketches.items) |it| captions += it.captions.items.len;
    if (captions > 0) app.keyButton(@src(), "make-a-text-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

pub fn sketchDefProperties(index: usize) void {
    const saved_group = app.pushGroup("sketch");
    defer app.popGroup(saved_group);
    const sk = doc.state.model.sketchAt(index) catch return;
    app.propText("Name", "{s}", .{sk.name}, 1);
    var views: usize = 0;
    for (doc.state.model.spaces.items) |sp| for (sp.sketch_views.items) |v| {
        if (v.sketch == sk.id) views += 1;
    };
    var panels: usize = 0;
    for (doc.state.model.panels.items) |pn| {
        if (pn.sketch == sk.id) panels += 1;
    }
    app.propText("Insets", "{d}", .{views}, 2);
    app.propText("Panels", "{d}", .{panels}, 3);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    if (sk.sketch.analyse(doc.state.gpa, arena.allocator())) |x| {
        app.propText("Constrained", "{s}", .{if (x.fully_constrained) "fully" else "not fully"}, 4);
    } else |_| {}
    // Shown in a canvas or a frame: a view of it at the middle of what is
    // shown, or (enclosed) a panel there, its edge the sketch's outline.
    if (!doc.state.model.isHome(doc.shown_space)) {
        app.keyButton(@src(), "place-an-inset-here", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "insert-as-a-panel-here", 0, .{ .expand = .horizontal, .margin = .{ .y = 2 } });
        app.keyButton(@src(), "edit-in-its-own-space", 0, .{ .expand = .horizontal, .margin = .{ .y = 2, .h = 8 } });
    }
    app.keyButton(@src(), "delete-sketch", 0, .{ .expand = .horizontal });
}

/// The document's figures: how many, and Import SVG.
/// The document's 3D references: how many; a file to add, typed or
/// chosen.
pub fn references3dProperties() void {
    const saved_group = app.pushGroup("references3d");
    defer app.popGroup(saved_group);
    app.propText("3D references", "{d}", .{doc.state.model.references3d.items.len}, 1);
    // A path typed (relative to the document's folder) adds it.
    if (app.textProp("Add from file", "", 3)) |path| addReference3d(path);
    app.keyButton(@src(), "add-a-3d-reference", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// Adds STEP file `path` as a 3D reference, named for the file, kept
/// relative to the document's folder where it is inside it; chosen.
pub fn addReference3d(path: []const u8) void {
    const ext = std.fs.path.extension(path);
    if (!std.ascii.eqlIgnoreCase(ext, ".step") and !std.ascii.eqlIgnoreCase(ext, ".stp") and layout.meshfile.kindOf(path) == null) {
        app.tell("A 3D reference is a STEP, STL or 3MF file (.step, .stp, .stl or .3mf). ");
        return;
    }
    var kept = path;
    if (std.fs.path.isAbsolute(path)) if (doc.fonts_from orelse doc.file_path) |doc_path| if (std.fs.path.dirname(doc_path)) |dir| {
        const abs_dir: []const u8 = platform.absolutePath(dvui.io, dvui.currentWindow().arena(), dir) orelse dir;
        if (std.mem.startsWith(u8, path, abs_dir) and path.len > abs_dir.len + 1 and std.fs.path.isSep(path[abs_dir.len])) kept = path[abs_dir.len + 1 ..];
    };
    const base = std.fs.path.basename(path);
    const stem = base[0 .. base.len - ext.len];
    const i = app.act(.addReference3d, .{ stem, kept, layout.model.Up3d.z }) catch {
        app.tell("That 3D reference could not be added. ");
        return;
    };
    doc.state.context = .{ .reference3d = i };
    app.tell("3D reference added: give tiles it in their prototype's 3D references, and see it in a manufacturing view in 3D. ");
}

/// A 3D reference's properties: its name, file, up axis and colour; how
/// many tiles carry it; Remove.
pub fn reference3dProperties(index: usize) void {
    const saved_group = app.pushGroup("reference3d");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    if (index >= m.references3d.items.len) return;
    const r = m.references3d.items[index];
    var next = r;
    var changed = false;
    if (app.textProp("Name", r.name, 1)) |v| {
        next.name = v;
        changed = true;
    }
    if (app.textProp("File", r.path, 2)) |v| {
        next.path = v;
        changed = true;
    }
    {
        const names = [_][]const u8{ "z", "y", "x" };
        if (app.choiceRow("Up axis", &names, @backingInt(r.up), 3)) |k| {
            next.up = @fromBackingInt(@intCast(k));
            changed = true;
        }
    }
    if (layout.meshfile.kindOf(r.path) != null) {
        // A mesh file doesn't say its unit (STEP does).
        const names = [_][]const u8{ "mm", "cm", "m", "inch" };
        if (app.choiceRow("File unit", &names, @backingInt(r.units), 5)) |k| {
            next.units = @fromBackingInt(@intCast(k));
            changed = true;
        }
    }
    {
        var hb: [8]u8 = undefined;
        const hex = std.fmt.bufPrint(&hb, "#{x:0>2}{x:0>2}{x:0>2}", .{ r.colour.r, r.colour.g, r.colour.b }) catch "";
        if (app.textProp("Color", hex, 4)) |v| {
            const t = std.mem.trimStart(u8, std.mem.trim(u8, v, " "), "#");
            if (t.len == 6) if (std.fmt.parseInt(u24, t, 16)) |x| {
                next.colour = .{ .r = @intCast(x >> 16), .g = @intCast((x >> 8) & 0xff), .b = @intCast(x & 0xff) };
                changed = true;
            } else |_| {};
        }
    }
    if (changed) app.actM(app.mergeKey(.{ "reference3d", r.id }), .setReference3d, .{ r.id, next }) catch app.tell("That name or file cannot be used. ");
    var uses: usize = 0;
    for (m.tiles.items) |t| {
        if (t.removed) continue;
        const pk = m.protoIndex(t.prototype) orelse continue;
        const so = m.prototypes.items[pk].solidFor(t.w, t.h) orelse continue;
        if (so.reference == r.id) uses += 1;
    }
    app.propText("Tiles carrying it", "{d}", .{uses}, 5);
    // Reference planes on its faces (the owner, 2026-12-09: tracks of the
    // tiles carrying it set on them, projected onto it).
    app.heading("Reference planes", .{}, 6);
    for (r.planes) |pl| dvui.labelNoFmt(@src(), pl.name, .{}, .{ .id_extra = @intFromEnum(pl.id) });
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 4 } });
        tl.addText("Add a plane on the face facing:", .{});
        tl.deinit();
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        inline for (.{ "plane-top", "plane-front", "plane-back", "plane-left", "plane-right", "plane-bottom" }, 0..) |name, k| app.keyButton(@src(), name, 0, .{ .id_extra = k, .margin = .{ .w = 4 } });
    }
    app.endSection();
    app.keyButton(@src(), "remove", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A prototype's 3D references by tile size: a row for each size its tiles
/// take (and each size given one), the reference its tiles of that size
/// carry and how far it is turned.
pub fn prototypeSolids(id: layout.model.PrototypeId, p: layout.model.TilePrototype) void {
    const m = &doc.state.model;
    // In 3D, a tile with no 3D reference stands this high (0: flat).
    app.heading("In 3D", .{}, 1498);
    if (canvas_grids.numberProp("Height in 3D, mm", p.depth orelse 0, 0, 1000, 1499)) |v| {
        var np = p;
        np.depth = if (v > 0) v else null;
        app.actM(app.mergeKey(.{ "proto depth", id }), .setPrototype, .{ id, np }) catch {};
    }
    app.endSection();
    if (m.references3d.items.len == 0 and p.solids.len == 0) return;
    const ar = dvui.currentWindow().arena();
    var sizes: std.ArrayList([2]f64) = .empty;
    const has = struct {
        fn f(list: []const [2]f64, w: f64, h: f64) bool {
            for (list) |x| if (@abs(x[0] - w) < 1e-6 and @abs(x[1] - h) < 1e-6) return true;
            return false;
        }
    }.f;
    for (m.tiles.items) |t| {
        if (t.removed or t.prototype != id or has(sizes.items, t.w, t.h)) continue;
        sizes.append(ar, .{ t.w, t.h }) catch return;
    }
    for (p.solids) |so| if (!has(sizes.items, so.w, so.h)) sizes.append(ar, .{ so.w, so.h }) catch return;
    std.mem.sort([2]f64, sizes.items, {}, struct {
        fn lt(_: void, a: [2]f64, b: [2]f64) bool {
            return if (a[1] != b[1]) a[1] < b[1] else a[0] < b[0];
        }
    }.lt);
    app.heading("3D references", .{}, 1500);
    const names = ar.alloc([]const u8, m.references3d.items.len + 1) catch return;
    names[0] = "none";
    for (m.references3d.items, 1..) |r, k| names[k] = r.name;
    for (sizes.items, 0..) |sz, k| {
        const label = std.fmt.allocPrint(ar, "{d} × {d} u", .{ sz[0], sz[1] }) catch return;
        const key = std.fmt.allocPrint(ar, "w{d} h{d}", .{ sz[0], sz[1] }) catch return;
        const cur = p.solidFor(sz[0], sz[1]);
        var choice: usize = 0;
        if (cur) |so| if (m.reference3dIndex(so.reference)) |ri| {
            choice = ri + 1;
        };
        var next: ?layout.model.TileSolid = null;
        app.listItem("prototype.solid", key);
        if (app.choiceRow(label, names, choice, 1501 + 2 * k)) |c| {
            next = .{ .w = sz[0], .h = sz[1], .reference = if (c == 0) .none else m.references3d.items[c - 1].id, .turn = if (cur) |so| so.turn else 0 };
        }
        if (cur) |so| {
            app.listItem("prototype.solid-turn", key);
            if (canvas_grids.numberProp("Turned, °", so.turn, -360, 360, 1502 + 2 * k)) |v| {
                var n = so;
                n.turn = v;
                next = n;
            }
            // Its tracks on the reference's planes (track slots in 3D).
            if (m.reference3dIndex(so.reference)) |ri| if (m.references3d.items[ri].planes.len > 0) {
                const planes = m.references3d.items[ri].planes;
                const pnames = ar.alloc([]const u8, planes.len + 1) catch return;
                pnames[0] = "none";
                for (planes, 1..) |pl, j| pnames[j] = pl.name;
                for (p.tracks, 0..) |t, tk| {
                    var on: usize = 0;
                    var centred = false;
                    for (so.slots) |sl| if (sl.track == t.id) for (planes, 1..) |pl, j| if (pl.id == sl.plane) {
                        on = j;
                        centred = sl.centred;
                    };
                    const item = std.fmt.allocPrint(ar, "{s} {s}", .{ key, t.name }) catch return;
                    const on_label = std.fmt.allocPrint(ar, "{s} on plane", .{t.name}) catch return;
                    app.listItem("prototype.slot-plane", item);
                    var want_plane = on;
                    var want_centred = centred;
                    if (app.choiceRow(on_label, pnames, on, 2000 + 64 * k + tk)) |c| want_plane = c;
                    if (on != 0) {
                        const where = [_][]const u8{ "as on the face", "centred" };
                        const wl = std.fmt.allocPrint(ar, "{s} placed", .{t.name}) catch return;
                        app.listItem("prototype.slot-centred", item);
                        if (app.choiceRow(wl, &where, @intFromBool(centred), 3000 + 64 * k + tk)) |c| want_centred = c == 1;
                    }
                    if (want_plane == on and want_centred == centred) continue;
                    var slots: std.ArrayList(layout.model.PlaneSlot) = .empty;
                    for (so.slots) |sl| if (sl.track != t.id) slots.append(ar, sl) catch return;
                    if (want_plane != 0) slots.append(ar, .{ .track = t.id, .plane = planes[want_plane - 1].id, .centred = want_centred }) catch return;
                    var n = so;
                    n.slots = slots.items;
                    next = n;
                }
            };
        }
        const want = next orelse continue;
        var list: std.ArrayList(layout.model.TileSolid) = .empty;
        for (p.solids) |so| if (!(@abs(so.w - sz[0]) < 1e-6 and @abs(so.h - sz[1]) < 1e-6)) list.append(ar, so) catch return;
        if (want.reference != .none) list.append(ar, want) catch return;
        var np = p;
        np.solids = list.items;
        app.actM(app.mergeKey(.{ "proto solid", id, k }), .setPrototype, .{ id, np }) catch {};
        return;
    }
    app.endSection();
}

/// The document's image files: how many, and Import image.
pub fn imageFilesProperties() void {
    const saved_group = app.pushGroup("images");
    defer app.popGroup(saved_group);
    app.propText("Images", "{d}", .{doc.state.model.image_files.items.len}, 1);
    app.keyButton(@src(), "import-image", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// An image file's properties: its name, file, pixels, and the fill
/// styles painting with it.
pub fn imageFileProperties(index: usize) void {
    const saved_group = app.pushGroup("image-file");
    defer app.popGroup(saved_group);
    if (index >= doc.state.model.image_files.items.len) return;
    const f = doc.state.model.image_files.items[index];
    app.propText("Name", "{s}", .{f.name}, 1);
    if (f.source.len > 0) app.propText("From", "{s}", .{f.source}, 2);
    app.propText("Pixels", "{d} × {d}", .{ f.px_w, f.px_h }, 3);
    var uses: usize = 0;
    for (doc.state.model.fill_styles.items) |st| if (st.pattern == .image and st.pattern.image.image == f.id) {
        uses += 1;
    };
    app.propText("Fill styles", "{d}", .{uses}, 4);
}

pub fn figuresProperties() void {
    const saved_group = app.pushGroup("figures");
    defer app.popGroup(saved_group);
    app.propText("Figures", "{d}", .{doc.state.model.figures.items.len}, 1);
    app.keyButton(@src(), "import-svg", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A figure's properties: its name, where it came from, its size and
/// paths, a drawing of its ink; Remove figure.
pub fn figureProperties(index: usize) void {
    const saved_group = app.pushGroup("figure");
    defer app.popGroup(saved_group);
    if (index >= doc.state.model.figures.items.len) return;
    const f = doc.state.model.figures.items[index];
    if (app.textProp("Name", f.name, 1)) |v| app.act(.renameFigure, .{ index, v }) catch {};
    if (f.source.len > 0) app.propText("From", "{s}", .{f.source}, 2);
    // A drawing over a sketch: its ink follows the sketch, never a file.
    const over = doc.state.model.sketchIndex(f.sketch);
    if (over) |ski| app.propText("Drawing over", "{s}", .{doc.state.model.sketches.items[ski].name}, 7);
    const ink = figureInk(index) orelse return;
    const b = layout.figure.inkBounds(ink);
    if (b.isEmpty()) app.propText("Size", "{s}", .{"no ink"}, 3) else app.propText("Size", "{d:.2} × {d:.2} mm", .{ b.width(), b.height() }, 3);
    var strokes: usize = 0;
    for (f.paths) |p| {
        if (p.stroke != null) strokes += 1;
    }
    app.propText("Paths", "{d} ({d} stroked)", .{ f.paths.len, strokes }, 4);
    const uses = doc.state.model.figureUses(index);
    app.propText("Placed", "{d} {s}", .{ uses, if (uses == 1) "time" else "times" }, 6);
    // The ink, fitted into a box the pane's width.
    {
        var box = dvui.box(@src(), .{}, .{ .expand = .horizontal, .min_size_content = .{ .w = 120, .h = 220 }, .margin = .{ .y = 8 }, .background = true, .color_fill = .{ .color = app.colors.paper }, .border = .all(1), .id_extra = 5 });
        defer box.deinit();
        drawInk(box.data().contentRectScale().r, index, ink, b);
    }
    if (over == null) app.keyButton(@src(), "replace-from-svg", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "remove-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// Replace from SVG: the file's drawing becomes the chosen figure's, and
/// every placement of it follows.
pub fn replaceFigureFrom(path: []const u8) void {
    const index = switch (doc.state.context) {
        .figure_def => |i| i,
        else => return,
    };
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, a, .limited(64 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    const r = layout.svg.parse(a, bytes) catch {
        app.tell("That file is not an SVG drawing. ");
        return;
    };
    if (r.paths.len == 0) {
        app.tell("That drawing has no shapes Graven reads yet. ");
        return;
    }
    app.act(.replaceFigure, .{ index, r.paths, std.fs.path.basename(path) }) catch {
        app.tell("The figure was not replaced. ");
        return;
    };
    app.tell("Replaced: every placement follows. ");
}

/// A figure's ink, worked out once per figure and document revision.
var figure_ink: struct {
    arena: ?std.heap.ArenaAllocator = null,
    index: usize = std.math.maxInt(usize),
    revision: u64 = std.math.maxInt(u64),
    shapes: []const layout.art.Shape = &.{},
    regions: []const geom.fill.Region = &.{},
} = .{};

fn figureInk(index: usize) ?[]const layout.art.Shape {
    if (index >= doc.state.model.figures.items.len) return null;
    const fi = &figure_ink;
    if (fi.index == index and fi.revision == doc.state.model.revision and fi.arena != null) return fi.shapes;
    if (fi.arena) |*ar| ar.deinit();
    fi.arena = .init(doc.state.gpa);
    const a = fi.arena.?.allocator();
    fi.index = index;
    fi.revision = doc.state.model.revision;
    fi.shapes = layout.figure.ink(a, doc.state.model.figures.items[index], figure_tol) catch &.{};
    const regions = a.alloc(geom.fill.Region, fi.shapes.len) catch return fi.shapes;
    for (fi.shapes, regions) |sh, *r| {
        const lines = a.alloc([]const geom.Point, sh.outline.wires.len) catch return fi.shapes;
        for (sh.outline.wires, lines) |c, *l| {
            var pts: std.ArrayList(geom.Point) = .empty;
            for (c.segments) |seg| app.flatten(a, &pts, seg, figure_tol) catch {};
            l.* = pts.items;
        }
        r.* = geom.fill.nonzero(a, lines, figure_tol * 0.1) catch .{ .loops = &.{}, .triangles = &.{} };
    }
    fi.regions = regions;
    return fi.shapes;
}

/// The tolerance figures' strokes and drawings are flattened to, mm.
pub const figure_tol = layout.model.figure_tolerance;

/// Figure `id` made the context: chosen in the Browser, its node shown.
pub fn showFigure(id: layout.model.ObjectId) void {
    const fi = doc.state.model.figureIndex(id) orelse {
        app.tell("Its figure has been removed. ");
        return;
    };
    doc.selection.clearRetainingCapacity();
    doc.state.context = .{ .figure_def = fi };
}

/// Draws figure `index`'s ink (`shapes`, bounds `b`) fitted into `r`.
fn drawInk(r: dvui.Rect.Physical, index: usize, shapes: []const layout.art.Shape, b: geom.Box) void {
    _ = index;
    if (b.isEmpty() or !(b.width() > 0 or b.height() > 0)) return;
    const pad: f64 = 8 * dvui.windowNaturalScale();
    const sx = (@as(f64, r.w) - 2 * pad) / @max(b.width(), 1e-9);
    const sy = (@as(f64, r.h) - 2 * pad) / @max(b.height(), 1e-9);
    const s = @max(0, @min(sx, sy));
    const ox = @as(f64, r.x) + (@as(f64, r.w) - b.width() * s) / 2;
    const oy = @as(f64, r.y) + (@as(f64, r.h) + b.height() * s) / 2;
    const lifo = dvui.currentWindow().lifo();
    const Index = dvui.Vertex.Index;
    for (shapes, 0..) |sh, k| {
        if (k >= figure_ink.regions.len) break;
        const col = switch (sh.paint.fill) {
            .solid => |c| c,
            else => continue,
        };
        const pma: dvui.Color.PMA = .fromColor(.{ .r = col.r, .g = col.g, .b = col.b, .a = col.a });
        const tris = figure_ink.regions[k].triangles;
        const batch = 20000;
        var from: usize = 0;
        while (from < tris.len) : (from += batch) {
            const part = tris[from..@min(from + batch, tris.len)];
            var tb = dvui.Triangles.Builder.init(lifo, 3 * part.len, 3 * part.len) catch return;
            defer tb.deinit(lifo);
            for (part, 0..) |t, j| {
                var v: [3]dvui.Point.Physical = undefined;
                for (t, &v) |q, *o| o.* = .{ .x = @floatCast(ox + (q.x - b.x0) * s), .y = @floatCast(oy - (q.y - b.y0) * s) };
                for (v) |pos| tb.appendVertex(.{ .pos = pos, .col = pma });
                const i: Index = @intCast(3 * j);
                tb.appendTriangles(&app.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
            }
            dvui.renderTriangles(tb.build_unowned(), null) catch {};
        }
    }
}

/// File, Import figure (SVG): the file's drawing as a new figure, named
/// after the file, made the context.
pub fn importFigure(path: []const u8) void {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, a, .limited(64 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    const r = layout.svg.parse(a, bytes) catch {
        app.tell("That file is not an SVG drawing. ");
        return;
    };
    if (r.paths.len == 0) {
        app.tell("That drawing has no shapes Graven reads yet. ");
        return;
    }
    const base = std.fs.path.basename(path);
    const stem = base[0 .. base.len - std.fs.path.extension(base).len];
    var nb: [96]u8 = undefined;
    const name = doc.state.model.freshOrSame(&nb, .figures, stem, "Figure");
    const i = app.act(.addFigure, .{ name, r.paths, base }) catch {
        app.tell("The figure was not added. ");
        return;
    };
    doc.state.context = .{ .figure_def = i };
    const rep = r.report;
    const sb = &app.import_status_buf;
    doc.state.status = if (rep.skipped() + rep.gradients + rep.dashes == 0)
        std.fmt.bufPrint(sb, "Imported {d} shapes as figure {s}. ", .{ rep.shapes, name }) catch "Imported. "
    else
        std.fmt.bufPrint(sb, "Imported {d} shapes as figure {s}; not read yet: {d} text, {d} use, {d} images, {d} clipped or masked, {d} gradients (painted black), {d} dashed (drawn solid). ", .{ rep.shapes, name, rep.text, rep.uses, rep.images, rep.clips, rep.gradients, rep.dashes }) catch "Imported, with parts not read yet. ";
}

/// A sketch panel's own properties: its sketch, and how it cuts.
pub fn sketchPanelProperties(pi: usize) void {
    const saved_group = app.pushGroup("sketch-panel");
    defer app.popGroup(saved_group);
    const pn = doc.state.model.panels.items[pi];
    const si = doc.state.model.sketchIndex(pn.sketch) orelse return;
    app.propText("Outline from", "{s}", .{doc.state.model.sketches.items[si].name}, 70);
    // Which of the sketch's drawings it carries.
    if (several_drawings_ui) {
        const ar = dvui.currentWindow().arena();
        var names: std.ArrayList([]const u8) = .empty;
        var ids: std.ArrayList(layout.model.ObjectId) = .empty;
        for (doc.state.model.figures.items) |f| if (f.sketch == pn.sketch) {
            names.append(ar, f.name) catch return;
            ids.append(ar, f.id) catch return;
        };
        if (names.items.len > 0) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 73 });
            defer row.deinit();
            app.propName("Drawing");
            var choice: usize = 0;
            if (doc.state.model.panelDrawing(pi)) |fi| for (ids.items, 0..) |id, k| {
                if (id == doc.state.model.figures.items[fi].id) choice = k;
            };
            if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 73 })) app.actV(.setPanelDrawing, .{ pi, ids.items[choice] });
        }
    }
    var islands = pn.islands;
    if (app.tcheckbox(@src(), &islands, "Islands: a hole's holes stay solid", .{ .id_extra = 71 })) app.actV(.setPanelIslands, .{ pi, islands });
    app.keyButton(@src(), "edit-its-sketch", 0, .{ .expand = .horizontal, .id_extra = 72 });
}

// Tiles from sketches -------------------------------------------------------------
//
// A tile prototype takes its own copy of a fully constrained sketch (Apply,
// from the prototype's properties): the sketch's parameters chosen for the
// tile's horizontal and vertical size are set to each tile's size (mm), and
// it is solved again for that size, its closed profiles drawn on the tile at
// the offset from the tile's origin. Later edits to the sketch reach the
// prototype only when it is applied again. Construction geometry a parameter
// switches on is switched per tile, in the tile's properties.

pub var proto_sk_choice: usize = 0;

/// Indices into the sketch's parameters after "none" (one size).
pub var proto_sk_w: usize = 1;

pub var proto_sk_h: usize = 2;

pub var proto_sk_off: [2]f64 = .{ 0, 0 };

pub var proto_sk_centred = false;

const placed_from_names = [_][]const u8{ "its corner", "its center" };

var proto_preview: [2]f64 = .{ 1, 1 };

pub fn prototypeSketch(id: layout.model.PrototypeId) void {
    const saved_group = app.pushGroup("prototype.sketch");
    defer app.popGroup(saved_group);
    const proto = doc.state.model.proto(id).*;
    app.heading("{s}", .{"Drawn from a sketch"}, 8400);
    if (proto.sketch) |ps| {
        // Its copy: where it came from, and how it sits on its tiles.
        const from_ref: ?usize = doc.state.model.sketchIndex(ps.from);
        const from_name: []const u8 = if (from_ref) |fi| doc.state.model.sketches.items[fi].name else "a sketch since removed";
        app.propText("Copy of", "{s}", .{from_name}, 8401);
        app.propText("Width from", "{s}", .{if (ps.width_param.len == 0) "none: one size" else ps.width_param}, 8402);
        app.propText("Height from", "{s}", .{if (ps.height_param.len == 0) "none: one size" else ps.height_param}, 8403);
        if (app.choiceRow("Placed from", &placed_from_names, @intFromBool(ps.centred), 8407)) |c| {
            app.actV(.setPrototypeSketchCentred, .{ id, c == 1 });
        }
        app.propText("Offset", "({d:.2}, {d:.2}) mm", .{ ps.offset.x, ps.offset.y }, 8404);
        // The size preview: solved at another size, the tiles untouched.
        for ([_][]const u8{ "Preview width, u", "Preview height, u" }, 0..) |label, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8405 + k * 10 });
            defer row.deinit();
            app.prop_plain = true;
            app.propName(label);
            _ = dvui.textEntryNumber(@src(), f64, .{ .value = &proto_preview[k], .min = 0.25, .max = 20 }, .{ .expand = .horizontal });
        }
        sketchPreview(id, ps);
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8406 });
            defer row.deinit();
            if (from_ref != null) app.keyButton(@src(), "apply-again", 0, .{});
            app.keyButton(@src(), "remove", 0, .{});
        }
    }
    // Apply a sketch: which one, its size parameters, the offset.
    const nsk = doc.state.model.sketches.items.len;
    if (nsk == 0) {
        app.propText("Sketches", "{s}", .{"none in the document yet"}, 8410);
        return;
    }
    const arena = dvui.currentWindow().arena();
    const names = arena.alloc([]const u8, nsk) catch return;
    for (doc.state.model.sketches.items, names) |sk_, *n| n.* = sk_.name;
    if (proto_sk_choice >= nsk) proto_sk_choice = 0;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8411 });
        defer row.deinit();
        app.propName("Sketch");
        _ = app.tdropdown(@src(), names, .{ .choice = &proto_sk_choice }, .{}, .{ .expand = .horizontal });
    }
    const chosen = proto_sk_choice;
    const sk = &doc.state.model.sketches.items[chosen].sketch;
    // "none" first: a sketch of one size (external geometry, say) takes no
    // size parameters.
    const pnames = arena.alloc([]const u8, sk.params.items.len + 1) catch return;
    pnames[0] = "none: one size";
    for (sk.params.items, pnames[1..]) |pp, *n| n.* = pp.name;
    if (proto_sk_w >= pnames.len) proto_sk_w = @min(1, pnames.len - 1);
    if (proto_sk_h >= pnames.len) proto_sk_h = @min(2, pnames.len - 1);
    inline for (.{ .{ "Width from", &proto_sk_w, 8413 }, .{ "Height from", &proto_sk_h, 8414 } }) |row_def| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = row_def[2] });
        defer row.deinit();
        app.propName(row_def[0]);
        _ = app.tdropdown(@src(), pnames, .{ .choice = row_def[1] }, .{}, .{ .expand = .horizontal });
    }
    if (app.choiceRow("Placed from", &placed_from_names, @intFromBool(proto_sk_centred), 8416)) |c| proto_sk_centred = c == 1;
    for ([_][]const u8{ "Offset across, mm", "Offset up, mm" }, 0..) |label, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8415 + k * 10 });
        defer row.deinit();
        app.propName(label);
        _ = dvui.textEntryNumber(@src(), f64, .{ .value = &proto_sk_off[k], .min = -1000, .max = 1000 }, .{ .expand = .horizontal });
    }
    app.keyButton(@src(), "apply-sketch-to-this-prototype", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
}

pub fn applyError(err: anyerror) []const u8 {
    return switch (err) {
        error.NotFullyConstrained => "Only a fully constrained sketch can be applied: finish constraining it first. ",
        error.NoSuchParameter => "The sketch has no parameter of that name. ",
        else => "The sketch could not be applied. ",
    };
}

/// The prototype's sketch solved at the preview size, drawn to fit a box.
fn sketchPreview(id: layout.model.PrototypeId, ps: layout.model.PrototypeSketch) void {
    const proto = doc.state.model.proto(id).*;
    const unit = proto.unit orelse 19.05;
    const w = proto_preview[0] * unit;
    const h = proto_preview[1] * unit;
    var box = dvui.box(@src(), .{}, .{ .expand = .horizontal, .min_size_content = .{ .h = 140 }, .background = true, .color_fill = .{ .color = app.colors.paper }, .border = .all(1), .id_extra = 8420 });
    defer box.deinit();
    const r = box.data().contentRectScale().r;
    if (doc.state.labels == null) return;
    const labels = &doc.state.labels.?;
    const pitch: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = w, .y1 = h };
    const shapes = (labels.sketchShapes(dvui.currentWindow().arena(), ps, &.{}, pitch, &.{}) catch null) orelse {
        dvui.labelNoFmt(@src(), "It does not solve at this size.", .{}, .{ .gravity_x = 0.5, .gravity_y = 0.5, .color_text = .{ .color = app.colors.overflow } });
        return;
    };
    // Fit the pitch box, with a margin.
    const m = 8 * dvui.windowNaturalScale();
    const k = @min((r.w - 2 * m) / @as(f32, @floatCast(w)), (r.h - 2 * m) / @as(f32, @floatCast(h)));
    const ox = r.x + (r.w - k * @as(f32, @floatCast(w))) / 2;
    const oy = r.y + (r.h + k * @as(f32, @floatCast(h))) / 2;
    const toPx = struct {
        fn f(p: geom.Point, kk: f32, x0: f32, y0: f32) dvui.Point.Physical {
            return .{ .x = x0 + kk * @as(f32, @floatCast(p.x)), .y = y0 - kk * @as(f32, @floatCast(p.y)) };
        }
    }.f;
    const px = dvui.windowNaturalScale();
    // The pitch box, faint.
    const corners = [_]geom.Point{ .{ .x = 0, .y = 0 }, .{ .x = w, .y = 0 }, .{ .x = w, .y = h }, .{ .x = 0, .y = h } };
    var cp: [4]dvui.Point.Physical = undefined;
    for (corners, &cp) |c, *o| o.* = toPx(c, k, ox, oy);
    dvui.Path.stroke(.{ .points = &cp }, .{ .thickness = px, .color = .{ .color = app.colors.guide.opacity(0.5) }, .closed = true });
    const a = dvui.currentWindow().arena();
    for (shapes) |sh| for (sh.outline.wires) |c| {
        var pts: std.ArrayList(geom.Point) = .empty;
        if (c.segments.len == 0) continue;
        pts.append(a, c.segments[0].start()) catch return;
        for (c.segments) |seg| app.flatten(a, &pts, seg, 0.5 / @as(f64, k)) catch return;
        // Closed: the last point is the first again.
        if (pts.items.len > 1) _ = pts.pop();
        const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
        for (pts.items, phys) |p, *o| o.* = toPx(p, k, ox, oy);
        dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 1.5 * px, .color = .{ .color = app.colors.ink }, .closed = true });
    };
}

/// A tile's switches: each parameter its prototype's sketch uses to switch
/// construction geometry on.
pub fn tileSketchParams(id: TileId) void {
    const saved_group = app.pushGroup("tile.sketch");
    defer app.popGroup(saved_group);
    const t = doc.state.model.tileConst(id);
    const ps = doc.state.model.proto(t.prototype).sketch orelse return;
    var seen: [16][]const u8 = undefined;
    var n: usize = 0;
    for (ps.sketch.geometry.items) |g| {
        if (g.removed or g.physical_when.len == 0) continue;
        const dup = for (seen[0..n]) |x| {
            if (std.mem.eql(u8, x, g.physical_when)) break true;
        } else false;
        if (dup or n >= seen.len) continue;
        seen[n] = g.physical_when;
        n += 1;
    }
    if (n == 0) return;
    app.heading("{s}", .{"Sketch switches"}, 8500);
    for (seen[0..n], 0..) |name, i| {
        var on = for (t.params.items) |p| {
            if (std.mem.eql(u8, p.name, name)) break p.value != 0;
        } else ((ps.sketch.paramValue(name) catch 0) != 0);
        if (app.tcheckbox(@src(), &on, name, .{ .id_extra = i })) {
            app.actV(.setTileParam, .{ id, name, @as(?f64, if (on) 1 else 0) });
        }
    }
}

// Use cases ------------------------------------------------------------------
//
// The start screen's middle (the owner, 2026-12-05): "What would you like
// to make?", a card for each use case (use_cases.zig: a picture of the
// thing, a line on it, what makes it). Choosing one opens its starter and
// shows its next steps in a card over the view (`useCaseGuide`), ticked
// off by hand, closed with its ×. Back at the start screen the guide is
// gone.
