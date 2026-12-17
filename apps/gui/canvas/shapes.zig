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
const canvas_events = @import("events.zig");
const app = @import("../main.zig");
const canvas_layers = @import("layers.zig");

/// Makes a shape from a finished drag (the owner, 2026-12-02): the kind
/// chosen filling the box (a circle and a polygon in its shorter side), a
/// container straight on the canvas or frame shown, or on the panel
/// chosen; it is made the context.
pub fn addShapeFromDrag(b: geom.Box) void {
    defer doc.state.tool = .select;
    if (!(b.width() >= 1 and b.height() >= 1)) return;
    const on: layout.model.ObjectId = switch (doc.state.context) {
        .panel => |pi| doc.state.model.panels.items[pi].id,
        else => .none,
    };
    const space = switch (doc.state.context) {
        .panel => |pi| doc.state.model.spaceOf(pi),
        else => doc.shown_space,
    };
    const kind: layout.model.Model.ShapeKind = switch (app.shape_kind) {
        .rect => .rect,
        .rounded => .round_rect,
        .circle => .circle,
        .ellipse => .ellipse,
        .polygon => .polygon,
    };
    const pi = app.act(.addShape, .{ space, on, kind, b, app.shape_sides }) catch {
        app.tell("The shape was not made. ");
        return;
    };
    if (doc.state.model.spaces.items.len > 0) doc.hist.join(&doc.state.model, .setPanelLayer, .{ pi, canvas_layers.newObjectLayer() }) catch {};
    doc.state.context = .{ .panel = pi };
}

/// Adds primitive `prim` as line art on panel `pi`, its box's corner at
/// worksheet point `at`, and makes it the context. Drawn as an outline:
/// these are paths to cut or to make panels from.
fn addPrimitive(pi: usize, prim: layout.art.Primitive, at: geom.Point) void {
    const o = doc.state.model.posOf(doc.state.model.panels.items[pi]);
    var name_buf: [48]u8 = undefined;
    var ib: [48]u8 = undefined;
    const name = doc.state.model.freshName(&name_buf, .{ .panel = pi }, layout.names.identifier(&ib, prim.label(), "Shape"));
    const shapes = layout.art.primitive(dvui.currentWindow().arena(), name, prim, .{
        .edge = .{ .r = 0x2b, .g = 0x2b, .b = 0x2b },
        .edge_width = 0.25,
    }) catch return;
    // An outline lies over what is drawn inside it; a cutout keeps it away.
    const ai = app.act(.addArt, .{ pi, .{ .name = name, .at = .{ .x = at.x - o.x, .y = at.y - o.y }, .shapes = shapes, .prim = prim, .wrap = .none } }) catch return;
    doc.state.context = .{ .art = .{ .panel = pi, .index = ai } };
}

/// A click while drawing a polygon: a new corner, or, on the first
/// corner again, the polygon closed.
fn polygonClick(pi: usize, at: geom.Point) void {
    if (doc.polygon_pts.items.len > 0 and doc.polygon_panel != pi) doc.polygon_pts.clearRetainingCapacity();
    doc.polygon_panel = pi;
    if (doc.polygon_pts.items.len >= 3) {
        const first = doc.polygon_pts.items[0];
        const near = 6 / doc.state.view.ppm;
        if (@abs(at.x - first.x) <= near and @abs(at.y - first.y) <= near) {
            finishPolygon();
            return;
        }
    }
    doc.polygon_pts.append(doc.state.gpa, at) catch {};
}

/// Closes the polygon being drawn (three corners at least) as line art.
pub fn finishPolygon() void {
    defer doc.polygon_pts.clearRetainingCapacity();
    if (doc.polygon_pts.items.len < 3) {
        app.tell("A polygon needs three corners at least. ");
        return;
    }
    var box: geom.Box = .empty;
    for (doc.polygon_pts.items) |q| box = box.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
    const pts = dvui.currentWindow().arena().alloc(geom.Point, doc.polygon_pts.items.len) catch return;
    for (doc.polygon_pts.items, pts) |q, *r| r.* = .{ .x = q.x - box.x0, .y = q.y - box.y0 };
    doc.state.tool = .select;
    addPrimitive(doc.polygon_panel, .{ .polygon = pts }, .{ .x = box.x0, .y = box.y0 });
}

/// The polygon being drawn: its corners joined, and on to the pointer.
pub fn drawPolygonDraft(area: dvui.Rect.Physical) void {
    if (doc.state.tool != .add_art or app.shape_kind != .polygon or doc.polygon_pts.items.len == 0) return;
    const px = dvui.windowNaturalScale();
    const focus = app.colors.select;
    const n = doc.polygon_pts.items.len + @as(usize, if (doc.state.mouse != null) 1 else 0);
    const pts = dvui.currentWindow().arena().alloc(dvui.Point.Physical, n) catch return;
    for (doc.polygon_pts.items, 0..) |q, i| pts[i] = doc.state.view.toPx(area, q);
    if (doc.state.mouse) |m| pts[n - 1] = doc.state.view.toPx(area, m);
    if (pts.len >= 2) dvui.Path.stroke(.{ .points = pts }, .{ .thickness = 1.5 * px, .color = .{ .color = focus } });
    for (doc.polygon_pts.items) |q| {
        const c = doc.state.view.toPx(area, q);
        const r: dvui.Rect.Physical = .{ .x = c.x - 3 * px, .y = c.y - 3 * px, .w = 6 * px, .h = 6 * px };
        r.fill(.square, .{ .color = .{ .color = focus } });
    }
}

/// Moves the selected line art 1 mm the way an arrow points.
pub fn moveArtKey(code: dvui.enums.Key) bool {
    const l = switch (doc.state.context) {
        .art => |l| l,
        else => return false,
    };
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = canvas_events.nudge_mm },
        .down => .{ .x = 0, .y = -canvas_events.nudge_mm },
        .left => .{ .x = -canvas_events.nudge_mm, .y = 0 },
        .right => .{ .x = canvas_events.nudge_mm, .y = 0 },
        else => return false,
    };
    const at = doc.state.model.panels.items[l.panel].art.items[l.index].at;
    app.actM(app.mergeKey(.{ "moveArtKey", doc.state.context }), .moveArt, .{ l.panel, l.index, .{ .x = at.x + d.x, .y = at.y + d.y } }) catch return false;
    return true;
}
