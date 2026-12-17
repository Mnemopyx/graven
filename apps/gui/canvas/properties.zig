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
const canvas_layers = @import("layers.zig");
const canvas_insets = @import("insets.zig");
const app = @import("../main.zig");
const canvas_figures = @import("figures.zig");

/// A frame's properties: its name, its boundary (fitted to what it holds),
/// and what it holds.
pub fn frameProperties(space: usize) !void {
    const saved_group = app.pushGroup("frame");
    defer app.popGroup(saved_group);
    const sp = doc.state.model.spaces.items[space];
    app.propText("Name", "{s}", .{doc.state.model.nameOf(sp)}, 1);
    if (sp.bound) |b| app.propText("Boundary", "{d:.1} × {d:.1} mm", .{ b.width(), b.height() }, 2) else app.propText("Boundary", "{s}", .{"none yet"}, 2);
    app.propText("Groups", "{d}", .{sp.groups.items.len}, 3);
    var panels: usize = 0;
    for (doc.state.model.panels.items) |p| {
        if (p.space == app.spaceId(space)) panels += 1;
    }
    app.propText("Panels", "{d}", .{panels}, 4);
    app.keyButton(@src(), "fit-frame-to-its-contents", 0, .{ .margin = .{ .y = 8 } });
    canvas_layers.layersList(space);
    canvas_insets.placeInsetButtons(space);
}

/// The canvas's properties: its units (a conversion: nothing moves), and
/// what it holds.
pub fn canvasProperties() !void {
    const saved_group = app.pushGroup("canvas");
    defer app.popGroup(saved_group);
    const sp = doc.state.model.spaces.items[doc.state.model.canvasIndex() orelse return];
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 1 });
        defer row.deinit();
        app.propName("Units");
        const names = [_][]const u8{ "Millimeters", "Inches", "Mils" };
        var choice: usize = @backingInt(doc.state.model.units);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 1 })) app.actV(.setCanvasUnits, .{@fromBackingInt(@intCast(choice))});
    }
    app.propText("Tracks", "{d}", .{sp.regions.items.len}, 3);
    var on_canvas: usize = 0;
    for (doc.state.model.panels.items) |p| {
        if (p.space == app.spaceId(0)) on_canvas += 1;
    }
    app.propText("Panels", "{d}", .{on_canvas}, 5);
    {
        var buf: [96]u8 = undefined;
        var tb: [16]u8 = undefined;
        const lang = if (app.languages.len > 0) app.languages[0].tag(&tb) else "not given";
        {
            // The interface's language (i18n.zig): the system's, or one
            // chosen; switched at once.
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8 });
            defer row.deinit();
            app.propName("Language");
            var names: [i18n.offered.len][]const u8 = undefined;
            var choice: usize = 0;
            const chosen = app.ui_lang_choice[0..app.ui_lang_choice_len];
            for (i18n.offered, 0..) |o, i| {
                names[i] = o.name;
                if (std.ascii.eqlIgnoreCase(o.tag, chosen)) choice = i;
            }
            if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8 })) app.chooseLanguage(i18n.offered[choice].tag);
        }
        if (app.ui_lang_choice_len == 0)
            app.propText("In use", "{s}, the system's", .{app.ui_lang.tag}, 10)
        else
            app.propText("In use", "{s} (system: {s})", .{ app.ui_lang.tag, lang }, 10);
        _ = &buf;
        const from = switch (app.measurement_source) {
            .config => "your settings",
            .system => "the system",
            .country => "your language's country",
            .default => "no locale given",
        };
        app.propText("Measures", "{s}, from {s}", .{ @tagName(app.measurement), from }, 9);
    }
    try app.propFont("Legend font", 7);
    canvas_layers.layersList(0);
    canvas_insets.placeInsetButtons(0);
}

/// Line art's properties: where it is, and how tracks under it flow.
pub fn artProperties(pi: usize, index: usize) !void {
    const saved_group = app.pushGroup("art");
    defer app.popGroup(saved_group);
    const pa = doc.state.model.panels.items[pi].art.items[index];
    app.propText("Name", "{s}", .{pa.name}, 1);
    // A figure's placement: its figure, and its width (its height follows).
    if (pa.figure != .none) {
        const fname = if (doc.state.model.figureIndex(pa.figure)) |fi| doc.state.model.nameOf(doc.state.model.figures.items[fi]) else "(removed)";
        app.propText("Figure", "{s}", .{fname}, 20);
        var wb: [32]u8 = undefined;
        if (app.sizesProp("Width, mm", std.fmt.bufPrint(&wb, "{d:.2}", .{pa.localBox().width()}) catch "", 21)) |list| if (list.len == 1) {
            app.act(.setFigureArtWidth, .{ pi, index, list[0] }) catch {
                app.tell("A width must be more than 0. ");
            };
        };
        app.keyButton(@src(), "show-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        canvas_figures.borderProps(pa.id, pa.border, 22);
    }
    const b = pa.box();
    app.propText("Box", "({d:.1}, {d:.1}) to ({d:.1}, {d:.1}) mm", .{ b.x0, b.y0, b.x1, b.y1 }, 2);
    app.propText("Moves", "{s}", .{"arrow keys, 1 mm"}, 3);
    if (canvas_transform.transformProps(pa.xf, 30, 0, pa.pivot != null)) |xf| app.actM(app.mergeKey(.{ "artTransform", pa.id }), .setArtTransform, .{ pi, index, xf }) catch {
        app.tell("That transform would flatten it. ");
    };
    var wrap = pa.wrap;
    var clearance = pa.clearance;
    var changed = false;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4 });
        defer row.deinit();
        app.propName("Tracks under it");
        const names = [_][]const u8{ "Run straight under", "Flow around its box", "Flow around its ink" };
        // (What flows: the tracks' tiles and runs, unless tiles stay under
        // it below.)
        var choice: usize = @backingInt(wrap);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 4 })) {
            wrap = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Clearance, mm", if (clearance > 0) std.fmt.bufPrint(&buf, "{d}", .{clearance}) catch "" else "any", 5)) |list| if (list.len <= 1) {
        clearance = if (list.len == 1) list[0] else 0;
        changed = true;
    };
    if (changed) try app.act(.setArtWrap, .{ pi, index, wrap, clearance });
    {
        // Off, tracks lie under it (a mark printed over keys): their tiles
        // stay, and only runs on them wrap around it.
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 6 });
        defer row.deinit();
        app.propName("Tiles");
        var on = pa.wrap_tracks;
        if (app.tcheckbox(@src(), &on, "Move out from under it", .{ .id_extra = 6 })) try app.act(.setArtWrapsTracks, .{ pi, index, on });
    }
    try shapeProperties(pi, index);
}

/// Line art's shape: what it was drawn as, a rounded rectangle's corner
/// radius, whether it is a cutout.
fn shapeProperties(pi: usize, index: usize) !void {
    const saved_group = app.pushGroup("art.shape");
    defer app.popGroup(saved_group);
    const pa = doc.state.model.panels.items[pi].art.items[index];
    app.propText("Shape", "{s}", .{pa.prim.label()}, 10);
    switch (pa.prim) {
        .rounded => |r| {
            var buf: [32]u8 = undefined;
            if (app.sizesProp("Corner radius, mm", std.fmt.bufPrint(&buf, "{d}", .{r.r}) catch "", 11)) |list| if (list.len == 1) {
                app.act(.setArtCorner, .{ pi, index, list[0] }) catch {
                    app.tell("That radius could not be used. ");
                };
            };
        },
        .circle => |d| app.propText("Diameter", "{d:.2} mm", .{d}, 11),
        else => {},
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 12 });
        defer row.deinit();
        app.propName("Cutout");
        var on = pa.cutout;
        if (app.tcheckbox(@src(), &on, "Cut through the panel", .{ .id_extra = 12 })) try app.act(.setArtCutout, .{ pi, index, on });
    }
}
