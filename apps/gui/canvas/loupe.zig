const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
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
const canvas_view = @import("view.zig");
const canvas_groups = @import("groups.zig");
const canvas_snap = @import("snap.zig");
const canvas_navigate = @import("navigate.zig");
const app = @import("../main.zig");
const canvas_colours = @import("colours.zig");
const canvas_panel_edit = @import("panel_edit.zig");

/// The loupe turned on by a tap of Z.
pub var loupe_on = false;

/// Its magnification: 3 to start; the wheel over it changes it (1.5 to 12).
var loupe_scale: f64 = 3;

/// The loupe's centre while it shows (device pixels), and where the
/// system pointer really is. Inside the loupe the canvas pointer is the
/// real one brought towards the centre by the magnification, so the hand
/// moves it at 1/scale of its speed and what is under the reticle in the
/// loupe moves with the hand; at the loupe's edge the hand pushes the
/// loupe along at full speed, as screen magnifiers follow the pointer.
pub var loupe_anchor: ?dvui.Point.Physical = null;

pub var loupe_real: dvui.Point.Physical = .{};

/// How far inside the loupe's edge the pointer pushes it, natural pixels.
const loupe_edge: f32 = 28;

/// How long Z is held before it shows the loupe only while held.
pub const loupe_hold_ns: i128 = 300 * std.time.ns_per_ms;

/// The loupe's side, in natural pixels.
const loupe_side: f32 = 280;

/// Whether the loupe shows now: turned on, or Z held past a tap and not
/// zooming the view by a drag.
fn loupeShown() bool {
    if (loupe_on) return canvas_navigate.zoom_drag == null;
    const zh = canvas_navigate.zoom_hold orelse return false;
    if (zh.out or zh.used) return false;
    return dvui.frameTimeNS() - zh.since >= loupe_hold_ns;
}

/// The canvas point the loupe's pointer stands for: `q` drawn towards the
/// loupe's centre by its magnification.
fn loupeMap(a: dvui.Point.Physical, q: dvui.Point.Physical) dvui.Point.Physical {
    const k: f32 = @floatCast(1 / loupe_scale);
    return .{ .x = a.x + (q.x - a.x) * k, .y = a.y + (q.y - a.y) * k };
}

/// The loupe's pointer, before the canvas sees this frame's events: the
/// loupe's centre follows the real pointer at its edge, and every mouse
/// event (and the window's pointer) is brought to the canvas point it
/// stands for, so all tools, picks and snaps act at the loupe's gain
/// with nothing of their own. The wheel over the loupe changes its
/// magnification. When the loupe goes, the system pointer is put where
/// the canvas pointer was (where the system allows it).
pub fn loupePointer(box: *dvui.BoxWidget, area: dvui.Rect.Physical) void {
    const cw = dvui.currentWindow();
    if (!loupeShown()) {
        if (loupe_anchor) |a| {
            loupe_anchor = null;
            const to = loupeMap(a, loupe_real);
            cw.mouse_pt = to;
            if (canvas_navigate.zoom_drag == null) _ = warpPointerToPx(to);
        }
        return;
    }
    const ns = dvui.windowNaturalScale();
    const inner = (loupe_side / 2 - loupe_edge) * ns;
    if (loupe_anchor == null) {
        loupe_real = cw.mouse_pt;
        loupe_anchor = if (area.contains(cw.mouse_pt)) cw.mouse_pt else area.center();
    }
    for (dvui.events()) |*e| {
        if (e.evt != .mouse or e.handled) continue;
        const me = &e.evt.mouse;
        switch (me.action) {
            .wheel_y => |dy| if (area.contains(me.p)) {
                e.handle(@src(), box.data());
                loupe_scale = std.math.clamp(loupe_scale * @exp(@log(1.003) * @as(f64, dy)), 1.5, 12);
                continue;
            },
            else => {},
        }
        const before = loupeMap(loupe_anchor.?, loupe_real);
        if (me.action == .motion or me.action == .position or me.action == .press or me.action == .release) {
            loupe_real = me.p;
        }
        // The edge pushes the loupe along.
        const a = &loupe_anchor.?;
        a.x = std.math.clamp(a.x, loupe_real.x - inner, loupe_real.x + inner);
        a.y = std.math.clamp(a.y, loupe_real.y - inner, loupe_real.y + inner);
        const to = loupeMap(a.*, loupe_real);
        me.p = to;
        if (me.action == .motion) me.action = .{ .motion = .{ .x = to.x - before.x, .y = to.y - before.y } };
    }
    cw.mouse_pt = loupeMap(loupe_anchor.?, loupe_real);
}

/// Whether the system lets the pointer be put somewhere.
pub fn canWarp() bool {
    if (dvui.backend.kind != .sdl3) return false;
    const drv = dvui.backend.c.SDL_GetCurrentVideoDriver() orelse return false;
    return !std.mem.eql(u8, std.mem.span(drv), "wayland");
}

/// Puts the system pointer at `q` (device pixels) where the system allows
/// it (X11, Windows, macOS; not Wayland). Whether it did.
pub fn warpPointerToPx(q: dvui.Point.Physical) bool {
    if (dvui.backend.kind != .sdl3) return false;
    if (!canWarp()) return false;
    const c = dvui.backend.c;
    // Window coordinates per pixel as SDL has them (not DVUI's natural
    // scale, which X11's scaling factor sets without changing them).
    const win = dvui.currentWindow().backend.impl.window;
    var w: c_int = 0;
    var h: c_int = 0;
    var pw: c_int = 0;
    var ph: c_int = 0;
    if (!c.SDL_GetWindowSize(win, &w, &h) or !c.SDL_GetWindowSizeInPixels(win, &pw, &ph) or w <= 0 or pw <= 0) return false;
    const k = @as(f32, @floatFromInt(w)) / @as(f32, @floatFromInt(pw));
    c.SDL_WarpMouseInWindow(win, q.x * k, q.y * k);
    return true;
}

/// The loupe about the pointer: the document drawn again at three times
/// the view's scale, the point under the pointer staying under it, in a
/// square clipped to the canvas, with what the mode draws over it.
pub fn drawLoupe(area: dvui.Rect.Physical) void {
    // While Z is held short of a hold, ask for the frame that shows it.
    if (canvas_navigate.zoom_hold) |zh| if (!zh.used and !zh.out and dvui.frameTimeNS() - zh.since < loupe_hold_ns) redraw.ask();
    if (!loupeShown()) return;
    // Centred on its anchor; the reticle where the hand really is.
    const p = loupe_anchor orelse return;
    const ns = dvui.windowNaturalScale();
    const half = loupe_side / 2 * ns;
    const r: dvui.Rect.Physical = .{ .x = p.x - half, .y = p.y - half, .w = 2 * half, .h = 2 * half };
    // A soft shadow and a frame, drawn first, in the canvas's clip.
    r.outsetAll(3 * ns).offsetPoint(.{ .x = 2 * ns, .y = 3 * ns }).fill(.all(6 * ns), .{ .color = .{ .color = dvui.Color.black.opacity(0.18) } });
    const saved = doc.state.view;
    defer doc.state.view = saved;
    canvas_navigate.zoomAbout(area, p, loupe_scale);
    {
        const prev = dvui.clip(r);
        defer dvui.clipSet(prev);
        area.fill(.square, .{ .color = .{ .color = app.colors.desk } });
        canvas_view.drawDocument(area, true);
        if (doc.sketch_edit != null) {
            sketch_draw.drawSketchMode(area);
            canvas_snap.drawSnapGuides(area);
        } else if (doc.panel_edit != null) {
            canvas_panel_edit.drawPanelEdit(area);
        } else {
            canvas_groups.drawPicked(area);
            canvas_pointer.drawSelection(area);
            canvas_dims.drawConstraintMarks(area);
            canvas_tracks.drawHover(area);
        }
    }
    r.stroke(.all(4 * ns), .{ .thickness = 1.5 * ns, .color = .{ .color = canvas_colours.now.pointer.opacity(0.55) } });
    // The pointer, over the loupe, where the hand is: the main pass's
    // was covered.
    if (canvas_pointer.drawnPointerWanted()) canvas_pointer.pickRing(loupe_real);
}
