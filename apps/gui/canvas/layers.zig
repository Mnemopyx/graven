const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const text_sample = @import("../text_sample.zig");
const desktop = @import("../desktop.zig");
const ghost_pane = @import("../ghost.zig");
const settings_file = @import("../settings.zig");
const graven_project = @import("graven_project");
const history = layout.history;
const locale = @import("../locale.zig");
const fontwin = @import("../fontwin.zig");
const inspector = @import("../inspector.zig");
const treerow = @import("../treerow.zig");
const folders = @import("graven_fonts_folders");
const editor_fonts = @import("graven_editor_fonts");
const richtext = @import("graven_richtext");
const icons = @import("../icons.zig");
const ext_icon = @import("../ext_icon.zig");
const settings_view = @import("../settings/root.zig");
const menus = @import("../menus.zig");
const maturity = @import("../maturity.zig");
const wasm_widgets = @import("../wasm_widgets.zig");
const iconfile = @import("../iconfile.zig");
const motd = @import("../motd.zig");
const use_cases = @import("../use_cases.zig");
const guides = @import("../guide.zig");
const links = @import("../links.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const screen_profile = @import("../screen_profile.zig");
const canvas_theme = @import("theme.zig");
const chrome = @import("../chrome.zig");
const construction_style = @import("construction.zig");
const spark = @import("../cursor.zig");
const layouts = @import("../layouts.zig");
const docviews = @import("../views.zig");
const section3d = @import("../section3d.zig");
const ao3d = @import("../ao.zig");
const keymap = @import("../keymap.zig");
const digraphs = @import("../digraphs.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const bg_grid = @import("../grid.zig");
const reflow = @import("../reflow.zig");
const glyphs = @import("../glyphs.zig");
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const messages = @import("../messages.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const cut_view = @import("../view3d/cut_view.zig");
const draw3d = @import("../view3d/draw3d.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const project_tool = @import("../view3d/project_tool.zig");
const faces3d = @import("../view3d/faces.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const shade3d = @import("../view3d/shade3d.zig");
const samples = @import("../samples.zig");
const test_api = @import("../test_api.zig");
const gen_objects = @import("../gen_objects.zig");
const sheet_view = @import("../sheet/root.zig");
const manufacture_view = @import("../manufacture_view.zig");
const eq_edit = @import("../eq_edit.zig");
const style_props = @import("../style_props.zig");
const browser_pane = @import("../browser_pane.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const canvas_dims = @import("dims.zig");
const canvas_grids = @import("grids.zig");
const canvas_pointer = @import("pointer.zig");
const canvas_select = @import("select.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("../sketch/session.zig");
const sketch_ribbon = @import("../sketch/ribbon.zig");
const sketch_draw = @import("../sketch/draw.zig");
const sketch_tools = @import("../sketch/tools.zig");
const part_design = @import("../view3d/part_design.zig");
const refs3d = @import("../refs3d.zig");
const figure_props = @import("../figure_props.zig");
const tile_sketch = @import("../tile_sketch.zig");
const sketch_pick = @import("../sketch/pick.zig");
const sketch_place = @import("../sketch/place.zig");
const sketch_make = @import("../sketch/make.zig");
const sketch_constrain = @import("../sketch/constrain.zig");
const sketch_select = @import("../sketch/select.zig");
const sketch_drag = @import("../sketch/drag.zig");
const sketch_ink = @import("../sketch/ink.zig");
const sketch_paths = @import("../sketch/paths.zig");
const sketch_captions = @import("../sketch/captions.zig");
const sketch_events = @import("../sketch/events.zig");
const sketch_properties = @import("../sketch/properties.zig");
const sketch_external = @import("../sketch/external.zig");
const sketch_on_canvas = @import("../sketch/on_canvas.zig");
const testing_api = test_api.testing_api;
const geom = layout.geom;
const Boundary = geom.path.Path;
const Model = layout.Model;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const main = dvui.App.main;
const panic = dvui.App.panic;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const process = layout.model.process;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;
const strokefont = geom.strokefont;
const SkTool = @import("../sketch/tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_panels = @import("panels.zig");
const canvas_transform = @import("transform.zig");
const canvas_paint = @import("paint.zig");
const canvas_insets = @import("insets.zig");
const canvas_events = @import("events.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_view = @import("view.zig");

// Layers and images ---------------------------------------------------------
//
// Each space draws its layers bottom first: a hidden layer is skipped; the
// rest are drawn at their opacity, images with their blend mode (vector
// content of a blended layer is drawn normally for now). Locked and hidden
// layers' objects cannot be picked. New panels and images go on the active
// layer: the last one chosen in the space, else its base layer.

/// A space's layers, top first, for its properties: each one shown or
/// hidden, locked or not, and opened by its name; then Add layer.
pub fn layersList(space: usize) void {
    const saved_group = app.pushGroup("layers");
    defer app.popGroup(saved_group);
    app.checkLayersList(space);
    app.heading("{s}", .{"Layers"}, 700);
    const sp = doc.state.model.spaces.items[space];
    const n = sp.layers.items.len;
    for (0..n) |k| {
        const li = n - 1 - k;
        const l = sp.layers.items[li];
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = li });
        defer row.deinit();
        const look = doc.state.model.layerLook(space, li);
        var vis = look.visible;
        if (app.tcheckbox(@src(), &vis, null, .{ .id_extra = li })) {
            var nl = look;
            nl.visible = vis;
            app.act(.setLayer, .{ space, li, doc.state.model.nameOf(l), nl }) catch {};
        }
        var flagged = false;
        for (doc.state.layer_issues) |iss| {
            if (iss.space == space and iss.layer == li) flagged = true;
        }
        var buf: [96]u8 = undefined;
        const active = l.id == newObjectLayer();
        const text = std.fmt.bufPrint(&buf, "{s}{s}{s}{s}", .{ doc.state.model.nameOf(l), if (look.locked) ui_labels.get("layers.locked-mark") else "", if (active) ui_labels.get("layers.new-objects-mark") else "", if (flagged) ui_labels.get("layers.flagged-mark") else "" }) catch doc.state.model.nameOf(l);
        app.keyButtonText(@src(), text, @intCast(li), .{ .id_extra = li, .expand = .horizontal, .color_text = if (flagged) .{ .color = app.colors.overflow } else null });
    }
    app.keyButton(@src(), "add-layer", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// A layer's properties: shown, locked, opacity, blend, output, its place
/// in the stack, and its flags.
pub fn layerProperties(space: usize, li: usize) !void {
    const saved_group = app.pushGroup("layer");
    defer app.popGroup(saved_group);
    const sp = doc.state.model.spaces.items[space];
    if (li >= sp.layers.items.len) return;
    const lay = sp.layers.items[li];
    var l = doc.state.model.layerLook(space, li);
    var changed = false;
    app.propText("Name", "{s}", .{doc.state.model.nameOf(lay)}, 1);
    app.propText("Place", "{d} of {d}, from the bottom", .{ li + 1, sp.layers.items.len }, 2);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 });
        defer row.deinit();
        app.propName("Shown");
        if (app.tcheckbox(@src(), &l.visible, "Visible", .{ .id_extra = 3 })) changed = true;
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4 });
        defer row.deinit();
        app.propName("Lock");
        if (app.tcheckbox(@src(), &l.locked, "Locked: nothing on it can be picked", .{ .id_extra = 4 })) changed = true;
    }
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Opacity, %", std.fmt.bufPrint(&buf, "{d}", .{@round(l.opacity * 100)}) catch "", 5)) |list| if (list.len == 1) {
        l.opacity = std.math.clamp(list[0] / 100, 0, 1);
        changed = true;
    };
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 6 });
        defer row.deinit();
        app.propName("Blend");
        const names = [_][]const u8{ "Normal", "Multiply", "Screen" };
        var choice: usize = @backingInt(l.blend);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 6 })) {
            l.blend = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7 });
        defer row.deinit();
        app.propName("Output");
        const names = [_][]const u8{ "None (guide)", "Print", "Engrave", "Cut", "Mill" };
        var choice: usize = @backingInt(l.output);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7 })) {
            l.output = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    // What kinds of thing on it are drawn (`layout.tags`): a choice of
    // the presets, then each kind.
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 10 });
        defer row.deinit();
        app.propName("Show");
        const presets = comptime std.enums.values(layout.tags.Preset);
        var names: [presets.len + 1][]const u8 = undefined;
        for (presets, 0..) |pr, k| names[k] = pr.label();
        names[presets.len] = "Some kinds (below)";
        var choice: usize = presets.len;
        if (layout.tags.Preset.of(l.hidden)) |pr| choice = @backingInt(pr);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 10 })) {
            if (choice < presets.len) {
                l.hidden = presets[choice].hidden();
                changed = true;
            }
        }
    }
    {
        const g2 = app.pushGroup("layer.drawn");
        defer app.popGroup(g2);
        inline for (comptime std.enums.values(layout.tags.Tag), 0..) |t, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 20 + k });
            defer row.deinit();
            app.propName(if (k == 0) "Drawn" else " ");
            var on = !l.hidden.has(t);
            if (app.tcheckbox(@src(), &on, t.label(), .{ .id_extra = 20 + k })) {
                l.hidden = l.hidden.toggled(t);
                changed = true;
            }
        }
    }
    if (changed) try app.act(.setLayer, .{ space, li, doc.state.model.nameOf(lay), l });
    app.propText("New objects", "{s}", .{if (lay.id == newObjectLayer()) "go on this layer" else "go elsewhere"}, 8);
    layerFlags(space, li, 9);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer row.deinit();
        app.keyButton(@src(), "move-up", 0, .{});
        app.keyButton(@src(), "move-down", 0, .{});
        app.keyButton(@src(), "remove", 0, .{});
    }
}

/// A dropdown of space `space`'s layers; returns the chosen layer when it
/// changes.
pub fn layerChoice(space: usize, current: layout.model.ObjectId, n: usize) ?layout.model.ObjectId {
    const sp = doc.state.model.spaces.items[space];
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
    defer row.deinit();
    app.propName("Layer");
    var names_buf: [16][]const u8 = undefined;
    const n_layers = @min(sp.layers.items.len, names_buf.len);
    for (0..n_layers) |i| names_buf[i] = doc.state.model.nameOf(sp.layers.items[i]);
    var choice: usize = sp.layerIndex(current) orelse 0;
    if (app.tdropdown(@src(), names_buf[0..n_layers], .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n })) return sp.layers.items[choice].id;
    return null;
}

// The Layers palette ---------------------------------------------------------
//
// The active view's space's layers, top of the stack first: each shown or
// hidden by its eye, chosen by its name (new objects go on the layer
// chosen), and dragged by its grip to another place in the stack (the
// compositing order: what is higher is drawn over what is lower). A drag
// is one undo step.

pub fn layersPalette() void {
    const saved_group = app.pushGroup("layers-palette");
    defer app.popGroup(saved_group);
    if (doc.shown_space >= doc.state.model.spaces.items.len) return;
    const space = doc.shown_space;
    const sp = doc.state.model.spaces.items[space];
    var ebuf: [64]StackEntry = undefined;
    const entries = stackEntries(space, &ebuf);
    const m = entries.len;
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(6) });
    defer col.deinit();
    dvui.labelNoFmt(@src(), "Layers, top first", .{}, .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) }, .margin = .{ .x = 2, .h = 4 } });
    var removed: ?usize = null;
    var before: ?usize = null;
    {
        var reorder = dvui.reorder(@src(), .{}, .{ .expand = .horizontal });
        defer reorder.deinit();
        var list = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer list.deinit();
        for (0..m) |k| {
            // Shown top first: row k is entry m-1-k.
            const e = entries[m - 1 - k];
            const id_extra: usize = switch (e) {
                .doc => |li| @truncate(@backingInt(sp.layers.items[li].id)),
                .view => |v| 0x7000_0000 + @as(usize, @backingInt(v)),
            };
            var item = reorder.reorderable(@src(), .{}, .{ .id_extra = id_extra, .expand = .horizontal });
            defer item.deinit();
            if (item.removed()) {
                removed = k;
            } else if (item.insertBefore()) {
                before = k;
            }
            const name, const visible, const chosen, const arg: i32 = switch (e) {
                .doc => |li| .{ doc.state.model.nameOf(sp.layers.items[li]), doc.state.model.layerLook(space, li).visible, doc.chosen_view_layer == null and sp.layers.items[li].id == newObjectLayer(), @intCast(li) },
                .view => |v| .{ v.label(), v.shown(), doc.chosen_view_layer == v, -1 - @as(i32, @backingInt(v)) },
            };
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = if (chosen) dvui.themeGet().color(.highlight, .fill) else dvui.themeGet().color(.window, .fill) }, .corners = .all(3), .margin = .{ .y = 1, .h = 1 } });
            defer row.deinit();
            app.listItem("layers-palette", name);
            const base = app.next_element orelse "layers-palette";
            app.next_element = null;
            // The eye: shown or hidden.
            {
                const tag = app.uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.shown", .{base}) catch base);
                app.checkElement(tag, .button, "Show or hide this layer");
                app.recordDrawn(tag, arg);
                const eye_opts: icons.ButtonOptions = .{ .size = 16, .id_extra = id_extra, .opts = .{ .tag = tag, .padding = .all(3), .gravity_y = 0.5 } };
                const pressed = if (visible) icons.button(@src(), .eye, ui_labels.get("layers-palette.shown"), eye_opts) else icons.button(@src(), .eye_slash, ui_labels.get("layers-palette.hidden"), eye_opts);
                if (pressed) app.pushButtonEvent(tag, arg);
            }
            // Its name chooses it, its settings shown beside the list; the
            // view's own are set in italic.
            const dim: ?dvui.ColorOrGradient = if (visible) null else .{ .color = dvui.themeGet().color(.window, .text).opacity(0.5) };
            switch (e) {
                .doc => |li| {
                    const tag = app.uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.choose", .{base}) catch base);
                    app.checkElement(tag, .button, name);
                    app.recordDrawn(tag, arg);
                    var bw: dvui.ButtonWidget = undefined;
                    bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = id_extra, .tag = tag, .padding = .{ .x = 4, .w = 4, .y = 3, .h = 4 }, .margin = .all(0), .background = false, .gravity_y = 0.5 });
                    bw.processEvents();
                    var buf: [96]u8 = undefined;
                    const text = std.fmt.bufPrint(&buf, "{s}{s}", .{ name, if (doc.state.model.layerLook(space, li).locked) " (locked)" else "" }) catch name;
                    dvui.labelNoFmt(@src(), text, .{}, .{ .padding = .all(0), .margin = .all(0), .color_text = dim });
                    if (bw.clicked()) app.pushButtonEvent(tag, arg);
                    bw.deinit();
                },
                .view => {
                    const tag = app.uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.choose", .{base}) catch base);
                    app.checkElement(tag, .button, name);
                    app.recordDrawn(tag, arg);
                    var bw: dvui.ButtonWidget = undefined;
                    bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = id_extra, .tag = tag, .padding = .{ .x = 4, .w = 4, .y = 3, .h = 4 }, .margin = .all(0), .background = false, .gravity_y = 0.5 });
                    bw.processEvents();
                    dvui.labelNoFmt(@src(), name, .{}, .{ .padding = .all(0), .margin = .all(0), .font = dvui.Font.theme(.body).withStyle(.italic), .color_text = dim });
                    if (bw.clicked()) app.pushButtonEvent(tag, arg);
                    bw.deinit();
                },
            }
            // The grip: drag to another place.
            _ = dvui.ReorderWidget.draggable(@src(), .{ .reorderable = item }, .{ .expand = .vertical, .gravity_x = 1, .gravity_y = 0.5, .min_size_content = .{ .w = 14, .h = 18 }, .tag = std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.grip", .{base}) catch null });
        }
        if (reorder.finalSlot()) before = m;
    }
    if (removed) |r| if (before) |b| moveInStack(space, entries, r, b);
    app.keyButton(@src(), "add-layer", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 }, .tag = app.uniqueTag("layers-palette.add-layer") });
}

/// The entry shown at row `r` (top first) of `entries`, dropped before row
/// `b` (`entries.len`: at the bottom): the stack in its new order. A
/// document layer moves among the document's (one undo step); the view's
/// own layers keep their places among them, counted afresh.
fn moveInStack(space: usize, entries: []const StackEntry, r: usize, b: usize) void {
    const m = entries.len;
    const to_row = if (b > r) b - 1 else b;
    if (to_row == r) return;
    // The new order, bottom first.
    var order: [64]StackEntry = undefined;
    var k: usize = 0;
    const from = m - 1 - r;
    const to = m - 1 - to_row;
    for (entries, 0..) |e, i| if (i != from) {
        order[k] = e;
        k += 1;
    };
    std.mem.copyBackwards(StackEntry, order[to + 1 .. m], order[to .. m - 1]);
    order[to] = entries[from];
    // A document layer: its new index among the document's.
    var step_made = false;
    switch (entries[from]) {
        .doc => |li| {
            var new_li: usize = 0;
            for (order[0..to]) |e| if (e == .doc) {
                new_li += 1;
            };
            moveLayerTo(space, li, new_li);
            step_made = true;
        },
        .view => {},
    }
    // Each view layer: how many document layers now lie below it, part of
    // the same undo step.
    var docs: u16 = 0;
    const n = doc.state.model.spaces.items[space].layers.items.len;
    for (order[0..m]) |e| switch (e) {
        .doc => docs += 1,
        .view => |v| {
            var st = overlayOf(space, v);
            const below: u16 = if (docs >= n) view_top else docs;
            if (st.below != below) {
                st.below = below;
                if (step_made) {
                    _ = doc.hist.join(&doc.state.model, .setOverlay, .{ space, v.overlay(), st.shown, st.below }) catch {};
                } else setOverlay(space, v, st);
                step_made = true;
            }
        },
    };
}

/// Document layer `li` of space `space` moved to index `to` (bottom
/// first), one undo step.
fn moveLayerTo(space: usize, li_from: usize, to: usize) void {
    if (li_from == to) return;
    var li = li_from;
    const key = app.mergeKey(.{ "layer-drag", space, doc.hist.log.items.len });
    while (li != to) {
        li = app.actM(key, .moveLayer, .{ space, li, to > li }) catch return;
    }
    if (doc.state.context == .layer and doc.state.context.layer.space == space and doc.state.context.layer.index == li_from) doc.state.context = .{ .layer = .{ .space = space, .index = to } };
}

/// This operation's buttons (each an action's effect on the context).
pub const handlers = [_]app.ButtonHandler{
    // A layer of a space.
    app.handler("layer.move-up", struct {
        fn f(_: i32) void {
            app.moveLayerOf(true);
        }
    }.f),
    app.handler("layer.move-down", struct {
        fn f(_: i32) void {
            app.moveLayerOf(false);
        }
    }.f),
    app.handler("layer.remove", struct {
        fn f(_: i32) void {
            const l = switch (doc.state.context) {
                .layer => |l| l,
                else => return,
            };
            app.act(.removeLayer, .{ l.space, l.index }) catch {
                app.tell("Only an empty layer, other than the space's first, can be removed. ");
                return;
            };
            doc.state.context = .{ .space = l.space };
        }
    }.f),
    // A space's layers.
    app.handler("layers.*", struct {
        fn f(arg: i32) void {
            const space = app.contextSpace();
            const li: usize = @intCast(arg);
            if (li >= doc.state.model.spaces.items[space].layers.items.len) return;
            doc.state.context = .{ .layer = .{ .space = space, .index = li } };
            doc.active_layer = doc.state.model.spaces.items[space].layers.items[li].id;
        }
    }.f),
    app.handler("layers.add-layer", struct {
        fn f(_: i32) void {
            const space = app.contextSpace();
            var buf: [32]u8 = undefined;
            const li = app.act(.addLayer, .{ space, doc.state.model.nextLayerName(space, &buf) }) catch return;
            doc.state.context = .{ .layer = .{ .space = space, .index = li } };
            doc.active_layer = doc.state.model.spaces.items[space].layers.items[li].id;
        }
    }.f),
};

/// The layer a panel is on, resolved (one on none is on its space's base
/// layer).
pub fn panelLayer(pi: usize) layout.model.ObjectId {
    if (doc.state.model.spaces.items.len == 0) return .none;
    const sp = doc.state.model.spaces.items[doc.state.model.spaceOf(pi)];
    return if (doc.state.model.panelLayer(pi) == .none) sp.base_layer else doc.state.model.panelLayer(pi);
}

/// Whether what is on layer `id` of space `space` can be picked: the layer
/// is shown and not locked.
pub fn layerOpen(space: usize, id: layout.model.ObjectId) bool {
    if (space >= doc.state.model.spaces.items.len) return true;
    const sp = doc.state.model.spaces.items[space];
    const li = sp.layerIndex(id) orelse return true;
    const l = doc.state.model.layerLook(space, li);
    return l.visible and !l.locked;
}

/// The layer new objects in the shown space go on.
pub fn newObjectLayer() layout.model.ObjectId {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return .none;
    const sp = doc.state.model.spaces.items[doc.shown_space];
    return if (sp.layerIndex(doc.active_layer) != null and doc.active_layer != .none) doc.active_layer else sp.base_layer;
}

// The view's own layers --------------------------------------------------------
//
// What the canvas draws besides the document's layers is in the same stack:
// the grid (usually rearmost), the axes, the check results, the
// construction lines, the flow marks. Each can be shown or hidden and moved among the
// document's layers in the Layers palette. They are the view's, not the
// document's: kept for the session, not saved with the file.

pub const ViewLayer = enum {
    grid,
    axes,
    check_strokes,
    check_gaps,
    check_other,
    simulation,
    guides,
    /// What a flow holds that output leaves out (breaks, paragraph marks,
    /// empty runs, forced wraps) and the routes from each track into the
    /// next (the owner, 2026-11-22: one layer, moved and shown or hidden in
    /// the Layers palette).
    flow_marks,
    /// Layout constraints: their dimensions and equal marks.
    constraints,

    pub fn label(v: ViewLayer) []const u8 {
        return switch (v) {
            .grid => "Grid",
            .axes => "Axes",
            .guides => "Construction lines",
            .flow_marks => "Flow marks",
            .constraints => "Constraints",
            else => v.check().?.label(),
        };
    }

    fn check(v: ViewLayer) ?app.CheckLayer {
        return switch (v) {
            .check_strokes => .strokes,
            .check_gaps => .gaps,
            .check_other => .other,
            .simulation => .simulation,
            else => null,
        };
    }

    /// Whether it has anything to show now (check results only once run).
    fn present(v: ViewLayer) bool {
        return if (v.check() != null) app.checksCurrent() else true;
    }

    /// Shown in the shown space (the document's).
    pub fn shown(v: ViewLayer) bool {
        return overlayOf(doc.shown_space, v).shown;
    }

    /// Shown or hidden in the shown space: a step of the document's.
    pub fn toggle(v: ViewLayer) void {
        var st = overlayOf(doc.shown_space, v);
        st.shown = !st.shown;
        setOverlay(doc.shown_space, v, st);
    }

    /// The document's name for it.
    pub fn overlay(v: ViewLayer) layout.model.Overlay {
        return @fromBackingInt(@intCast(@backingInt(v)));
    }

    comptime {
        // The same layers, in the same order, as the document's.
        for (@typeInfo(ViewLayer).@"enum".field_names, @typeInfo(layout.model.Overlay).@"enum".field_names) |a_, b_| {
            if (!std.mem.eql(u8, a_, b_)) @compileError("ViewLayer and model.Overlay differ: " ++ a_);
        }
    }
};

/// How many of the document's layers each view layer lies above: 0, below
/// them all; `top`, above them all.
pub const view_top: u16 = std.math.maxInt(u16);

/// View layer `v`'s state in space `space`: the document's (defaults
/// where there is no such space).
pub fn overlayOf(space: usize, v: ViewLayer) layout.model.OverlayState {
    if (space >= doc.state.model.spaces.items.len) return (layout.model.Overlays{}).get(v.overlay());
    return doc.state.model.spaces.items[space].overlays.get(v.overlay());
}

/// View layer `v`'s state in space `space` set: one step of the document's.
pub fn setOverlay(space: usize, v: ViewLayer, st: layout.model.OverlayState) void {
    if (space >= doc.state.model.spaces.items.len) return;
    app.act(.setOverlay, .{ space, v.overlay(), st.shown, st.below }) catch {};
}

/// Check layer `l` shown in space `space`.
pub fn checkShown(space: usize, l: app.CheckLayer) bool {
    const v: ViewLayer = switch (l) {
        .strokes => .check_strokes,
        .gaps => .check_gaps,
        .other => .check_other,
        .simulation => .simulation,
    };
    return overlayOf(space, v).shown;
}

/// Space `space`'s layers and the view's own, bottom first.
pub fn drawStack(area: dvui.Rect.Physical, space: usize, active: bool) void {
    if (space >= doc.state.model.spaces.items.len) return;
    const n = doc.state.model.spaces.items[space].layers.items.len;
    for (0..n + 1) |i| {
        inline for (comptime std.enums.values(ViewLayer)) |v| if (@min(overlayOf(space, v).below, n) == i) drawViewLayer(area, space, v, active);
        if (i < n) canvas_view.drawSpaceLayer(area, space, 0, i);
    }
    // The guide's current beat over it all (plan 13).
    app.guideSpaceDraw(area, space);
}

fn drawViewLayer(area: dvui.Rect.Physical, space: usize, v: ViewLayer, active: bool) void {
    if (!v.shown()) return;
    switch (v) {
        .grid => canvas_grids.drawGrid(area),
        .axes => canvas_grids.drawAxes(area),
        // Construction lines: the view being worked in.
        .guides => if (active) canvas_tracks.drawGuides(area),
        .flow_marks => drawFlowMarksLayer(area, space),
        .constraints => canvas_dims.drawConstraintsLayer(area, space),
        else => app.drawChecks(area, space, v.check().?),
    }
}

/// The flow marks of space `space`'s panels: those whose own layer is
/// shown.
fn drawFlowMarksLayer(area: dvui.Rect.Physical, space: usize) void {
    const sp = doc.state.model.spaces.items[space];
    for (0..@min(doc.state.model.parentCount(), doc.state.solved.items.len)) |k| {
        const pi = doc.state.model.parentAt(k);
        if (doc.state.model.spaceOfParent(pi) != space) continue;
        const lid = if (pi.panelIndex()) |i| panelLayer(i) else sp.base_layer;
        const visible = for (sp.layers.items, 0..) |l, li| {
            if (l.id == lid) break doc.state.model.layerLook(space, li).visible;
        } else true;
        if (!visible) continue;
        canvas_select.drawThreads(area, pi, &doc.state.solved.items[k]);
        canvas_tracks.drawFlowMarks(area, pi, &doc.state.solved.items[k]);
    }
}

/// One entry of the Layers palette's stack: a document layer (its index,
/// bottom first) or one of the view's own.
pub const StackEntry = union(enum) { doc: usize, view: ViewLayer };

/// Space `space`'s stack as the palette shows it, bottom first (view
/// layers with nothing to show left out).
pub fn stackEntries(space: usize, out: []StackEntry) []StackEntry {
    const n = doc.state.model.spaces.items[space].layers.items.len;
    var k: usize = 0;
    for (0..n + 1) |i| {
        for (std.enums.values(ViewLayer)) |v| if (@min(overlayOf(space, v).below, n) == i and v.present() and k < out.len) {
            out[k] = .{ .view = v };
            k += 1;
        };
        if (i < n and k < out.len) {
            out[k] = .{ .doc = i };
            k += 1;
        }
    }
    return out[0..k];
}

/// The SDL blend mode for a layer's blend, on premultiplied colour.
pub fn sdlBlend(b: layout.model.Blend) dvui.backend.c.SDL_BlendMode {
    const c = dvui.backend.c;
    return switch (b) {
        .normal => c.SDL_ComposeCustomBlendMode(c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD, c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD),
        // src·dst + dst·(1 − src alpha)
        .multiply => c.SDL_ComposeCustomBlendMode(c.SDL_BLENDFACTOR_DST_COLOR, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD, c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD),
        // src + dst·(1 − src)
        .screen => c.SDL_ComposeCustomBlendMode(c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_COLOR, c.SDL_BLENDOPERATION_ADD, c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD),
    };
}

/// The layer flags of layer `li` of space `space`, as text lines.
pub fn layerFlags(space: usize, li: usize, n: usize) void {
    for (doc.state.layer_issues) |iss| {
        if (iss.space != space or iss.layer != li) continue;
        const sp = doc.state.model.spaces.items[space];
        const l = doc.state.model.layerLook(space, li);
        var buf: [160]u8 = undefined;
        const text = switch (iss.kind) {
            .blend_ignored => std.fmt.bufPrint(&buf, "Opacity and blending mean nothing to {s}: what is made ignores them.", .{@tagName(l.output)}) catch "",
            .low_resolution => std.fmt.bufPrint(&buf, "{s} prints at {d:.0} dpi, under {d:.0}.", .{ doc.state.model.nameOf(sp.images.items[iss.image.?]), sp.images.items[iss.image.?].dpi(), layout.model.min_print_dpi }) catch "",
        };
        // Wrapped: a flag is read in full.
        var tl = dvui.textLayout(@src(), .{}, .{ .id_extra = n + 100 * @as(usize, @backingInt(iss.kind)) + (iss.image orelse 0), .expand = .horizontal, .background = false, .margin = .{ .y = 4 } });
        tl.addText(text, .{ .color_text = .{ .color = app.colors.overflow } });
        tl.deinit();
    }
}
