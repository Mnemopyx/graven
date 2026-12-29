const std = @import("std");
const words = @import("../words.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const icons = @import("../icons.zig");
const canvas_theme = @import("../canvas/theme.zig");
const canvas_magnify = @import("../canvas/magnify.zig");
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
const sketch_run = @import("run.zig");
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const sketch_pulldowns = @import("pulldowns.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_place = @import("place.zig");
const sketch_ink = @import("ink.zig");
const sketch_captions = @import("captions.zig");
const canvas_ribbon = @import("../canvas/ribbon.zig");
const ribbon_tiles = @import("../ribbon_tiles.zig");
const ui = @import("graven_ui");

// The sketch editor's ribbon (Mnemopyx, 2026-11-25: one editor, its
// tools in the ribbon): Geometry, Constrain, Ink; Update and Finish at
// the far right. Its keys and their order are the layout's "sketch" view
// (ribbons/default.toml, ribbon_tiles.zig); what each shows as Graven
// runs is its state here.

const State = ribbon_tiles.State;

/// The Geometry key named `name`'s tool (its index), if it is one.
fn geoIndex(name: []const u8) ?usize {
    for (sk_palette_ids, 0..) |id, i| if (std.mem.eql(u8, id, name)) return i;
    return null;
}

/// The constraint kind key `name` makes.
fn constrainKind(name: []const u8) ?sketch_constrain.SkKind {
    for (sk_constrain_kinds) |k| if (std.mem.eql(u8, k.id, name)) return k.k;
    return null;
}

fn inkFound(buf: *[256]skl.pieces.Found) []const skl.pieces.Found {
    return sketch_ink.skFound(buf);
}

pub const states = std.StaticStringMap(ribbon_tiles.StateFn).initComptime(.{
    // Construction: its state the selection's tag, else new geometry's.
    .{ "sketch.palette.construction", struct {
        fn f(_: *const ui.Tile) State {
            const shown = sketch_tools.skConstructionShown();
            return .{ .on = shown == .construction, .mixed = shown == .mixed };
        }
    }.f },
    // A Geometry tool: its icon the variant it places next; a tool with
    // variants has a ▾ for their strip.
    .{ "sketch.geometry", struct {
        fn f(t: *const ui.Tile) State {
            const gi = geoIndex(t.name) orelse return .{ .shown = false };
            const several = sketch_tools.sk_geo_tools[gi].len > 1;
            return .{
                .on = if (gi == @backingInt(sketch_tools.SkGeo.as_drawn)) sketch_tools.as_drawn.offset else if (sketch_tools.skGeoOf(sketch_tools.sk_tool)) |x| @backingInt(x) == gi else false,
                .icon = icons.gravenAny(sketch_tools.skToolIcon(sketch_tools.sk_geo_last[gi])) orelse dvui.entypo.dot_single,
                .arg = @intCast(gi),
                .drop_arg = @intCast(gi),
                .no_drop = !several,
                .tip_of = toolElementId(sketch_tools.sk_geo_last[gi]),
                .badge = sketch_pulldowns.keysOf(sketch_tools.sk_geo_last[gi]),
                .first_key = sketch_pulldowns.firstKeyOf(sketch_tools.sk_geo_last[gi]),
                .detail = if (several) otherWays(gi, sketch_tools.sk_geo_last[gi]) else null,
            };
        }
    }.f },
    // A constraint: faint where the selection does not suit it.
    .{
        "sketch.constraint",
        struct {
            fn f(t: *const ui.Tile) State {
                const k = constrainKind(t.name) orelse return .{ .shown = false };
                // Drawing: it accepts what is offered, lit while it is.
                if (sketch_constrain.skOffer(k)) |w| if (sketch_run.canAccept(w)) |on|
                    return .{ .applies = true, .on = on, .arg = @backingInt(k) };
                // H and V lit while the one segment selected has them; a press
                // then takes them off (Mnemopyx 2026-12-22).
                if (k == .horizontal or k == .vertical) if (sketch_place.skLevelOn(k == .vertical)) |on|
                    return .{ .applies = true, .on = on, .arg = @backingInt(k) };
                // Any other lit too while all that is selected has it.
                const fit = sketch_constrain.skFit(k) orelse return .{ .applies = false, .arg = @backingInt(k) };
                return .{ .applies = true, .on = fit.on(), .arg = @backingInt(k) };
            }
        }.f,
    },
    // Stroke (Mnemopyx, 2026-12-01): with curves chosen it strokes them,
    // lit while every one is; with none, the stroke tool, lit while on.
    .{ "ink.stroke-tool", struct {
        fn f(_: *const ui.Tile) State {
            var buf: [256]skl.pieces.Found = undefined;
            const gs = inkFound(&buf);
            const on = (sketch_ink.sk_ink_tool == .stroke and sketch_tools.sk_tool == .none) or (gs.len > 0 and sketch_ink.skAllStroked(gs));
            return .{ .on = on, .alt_tip = on };
        }
    }.f },
    // Fill (2026-12-01): with a closed path chosen a toggle, lit while it
    // is filled; with none, the fill tool, lit while on.
    .{ "fill.fill-selection", struct {
        fn f(_: *const ui.Tile) State {
            var buf: [256]skl.pieces.Found = undefined;
            const gs = inkFound(&buf);
            const on = (sketch_ink.sk_ink_tool == .fill and sketch_tools.sk_tool == .none) or (sketch_ink.skSelEncloses(gs) and sketch_ink.skFillOf(gs) != null);
            return .{ .on = on, .alt_tip = on };
        }
    }.f },
    .{ "caption.add-caption", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = sketch_captions.skCaptionFrom() != null };
        }
    }.f },
    .{ "wire.divide-path", struct {
        fn f(_: *const ui.Tile) State {
            var buf: [256]skl.pieces.Found = undefined;
            return .{ .applies = inkFound(&buf).len > 0 };
        }
    }.f },
    // Ink only: the sketch's layer shows its ink alone, lit while it does.
    .{ "sketch.show.ink-only", struct {
        fn f(_: *const ui.Tile) State {
            const on = if (sketch_session.skItem()) |it| it.hidden.eql(layout.tags.Preset.ink_only.hidden()) else false;
            return .{ .on = on, .alt_tip = on };
        }
    }.f },
    // Update and Discard: while there is something to update, Update
    // tinted as a change waiting.
    .{ "sketch.end.update", struct {
        fn f(_: *const ui.Tile) State {
            const pending = sketch_session.skPending();
            return .{ .applies = pending, .fill = if (pending) app.colors.overflow.opacity(0.25) else null, .alt_tip = !pending };
        }
    }.f },
    .{ "sketch.end.discard", struct {
        fn f(_: *const ui.Tile) State {
            const pending = sketch_session.skPending();
            return .{ .applies = pending, .alt_tip = !pending };
        }
    }.f },
});

/// The active tool's options, hanging from its Geometry key (the
/// ribbon's "@sketch-tool-options"); first, where each Geometry key was
/// drawn, for its variant strip.
pub fn toolOptions() void {
    for (sk_palette_ids, 0..) |id, gi| if (ribbon_tiles.rectOf(id)) |r| {
        sk_key_rects[gi] = r;
    };
    const g = sketch_tools.skGeoOf(sketch_tools.sk_tool) orelse return;
    const ns = dvui.windowNaturalScale();
    const kr = sk_key_rects[@backingInt(g)];
    skToolOverlay(g, .{ .x = kr.x * ns, .y = kr.y * ns, .w = kr.w * ns, .h = kr.h * ns });
}

/// Where each Geometry key was last drawn (natural): a variant strip
/// hangs from its key.
pub var sk_key_rects: [sketch_tools.sk_geo_tools.len]dvui.Rect.Natural = @splat(.{});

/// Which sketch tool's variants the open `.sketch_tool` drop shows.
pub var drop_sk_group: usize = 0;

/// One key of a variant strip: its element tag, icon, tip and the
/// argument its action takes.
pub const StripItem = struct { tag: []const u8, icon: []const u8, tip: []const u8, arg: i32, on: bool, allowed: bool = true, note: ?[]const u8 = null, keys: ?[]const u8 = null };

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
        const parts = app.tipParts(it.tip, null);
        app.richTip(@src(), wd.borderRectScale().r, parts.name, it.keys orelse std.fmt.bufPrint(&nb, "{d}", .{i + 1}) catch null, parts.what, it.note, i);
    }
}

/// Sketch tool `t`'s tooltip text ("3 point circle: click three
/// points on the circle").
pub fn variantTip(t: sketch_tools.SkTool) []const u8 {
    const id = toolElementId(t) orelse return sketch_tools.skToolName(t);
    const e = elements.find(id) orelse return sketch_tools.skToolName(t);
    return if (e.tip.len > 0) ui_labels.tipOf(e, false) else (ui_labels.of(e.id) orelse e.label);
}

/// Sketch tool `t`'s element id (`sketch.tool.circle-3pt`).
fn toolElementId(t: sketch_tools.SkTool) ?[]const u8 {
    return std.fmt.allocPrint(dvui.currentWindow().arena(), "sketch.tool.{s}", .{sketch_tools.skToolId(t)}) catch null;
}

/// Tool `t`'s name as its tooltip gives it ("3 point circle").
fn toolTipName(t: sketch_tools.SkTool) []const u8 {
    const id = toolElementId(t) orelse return sketch_tools.skToolName(t);
    const e = elements.find(id) orelse return sketch_tools.skToolName(t);
    const label = ui_labels.of(e.id) orelse e.label;
    return app.tipParts(if (e.tip.len > 0) ui_labels.tipOf(e, false) else label, label).name;
}

/// A Geometry key's tooltip note: its group's other variants, under ▾.
fn otherWays(gi: usize, now: sketch_tools.SkTool) ?[]const u8 {
    var w: std.Io.Writer.Allocating = .init(dvui.currentWindow().arena());
    w.writer.writeAll("Also under \u{25BE}: ") catch return null;
    var first = true;
    for (sketch_tools.sk_geo_tools[gi]) |t| {
        if (t == now) continue;
        if (!first) w.writer.writeAll(", ") catch return null;
        first = false;
        w.writer.writeAll(toolTipName(t)) catch return null;
    }
    return w.written();
}

/// A sketch tool's variants (`variantStrip`).
pub fn skVariantStrip() void {
    const g = drop_sk_group;
    if (g >= sketch_tools.sk_geo_tools.len) return;
    const tools = sketch_tools.sk_geo_tools[g];
    const ar = dvui.currentWindow().arena();
    var items: [8]StripItem = undefined;
    for (tools, 0..) |t, i| {
        const allowed = sketch_tools.skToolAllowed(t);
        const id = std.fmt.allocPrint(ar, "sketch.tool.{s}", .{sketch_tools.skToolId(t)}) catch return;
        app.recordDrawn(id, @backingInt(t));
        items[i] = .{
            .tag = app.uniqueTag(id),
            .icon = icons.gravenAny(sketch_tools.skToolIcon(t)) orelse dvui.entypo.dot_single,
            .tip = variantTip(t),
            .keys = sketch_pulldowns.keysOf(t),
            .note = if (allowed) null else "Construction only: G N first",
            .arg = @backingInt(t),
            .on = sketch_tools.skAsDrawnOn(t) orelse (sketch_tools.sk_tool == t),
            .allowed = allowed,
        };
    }
    variantStrip(items[0..tools.len]);
}

/// Every variant of Geometry key `g` (its strip's options, open or not),
/// for command search (Mnemopyx, 2026-12-20: options in closed strips
/// must be findable): each its element id, argument and name.
pub fn variantOptions(g: usize, out: *std.ArrayList(app.StripOption), a: std.mem.Allocator) void {
    if (g >= sketch_tools.sk_geo_tools.len) return;
    for (sketch_tools.sk_geo_tools[g]) |t| {
        if (!sketch_tools.skToolAllowed(t)) continue;
        const id = std.fmt.allocPrint(a, "sketch.tool.{s}", .{sketch_tools.skToolId(t)}) catch return;
        out.append(a, .{ .tag = id, .arg = @backingInt(t), .label = app.tipParts(variantTip(t), null).name }) catch return;
    }
}

/// The Geometry keys' element ids, by tool.
pub const sk_palette_ids = [_][]const u8{ "sketch.palette.point", "sketch.palette.line", "sketch.palette.polyline", "sketch.palette.arc", "sketch.palette.circle", "sketch.palette.polygon", "sketch.palette.array", "sketch.palette.tessellate", "sketch.palette.dial", "sketch.palette.round-rect", "sketch.palette.slot", "sketch.palette.fillet", "sketch.palette.modify", "sketch.palette.copy", "sketch.palette.as-you-draw", "sketch.palette.text", "sketch.palette.guide" };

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
    const has_options = (g == .array and sketch_tools.sk_tool != .polar_grid) or g == .polygon or g == .tessellate or g == .guide or sketch_tools.sk_tool == .radial or sketch_tools.sk_tool == .offset;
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
        .guide => skGuideOptions(),
        .tessellate => skTessOptions(),
        .copy => if (sketch_tools.sk_tool == .offset) skOffsetOptions() else skRadialOptions(),
        else => {},
    }
    if (sketch_run.finely()) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
        defer row.deinit();
        app.keyButton(@src(), "magnify", 0, .{ .margin = .all(1), .padding = .{ .x = 6, .w = 6, .y = 3, .h = 3 }, .color_fill = if (canvas_magnify.shown()) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        var kb: [48]u8 = undefined;
        if (ribbon_pane.badgeText(&kb, "sketch.tool.magnify", 0)) |by| dvui.labelNoFmt(@src(), by, .{}, .{ .font = words.font(.small), .gravity_y = 0.5 });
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
            const on = sketch_tools.options.tile == n;
            app.keyButton(@src(), name, @intCast(n), .{ .id_extra = i, .margin = .all(1), .padding = pad, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        }
    }
    _ = app.tcheckbox(@src(), &sketch_tools.options.whole, "Whole tiles only", .{});
}

/// The offset tool's number of parallels.
fn skOffsetOptions() void {
    const saved = app.pushGroup("offset");
    defer app.popGroup(saved);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.propName("Copies");
    if (accepted.numberField(@src(), f64, @floatFromInt(sketch_tools.options.parallels), 1, skl.offset.max_copies, .{ .expand = .horizontal })) |v| sketch_tools.options.parallels = @intFromFloat(@round(v));
}

/// The radial tool's copies in a turn, and whether each is reflected.
fn skRadialOptions() void {
    const saved = app.pushGroup("radial");
    defer app.popGroup(saved);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        app.propName("Copies");
        if (accepted.numberField(@src(), f64, @floatFromInt(sketch_tools.options.around), 2, 360, .{ .expand = .horizontal })) |v| sketch_tools.options.around = @intFromFloat(@round(v));
    }
    if (app.tcheckbox(@src(), &sketch_tools.options.reflected, "Reflected within each", .{})) sketch_run.chose(sketch_tools.sk_tool);
}

/// A new guide's sections, and what is done with what is drawn in them.
fn skGuideOptions() void {
    const saved = app.pushGroup("new-guide");
    defer app.popGroup(saved);
    const o = &sketch_tools.options.guide;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        app.propName("Sections");
        if (accepted.numberField(@src(), f64, @floatFromInt(o.sections), 1, skl.guide.max_sections, .{ .expand = .horizontal })) |v| o.sections = @intFromFloat(@round(v));
    }
    _ = app.tcheckbox(@src(), &o.rotary, "Rotary symmetry", .{});
    _ = app.tcheckbox(@src(), &o.mirrored, "Mirror symmetry", .{});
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
            const on = sketch_tools.options.sides == n;
            app.keyButton(@src(), name, @intCast(n), .{ .id_extra = n, .margin = .all(1), .padding = pad, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null });
        }
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.propName("Sides");
    if (accepted.numberField(@src(), f64, @floatFromInt(sketch_tools.options.sides), 3, 360, .{ .expand = .horizontal })) |v| sketch_tools.options.sides = @intFromFloat(@round(v));
}

/// The canvas area in physical pixels, from the last frame.
pub fn canvasArea() dvui.Rect.Physical {
    const ns = dvui.windowNaturalScale();
    return .{ .x = doc.canvas_rect.x * ns, .y = doc.canvas_rect.y * ns, .w = doc.canvas_rect.w * ns, .h = doc.canvas_rect.h * ns };
}

/// The tolerance figures' strokes and drawings are flattened to, mm.
pub const figure_tol = layout.model.figure_tolerance;
