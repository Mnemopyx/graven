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
const canvas_levels = @import("levels.zig");
const app = @import("../main.zig");
const canvas_layers = @import("layers.zig");

// Snapping to the grid ------------------------------------------------------
//
// A drag puts what it moves on the grid: the engaged point (or a resize
// handle's edges, a moved selection's or panel's origin, a new panel's,
// track's or line art's corners) goes to the nearest line of the finest
// units the grid shows at the zoom (the nudge's minor unit), so the step
// follows the zoom and the document's units (inches by ruler fractions).
// Guides mark the lines it is on while it is dragged. Alt held flips it
// (snapping while it is held if off, free if on; the owner, 2026-12-01); View › Snap to grid (%) turns it
// on (off by default); no grid shown, no snapping.

/// Whether drags snap to the grid. Off until turned on: drawing starts
/// freeform (Mnemopyx 2026-12-23).
pub var snap_grid: bool = false;

pub fn toggleSnapGrid() void {
    snap_grid = !snap_grid;
    app.tell(if (snap_grid) "Drags and drawing snap to the grid (hold Alt for free). " else "Drags and drawing no longer snap to the grid (hold Alt to snap). ");
}

/// Whether drags snap to other objects' edges and centres, to
/// construction lines and their crossings (smart guides).
pub var snap_objects: bool = true;

/// Select boundaries (a persistent mode, toggled by its button or B, kept
/// in the settings): with the select tool, the boundary nearest the
/// pointer is highlighted and a click selects its container, never its
/// content; the selection's drag points are haloed.
pub var boundary_mode = false;

/// What the drag in hand snapped to (canvas mm), for its guides; cleared
/// when the drag ends.
pub var snap_guide: geom.snap.Result = .{};

/// Whether drags and drawing snap to the grid now: as its button is set,
/// the other way while Alt is held (the owner, 2026-12-01: a modifier
/// held flips it for the moment, during drawing and moves alike).
pub fn snapGridOn() bool {
    return snap_grid != altHeld();
}

/// The same for snapping to objects.
pub fn snapObjectsOn() bool {
    return snap_objects != altHeld();
}

pub fn altHeld() bool {
    if (dvui.backend.kind != .sdl3) return false;
    const c = dvui.backend.c;
    return (c.SDL_GetModState() & c.SDL_KMOD_ALT) != 0;
}

/// The grid step drags snap to now (canvas mm), or null when they do not.
pub fn snapStep() ?f64 {
    if (!snapGridOn() or !canvas_layers.ViewLayer.grid.shown() or !(doc.state.view.ppm > 0)) return null;
    const st = canvas_events.nudgeStep(false);
    return if (st > 0 and std.math.isFinite(st)) st else null;
}

/// How near a target pulls (canvas mm): 8 px at the zoom.
pub fn snapTol() f64 {
    return if (doc.state.view.ppm > 0) 8 / doc.state.view.ppm else 0;
}

/// The snapper for this frame, built once a frame for what is moving.
var snap_cache: struct { frame: i128 = -1, key: layout.model.ObjectId = .none, s: geom.snap.Snapper = .{} } = .{};

/// Whether `id` is one of `moving`, or inside one of them (it moves with
/// it, so is no target).
fn movesWith(id: layout.model.ObjectId, moving: []const layout.model.ObjectId) bool {
    var at = id;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        for (moving) |mv| if (mv == at) return true;
        const parent = constrain.parentOf(&doc.state.model, at) orelse return false;
        switch (parent) {
            .space => return false,
            .panel => |pi| at = doc.state.model.panels.items[pi].id,
        }
    }
    return false;
}

/// What a drag of `moving` snaps to (the one shared snapper,
/// `geom.snap`): in the shown space, every other container's edges and
/// centre lines, the frame's boundary, the construction lines shown and
/// their crossings; the grid's step where nothing is near. Alt held: each the other way.
pub fn dragSnapper(moving: []const layout.model.ObjectId) *const geom.snap.Snapper {
    const now_frame = dvui.frameTimeNS();
    const key: layout.model.ObjectId = if (moving.len > 0) moving[0] else .none;
    if (snap_cache.frame == now_frame and snap_cache.key == key) return &snap_cache.s;
    const a = dvui.currentWindow().arena();
    var s: geom.snap.Snapper = .{ .grid = snapStep() };
    if (snapObjectsOn() and doc.state.view.ppm > 0) {
        for (canvas_select.constrainables(a)) |id| {
            if (canvas_pointer.isControlPoint(id) or movesWith(id, moving)) continue;
            const b = canvas_select.containerBox(id) orelse continue;
            s.addBox(a, b) catch {};
        }
        if (doc.shown_space < doc.state.model.spaces.items.len) {
            const sp = doc.state.model.spaces.items[doc.shown_space].*;
            if (sp.bound) |b| s.addBox(a, b) catch {};
            if (canvas_layers.ViewLayer.guides.shown()) for (sp.guides.items) |g| s.addLine(a, doc.state.model.placeOf(g.id), g.dir()) catch {};
            s.addCrossings(a) catch {};
        }
    }
    snap_cache = .{ .frame = now_frame, .key = key, .s = s };
    return &snap_cache.s;
}

/// Point `p` (canvas mm) snapped along the axes given, nothing moving
/// with it but `moving`: onto line crossings, other objects' edges and
/// centres, construction lines, else the grid.
pub fn snapPointOf(p: geom.Point, along_x: bool, along_y: bool, moving: []const layout.model.ObjectId) geom.Point {
    const r = dragSnapper(moving).point(p, along_x, along_y, snapTol());
    snap_guide = r;
    return .{ .x = p.x + r.dx, .y = p.y + r.dy };
}

fn snapPoint(p: geom.Point, along_x: bool, along_y: bool) geom.Point {
    return snapPointOf(p, along_x, along_y, &.{});
}

/// A box (canvas mm) moved by (dx, dy), snapped: the shift it takes. Where
/// nothing is near, its corner (x0, y0 feature `gx`, `gy`) goes to the
/// grid.
pub fn snapMove(b: geom.Box, dx: f64, dy: f64, gx: usize, gy: usize, moving: []const layout.model.ObjectId) geom.Point {
    const r = dragSnapper(moving).moveBox(b, dx, dy, gx, gy, snapTol());
    snap_guide = r;
    return .{ .x = r.dx, .y = r.dy };
}

/// One edge (canvas mm) along an axis, snapped: where it goes. The guide
/// for that axis set.
pub fn snapEdge(v: f64, vertical: bool, span: [2]f64, moving: []const layout.model.ObjectId) f64 {
    const h = dragSnapper(moving).axisOrGrid(vertical, &.{v}, 0, span, snapTol()) orelse return v;
    if (vertical) snap_guide.y = h.guide else snap_guide.x = h.guide;
    return v + h.shift;
}

/// A point drawn on the canvas (a new panel's corner): snapped.
pub fn snap(p: geom.Point) geom.Point {
    return snapPoint(p, true, true);
}

/// The guides of the drag in hand: to another object, a line from it to
/// what is dragged, through the edges or centres that meet; to a
/// construction line, along it; to a crossing or a point, a ring; to the
/// grid, a line across the canvas.
pub fn drawSnapGuides(area: dvui.Rect.Physical) void {
    const dragging = doc.engage_drag != null or doc.resize_drag != null or (doc.sel_press != null and doc.sel_press.?.moved) or doc.state.moving != null or (doc.state.drag != null and !canvas_levels.band_drag) or (doc.sk_drag != null and doc.sk_drag.?.moved) or (sketch_drag.sk_pull != null and sketch_drag.sk_pull.?.moved) or (sketch_drag.sk_seg_drag != null and sketch_drag.sk_seg_drag.?.moved) or (sketch_drag.sk_path_drag != null and sketch_drag.sk_path_drag.?.moved);
    if (!dragging) {
        snap_guide = .{};
        return;
    }
    // Drawing assists: in the construction style, the grid's a little
    // fainter than a snap to another object's.
    const t = dvui.windowNaturalScale();
    const grid_ink = app.colors.construction.opacity(0.6);
    const ink = app.colors.construction;
    const Draw = struct {
        fn guide(ar: dvui.Rect.Physical, g: geom.snap.Target, vertical: bool, th: f32, gi: dvui.Color, oi: dvui.Color) void {
            const full = !std.math.isFinite(g.lo);
            const a0: geom.Point = if (vertical) .{ .x = g.lo, .y = g.at } else .{ .x = g.at, .y = g.lo };
            const a1: geom.Point = if (vertical) .{ .x = g.hi, .y = g.at } else .{ .x = g.at, .y = g.hi };
            if (full) {
                const q = doc.state.view.toPx(ar, .{ .x = g.at, .y = g.at });
                const pts: [2]dvui.Point.Physical = if (vertical) .{ .{ .x = ar.x, .y = q.y }, .{ .x = ar.x + ar.w, .y = q.y } } else .{ .{ .x = q.x, .y = ar.y }, .{ .x = q.x, .y = ar.y + ar.h } };
                construction_style.line(&pts, if (g.kind == .grid) gi else oi, th);
                return;
            }
            const p0 = doc.state.view.toPx(ar, a0);
            const p1 = doc.state.view.toPx(ar, a1);
            construction_style.line(&.{ p0, p1 }, oi, th);
            // Its ends marked, the points it lines up.
            for ([_]dvui.Point.Physical{ p0, p1 }) |c| construction_style.point(c, oi, 3.5);
        }
    };
    if (snap_guide.x) |g| Draw.guide(area, g, false, t, grid_ink, ink);
    if (snap_guide.y) |g| Draw.guide(area, g, true, t, grid_ink, ink);
    switch (snap_guide.extra) {
        .none => {},
        .line => |l| {
            const g: layout.model.Guide = .{ .angle = layout.model.measure.deg(std.math.atan2(l.dir.y, l.dir.x) * 180 / std.math.pi) };
            if (g.clip(l.at, canvas_tracks.guideClipBox(area, doc.shown_space))) |seg| construction_style.line(&.{ doc.state.view.toPx(area, seg[0]), doc.state.view.toPx(area, seg[1]) }, ink, 1.5 * t);
        },
        .point => |p| construction_style.point(doc.state.view.toPx(area, p), ink, 5),
    }
}

pub fn dragBox(a: geom.Point, b: geom.Point) geom.Box {
    return .{ .x0 = @min(a.x, b.x), .y0 = @min(a.y, b.y), .x1 = @max(a.x, b.x), .y1 = @max(a.y, b.y) };
}
