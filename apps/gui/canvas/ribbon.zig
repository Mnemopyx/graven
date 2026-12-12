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
const canvas_transform = @import("transform.zig");
const canvas_snap = @import("snap.zig");
const app = @import("../main.zig");

/// Tools for the current context, as icon buttons; with Add shape on,
/// which shape it draws.
pub fn toolPalette() void {
    const saved_group = app.pushGroup("tool");
    defer app.popGroup(saved_group);
    if (doc.sketch_edit != null) return sketch_ribbon.sketchPalette();
    var col = ribbon_pane.keyRow(@src(), .{ .gravity_y = 0.5 });
    defer col.deinit();
    // (The shape to draw is chosen in Add shape's drop, not here.)
    toolBar();
}

fn toolBar() void {
    const saved_group = app.pushGroup("tool");
    defer app.popGroup(saved_group);
    // In the ribbon, the keys fill its height: no padding above or below.
    const pad_y: f32 = if (ribbon_pane.in_ribbon) 0 else 3;
    var bar = ribbon_pane.keyRow(@src(), .{ .padding = .{ .x = 2, .w = 2, .y = pad_y, .h = pad_y }, .gravity_y = 0.5 });
    defer bar.deinit();
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), "zoom-to-context", icons.graven(.zoom_to_context) orelse dvui.entypo.resize_full_screen, 0, .{ .data_out = &wd });
    dvui.tooltip(@src(), .{ .active_rect = wd.borderRectScale().r }, "{s}", .{ui_labels.tip("tool.zoom-to-context", false)}, .{});
    {
        const on = doc.state.tool == .constrain;
        var cwd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "constrain", icons.graven(.constrain) orelse dvui.entypo.ruler, 0, .{
            .data_out = &cwd,
            .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), cwd.borderRectScale().r, "tool.constrain", false, 0);
    }

    switch (doc.state.context) {
        .prototypes => {
            var pwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "add-prototype", icons.graven(.add_prototype) orelse dvui.entypo.squared_plus, 0, .{ .data_out = &pwd });
            app.elementTip(@src(), pwd.borderRectScale().r, "tool.add-prototype", false, 0);
        },
        .prototype => {
            var dwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "duplicate-prototype", icons.graven(.duplicate_prototype) orelse dvui.entypo.copy, 0, .{ .data_out = &dwd });
            app.elementTip(@src(), dwd.borderRectScale().r, "tool.duplicate-prototype", false, 0);
            var rwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "delete-prototype", icons.graven(.delete_prototype) orelse dvui.entypo.trash, 0, .{ .data_out = &rwd });
            app.elementTip(@src(), rwd.borderRectScale().r, "tool.delete-prototype", false, 0);
        },
        else => {},
    }

    const on_canvas = doc.state.context == .space;
    // In the ribbon every tool shows, faint where it does not apply to
    // the context yet; elsewhere only those that apply.
    // On a canvas or in a frame: start a sketch where the next click lands.
    // Nothing is drawn directly on a canvas or in a frame, only inside a
    // container (the owner, 2026-11-22). New sketch: always in its own
    // space (the owner, 2026-12-01: no sketch is made on a canvas; a view
    // of one is placed there once it exists).
    if (showTool(on_canvas)) {
        const prev_a = faintUnless(on_canvas);
        defer dvui.alphaSet(prev_a);
        var swd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "new-sketch", icons.graven(.new_sketch) orelse dvui.entypo.pencil, 0, .{
            .data_out = &swd,
        });
        app.elementTip(@src(), swd.borderRectScale().r, "tool.new-sketch", false, 0);
    }

    // Shapes (containers): straight on the canvas or a frame, or on a
    // panel (the owner, 2026-12-02).
    if (showTool(inDrawingContainer() or on_canvas)) {
        const art_on = doc.state.tool == .add_art;
        var awd: dvui.WidgetData = undefined;
        ribbon_pane.ribbon_next_drop = .shape;
        app.keyIcon(@src(), "add-shape", ribbon_pane.shapeIcon(@backingInt(app.shape_kind)), 0, .{
            .data_out = &awd,
            .color_fill = if (art_on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), awd.borderRectScale().r, "tool.add-shape", false, 0);
    }
    // Containers: tracks, on a panel or on the canvas (or a frame).
    if (showTool(doc.state.context == .panel or doc.state.context == .space)) {
        const prev_a = faintUnless(doc.state.context == .panel or doc.state.context == .space);
        defer dvui.alphaSet(prev_a);
        // Two track modes, one button each: rows (tiles flow left to right)
        // and columns (top to bottom).
        // And a third: one track, laid out where it is drawn, running the
        // way the drag goes.
        // One key for the content layout tool (the owner, 2026-11-29:
        // a tool's variants in its ▾'s strip): it shows, and starts, the
        // variant chosen last; each variant keeps its own keyboard key.
        const ids = [_][]const u8{ "tool.layout-column-of-rows", "tool.layout-row-of-columns", "tool.layout-single-track", "tool.layout-single-column" };
        const mi = ribbon_pane.trackVariant();
        const mode_on = doc.state.tool == .add_tracks;
        var twd: dvui.WidgetData = undefined;
        ribbon_pane.ribbon_next_drop = .tracks;
        switch (mi) {
            inline 0...3 => |k| {
                app.keyIcon(@src(), ids[k], ribbon_pane.trackIcon(k), 0, .{
                    .tag = app.uniqueTag(ids[k]),
                    .data_out = &twd,
                    .color_fill = if (mode_on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
                });
                app.elementTip(@src(), twd.borderRectScale().r, ids[k], false, 0);
            },
            else => {},
        }
    }
    // Array: a grid of cells, its counts chosen in its drop, then dragged
    // out on the canvas, a frame or a panel.
    if (showTool(doc.state.context == .panel or doc.state.context == .space)) {
        const prev_a = faintUnless(doc.state.context == .panel or doc.state.context == .space);
        defer dvui.alphaSet(prev_a);
        const on = doc.state.tool == .add_array;
        var awd: dvui.WidgetData = undefined;
        ribbon_pane.ribbon_next_drop = .array;
        app.keyIcon(@src(), "add-array", (if (app.array_tool.polar) icons.graven(.tool_polar_array) else icons.graven(.tool_rect_array)) orelse dvui.entypo.grid, 0, .{
            .data_out = &awd,
            .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), awd.borderRectScale().r, "tool.add-array", false, 0);
    }
    if (showTool(doc.state.context == .region)) {
        const prev_a = faintUnless(doc.state.context == .region);
        defer dvui.alphaSet(prev_a);
        // Fit to tiles: the tracks shrink to what has been put in them.
        var fwd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "fit-to-tiles", icons.graven(.fit_to_tiles) orelse dvui.entypo.crop, 0, .{ .data_out = &fwd });
        app.elementTip(@src(), fwd.borderRectScale().r, "tool.fit-to-tiles", false, 0);
    }
    {
        // Select boundaries: a mode, kept until toggled.
        const on = canvas_snap.boundary_mode;
        var bwd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "select-boundaries", icons.graven(.select_boundaries) orelse dvui.entypo.resize_full_screen, 0, .{
            .data_out = &bwd,
            .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), bwd.borderRectScale().r, "tool.select-boundaries", false, 0);
    }
    if (doc.state.model.spaces.items.len > 0) {
        // Construction line: a mode tool on a canvas or in a frame.
        const on = doc.state.tool == .construction;
        var gwd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "construction-line", icons.graven(.construction_line) orelse dvui.entypo.flow_line, 0, .{
            .data_out = &gwd,
            .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), gwd.borderRectScale().r, "tool.construction-line", false, 0);
    }
    if (showTool(on_canvas or doc.state.context == .selection or doc.state.context == .group)) {
        const prev_a = faintUnless(on_canvas or doc.state.context == .selection or doc.state.context == .group);
        defer dvui.alphaSet(prev_a);
        const sel_on = doc.state.tool == .select_area;
        var swd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "select-area", icons.graven(.select_area) orelse dvui.entypo.select_arrows, 0, .{
            .data_out = &swd,
            .color_fill = if (sel_on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), swd.borderRectScale().r, "tool.select-area", false, 0);
    }
    if (showTool(on_canvas or doc.state.context == .art)) {
        const prev_a = faintUnless(canvas_transform.xfTarget() != null);
        defer dvui.alphaSet(prev_a);
        const on = doc.state.tool == .transform;
        var twd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "transform", icons.graven(.transform) orelse dvui.entypo.cycle, 0, .{
            .data_out = &twd,
            .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        app.elementTip(@src(), twd.borderRectScale().r, "tool.transform", false, 0);
    }
    // Insert figure: the figure chosen in the Browser, dragged out on the
    // canvas or frame shown.
    {
        const applies = doc.state.context == .figure_def or doc.state.tool == .insert_figure;
        if (showTool(applies)) {
            const prev_a = faintUnless(applies);
            defer dvui.alphaSet(prev_a);
            const on = doc.state.tool == .insert_figure;
            var fwd: dvui.WidgetData = undefined;
            app.keyIcon(@src(), "insert-figure", icons.graven(.insert_figure) orelse dvui.entypo.flower, 0, .{
                .data_out = &fwd,
                .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
            });
            app.elementTip(@src(), fwd.borderRectScale().r, "tool.insert-figure", false, 0);
        }
    }
}

/// Whether the context is a panel that takes line art: not the canvas's
/// own nor a frame's (nothing is drawn directly on a canvas or in a
/// frame; only inside a container: a panel, a sketch).
pub fn inDrawingContainer() bool {
    return switch (doc.state.context) {
        .panel => |pi| pi < doc.state.model.panels.items.len,
        else => false,
    };
}

/// Whether a tool that `applies` (or not) is shown: always in the ribbon.
fn showTool(applies: bool) bool {
    return applies or ribbon_pane.in_ribbon;
}

/// Faint while drawn, unless it applies; the alpha before, to restore.
pub fn faintUnless(applies: bool) f32 {
    return dvui.alpha(if (applies) 1 else 0.4);
}
