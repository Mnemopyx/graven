const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const icons = @import("../icons.zig");
const canvas_theme = @import("../canvas/theme.zig");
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
const canvas_grids = @import("../canvas/grids.zig");
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_ink = @import("ink.zig");
const sketch_captions = @import("captions.zig");
const canvas_ribbon = @import("../canvas/ribbon.zig");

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
            const shown = sketch_tools.skConstructionShown();
            const kr = skPaletteKey(@src(), "sketch.palette.construction", icons.graven(.construction_line) orelse dvui.entypo.flow_line, 0, 1, shown == .construction);
            if (shown == .mixed) skMixedMark(kr);
        }
        const names = [_][]const u8{ "sketch.palette.point", "sketch.palette.line", "sketch.palette.polyline", "sketch.palette.arc", "sketch.palette.circle", "sketch.palette.polygon", "sketch.palette.array", "sketch.palette.tessellate", "sketch.palette.dial", "sketch.palette.round-rect", "sketch.palette.slot", "sketch.palette.fillet" };
        inline for (names, 0..) |name, gi| {
            const on = if (sketch_tools.skGeoOf(sketch_tools.sk_tool)) |x| @backingInt(x) == gi else false;
            // The icon of the variant it places next.
            const tvg = icons.gravenAny(sketch_tools.skToolIcon(sketch_tools.sk_geo_last[gi])) orelse dvui.entypo.dot_single;
            // A tool with variants: a ▾ in its corner for their strip.
            if (sketch_tools.sk_geo_tools[gi].len > 1) {
                ribbon_pane.ribbon_next_drop = .sketch_tool;
                ribbon_pane.ribbon_next_drop_arg = gi;
            }
            const variant: ?[]const u8 = if (sketch_tools.sk_geo_tools[gi].len > 1) sketch_tools.skToolName(sketch_tools.sk_geo_last[gi]) else null;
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
            const pending = sketch_session.skPending();
            const prev_a = canvas_ribbon.faintUnless(pending);
            defer dvui.alphaSet(prev_a);
            var uwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "update", icons.graven(.sketch_update) orelse dvui.entypo.cycle, 0, .{ .data_out = &uwd, .color_fill = if (pending) .{ .color = app.colors.overflow.opacity(0.25) } else null });
            app.elementTip(@src(), uwd.borderRectScale().r, "sketch.end.update", !(pending), 0);
        }
        {
            const pending = sketch_session.skPending();
            const prev_a = canvas_ribbon.faintUnless(pending);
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
    const g = sketch_tools.skGeoOf(sketch_tools.sk_tool) orelse return;
    skToolOverlay(g, below);
}

/// Where each Geometry key was last drawn (natural): a variant strip
/// hangs from its key.
pub var sk_key_rects: [sketch_tools.sk_geo_tools.len]dvui.Rect.Natural = @splat(.{});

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
        const prev_a = canvas_ribbon.faintUnless(it.allowed);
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
    if (g >= sketch_tools.sk_geo_tools.len) return;
    const tools = sketch_tools.sk_geo_tools[g];
    const tool_name = switch (g) {
        inline 0...sk_palette_ids.len - 1 => |k| ui_labels.get(sk_palette_ids[k]),
        else => "",
    };
    const ar = dvui.currentWindow().arena();
    var items: [8]StripItem = undefined;
    for (tools, 0..) |t, i| {
        const allowed = sketch_tools.skToolAllowed(t);
        const id = std.fmt.allocPrint(ar, "sketch.tool.{s}", .{sketch_tools.skToolId(t)}) catch return;
        app.recordDrawn(id, @backingInt(t));
        items[i] = .{
            .tag = app.uniqueTag(id),
            .icon = icons.gravenAny(sketch_tools.skToolIcon(t)) orelse dvui.entypo.dot_single,
            .tip = std.fmt.allocPrint(ar, "{s}: {s}{s}", .{ tool_name, sketch_tools.skToolName(t), if (allowed) "" else " (construction only: G N first)" }) catch "",
            .arg = @backingInt(t),
            .on = sketch_tools.sk_tool == t,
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
pub const sk_constrain_kinds = [_]struct { k: sketch_constrain.SkKind, id: []const u8, key_action: ?[]const u8 = null, icon: icons.GIcon }{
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
        const fits = sketch_constrain.skConstraintsFor(k.k, &buf) > 0;
        const prev_a = canvas_ribbon.faintUnless(fits);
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
    const gs = sketch_ink.skFound(&buf);
    var row = ribbon_pane.keyRow(@src(), .{ .gravity_y = 0.5 });
    defer row.deinit();
    skDrawingChoice();
    {
        // Stroke (the owner, 2026-12-01): one key, as Fill. With curves
        // chosen it strokes them (or takes their stroke off), tinted while
        // every one is stroked; with none, the stroke tool, tinted while on.
        const saved_group = app.pushGroup("ink");
        defer app.popGroup(saved_group);
        const on = (sketch_ink.sk_ink_tool == .stroke and sketch_tools.sk_tool == .none) or (gs.len > 0 and sketch_ink.skAllStroked(gs));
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
        const on = (sketch_ink.sk_ink_tool == .fill and sketch_tools.sk_tool == .none) or (sketch_ink.skSelEncloses(gs) and sketch_ink.skFillOf(gs) != null);
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "fill-selection", icons.graven(.fill_area) orelse dvui.entypo.drop, 0, .{ .data_out = &wd, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        app.elementTip(@src(), wd.borderRectScale().r, "fill.fill-selection", on, 0);
    }
    {
        const saved_group = app.pushGroup("caption");
        defer app.popGroup(saved_group);
        const prev_a = canvas_ribbon.faintUnless(sketch_captions.skCaptionFrom() != null);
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
        const prev_a = canvas_ribbon.faintUnless(sketch_ink.skFound(&fbuf).len > 0);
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
        const on = if (sketch_session.skItem()) |it| it.hidden.eql(layout.tags.Preset.ink_only.hidden()) else false;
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
pub const several_drawings_ui = false;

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
fn skToolOverlay(g: sketch_tools.SkGeo, key: dvui.Rect.Physical) void {
    const has_options = (g == .array and sketch_tools.sk_tool != .polar_grid) or g == .polygon or g == .tessellate;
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
            const on = sketch_tools.tess_sides == n;
            app.keyButton(@src(), name, @intCast(n), .{ .id_extra = i, .margin = .all(1), .padding = pad, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        }
    }
    _ = app.tcheckbox(@src(), &sketch_tools.tess_whole, "Whole tiles only", .{});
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
            const on = sketch_tools.polygon_sides == n;
            app.keyButton(@src(), name, @intCast(n), .{ .id_extra = n, .margin = .all(1), .padding = pad, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        }
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.propName("Sides");
    if (accepted.numberField(@src(), f64, @floatFromInt(sketch_tools.polygon_sides), 3, 360, .{ .expand = .horizontal })) |v| sketch_tools.polygon_sides = @intFromFloat(@round(v));
}

/// The canvas area in physical pixels, from the last frame.
pub fn canvasArea() dvui.Rect.Physical {
    const ns = dvui.windowNaturalScale();
    return .{ .x = doc.canvas_rect.x * ns, .y = doc.canvas_rect.y * ns, .w = doc.canvas_rect.w * ns, .h = doc.canvas_rect.h * ns };
}

/// The tolerance figures' strokes and drawings are flattened to, mm.
pub const figure_tol = layout.model.figure_tolerance;
