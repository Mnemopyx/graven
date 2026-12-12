const std = @import("std");
const title_bar = @import("../title_bar.zig");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const guides = @import("../guide.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const sheet_view = @import("../sheet/root.zig");
const manufacture_view = @import("../manufacture_view.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const canvas_dims = @import("dims.zig");
const canvas_select = @import("select.zig");
const app = @import("../main.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_draw = @import("../sketch/draw.zig");
const sketch_pick = @import("../sketch/pick.zig");
const builtin = @import("builtin");
const platform = @import("graven_platform");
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
const digraphs = @import("../digraphs.zig");
const bg_grid = @import("../grid.zig");
const reflow = @import("../reflow.zig");
const glyphs = @import("../glyphs.zig");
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
const eq_edit = @import("../eq_edit.zig");
const browser_pane = @import("../browser_pane.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const canvas_pointer = @import("pointer.zig");
const sketch_session = @import("../sketch/session.zig");
const sketch_ribbon = @import("../sketch/ribbon.zig");
const sketch_tools = @import("../sketch/tools.zig");
const part_design = @import("../view3d/part_design.zig");
const refs3d = @import("../refs3d.zig");
const figure_props = @import("../figure_props.zig");
const tile_sketch = @import("../tile_sketch.zig");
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
const Model = layout.Model;
const TileId = layout.TileId;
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
const canvas_panels = @import("panels.zig");
const canvas_transform = @import("transform.zig");
const canvas_paint = @import("paint.zig");
const canvas_layers = @import("layers.zig");
const canvas_insets = @import("insets.zig");
const canvas_events = @import("events.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_grids = @import("grids.zig");

// Rulers ---------------------------------------------------------------------
//
// A reading aid, not a source of guides (Graven places things by
// constraints; the owner, 2026-12-04): two rulers drawn over the view,
// translucent, a fixed distance from the pointer, above it and to its
// left, each across the whole view so distances can be gauged anywhere in
// it. Across, each keeps inside the view's central area (`centralArea`,
// the one a reveal uses): when the pointer nears an edge, a ruler goes to
// the same distance on the pointer's other side. Ticks in the document's
// units, finer as the view zooms in; the pointer marked on each with its
// coordinate. Off by default. View › Rulers, the ribbon's
// key, ; or Ctrl+R (`view.rulers`: shown, hidden or toggled).

/// Whether the rulers are shown (a preference, `view.rulers`).
pub var show_rulers: bool = false;

/// `view.rulers`: `arg` 1 shows them, 0 hides them, -1 toggles.
pub fn setRulers(arg: i32) void {
    show_rulers = if (arg < 0) !show_rulers else arg != 0;
    app.tell(if (show_rulers) "Rulers shown beside the pointer (; hides them). " else "Rulers hidden (; shows them). ");
    dvui.refresh(null, @src(), null);
}

/// A worksheet point as the rulers count it: on a canvas, as it is; on a
/// worksheet, from its ruler origin (its own inverse).
fn rulerCount(p: geom.Point) geom.Point {
    return if (app.openCanvas()) p else doc.state.model.sheet.toRuler(p);
}

/// The rulers over canvas `area`, by the pointer, kept inside `central`.
pub fn drawRulers(area: dvui.Rect.Physical, central: dvui.Rect.Physical) void {
    const m = doc.state.mouse orelse return;
    if (!(doc.state.view.ppm > 0) or central.w <= 0 or central.h <= 0) return;
    const ns = dvui.windowNaturalScale();
    const p = doc.state.view.toPx(area, m);
    if (!area.contains(p)) return;
    const depth: f32 = app.ruler_size * ns;
    const gap: f32 = canvas_grids.ruler_gap * ns;
    const prev = dvui.clip(area);
    defer dvui.clipSet(prev);

    var buf: [12]Tick = undefined;
    const list = ticks(&buf);
    if (list.len == 0) return;

    // Across: before the pointer (above, left) where that is inside the
    // central area, else after it; along: the whole view.
    const across = struct {
        fn place(at: f32, lo: f32, hi: f32, d: f32, g: f32) struct { pos: f32, before: bool } {
            if (at - g - d >= lo) return .{ .pos = at - g - d, .before = true };
            if (at + g + d <= hi) return .{ .pos = at + g, .before = false };
            return .{ .pos = std.math.clamp(at - g - d, lo, @max(lo, hi - d)), .before = true };
        }
    };
    const hy = across.place(p.y, central.y, central.y + central.h, depth, gap);
    const vx = across.place(p.x, central.x, central.x + central.w, depth, gap);
    rulerBar(area, list, true, .{ .x = area.x, .y = hy.pos, .w = area.w, .h = depth }, !hy.before, p);
    rulerBar(area, list, false, .{ .x = vx.pos, .y = area.y, .w = depth, .h = area.h }, !vx.before, p);
}

/// One ruler in `r`: its band, ticks and numbers, and the pointer `p`
/// marked. `near_start`: the pointer's side is the band's top (horizontal)
/// or left (vertical) edge, so its ticks grow from there.
fn rulerBar(area: dvui.Rect.Physical, list: []const Tick, horizontal: bool, r: dvui.Rect.Physical, near_start: bool, p: dvui.Point.Physical) void {
    const len = if (horizontal) r.w else r.h;
    if (len <= 1) return;
    const ns = dvui.windowNaturalScale();
    const depth = if (horizontal) r.h else r.w;

    // The band: translucent, its long edges lined.
    r.fill(.square, .{ .color = .{ .color = app.colors.ruler.opacity(0.78) } });
    {
        const line: dvui.ColorOrGradient = .{ .color = app.colors.edge.opacity(0.5) };
        const e: [2][2]dvui.Point.Physical = if (horizontal)
            .{ .{ .{ .x = r.x, .y = r.y }, .{ .x = r.x + r.w, .y = r.y } }, .{ .{ .x = r.x, .y = r.y + r.h }, .{ .x = r.x + r.w, .y = r.y + r.h } } }
        else
            .{ .{ .{ .x = r.x, .y = r.y }, .{ .x = r.x, .y = r.y + r.h } }, .{ .{ .x = r.x + r.w, .y = r.y }, .{ .x = r.x + r.w, .y = r.y + r.h } } };
        for (e) |pts| dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = ns, .color = line });
    }

    // Where the band starts and ends, as the rulers count.
    const m0 = doc.state.view.toMm(area, .{ .x = r.x, .y = r.y + r.h });
    const m1 = doc.state.view.toMm(area, .{ .x = r.x + r.w, .y = r.y });
    const c0 = rulerCount(m0);
    const c1 = rulerCount(m1);
    const lo = if (horizontal) @min(c0.x, c1.x) else @min(c0.y, c1.y);
    const hi = if (horizontal) @max(c0.x, c1.x) else @max(c0.y, c1.y);
    const font = dvui.Font.theme(.body).withSize(7);
    const rs: dvui.RectScale = .{ .r = area, .s = ns };
    const edge = if (horizontal) (if (near_start) r.y else r.y + r.h) else (if (near_start) r.x else r.x + r.w);
    const grow: f32 = if (near_start) 1 else -1;

    for (list, 0..) |t, li| {
        var i: f64 = @ceil(lo / t.step - 1e-9);
        tick: while (i * t.step <= hi + 1e-9) : (i += 1) {
            const v = i * t.step;
            // Drawn once, by the coarsest kind it is.
            for (list[0..li]) |coarser| {
                const q = v / coarser.step;
                if (@abs(q - @round(q)) < 1e-6) continue :tick;
            }
            const mm = rulerCount(.{ .x = v, .y = v });
            const at = if (horizontal) doc.state.view.toPx(area, .{ .x = mm.x, .y = 0 }).x else doc.state.view.toPx(area, .{ .x = 0, .y = mm.y }).y;
            const along = (at - (if (horizontal) r.x else r.y)) / len;
            if (along < 0 or along > 1) continue;
            const ink: dvui.ColorOrGradient = .{ .color = app.colors.ruler_ink };
            const tl = depth * t.len;
            const pts: [2]dvui.Point.Physical = if (horizontal)
                .{ .{ .x = at, .y = edge }, .{ .x = at, .y = edge + grow * tl } }
            else
                .{ .{ .x = edge, .y = at }, .{ .x = edge + grow * tl, .y = at } };
            dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = ns, .color = ink });
            if (!t.label) continue;

            var text_buf: [16]u8 = undefined;
            // @round(-0.0) prints as "-0".
            const rounded = @round(v * app.docUnits().perMm());
            const text = std.fmt.bufPrint(&text_buf, "{d}", .{if (rounded == 0) 0 else rounded}) catch continue;
            const size = font.textSize(text);
            const tw: f32 = size.w * ns;
            const th: f32 = size.h * ns;
            const tc = app.colors.ruler_ink;
            if (horizontal) {
                // On the band's far side from the pointer, after the tick.
                const y = if (near_start) r.y + r.h - th - ns else r.y + ns;
                dvui.renderText(.{ .font = font, .text = text, .rs = rs, .p = .{ .x = at + 2 * ns, .y = y }, .color = tc }) catch {};
            } else {
                // Rotated to read bottom to top, on the far side.
                const x = if (near_start) r.x + r.w - th - ns else r.x + ns;
                dvui.renderText(.{ .font = font, .text = text, .rs = rs, .p = .{ .x = x, .y = at - 2 * ns }, .color = tc, .rotation = -std.math.pi / 2.0 }) catch {};
                _ = tw;
            }
        }
    }

    // The pointer: a line across the band and its coordinate beside it.
    const at = if (horizontal) p.x else p.y;
    const along = (at - (if (horizontal) r.x else r.y)) / len;
    if (along < 0 or along > 1) return;
    const mark: dvui.ColorOrGradient = .{ .color = app.colors.select };
    const pts: [2]dvui.Point.Physical = if (horizontal)
        .{ .{ .x = at, .y = r.y }, .{ .x = at, .y = r.y + r.h } }
    else
        .{ .{ .x = r.x, .y = at }, .{ .x = r.x + r.w, .y = at } };
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = 1.5 * ns, .color = mark });
    const here = rulerCount(doc.state.view.toMm(area, p));
    const v = (if (horizontal) here.x else here.y) * app.docUnits().perMm();
    // One decimal finer than the finest tick shows.
    const finest = list[list.len - 1].step * app.docUnits().perMm();
    const places: usize = @intFromFloat(std.math.clamp(@ceil(-@log10(finest) + 1e-9) + 1, 0, 3));
    var vb: [24]u8 = undefined;
    const vr = if (@abs(v) < 0.5 * std.math.pow(f64, 10, -@as(f64, @floatFromInt(places)))) 0 else v;
    const text = std.fmt.bufPrint(&vb, "{d:.[1]}", .{ vr, places }) catch return;
    const size = font.textSize(text);
    const tw: f32 = size.w * ns + 6 * ns;
    const th: f32 = size.h * ns + 2 * ns;
    const pill: dvui.Rect.Physical = if (horizontal)
        .{ .x = std.math.clamp(at - tw / 2, r.x, r.x + r.w - tw), .y = if (near_start) r.y + r.h - th else r.y, .w = tw, .h = th }
    else
        .{ .x = if (near_start) r.x + r.w - th else r.x, .y = std.math.clamp(at + tw / 2, r.y + tw, r.y + r.h) - tw, .w = th, .h = tw };
    pill.fill(.all(3 * ns), .{ .color = .{ .color = app.colors.select } });
    const white = dvui.Color{ .r = 0xff, .g = 0xff, .b = 0xff };
    if (horizontal)
        dvui.renderText(.{ .font = font, .text = text, .rs = rs, .p = .{ .x = pill.x + 3 * ns, .y = pill.y + ns }, .color = white }) catch {}
    else
        dvui.renderText(.{ .font = font, .text = text, .rs = rs, .p = .{ .x = pill.x + ns, .y = pill.y + pill.h - 3 * ns }, .color = white, .rotation = -std.math.pi / 2.0 }) catch {};
}

/// One kind of ruler tick: every `step` mm, `len` of the ruler's depth
/// long, numbered or not.
pub const Tick = struct { step: f64, len: f32, label: bool };

/// The ticks for the worksheet's units at the current zoom. Metric: numbered
/// centimetres (thinned out to 2, 5, 10 cm … when crowded), then 5 mm and
/// 1 mm ticks where they fit. Imperial: numbered inches (thinned the same
/// way), then halves, quarters, eighths … to the finest that fits.
pub fn ticks(buf: []Tick) []Tick {
    const ns = dvui.windowNaturalScale();
    const ppm = doc.state.view.ppm;
    const min_tick = 4 * ns;
    const min_label = 44 * ns;
    var n: usize = 0;
    switch (app.docUnits()) {
        .mil => {
            // Labels at round numbers of mils, ticks at a half and a tenth.
            const mil = 0.0254;
            var label: f64 = 10;
            for ([_]f64{ 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 50000 }) |st| {
                label = st;
                if (st * mil * ppm >= min_label) break;
            }
            buf[n] = .{ .step = label * mil, .len = 0.7, .label = true };
            n += 1;
            for ([_]Tick{ .{ .step = label * mil / 2, .len = 0.45, .label = false }, .{ .step = label * mil / 10, .len = 0.25, .label = false } }) |t| {
                if (t.step * ppm >= min_tick and n < buf.len) {
                    buf[n] = t;
                    n += 1;
                }
            }
        },
        .mm => {
            var label: f64 = 10;
            for ([_]f64{ 10, 20, 50, 100, 200, 500, 1000, 2000 }) |st| {
                label = st;
                if (st * ppm >= min_label) break;
            }
            buf[n] = .{ .step = label, .len = 0.7, .label = true };
            n += 1;
            for ([_]Tick{ .{ .step = 10, .len = 0.5, .label = false }, .{ .step = 5, .len = 0.35, .label = false }, .{ .step = 1, .len = 0.2, .label = false } }) |t| {
                if (t.step < label and t.step * ppm >= min_tick and n < buf.len) {
                    buf[n] = t;
                    n += 1;
                }
            }
        },
        .inch => {
            var label: f64 = 1;
            for ([_]f64{ 1, 2, 5, 10, 20, 50, 100 }) |st| {
                label = st;
                if (st * 25.4 * ppm >= min_label) break;
            }
            buf[n] = .{ .step = label * 25.4, .len = 0.7, .label = true };
            n += 1;
            if (label > 1 and 25.4 * ppm >= min_tick) {
                buf[n] = .{ .step = 25.4, .len = 0.5, .label = false };
                n += 1;
            }
            var k: u6 = 1;
            while (n < buf.len) : (k += 1) {
                const step = 25.4 / @as(f64, @floatFromInt(@as(u64, 1) << k));
                if (step * ppm < min_tick) break;
                buf[n] = .{ .step = step, .len = @max(0.14, 0.45 - 0.07 * @as(f32, @floatFromInt(k))), .label = false };
                n += 1;
            }
        },
    }
    return buf[0..n];
}
