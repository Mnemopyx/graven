const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const desktop = @import("../desktop.zig");
const ghost_pane = @import("../ghost.zig");
const settings_file = @import("../settings.zig");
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
const app = @import("../main.zig");
const curves = @import("../curves.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const screen_profile = @import("../screen_profile.zig");
const canvas_theme = @import("theme.zig");
const chrome = @import("../chrome.zig");
const construction_style = @import("construction.zig");
const spark = @import("../cursor.zig");
const layouts = @import("../layouts.zig");
const docviews = @import("graven_ui").views;
const section3d = @import("../section3d.zig");
const ao3d = @import("../ao.zig");
const keymap = @import("../keymap.zig");
const digraphs = @import("../digraphs.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const bg_grid = @import("../grid.zig");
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
const sketch_constrain = @import("../sketch/constrain.zig");
const sketch_select = @import("../sketch/select.zig");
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

/// Space is held: a drag pans.
pub var space_pan = false;

// View navigation -------------------------------------------------------------
//
// Scrolling, pinching, and Z held for a zoom drag, the same on the canvas,
// in a sketch and in panel editing. Scrolling pans or zooms (View ›
// Scrolling): automatically, a trackpad's smooth scrolling pans and a
// mouse wheel's notches zoom (DVUI's guess from the scroll amounts, made
// at each scroll); Ctrl (or Cmd) and scrolling always zooms; with a wheel,
// Shift and scrolling pans across. A pinch zooms. Held keys stand in for
// mouse buttons a trackpad makes awkward: Space and a drag pans (Shift:
// along one axis), Z and a drag zooms; Z tapped zooms in a step at the
// pointer, Shift+Z out.

pub const ScrollMode = enum { auto, zoom, pan };

pub var scroll_mode: ScrollMode = .auto;

/// Z held: zooming out when tapped, and whether a drag has used it.
pub var zoom_hold: ?struct { out: bool = false, used: bool = false, since: i128 = 0 } = null;

/// A Z-drag: where it zooms about.
pub var zoom_drag: ?dvui.Point.Physical = null;

/// A Shift+Space pan's axis, once the drag has chosen it.
pub var pan_axis: ?enum { x, y } = null;

fn scrollPans() bool {
    return switch (scroll_mode) {
        .pan => true,
        .zoom => false,
        .auto => dvui.currentWindow().mouse_type == .trackpad,
    };
}

/// The nearest a view goes at a place (`x`, `y`, mm), pixels a millimetre:
/// where neighbouring f64 values there come a tenth of a pixel apart. An
/// f64's mantissa is what there is to look at, so nearer than that shows
/// nothing more. It is the place that decides, not one number: 4.5e12 px/mm
/// within 100 mm of the origin (nothing nearer it is held to better, being
/// worked out from places round it), 1e4 px/mm half a world away.
pub fn nearest(x: f64, y: f64) f64 {
    return curves.px / (@max(100, @abs(x), @abs(y)) * std.math.floatEps(f64));
}

/// The farthest: a pixel is a hundred kilometres, the Earth a finger's width.
const farthest = 1e-8;

/// `by`, or as much of it as keeps a view of `ppm` on (`x`, `y`) within those.
pub fn heldZoom(x: f64, y: f64, ppm: f64, by: f64) f64 {
    if (!(by > 0) or !std.math.isFinite(by) or !(ppm > 0)) return 1;
    return std.math.clamp(ppm * by, @min(farthest, ppm), @max(nearest(x, y), farthest)) / ppm;
}

/// A view moved to where f64 is coarser than its zoom shows: eased out
/// about its middle to the nearest it goes there. The limit falls evenly
/// with the distance, so moving along does it little by little.
pub fn hold(v: *app.View) void {
    v.ppm = @min(v.ppm, nearest(v.cx, v.cy));
}

/// Zooms by `by` keeping point `p` (device pixels in `area`) where it is.
pub fn zoomAbout(area: dvui.Rect.Physical, p: dvui.Point.Physical, by: f64) void {
    const z = heldZoom(doc.state.view.cx, doc.state.view.cy, doc.state.view.ppm, by);
    const at = doc.state.view.toMm(area, p);
    doc.state.view.ppm *= z;
    doc.state.view.fit = null;
    doc.state.view.cx = at.x - (at.x - doc.state.view.cx) / z;
    doc.state.view.cy = at.y - (at.y - doc.state.view.cy) / z;
}

/// Whether event `e` was scrolling, a pinch or a Z-drag, done.
pub fn viewNavEvent(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical) bool {
    if (e.evt != .mouse) return false;
    const me = e.evt.mouse;
    const ppm = doc.state.view.ppm;
    if (!(ppm > 0)) return false;
    switch (me.action) {
        .wheel_y => |dy| {
            if (!dvui.eventMatchSimple(e, box.data())) return false;
            e.handle(@src(), box.data());
            if (flow_view.galleyShown()) {
                // A flow's workspace scrolls up and down only.
                doc.state.view.cy += dy / ppm;
                doc.state.view.fit = null;
            } else if (canvas_select.primaryMod(me.mod) or (!scrollPans() and !me.mod.shift())) {
                zoomAbout(area, me.p, @exp(@log(1.003) * @as(f64, dy)));
            } else if (!scrollPans()) {
                // A wheel with Shift: across.
                doc.state.view.cx -= dy / ppm;
                doc.state.view.fit = null;
            } else {
                doc.state.view.cy += dy / ppm;
                doc.state.view.fit = null;
            }
        },
        .wheel_x => |dx| {
            if (!dvui.eventMatchSimple(e, box.data())) return false;
            e.handle(@src(), box.data());
            if (flow_view.galleyShown()) return true;
            doc.state.view.cx -= dx / ppm;
            doc.state.view.fit = null;
        },
        .pinch_begin, .pinch_end => {
            if (!dvui.eventMatchSimple(e, box.data())) return false;
            e.handle(@src(), box.data());
        },
        .pinch_update => |scale| {
            if (!dvui.eventMatchSimple(e, box.data())) return false;
            e.handle(@src(), box.data());
            zoomAbout(area, me.p, scale);
        },
        .press => {
            if (zoom_hold == null or !me.button.pointer() or !area.contains(me.p)) return false;
            e.handle(@src(), box.data());
            dvui.captureMouse(box.data(), e.num);
            zoom_drag = me.p;
            zoom_hold.?.used = true;
        },
        .motion => |d| {
            const anchor = zoom_drag orelse return false;
            e.handle(@src(), box.data());
            // Up zooms in: doubling every 120 px.
            zoomAbout(area, anchor, std.math.pow(f64, 2, -d.y / (120 * dvui.windowNaturalScale())));
        },
        .release => {
            if (zoom_drag == null) return false;
            e.handle(@src(), box.data());
            zoom_drag = null;
            dvui.captureMouse(null, e.num);
        },
        else => return false,
    }
    redraw.ask();
    return true;
}
