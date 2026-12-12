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

/// Whether the rulers are shown (a preference, `view.rulers`).
pub var show_rulers: bool = false;

/// `view.rulers`: `arg` 1 shows them, 0 hides them, -1 toggles.
pub fn setRulers(arg: i32) void {
    show_rulers = if (arg < 0) !show_rulers else arg != 0;
    app.tell(if (show_rulers) "Rulers shown beside the pointer (; hides them). " else "Rulers hidden (; shows them). ");
    dvui.refresh(null, @src(), null);
}

/// From the pointer to a ruler's near edge, logical pixels.
const ruler_gap = 36;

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
    const gap: f32 = ruler_gap * ns;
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

/// The panels of `space` (or, when null, of the shown space), with their
/// outlines and content, as the view maps them.
pub fn drawSpacePanels(area: dvui.Rect.Physical, space: ?usize, layer: ?layout.model.ObjectId) void {
    const px = dvui.windowNaturalScale();
    // The workspace's own content layouts and grids, on its base layer.
    if (space orelse if (app.shownParent()) |_| doc.shown_space else null) |si| if (si < doc.state.model.spaces.items.len) {
        const on_base = if (layer) |l| l == doc.state.model.spaces.items[si].base_layer else true;
        if (on_base) if (app.placedOf(.{ .space = si })) |pl| canvas_panels.drawPanel(area, .{ .space = si }, pl);
    };
    for (0..doc.state.model.panels.items.len) |pi| {
        if (space) |sp| {
            if (doc.state.model.spaceOf(pi) != sp) continue;
        } else if (!app.shownPanel(pi)) continue;
        if (layer) |l| if (panelLayer(pi) != l) continue;
        const outline = doc.state.view.rect(area, app.panelBox(pi));
        const is_context = switch (doc.state.context) {
            .panel => |c| c == pi,
            else => false,
        };
        // While dragged, compliance is shown live for the preview position.
        const off = if (doc.state.moving != null and doc.state.moving.?.panel == pi) !doc.state.model.compliantAt(pi, app.panelOrigin(pi)) else canvas_panels.panelIssue(pi) != null;
        // A panel past the sheet's edge is outlined in the warning colour;
        // a shape not promoted (a container only), as construction is.
        const promoted = doc.state.model.panels.items[pi].promoted;
        const edge = if (is_context) app.colors.select else if (off) app.colors.overflow else if (!promoted) app.colors.guide.opacity(0.8) else app.colors.panel_edge;
        const thickness = if (is_context or off) 2 * px else px;
        // A panel made from a closed path is drawn as that path; its
        // margins (still a band inside its box) are not shown.
        const pl = app.placedOf(.{ .panel = pi });
        const shaped = pl != null and doc.state.model.panels.items[pi].edge != null and pl.?.edge != null;
        // Its body: the edge with its holes and cutouts cut out (notches
        // where they cross it).
        const body: ?geom.Region = if (pl) |q| q.body else null;
        if (shaped) {
            app.strokeOutline(area, body orelse pl.?.edge.?, app.panelOrigin(pi), thickness, edge);
            // Its ink area: its outline moved in by its margins.
            if (app.inkRegionCached(pi)) |ink| app.strokeOutline(area, ink, app.panelOrigin(pi), px, app.colors.guide.opacity(0.45));
        } else {
            canvas_panels.drawPanelMargins(area, pi);
            // The selected panel's outline marches; others are content edges.
            if (body) |b| {
                app.strokeOutline(area, b, app.panelOrigin(pi), thickness, edge);
                if (is_context and !off) canvas_tracks.marchingBox(area, app.panelBox(pi), edge, thickness);
            } else if (is_context and !off) canvas_tracks.marchingBox(area, app.panelBox(pi), edge, thickness) else outline.stroke(.square, .{ .thickness = thickness, .color = .{ .color = edge } });
        }
        // A sketch's panel's drawing is its art (`sketch_ink`), drawn with it.
        if (pl) |q| canvas_panels.drawPanel(area, .{ .panel = pi }, q);
        canvas_panels.drawPanelFolds(area, pi);
    }
}

// Grids ---------------------------------------------------------------------
//
// A grid's points are where its construction lines cross; instances of its
// stamps (a prototype as a part, a hole or a legend, at a size and offset)
// are tiles bound to the points. Changing the grid's counts, spacing or
// stretch moves them all; on a part whose grid follows another, too.

/// What becomes of instances on points a grid no longer has.
var grid_dropped: layout.model.Model.Dropped = .leave;

/// A grid's construction lines on panel `pi`: faint, through its points,
/// reaching half a step past the outer ones; the context grid's stronger.
pub fn drawGrids(area: dvui.Rect.Physical, pi: Parent) void {
    const px = dvui.windowNaturalScale();
    for (doc.state.model.gridsIn(pi), 0..) |grid, gi| {
        const sel = switch (doc.state.context) {
            .grid => |g| g.parent.eql(pi) and g.index == gi,
            else => false,
        };
        // An array with construction of its own (in no sketch): its
        // lines and points, drawn as construction where it is placed.
        if (grid.construction) |*c| {
            drawArrayConstruction(area, pi, c, grid.at, sel);
            continue;
        }
        // An array's borders are its sketch's geometry, drawn as the
        // sketch.
        if (grid.array != null or grid.object != null) continue;
        const sh = doc.state.model.gridShape(pi, gi);
        const colour = if (sel) app.colors.select.opacity(0.35) else app.colors.guide.opacity(0.15);
        const cols: f64 = @floatFromInt(sh.cols);
        const rows: f64 = @floatFromInt(sh.rows);
        // Its cells: the borders halfway between points, the outer ones
        // half a step past the last points; stronger than the lines
        // through the points (an array reads as its cells).
        const cell = if (sel) app.colors.select.opacity(0.75) else app.colors.guide.opacity(0.4);
        for (0..sh.cols + 1) |c| {
            const cf: f64 = @as(f64, @floatFromInt(c)) - 0.5;
            gridLine(area, pi, gi, cf, -0.5, cf, rows - 0.5, cell, px);
        }
        for (0..sh.rows + 1) |r| {
            const rf: f64 = @as(f64, @floatFromInt(r)) - 0.5;
            gridLine(area, pi, gi, -0.5, rf, cols - 0.5, rf, cell, px);
        }
        for (0..sh.cols) |c| {
            const cf: f64 = @floatFromInt(c);
            gridLine(area, pi, gi, cf, -0.5, cf, rows - 0.5, colour, px);
        }
        for (0..sh.rows) |r| {
            const rf: f64 = @floatFromInt(r);
            gridLine(area, pi, gi, -0.5, rf, cols - 0.5, rf, colour, px);
        }
    }
}

/// An array's own construction geometry (sketch `s`, its origin at `at`
/// in parent `pi`'s frame): its curves as thin construction lines, its
/// points as dots; in the selection's colour when chosen.
fn drawArrayConstruction(area: dvui.Rect.Physical, pi: Parent, s: *const skl.Sketch, at: geom.Point, sel: bool) void {
    const px = dvui.windowNaturalScale();
    const a = dvui.currentWindow().arena();
    const colour = if (sel) app.colors.select.opacity(0.85) else app.colors.guide.opacity(0.55);
    const toPx = struct {
        fn f(ar: dvui.Rect.Physical, p0: Parent, o: geom.Point, p: geom.Point) dvui.Point.Physical {
            const b = sheet_view.onSheet(p0, pointBox(.{ .x = o.x + p.x, .y = o.y + p.y }));
            return doc.state.view.toPx(ar, .{ .x = b.x0, .y = b.y0 });
        }
    }.f;
    for (s.geometry.items) |g| {
        if (g.removed) continue;
        switch (g.kind) {
            .point => |p| if (sel) sketch_draw.skDot(toPx(area, pi, at, sketch_pick.skVal(s, p)), 2 * px, colour),
            .segment, .circle, .arc, .ellipse, .bezier, .polar_grid, .tessellation => {
                var segs: std.ArrayList(geom.Segment) = .empty;
                s.appendSegments(a, g, &segs) catch return;
                for (segs.items) |seg| {
                    var pts: std.ArrayList(geom.Point) = .empty;
                    pts.append(a, seg.start()) catch return;
                    app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
                    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
                    for (pts.items, phys) |p, *o| o.* = toPx(area, pi, at, p);
                    dvui.Path.stroke(.{ .points = phys }, .{ .thickness = px, .color = .{ .color = colour } });
                }
            },
            else => {},
        }
    }
}

/// A line of grid `gi` from point (`c0`, `r0`) to (`c1`, `r1`) (fractions
/// allowed): straight on a Cartesian grid; on a polar one an arc or a ray,
/// drawn in short pieces.
fn gridLine(area: dvui.Rect.Physical, pi: Parent, gi: usize, c0: f64, r0: f64, c1: f64, r1: f64, colour: dvui.Color, px: f32) void {
    const n: usize = if (doc.state.model.gridShape(pi, gi).polar != null) 64 else 1;
    var prev = sheet_view.onSheet(pi, pointBox(doc.state.model.gridPoint(pi, gi, c0, r0)));
    for (1..n + 1) |k| {
        const t = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n));
        const q = sheet_view.onSheet(pi, pointBox(doc.state.model.gridPoint(pi, gi, c0 + (c1 - c0) * t, r0 + (r1 - r0) * t)));
        strokeLine(area, .{ .x = prev.x0, .y = prev.y0 }, .{ .x = q.x0, .y = q.y0 }, colour, px);
        prev = q;
    }
}

pub fn pointBox(p: geom.Point) geom.Box {
    return .{ .x0 = p.x, .x1 = p.x, .y0 = p.y, .y1 = p.y };
}

/// A straight line between two sheet points.
pub fn strokeLine(area: dvui.Rect.Physical, a: geom.Point, b: geom.Point, colour: dvui.Color, px: f32) void {
    const pts = [_]dvui.Point.Physical{ doc.state.view.toPx(area, a), doc.state.view.toPx(area, b) };
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = px, .color = .{ .color = colour } });
}

/// A number property row; returns the new value when it was changed.
pub fn numberProp(name: []const u8, value: f64, min: f64, max: f64, n: usize) ?f64 {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.propName(name);
    return accepted.numberField(@src(), f64, value, min, max, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
}

/// A panel's fabrication: the base's thickness and the process's layer
/// height and limits, then its layers in order, each made from part of
/// the panel (its outline, holes, grid parts or a slot's text) by adding,
/// cutting away or inlaying, from a surface of the base, up or down, to a
/// depth or through. Every change is one step (merged while typing).
pub fn panelFab(pi: usize) !void {
    const saved_group = app.pushGroup("panel.fab");
    defer app.popGroup(saved_group);
    const Fab = layout.model.Fab;
    const FabLayer = layout.model.FabLayer;
    const fab: Fab = doc.state.model.panels.items[pi].fab;
    const ar = dvui.currentWindow().arena();
    var next = fab;
    const layers = try ar.dupe(FabLayer, fab.layers);
    var changed = false;
    // A structural change (a layer added, removed or moved) is a step of
    // its own; typing in a field merges with the field's last change.
    var key: u64 = 0;
    app.heading("Fabrication", .{}, 400);
    manufacture_view.panelProcessChoice(pi);
    app.panelChecks(pi);
    // The whole stack, a material, a board house and a plan at once.
    app.keyButton(@src(), "make-as-a-pcb", 0, .{ .expand = .horizontal, .id_extra = 399, .margin = .{ .y = 2 } });
    inline for (.{
        .{ "Thickness, mm", "thickness", 0.01, 1000.0 },
    }, 0..) |f, k| {
        if (numberProp(f[0], @field(fab, f[1]), f[2], f[3], 401 + k)) |v| {
            @field(next, f[1]) = v;
            changed = true;
            key = app.mergeKey(.{ "fab", pi, f[1] });
        }
    }
    // The slots text may come from: every prototype's track names.
    var slots: std.ArrayList([]const u8) = .empty;
    try slots.append(ar, "every label");
    for (doc.state.model.prototypes.items) |pr| for (pr.tracks) |tt| {
        for (slots.items[1..]) |sn| {
            if (std.mem.eql(u8, sn, tt.name)) break;
        } else try slots.append(ar, tt.name);
    };
    for (layers, 0..) |*l, li| {
        const n = 420 + li * 40;
        app.setTagScope("fabLayer.{d}", .{li + 1});
        app.setGroup("panel.fab.layer.{d}", .{li + 1});
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n, .margin = .{ .y = 6 } });
            defer row.deinit();
            dvui.label(@src(), "{d}. {s}", .{ li + 1, l.name }, .{ .font = dvui.Font.theme(.heading), .gravity_y = 0.5 });
            if (li + 1 < layers.len) app.keyIcon(@src(), "later", dvui.entypo.arrow_down, @intCast(li), .{ .gravity_x = 1, .id_extra = 1 });
            if (li > 0) app.keyIcon(@src(), "earlier", dvui.entypo.arrow_up, @intCast(li), .{ .gravity_x = 1, .id_extra = 2 });
            app.keyIcon(@src(), "remove-layer", dvui.entypo.cross, @intCast(li), .{ .gravity_x = 1, .id_extra = 3 });
        }
        if (app.textProp("Name", l.name, n + 1)) |v| {
            l.name = v;
            changed = true;
            key = app.mergeKey(.{ "fab", pi, li, "name" });
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 2 });
            defer row.deinit();
            app.propName("From");
            const kinds = [_][]const u8{ "the outline", "holes and cutouts", "grid parts", "text", "line art's ink", "line art's fills", "a sketch on a face" };
            var choice: usize = @backingInt(std.meta.activeTag(l.source));
            // A sketch is chosen by drawing it on the face (N), not here.
            if (app.tdropdown(@src(), &kinds, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(std.meta.activeTag(l.source)) and choice < 6) {
                l.source = switch (choice) {
                    0 => .edge,
                    1 => .cutouts,
                    2 => .parts,
                    3 => .{ .text = "" },
                    4 => .{ .ink = "" },
                    else => .{ .fills = "" },
                };
                changed = true;
            }
        }
        // Ink and fills: of every piece of line art, or of one by name (a
        // drawing's, a figure's).
        switch (l.source) {
            .ink, .fills => |name| {
                var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 5 });
                defer row.deinit();
                app.propName("Line art");
                var names: std.ArrayList([]const u8) = .empty;
                try names.append(ar, "all of it");
                for (doc.state.model.panels.items[pi].art.items) |pa| {
                    if (pa.cutout) continue;
                    for (names.items[1..]) |have| {
                        if (std.mem.eql(u8, have, pa.name)) break;
                    } else try names.append(ar, pa.name);
                }
                var choice: usize = 0;
                for (names.items[1..], 1..) |nm, k| {
                    if (std.mem.eql(u8, nm, name)) choice = k;
                }
                if (name.len > 0 and choice == 0) {
                    try names.append(ar, name);
                    choice = names.items.len - 1;
                }
                if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) {
                    const picked: []const u8 = if (choice == 0) "" else names.items[choice];
                    l.source = if (l.source == .ink) .{ .ink = picked } else .{ .fills = picked };
                    changed = true;
                }
            },
            else => {},
        }
        if (l.source == .text) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 3 });
            defer row.deinit();
            app.propName("Slot");
            var choice: usize = 0;
            for (slots.items[1..], 1..) |sn, k| {
                if (std.mem.eql(u8, sn, l.source.text)) choice = k;
            }
            // A slot no prototype has now (renamed or gone) is listed as it is.
            if (l.source.text.len > 0 and choice == 0) {
                try slots.append(ar, l.source.text);
                choice = slots.items.len - 1;
            }
            if (app.tdropdown(@src(), slots.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) {
                l.source = .{ .text = if (choice == 0) "" else slots.items[choice] };
                changed = true;
            }
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 4 });
            defer row.deinit();
            app.propName("Makes");
            const ops = [_][]const u8{ "solid, added", "a cut, away", "an inlay, cut and filled" };
            var choice: usize = @backingInt(std.meta.activeTag(l.op));
            if (app.tdropdown(@src(), &ops, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(std.meta.activeTag(l.op))) {
                const colour: layout.model.FabColour = switch (l.op) {
                    .add, .inlay => |c| c,
                    .subtract => .{ .name = "white", .color = .hex("#f2f2f2") },
                };
                l.op = switch (choice) {
                    0 => .{ .add = colour },
                    1 => .subtract,
                    else => .{ .inlay = colour },
                };
                changed = true;
            }
        }
        switch (l.op) {
            .add, .inlay => |c| {
                var col = c;
                var col_changed = false;
                if (app.textProp("Color name", c.name, n + 5)) |v| {
                    col.name = v;
                    col_changed = true;
                }
                if (style_props.colourEntry("Color", c.color, false, n + 6)) |v| {
                    col.color = v.?;
                    col_changed = true;
                }
                if (col_changed) {
                    l.op = if (l.op == .add) .{ .add = col } else .{ .inlay = col };
                    changed = true;
                    key = app.mergeKey(.{ "fab", pi, li, "colour" });
                }
            },
            .subtract => {},
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 7 });
            defer row.deinit();
            app.propName("Starts at");
            const surfaces = [_][]const u8{ "the base's bottom", "the base's top" };
            var choice: usize = @backingInt(l.surface);
            if (app.tdropdown(@src(), &surfaces, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(l.surface)) {
                l.surface = @fromBackingInt(@intCast(choice));
                changed = true;
            }
        }
        if (numberProp("Offset, mm", l.offset, -1000, 1000, n + 8)) |v| {
            l.offset = v;
            changed = true;
            key = app.mergeKey(.{ "fab", pi, li, "offset" });
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 9 });
            defer row.deinit();
            app.propName("Goes");
            const dirs = [_][]const u8{ "up", "down" };
            var choice: usize = @backingInt(l.dir);
            if (app.tdropdown(@src(), &dirs, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(l.dir)) {
                l.dir = @fromBackingInt(@intCast(choice));
                changed = true;
            }
        }
        {
            var through = l.depth == null;
            if (app.tcheckbox(@src(), &through, "Through the whole part", .{ .id_extra = n + 10 })) {
                l.depth = if (through) null else @min(fab.thickness, 0.6);
                changed = true;
            }
        }
        if (l.depth) |d| if (numberProp("Depth, mm", d, 0.001, 1000, n + 11)) |v| {
            l.depth = v;
            changed = true;
            key = app.mergeKey(.{ "fab", pi, li, "depth" });
        };
    }
    app.setTagScope("{s}", .{"fabrication"});
    // After its layers, the fabrication's own.
    app.setGroup("{s}", .{app.base_group});
    app.keyButton(@src(), "add-layer", 0, .{ .expand = .horizontal, .id_extra = 398, .margin = .{ .y = 6 } });
    if (!changed) return;
    next.layers = layers;
    const done = if (key != 0) app.actM(key, .setPanelFab, .{ pi, next }) else app.act(.setPanelFab, .{ pi, next });
    done catch {
        app.tell("That is not a size fabrication can use. ");
    };
}

/// A panel's grids, each opened by its name, and Add grid.
pub fn panelGrids(pi: usize) !void {
    const saved_group = app.pushGroup("panel.grids");
    defer app.popGroup(saved_group);
    const panel = doc.state.model.panels.items[pi];
    app.heading("Grids", .{}, 300);
    for (panel.grids.items, 0..) |g, gi| {
        app.keyButtonText(@src(), g.name, @intCast(gi), .{ .expand = .horizontal, .id_extra = 301 + gi, .tag = app.listTag("panel.grids", g.name) });
    }
    app.keyButton(@src(), "add-grid", 0, .{ .expand = .horizontal, .id_extra = 299 });
}

/// A grid: its shape (counts, spacing, stretch), where it starts, what it
/// follows, and its stamps.
/// A stamp's shape: its prototype's, a ready-made sketch (made in the
/// document's sketches when first chosen), or one of the document's
/// sketches; and the sketch's parameters other than its size, for this
/// stamp.
fn stampShape(pi: Parent, gi: usize, si: usize, st: layout.model.Stamp, n: usize) !void {
    const Shape = layout.model.ShapeSketch;
    const kinds = std.enums.values(Shape);
    const ready = [_][]const u8{ "Circle", "Rectangle", "Rounded rectangle", "Slot", "Hexagon" };
    const ar = dvui.currentWindow().arena();
    const sketches = doc.state.model.sketches.items;
    var names: std.ArrayList([]const u8) = .empty;
    // What each entry after the ready-made ones is: a sketch's index.
    var others: std.ArrayList(usize) = .empty;
    try names.append(ar, "The prototype's");
    for (ready) |r| try names.append(ar, r);
    for (sketches, 0..) |item, i| if (item.shape == null) {
        try names.append(ar, try std.fmt.allocPrint(ar, "Sketch: {s}", .{item.name}));
        try others.append(ar, i);
    };
    var choice: usize = 0;
    const cur = if (st.sketch != .none) doc.state.model.sketchIndex(st.sketch) else null;
    if (cur) |ci| {
        if (sketches[ci].shape) |k| choice = 1 + @backingInt(k) else for (others.items, 0..) |o, k| {
            if (o == ci) choice = 1 + ready.len + k;
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
        defer row.deinit();
        app.propName("Shape");
        if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n })) {
            var next = st;
            next.sketch = if (choice == 0) .none else if (choice <= ready.len)
                doc.state.model.sketches.items[try app.act(.addShapeSketch, .{kinds[choice - 1]})].id
            else
                sketches[others.items[choice - 1 - ready.len]].id;
            app.act(.setStamp, .{ pi, gi, si, next }) catch {
                app.tell("That shape cannot be used. ");
            };
            return;
        }
    }
    const ci = cur orelse return;
    // Its parameters other than the size: the stamp's value, else the
    // sketch's.
    const sk = &doc.state.model.sketches.items[ci].sketch;
    for (sk.params.items, 0..) |p, k| {
        if (std.mem.eql(u8, p.name, "w") or std.mem.eql(u8, p.name, "h")) continue;
        var value = sk.paramValue(p.name) catch 0;
        for (st.params) |sp| if (std.mem.eql(u8, sp.name, p.name)) {
            value = sp.value;
        };
        const label = try std.fmt.allocPrint(ar, "{s}, mm", .{p.name});
        if (numberProp(label, value, -1000, 1000, n + 1 + k)) |v| {
            var params: std.ArrayList(layout.model.TileParam) = .empty;
            for (st.params) |sp| if (!std.mem.eql(u8, sp.name, p.name)) try params.append(ar, sp);
            try params.append(ar, .{ .name = p.name, .value = v });
            var next = st;
            next.params = params.items;
            app.actM(app.mergeKey(.{ "stampparam", pi, gi, si, k }), .setStamp, .{ pi, gi, si, next }) catch {
                app.tell("That value cannot be used. ");
            };
        }
    }
}

pub fn gridProperties(pi: Parent, gi: usize) !void {
    const saved_group = app.pushGroup("grid");
    defer app.popGroup(saved_group);
    const g = doc.state.model.gridsIn(pi)[gi];
    var sh = doc.state.model.gridShape(pi, gi);
    app.propValue("Name", g.default_name, "{s}", .{g.name}, 1);
    app.propText("On", "{s}", .{doc.state.model.parentName(pi)}, 2);
    // An array: its sketch, where its borders and captions are edited.
    if (g.sketch != .none) app.keyButton(@src(), "edit-its-sketch", 0, .{ .expand = .horizontal, .id_extra = 7 });
    // Its keys' legends as a sheet (theirs and those beside them).
    if (g.instances.items.len > 0) app.keyButton(@src(), "make-a-legend-sheet", 0, .{ .expand = .horizontal, .id_extra = 6 });
    if (doc.state.model.findGrid(g.link)) |src| {
        const sg = doc.state.model.gridsIn(src.parent)[src.index];
        app.propText("Follows", "{s} on {s}", .{ sg.name, doc.state.model.parentName(src.parent) }, 3);
        app.keyButton(@src(), "show-the-grid-it-follows", 0, .{ .expand = .horizontal, .id_extra = 4 });
        app.propText("", "Changing its shape here stops it following.", .{}, 5);
    } else {
        var followers: usize = 0;
        for (0..doc.state.model.parentCount()) |k| for (doc.state.model.gridsIn(doc.state.model.parentAt(k))) |o| {
            if (o.link == g.id) followers += 1;
        };
        if (followers > 0) app.propText("Followed by", "{d} grids", .{followers}, 3);
    }
    app.heading("Points", .{}, 10);
    if (sh.fill) {
        // A grid fill's points are its tessellation's corners: set there.
        const ns = doc.state.model.gridNodes(dvui.currentWindow().arena(), pi, gi) catch &.{};
        app.propText("Points", "{d}: its tiles' corners inside the fill", .{ns.len}, 11);
        app.propText("Apart", "{d:.3} mm", .{sh.stepX()}, 12);
        app.propText("", "Its spacing, turn, offset and margin are the tessellation's, in the sketch.", .{}, 13);
    } else {
        var changed = false;
        const polar = sh.polar != null;
        if (numberProp(if (polar) "Around" else "Columns", @floatFromInt(sh.cols), 1, 200, 11)) |v| {
            sh.cols = @intFromFloat(@round(v));
            changed = true;
        }
        if (numberProp(if (polar) "Rings" else "Rows", @floatFromInt(sh.rows), 1, 200, 12)) |v| {
            sh.rows = @intFromFloat(@round(v));
            changed = true;
        }
        if (numberProp(if (polar) "Angle between, °" else "Spacing across, mm", sh.pitch_x, 0.1, 1000, 13)) |v| {
            sh.pitch_x = v;
            changed = true;
        }
        if (numberProp(if (polar) "Ring spacing, mm" else "Spacing down, mm", sh.pitch_y, 0.1, 1000, 14)) |v| {
            sh.pitch_y = v;
            changed = true;
        }
        if (sh.polar) |*pol| {
            if (numberProp("First ring radius, mm", pol.radius, 0, 10000, 31)) |v| {
                pol.radius = v;
                changed = true;
            }
            if (numberProp("Start angle, °", pol.start, -360, 360, 32)) |v| {
                pol.start = v;
                changed = true;
            }
        }
        if (numberProp("Stretch across", sh.stretch_x, 0.01, 100, 15)) |v| {
            sh.stretch_x = v;
            changed = true;
        }
        if (numberProp("Stretch down", sh.stretch_y, 0.01, 100, 16)) |v| {
            sh.stretch_y = v;
            changed = true;
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 17 });
            defer row.deinit();
            app.propName("Points removed");
            const names = [_][]const u8{ "remove what is on them", "leave it in place" };
            var choice: usize = if (grid_dropped == .remove) 0 else 1;
            if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 17 })) grid_dropped = if (choice == 0) .remove else .leave;
        }
        if (changed) app.actM(app.mergeKey(.{ "grid", pi, gi }), .setGridShape, .{ pi, gi, sh, grid_dropped }) catch {
            app.tell("That shape cannot be used. ");
        };
        const go = doc.state.model.gridOrigin(pi, gi);
        if (numberProp("First point across, mm", go.x, -10000, 10000, 18)) |v| try app.actM(app.mergeKey(.{ "gridat", pi, gi }), .moveGrid, .{ pi, gi, geom.Point{ .x = v, .y = go.y } });
        if (numberProp("First point up, mm", go.y, -10000, 10000, 19)) |v| try app.actM(app.mergeKey(.{ "gridat", pi, gi }), .moveGrid, .{ pi, gi, geom.Point{ .x = go.x, .y = v } });
    }

    // Its stamps.
    const lifo = dvui.currentWindow().lifo();
    const proto_names = try lifo.alloc([]const u8, doc.state.model.prototypes.items.len);
    defer lifo.free(proto_names);
    for (doc.state.model.prototypes.items, proto_names) |p, *nm| nm.* = p.name;
    const stamps = doc.state.model.gridsIn(pi)[gi].stamps.items;
    for (stamps, 0..) |st, si| {
        const n = 100 + si * 20;
        app.headingAs(app.scopeId("grid.stamp", st.name), "Stamp: {s}", .{st.name}, n);
        var next = st;
        var st_changed = false;
        var used: usize = 0;
        for (g.instances.items) |inst| {
            if (inst.stamp == st.id) used += 1;
        }
        app.propText("Instances", "{d}", .{used}, n + 1);
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 2 });
            defer row.deinit();
            app.propName("Made as");
            const roles = [_][]const u8{ "part", "hole (cut through)", "legend (labels only)" };
            var choice: usize = @backingInt(st.role);
            if (app.tdropdown(@src(), &roles, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 2 })) {
                next.role = @fromBackingInt(@intCast(choice));
                st_changed = true;
            }
        }
        if (proto_names.len > 0) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 3 });
            defer row.deinit();
            app.propName("Prototype");
            var choice: usize = app.protoPos(st.prototype);
            if (app.tdropdown(@src(), proto_names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 3 })) {
                next.prototype = doc.state.model.prototypes.items[choice].id;
                st_changed = true;
            }
        }
        if (st.role != .legend) try stampShape(pi, gi, si, st, n + 10);
        if (numberProp("Width, mm", st.w, 0.1, 1000, n + 4)) |v| {
            next.w = v;
            st_changed = true;
        }
        if (numberProp("Height, mm", st.h, 0.1, 1000, n + 5)) |v| {
            next.h = v;
            st_changed = true;
        }
        if (numberProp("Offset across, mm", st.offset.x, -1000, 1000, n + 6)) |v| {
            next.offset.x = v;
            st_changed = true;
        }
        if (numberProp("Offset up, mm", st.offset.y, -1000, 1000, n + 7)) |v| {
            next.offset.y = v;
            st_changed = true;
        }
        {
            // Turned with the grid (a polar grid's column, a fill's
            // pattern), then by its own transform about each point.
            var on = st.turn;
            if (app.tcheckbox(@src(), &on, "Turn with the grid", .{ .id_extra = n + 11 })) {
                next.turn = on;
                st_changed = true;
            }
        }
        if (canvas_transform.transformProps(st.xf, n + 12, @intCast(si), st.pivot.x != 0 or st.pivot.y != 0)) |xf| {
            next.xf = xf;
            st_changed = true;
        }
        // Its own transform's pivot, from each instance's centre.
        if (numberProp("Pivot across, mm", st.pivot.x, -1000, 1000, n + 21)) |v| {
            next.pivot.x = v;
            st_changed = true;
        }
        if (numberProp("Pivot up, mm", st.pivot.y, -1000, 1000, n + 22)) |v| {
            next.pivot.y = v;
            st_changed = true;
        }
        if (st_changed) app.actM(app.mergeKey(.{ "stamp", pi, gi, si }), .setStamp, .{ pi, gi, si, next }) catch {
            app.tell("That stamp cannot be used. ");
        };
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 8 });
            defer row.deinit();
            app.keyButton(@src(), "fill-empty-points", @intCast(si), .{ .id_extra = n + 8 });
            app.keyButton(@src(), "remove-stamp", @intCast(si), .{ .id_extra = n + 9 });
        }
    }
    app.heading("Add a stamp", .{}, 90);
    app.setGroup("grid.add-stamp", .{});
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 91 });
        defer row.deinit();
        inline for (.{ .{ "parts", layout.model.GridRole.part, 0.75, 0.75, 0.0 }, .{ "holes", layout.model.GridRole.hole, 0.85, 0.85, 0.0 }, .{ "legends", layout.model.GridRole.legend, 0.8, 0.25, 0.6 } }, 0..) |kind, k| {
            app.keyButton(@src(), kind[0], 0, .{ .id_extra = 92 + k });
        }
    }
    // A grid on another part following this one: the keys over a plate's
    // holes.
    {
        var others: std.ArrayList([]const u8) = .empty;
        var which: std.ArrayList(usize) = .empty;
        const arena = dvui.currentWindow().arena();
        for (doc.state.model.panels.items, 0..) |p, qi| {
            if (pi.eql(.{ .panel = qi })) continue;
            others.append(arena, p.name) catch {};
            which.append(arena, qi) catch {};
        }
        if (others.items.len > 0) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 96 });
            defer row.deinit();
            app.propName("Follow it on");
            var choice: usize = others.items.len;
            others.append(arena, "choose a part…") catch {};
            if (app.tdropdown(@src(), others.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 96 }) and choice < which.items.len) {
                const qi = which.items[choice];
                const ngi = try app.act(.addLinkedGrid, .{ Parent{ .panel = qi }, doc.state.model.gridOrigin(pi, gi), g.id });
                doc.state.context = .{ .grid = .{ .parent = .{ .panel = qi }, .index = ngi } };
                return;
            }
        }
    }
    // The grid's own, after its stamps.
    app.setGroup("{s}", .{app.base_group});
    app.keyButton(@src(), "remove-grid", 0, .{ .expand = .horizontal, .id_extra = 98, .margin = .{ .y = 8 } });
}

/// A tile bound to a grid: its point, how many points it spans, and
/// removing it; unbound, binding it again at the nearest point.
pub fn instanceProperties(pi: Parent, gi: usize, ii: usize) !void {
    const saved_group = app.pushGroup("instance");
    defer app.popGroup(saved_group);
    const g = doc.state.model.gridsIn(pi)[gi];
    const inst = g.instances.items[ii];
    const sh = doc.state.model.gridShape(pi, gi);
    _ = sh;
    app.next_element = "instance.grid";
    app.keyButtonText(@src(), g.name, 0, .{ .expand = .horizontal, .id_extra = 40 });
    if (doc.state.model.stampIndex(pi, gi, inst.stamp)) |si| app.propText("Stamp", "{s}", .{g.stamps.items[si].name}, 41);
    if (inst.loose) |c| {
        app.propText("Point", "none: left at ({d:.2}, {d:.2}) mm", .{ c.x, c.y }, 42);
        app.keyButton(@src(), "bind-to-the-nearest-point", 0, .{ .expand = .horizontal, .id_extra = 43 });
    } else {
        app.propText("Point", "column {d}, row {d}", .{ inst.col + 1, inst.row + 1 }, 42);
        if (numberProp("Spans columns", @floatFromInt(inst.cols), 1, 200, 44)) |v| app.act(.setInstanceSpan, .{ pi, gi, ii, @as(u32, @intFromFloat(@round(v))), inst.rows }) catch {
            app.tell("It would reach past the grid. ");
        };
        if (numberProp("Spans rows", @floatFromInt(inst.rows), 1, 200, 45)) |v| app.act(.setInstanceSpan, .{ pi, gi, ii, inst.cols, @as(u32, @intFromFloat(@round(v))) }) catch {
            app.tell("It would reach past the grid. ");
        };
    }
    if (doc.state.model.instanceBox(pi, gi, ii)) |b| app.propText("Box", "{d:.2} × {d:.2} mm", .{ b.width(), b.height() }, 46);
    app.keyButton(@src(), "remove-from-the-grid", 0, .{ .expand = .horizontal, .id_extra = 47 });
}

// Panel editing ---------------------------------------------------------------
//
// A mode focused on one panel: the canvas shows it filling the view, and
// clicks go to its grids. A click on a point puts an instance of the
// chosen stamp there (or picks the one there); a drag across points puts
// one instance spanning them. Esc lets go of a drag or the picked
// instance, Delete removes the picked instance; the mode is left with its
// button, not a key.

pub const PanelEdit = struct {
    panel: usize,
    grid: usize = 0,
    stamp: usize = 0,
};

/// The grid point under the pointer, and where a press began.
pub const GridAt = struct { col: u32, row: u32 };

pub fn enterPanelEdit(pi: usize) void {
    doc.panel_edit = .{ .panel = pi };
    doc.pe_hover = null;
    doc.pe_press = null;
    doc.shown_space = doc.state.model.spaceOf(pi);
    doc.state.tool = .select;
    doc.selection.clearRetainingCapacity();
    doc.track_cursor = null;
    doc.state.view.fit = app.panelBox(pi);
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    app.tell("Panel editing: click a grid point to place the stamp there, drag across points to span them. ");
}

pub fn leavePanelEdit() void {
    if (doc.panel_edit) |pe| doc.state.context = .{ .panel = pe.panel };
    doc.panel_edit = null;
    doc.pe_hover = null;
    doc.pe_press = null;
    doc.state.status = "";
}

/// The panel editing mode's grid and stamp, when both exist.
fn peTarget() ?struct { parent: Parent, grid: usize, stamp: usize } {
    const pe = doc.panel_edit orelse return null;
    if (pe.panel >= doc.state.model.panels.items.len) return null;
    const grids = doc.state.model.gridsIn(.{ .panel = pe.panel });
    if (pe.grid >= grids.len) return null;
    if (pe.stamp >= grids[pe.grid].stamps.items.len) return null;
    return .{ .parent = .{ .panel = pe.panel }, .grid = pe.grid, .stamp = pe.stamp };
}

/// The point of the mode's grid nearest `at` (space mm), when `at` lies
/// within half a step of the grid's points.
fn peGridAt(at: geom.Point) ?GridAt {
    const pe = doc.panel_edit orelse return null;
    if (pe.panel >= doc.state.model.panels.items.len or pe.grid >= doc.state.model.gridsIn(.{ .panel = pe.panel }).len) return null;
    const sh = doc.state.model.gridShape(.{ .panel = pe.panel }, pe.grid);
    if (sh.fill) {
        // The corner nearest, within half a side (`at` on the sheet).
        const po = canvas_select.onSheetPoint(.{ .panel = pe.panel }, .{ .x = 0, .y = 0 });
        const n = doc.state.model.nearestGridNode(.{ .panel = pe.panel }, pe.grid, .{ .x = at.x - po.x, .y = at.y - po.y }, sh.stepX() / 2) orelse return null;
        return .{ .col = n.col, .row = n.row };
    }
    const o = canvas_select.onSheetPoint(.{ .panel = pe.panel }, doc.state.model.gridPoint(.{ .panel = pe.panel }, pe.grid, 0, 0));
    const c = @round((at.x - o.x) / sh.stepX());
    const r = @round((o.y - at.y) / sh.stepY());
    if (c < 0 or r < 0 or c >= @as(f64, @floatFromInt(sh.cols)) or r >= @as(f64, @floatFromInt(sh.rows))) return null;
    return .{ .col = @intFromFloat(c), .row = @intFromFloat(r) };
}

/// The panel being edited, outlined, and the stamp's box at the pointer,
/// or over the points a drag spans.
pub fn drawPanelEdit(area: dvui.Rect.Physical) void {
    const px = dvui.windowNaturalScale();
    const pe = doc.panel_edit orelse return;
    if (pe.panel >= doc.state.model.panels.items.len) return;
    canvas_tracks.marchingBox(area, app.panelBox(pe.panel), app.colors.select, 1.5 * px);
    const t = peTarget() orelse return;
    const hover = doc.pe_hover orelse return;
    const from = doc.pe_press orelse hover;
    const c0 = @min(from.col, hover.col);
    const r0 = @min(from.row, hover.row);
    const cols = @max(from.col, hover.col) - c0 + 1;
    const rows = @max(from.row, hover.row) - r0 + 1;
    const st = doc.state.model.gridsIn(t.parent)[t.grid].stamps.items[t.stamp];
    const sh = doc.state.model.gridShape(t.parent, t.grid);
    if (sh.fill and (cols != 1 or rows != 1)) return;
    const w = st.w + @as(f64, @floatFromInt(cols - 1)) * sh.stepX();
    const h = st.h + @as(f64, @floatFromInt(rows - 1)) * sh.stepY();
    const p = doc.state.model.gridPoint(t.parent, t.grid, @as(f64, @floatFromInt(c0)) + @as(f64, @floatFromInt(cols - 1)) / 2, @as(f64, @floatFromInt(r0)) + @as(f64, @floatFromInt(rows - 1)) / 2);
    const cx = p.x + st.offset.x;
    const cy = p.y + st.offset.y;
    canvas_tracks.guideBox(area, sheet_view.onSheet(t.parent, .{ .x0 = cx - w / 2, .x1 = cx + w / 2, .y0 = cy - h / 2, .y1 = cy + h / 2 }), app.colors.select, 1.5 * px);
}

pub fn panelEditEvent(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical) void {
    const pe = doc.panel_edit orelse return;
    if (pe.panel >= doc.state.model.panels.items.len) {
        leavePanelEdit();
        return;
    }
    if (e.handled) return;
    if (e.evt == .key) {
        if (!flow_view.cursorKeysReach()) return;
        const inv = keymap.match1(e, kmode("panel-edit")) orelse return;
        switch (inv.action) {
            kact("panel-edit.cancel") => {
                if (doc.pe_press != null) {
                    doc.pe_press = null;
                } else doc.state.context = .{ .panel = pe.panel };
            },
            kact("panel-edit.remove-tile") => {
                const id = switch (doc.state.context) {
                    .tile => |id| id,
                    else => return,
                };
                const at = doc.state.model.gridInstanceOf(id) orelse return;
                app.act(.removeInstance, .{ at.parent, at.grid, at.index }) catch {};
                doc.state.context = .{ .panel = pe.panel };
            },
            else => return,
        }
        e.handle(@src(), box.data());
        dvui.refresh(null, @src(), box.data().id);
        return;
    }
    if (e.evt != .mouse) return;
    if (!dvui.eventMatchSimple(e, box.data())) return;
    const me = e.evt.mouse;
    const at = doc.state.view.toMm(area, me.p);
    switch (me.action) {
        .focus => {
            e.handle(@src(), box.data());
            dvui.focusWidget(box.data().id, null, e.num);
        },
        .position => {
            doc.state.mouse = at;
            doc.pe_hover = peGridAt(at);
            dvui.refresh(null, @src(), box.data().id);
        },
        .press => if (area.contains(me.p)) {
            e.handle(@src(), box.data());
            dvui.captureMouse(box.data(), e.num);
            if (me.button == .middle) {
                dvui.dragPreStart(me.button, me.p, .{});
                return;
            }
            if (!me.button.pointer()) return;
            doc.pe_press = peGridAt(at);
            if (doc.pe_press == null) pickInPanel(pe.panel, at);
        },
        .motion => if (dvui.captured(box.data().id)) {
            e.handle(@src(), box.data());
            doc.pe_hover = peGridAt(at);
            if (doc.pe_press == null) if (dvui.dragging(me, null)) |d| {
                doc.state.view.fit = null;
                doc.state.view.cx -= d.x / doc.state.view.ppm;
                doc.state.view.cy += d.y / doc.state.view.ppm;
            };
            dvui.refresh(null, @src(), box.data().id);
        },
        .release => if (dvui.captured(box.data().id)) {
            e.handle(@src(), box.data());
            if (doc.pe_press) |from| if (peGridAt(at)) |to| peRelease(from, to);
            doc.pe_press = null;
            dvui.captureMouse(null, e.num);
            dvui.dragEnd(me.button);
            dvui.refresh(null, @src(), box.data().id);
        },
        else => {},
    }
}

/// A click off the grid: picks what of the panel is there (an instance of
/// another grid or stamp, the panel itself).
fn pickInPanel(pi: usize, at: geom.Point) void {
    doc.state.context = .{ .panel = pi };
    const pl = app.placedOf(.{ .panel = pi }) orelse return;
    for (pl.tiles) |t| {
        if (canvas_pick.contains(sheet_view.onSheet(.{ .panel = pi }, t.pitch_box), at)) doc.state.context = .{ .tile = t.id };
    }
}

/// A press on `from` let go on `to`: on one point, picks what of the stamp
/// is there or places one; across points, one instance spans them.
fn peRelease(from: GridAt, to: GridAt) void {
    const t = peTarget() orelse {
        app.tell("Choose a grid and a stamp to place. ");
        return;
    };
    const sid = doc.state.model.gridsIn(t.parent)[t.grid].stamps.items[t.stamp].id;
    if (from.col == to.col and from.row == to.row) {
        if (doc.state.model.instanceAt(t.parent, t.grid, sid, from.col, from.row)) |ii| {
            doc.state.context = .{ .tile = doc.state.model.gridsIn(t.parent)[t.grid].instances.items[ii].tile };
            return;
        }
    }
    const c0 = @min(from.col, to.col);
    const r0 = @min(from.row, to.row);
    const id = app.act(.placeInstance, .{ t.parent, t.grid, t.stamp, c0, r0, @max(from.col, to.col) - c0 + 1, @max(from.row, to.row) - r0 + 1 }) catch {
        app.tell("It could not be placed there. ");
        return;
    };
    doc.state.context = .{ .tile = id };
}

/// The mode's own properties, above the context's: the grid and stamp to
/// place, and leaving the mode.
pub fn panelEditHeader() void {
    const saved_group = app.pushGroup("panel.editing");
    defer app.popGroup(saved_group);
    if (doc.panel_edit == null) return;
    const p = &doc.panel_edit.?;
    if (p.panel >= doc.state.model.panels.items.len) {
        leavePanelEdit();
        return;
    }
    const panel = doc.state.model.panels.items[p.panel];
    app.headingAs("panel.editing", "Editing {s}", .{panel.name}, 7000);
    const arena = dvui.currentWindow().arena();
    if (panel.grids.items.len == 0) {
        app.propText("Grids", "none yet: add one below", .{}, 7001);
    } else {
        var names: std.ArrayList([]const u8) = .empty;
        for (panel.grids.items) |g| names.append(arena, g.name) catch {};
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7002 });
        defer row.deinit();
        app.propName("Grid");
        var choice: usize = @min(p.grid, names.items.len - 1);
        if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7002 })) {
            p.grid = choice;
            p.stamp = 0;
        }
    }
    if (p.grid < panel.grids.items.len) {
        const stamps = panel.grids.items[p.grid].stamps.items;
        if (stamps.len == 0) {
            app.propText("Stamps", "none yet: add one in the grid's properties", .{}, 7003);
        } else {
            var names: std.ArrayList([]const u8) = .empty;
            for (stamps) |st| names.append(arena, st.name) catch {};
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7004 });
            defer row.deinit();
            app.propName("Places");
            var choice: usize = @min(p.stamp, names.items.len - 1);
            if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7004 })) p.stamp = choice;
        }
        app.keyButton(@src(), "grid-settings", 0, .{ .expand = .horizontal, .id_extra = 7005 });
    }
    inline for (.{ "Click a point: place or pick.", "Drag across points: span them.", "Delete removes the picked one." }, 0..) |line, k| {
        dvui.labelNoFmt(@src(), line, .{}, .{ .id_extra = 7010 + k, .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
    }
    app.keyButton(@src(), "leave-panel-editing", 0, .{ .expand = .horizontal, .id_extra = 7007, .margin = .{ .y = 6, .h = 10 } });
}

// Layers and images ---------------------------------------------------------
//
// Each space draws its layers bottom first: a hidden layer is skipped; the
// rest are drawn at their opacity, images with their blend mode (vector
// content of a blended layer is drawn normally for now). Locked and hidden
// layers' objects cannot be picked. New panels and images go on the active
// layer: the last one chosen in the space, else its base layer.

/// The layer a panel is on, resolved (one on none is on its space's base
/// layer).
pub fn panelLayer(pi: usize) layout.model.ObjectId {
    const p = doc.state.model.panels.items[pi];
    if (doc.state.model.spaces.items.len == 0) return .none;
    const sp = doc.state.model.spaces.items[doc.state.model.spaceOf(pi)];
    return if (p.layer == .none) sp.base_layer else p.layer;
}

/// Whether what is on layer `id` of space `space` can be picked: the layer
/// is shown and not locked.
pub fn layerOpen(space: usize, id: layout.model.ObjectId) bool {
    if (space >= doc.state.model.spaces.items.len) return true;
    const sp = doc.state.model.spaces.items[space];
    const li = sp.layerIndex(id) orelse return true;
    const l = sp.layers.items[li];
    return l.visible and !l.locked;
}

/// The layer new objects in the shown space go on.
pub fn newObjectLayer() layout.model.ObjectId {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return .none;
    const sp = doc.state.model.spaces.items[doc.shown_space];
    return if (sp.layerIndex(doc.active_layer) != null and doc.active_layer != .none) doc.active_layer else sp.base_layer;
}

pub fn imageAt(space: usize, index: usize) ?layout.model.Image {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].images.items;
    return if (index < list.len) list[index] else null;
}

pub fn figurePlaceAt(space: usize, index: usize) ?layout.model.FigurePlace {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].figure_places.items;
    return if (index < list.len) list[index] else null;
}

/// The placement with id `id`, if it is one.
fn figurePlaceOf(id: layout.model.ObjectId) ?layout.model.FigurePlace {
    for (doc.state.model.spaces.items) |sp| for (sp.figure_places.items) |fp| if (fp.id == id) return fp;
    return null;
}

/// A figure's ink as triangles in its own coordinates, worked out once
/// per figure (its paths' identity) and kept.
pub const FigureTris = struct {
    paths: [*]const layout.figure.Path,
    bounds: geom.Box,
    fills: []layout.art.Fill,
    tris: [][]const [3]geom.Point,
    /// Its cutout fills' areas as closed polylines, marked with an
    /// informational fill (screen units) instead of drawn as ink.
    cutouts: []const []const geom.Point = &.{},
};

pub fn figureTris(fi: usize) ?FigureTris {
    const f = doc.state.model.figures.items[fi];
    if (doc.figure_tris.get(f.id)) |t| if (t.paths == f.paths.ptr) return t;
    const out = trisOfFigure(f) orelse return null;
    doc.figure_tris.put(doc.state.gpa, f.id, out) catch {};
    return out;
}

pub fn figureDraftTris(fi: usize) ?FigureTris {
    var f = doc.state.model.figures.items[fi];
    if (doc.figure_draft_tris.get(f.id)) |t| if (t.paths == f.draft.ptr) return t;
    f.paths = f.draft;
    const out = trisOfFigure(f) orelse return null;
    doc.figure_draft_tris.put(doc.state.gpa, f.id, out) catch {};
    return out;
}

fn trisOfFigure(f: layout.figure.Figure) ?FigureTris {
    if (doc.figure_tris_arena == null) doc.figure_tris_arena = .init(doc.state.gpa);
    const a = doc.figure_tris_arena.?.allocator();
    // Cutout fills are marks, not ink: their areas kept apart.
    var inked: std.ArrayList(layout.figure.Path) = .empty;
    var cut: std.ArrayList([]const geom.Point) = .empty;
    for (f.paths) |p| {
        if (p.cutout) |cs| {
            for (cs) |ct| {
                var pts: std.ArrayList(geom.Point) = .empty;
                for (ct.segments) |seg| app.flatten(a, &pts, seg, layout.model.figure_tolerance) catch {};
                cut.append(a, pts.items) catch return null;
            }
            if (p.stroke == null) continue;
            var q = p;
            q.fill = null;
            inked.append(a, q) catch return null;
        } else inked.append(a, p) catch return null;
    }
    var g = f;
    g.paths = inked.items;
    const shapes = layout.figure.ink(a, g, layout.model.figure_tolerance) catch return null;
    const fills = a.alloc(layout.art.Fill, shapes.len) catch return null;
    const tris = a.alloc([]const [3]geom.Point, shapes.len) catch return null;
    for (shapes, fills, tris) |sh, *c, *t| {
        c.* = switch (sh.paint.fill) {
            .solid, .image => sh.paint.fill,
            else => .{ .solid = .{ .r = 0, .g = 0, .b = 0, .a = 255 } },
        };
        const lines = a.alloc([]const geom.Point, sh.outline.wires.len) catch return null;
        for (sh.outline.wires, lines) |ct, *l| {
            var pts: std.ArrayList(geom.Point) = .empty;
            for (ct.segments) |seg| app.flatten(a, &pts, seg, layout.model.figure_tolerance) catch {};
            l.* = pts.items;
        }
        const region = geom.fill.nonzero(a, lines, layout.model.figure_tolerance * 0.1) catch {
            t.* = &.{};
            continue;
        };
        t.* = region.triangles;
    }
    // Its bounds are its whole ink's, as placement measures them.
    const bounds = if (cut.items.len == 0) layout.figure.inkBounds(shapes) else layout.figure.inkBounds(layout.figure.ink(a, f, layout.model.figure_tolerance) catch return null);
    return .{ .paths = f.paths.ptr, .bounds = bounds, .fills = fills, .tris = tris, .cutouts = cut.items };
}

/// Figure `fi`'s ink drawn into `ink` (mm in the shown space), at `alpha`.
fn drawFigureInk(area: dvui.Rect.Physical, fi: usize, ink: geom.Box, alpha: f32) void {
    drawFigureTris(area, figureTris(fi) orelse return, ink, alpha);
}

pub fn drawFigureTris(area: dvui.Rect.Physical, ft: FigureTris, ink: geom.Box, alpha: f32) void {
    const fb = ft.bounds;
    if (fb.isEmpty() or !(fb.width() > 0) or !(fb.height() > 0)) return;
    const sx = ink.width() / fb.width();
    const sy = ink.height() / fb.height();
    const lifo = dvui.currentWindow().lifo();
    const Index = dvui.Vertex.Index;
    for (ft.tris, ft.fills) |tris, fill| {
        const tex: ?dvui.Texture = if (fill == .image) canvas_paint.imageFileTexture(fill.image.image) else null;
        const col = if (tex != null) layout.art.Color{ .r = 255, .g = 255, .b = 255 } else fill.at(.{ .x = 0, .y = 0 }) orelse continue;
        const pma: dvui.Color.PMA = .fromColor(app.docColor(.{ .r = col.r, .g = col.g, .b = col.b, .a = col.a }).opacity(alpha * dvui.currentWindow().alpha));
        const batch = 20000;
        var from: usize = 0;
        while (from < tris.len) : (from += batch) {
            const part = tris[from..@min(from + batch, tris.len)];
            var tb = dvui.Triangles.Builder.init(lifo, 3 * part.len, 3 * part.len) catch return;
            defer tb.deinit(lifo);
            for (part, 0..) |t, j| {
                var v: [3]dvui.Point.Physical = undefined;
                for (t, &v) |q, *o| o.* = doc.state.view.toPx(area, .{ .x = ink.x0 + (q.x - fb.x0) * sx, .y = ink.y0 + (q.y - fb.y0) * sy });
                for (v, t) |pos, q| tb.appendVertex(.{ .pos = pos, .col = pma, .uv = if (tex != null) canvas_paint.uvOf(fill.image.uv, q) else @splat(0) });
                const i: Index = @intCast(3 * j);
                tb.appendTriangles(&canvas_paint.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
            }
            dvui.renderTriangles(tb.build_unowned(), tex) catch {};
        }
    }
    // Its cutouts, marked.
    if (ft.cutouts.len > 0) {
        const arena = dvui.currentWindow().arena();
        const loops = arena.alloc([]const geom.Point, ft.cutouts.len) catch return;
        for (ft.cutouts, loops) |l, *o| {
            const pts = arena.alloc(geom.Point, l.len) catch return;
            for (l, pts) |q, *p| {
                const v = doc.state.view.toPx(area, .{ .x = ink.x0 + (q.x - fb.x0) * sx, .y = ink.y0 + (q.y - fb.y0) * sy });
                p.* = .{ .x = v.x, .y = v.y };
            }
            o.* = pts;
        }
        const origin = doc.state.view.toPx(area, .{ .x = 0, .y = 0 });
        var style = canvas_paint.InfoFill.cutout();
        style.colour = style.colour.opacity(alpha);
        canvas_paint.infoFillPx(loops, .{ .x = origin.x, .y = origin.y }, style);
    }
}

/// The figures placed in space `space` on layer `layer`: their ink; the
/// chosen one's boundary.
fn drawFigurePlaces(area: dvui.Rect.Physical, space: usize, layer: layout.model.ObjectId) void {
    const sp = doc.state.model.spaces.items[space];
    const px = dvui.windowNaturalScale();
    for (sp.figure_places.items, 0..) |fp, k| {
        if ((if (fp.layer == .none) sp.base_layer else fp.layer) != layer) continue;
        if (doc.state.model.figureIndex(fp.figure)) |fi| {
            drawFigureInk(area, fi, fp.inkBox(), 1);
        } else {
            // Its figure removed: where it was.
            doc.state.view.rect(area, fp.inkBox()).stroke(.square, .{ .thickness = px, .color = .{ .color = app.colors.overflow } });
        }
        const sel = switch (doc.state.context) {
            .figure_place => |c| c.space == space and c.index == k,
            else => false,
        };
        if (!sel) continue;
        if (fp.border.fractions() != null) {
            const a = dvui.currentWindow().arena();
            const ol = fp.border.outline(a, fp.inkBox(), fp.margin) catch continue;
            const bd = Boundary.outline(a, ol, 0.1 / doc.state.view.ppm, .{ .x = 0, .y = 0 }) catch continue;
            canvas_tracks.haloBoundary(area, bd, app.colors.select);
        } else canvas_tracks.marchingBox(area, fp.box(), app.colors.select, 2 * px);
    }
}

/// The top-most placed figure of the shown space whose boundary holds `at`.
pub fn figurePlaceUnder(at: geom.Point) ?app.Context {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const sp = doc.state.model.spaces.items[doc.shown_space];
    var hit: ?app.Context = null;
    var hit_layer: usize = 0;
    for (sp.figure_places.items, 0..) |fp, k| {
        if (!canvas_pick.contains(fp.box(), at) or !layerOpen(doc.shown_space, fp.layer)) continue;
        const li = sp.layerIndex(fp.layer) orelse 0;
        if (hit == null or li >= hit_layer) {
            hit = .{ .figure_place = .{ .space = doc.shown_space, .index = k } };
            hit_layer = li;
        }
    }
    return hit;
}

/// Insert figure's ink box for a drag from `start` to `at`: the figure's
/// proportions, as large as the drag reaches on either axis, from
/// `start` the way the drag goes. Null for a drag too short to size it.
fn insertBox(from: geom.Point, at: geom.Point) ?geom.Box {
    const fi = doc.state.model.figureIndex(doc.insert_figure) orelse return null;
    const fb = doc.state.model.figures.items[fi].bounds();
    if (fb.isEmpty() or !(fb.width() > 0) or !(fb.height() > 0)) return null;
    const aspect = fb.width() / fb.height();
    const dx = at.x - from.x;
    const dy = at.y - from.y;
    if (@max(@abs(dx), @abs(dy)) * doc.state.view.ppm < 4 * dvui.windowNaturalScale()) return null;
    var w = @abs(dx);
    var h = @abs(dy);
    if (w < h * aspect) w = h * aspect else h = w / aspect;
    const x0 = if (dx < 0) from.x - w else from.x;
    const y0 = if (dy < 0) from.y - h else from.y;
    return .{ .x0 = x0, .y0 = y0, .x1 = x0 + w, .y1 = y0 + h };
}

/// While Insert figure is dragged: the ink in the box it will fill, and
/// the boundary round it.
pub fn drawInsertPreview(area: dvui.Rect.Physical, from: geom.Point, at: geom.Point) void {
    const px = dvui.windowNaturalScale();
    const b = insertBox(from, at) orelse return;
    if (doc.state.model.figureIndex(doc.insert_figure)) |fi| drawFigureInk(area, fi, b, 0.6);
    const g = layout.model.default_figure_margin;
    const outer: geom.Box = .{ .x0 = b.x0 - g, .y0 = b.y0 - g, .x1 = b.x1 + g, .y1 = b.y1 + g };
    doc.state.view.rect(area, outer).stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = app.colors.select } });
}

/// Insert figure let go: the figure placed in the box dragged (its ink
/// that size), or at its own size centred where clicked; it is then the
/// selection, and the tool done.
pub fn insertFigureFromDrag(from: geom.Point, at: geom.Point) void {
    doc.state.tool = .select;
    const fi = doc.state.model.figureIndex(doc.insert_figure) orelse return;
    const b = insertBox(from, at) orelse blk: {
        const fb = doc.state.model.figures.items[fi].bounds();
        const w = fb.width();
        const h = fb.height();
        break :blk geom.Box{ .x0 = from.x - w / 2, .y0 = from.y - h / 2, .x1 = from.x + w / 2, .y1 = from.y + h / 2 };
    };
    // Started on a panel: line art on it, made with it.
    if (panelUnderForFigure(from)) |pi| {
        const o = doc.state.model.panels.items[pi].origin;
        const ai = app.act(.placeFigureOnPanel, .{ pi, fi, geom.Point{ .x = b.x0 - o.x, .y = b.y0 - o.y }, b.width() }) catch {
            app.tell("The figure was not placed. ");
            return;
        };
        doc.state.context = .{ .art = .{ .panel = pi, .index = ai } };
        doc.selection.clearRetainingCapacity();
        if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        return;
    }
    const k = app.act(.placeFigure, .{ doc.shown_space, fi, geom.Point{ .x = b.x0, .y = b.y0 }, b.width(), newObjectLayer() }) catch {
        app.tell("The figure was not placed. ");
        return;
    };
    doc.state.context = .{ .figure_place = .{ .space = doc.shown_space, .index = k } };
    doc.selection.clearRetainingCapacity();
    if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
}

/// The smallest bounded panel shown whose box holds `at`: where Insert
/// figure puts the figure on the panel.
fn panelUnderForFigure(at: geom.Point) ?usize {
    var best: ?usize = null;
    var best_area: f64 = std.math.inf(f64);
    for (doc.state.model.panels.items, 0..) |p, pi| {
        _ = p;
        if (!app.shownPanel(pi)) continue;
        const b = app.panelBox(pi);
        if (!canvas_pick.contains(b, at)) continue;
        const ar = b.width() * b.height();
        if (ar < best_area) {
            best_area = ar;
            best = pi;
        }
    }
    return best;
}

/// What keeps its proportions when resized: a placed figure (its ink's,
/// inside its margin), or line art that is a figure's placement (its box's).
const Proportions = struct { aspect: f64, margin: f64 };

pub fn figureProportions(id: layout.model.ObjectId) ?Proportions {
    if (figurePlaceOf(id)) |fp| return if (fp.h > 0) .{ .aspect = fp.w / fp.h, .margin = fp.margin } else null;
    for (doc.state.model.panels.items) |p| for (p.art.items) |x| if (x.id == id and x.figure != .none) {
        const b = x.box();
        return if (b.height() > 0) .{ .aspect = b.width() / b.height(), .margin = 0 } else null;
    };
    return null;
}

/// A placement's boundary `b`, resized from `was` by `edges`, made to keep
/// its ink's proportions: the edge moved most decides; the edges not
/// moved stay (a side's middle handle: the other axis about its middle).
pub fn keepFigureProportions(pr: Proportions, was: geom.Box, b: geom.Box, edges: canvas_select.Edges) geom.Box {
    const aspect = pr.aspect;
    const g = pr.margin;
    const horiz = edges.left or edges.right;
    const vert = edges.bottom or edges.top;
    var w = @max(b.width() - 2 * g, 1e-3);
    var h = @max(b.height() - 2 * g, 1e-3);
    if (horiz and vert) {
        if (@abs(b.width() - was.width()) / @max(was.width(), 1e-9) >= @abs(b.height() - was.height()) / @max(was.height(), 1e-9)) h = w / aspect else w = h * aspect;
    } else if (horiz) h = w / aspect else w = h * aspect;
    var o = b;
    const W = w + 2 * g;
    const H = h + 2 * g;
    if (edges.left) o.x0 = o.x1 - W else if (edges.right) o.x1 = o.x0 + W else {
        const mx = (was.x0 + was.x1) / 2;
        o.x0 = mx - W / 2;
        o.x1 = mx + W / 2;
    }
    if (edges.bottom) o.y0 = o.y1 - H else if (edges.top) o.y1 = o.y0 + H else {
        const my = (was.y0 + was.y1) / 2;
        o.y0 = my - H / 2;
        o.y1 = my + H / 2;
    }
    return o;
}

/// Border (Box or Dubins), its least radius, and Apply, for the
/// placement `obj` bordered by `b`, in the current group.
pub fn borderProps(obj: layout.model.ObjectId, b: layout.model.FigureBorder, n: usize) void {
    if (doc.border_pending.obj != obj) doc.border_pending = .{ .obj = obj, .kind = b.kind, .radius = b.radius };
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
        defer row.deinit();
        app.propName("Border");
        const names = [_][]const u8{ "Box", "Dubins" };
        var choice: usize = @backingInt(doc.border_pending.kind);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n })) doc.border_pending.kind = @fromBackingInt(@intCast(choice));
    }
    if (doc.border_pending.kind == .dubins) {
        var rb: [32]u8 = undefined;
        if (app.sizesProp("Min radius, mm", std.fmt.bufPrint(&rb, "{d:.2}", .{doc.border_pending.radius}) catch "", n + 1)) |list| if (list.len == 1) {
            if (list[0] >= 0) doc.border_pending.radius = list[0] else app.tell("A radius cannot be negative. ");
        };
    }
    app.keyButton(@src(), "apply-border", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

pub fn figurePlaceProperties(space: usize, index: usize) void {
    const saved_group = app.pushGroup("figure-place");
    defer app.popGroup(saved_group);
    const fp = figurePlaceAt(space, index) orelse return;
    const fname = if (doc.state.model.figureIndex(fp.figure)) |fi| doc.state.model.figures.items[fi].name else "(removed)";
    app.propText("Figure", "{s}", .{fname}, 1);
    if (canvas_layers.layerChoice(space, fp.layer, 2)) |l| app.act(.setFigurePlace, .{ space, index, fp.at, fp.w, fp.margin, l }) catch {};
    app.propText("Place", "({d:.2}, {d:.2}) mm", .{ fp.at.x, fp.at.y }, 3);
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Width, mm", std.fmt.bufPrint(&buf, "{d:.2}", .{fp.w}) catch "", 4)) |list| if (list.len == 1) {
        app.act(.setFigurePlace, .{ space, index, fp.at, list[0], fp.margin, fp.layer }) catch {
            app.tell("A width must be more than 0. ");
        };
    };
    app.propText("Height", "{d:.2} mm (keeps its proportions)", .{fp.h}, 5);
    app.keyButton(@src(), "show-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    var mb: [32]u8 = undefined;
    if (app.sizesProp("Margin, mm", std.fmt.bufPrint(&mb, "{d:.2}", .{fp.margin}) catch "", 6)) |list| if (list.len == 1) {
        app.act(.setFigurePlace, .{ space, index, fp.at, fp.w, list[0], fp.layer }) catch {
            app.tell("A margin cannot be negative. ");
        };
    };
    borderProps(fp.id, fp.border, 7);
    app.keyButton(@src(), "remove-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// Space `space`'s layers, bottom first, each at its opacity: its images,
/// views and panels on that layer.
pub fn drawSpace(area: dvui.Rect.Physical, space: usize, depth: usize) void {
    if (space >= doc.state.model.spaces.items.len) return;
    for (0..doc.state.model.spaces.items[space].layers.items.len) |li| drawSpaceLayer(area, space, depth, li);
}

/// Layer `li` of space `space`, at its opacity (nothing when hidden).
fn drawSpaceLayer(area: dvui.Rect.Physical, space: usize, depth: usize, li: usize) void {
    const l = doc.state.model.spaces.items[space].layers.items[li];
    if (!l.visible) return;
    const prev = dvui.alpha(@floatCast(l.opacity));
    defer dvui.alphaSet(prev);
    drawImages(area, space, l.id, l.blend);
    if (li == 0) app.drawGenerated(area, space);
    drawFigurePlaces(area, space, l.id);
    canvas_insets.drawViews(area, space, depth, l.id);
    drawSpacePanels(area, space, l.id);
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
        if (i < n) drawSpaceLayer(area, space, 0, i);
    }
    // The guide's current beat over it all (plan 13).
    app.guideSpaceDraw(area, space);
}

fn drawViewLayer(area: dvui.Rect.Physical, space: usize, v: ViewLayer, active: bool) void {
    if (!v.shown()) return;
    switch (v) {
        .grid => drawGrid(area),
        .axes => drawAxes(area),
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
        const visible = for (sp.layers.items) |l| {
            if (l.id == lid) break l.visible;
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
fn sdlBlend(b: layout.model.Blend) dvui.backend.c.SDL_BlendMode {
    const c = dvui.backend.c;
    return switch (b) {
        .normal => c.SDL_ComposeCustomBlendMode(c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD, c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD),
        // src·dst + dst·(1 − src alpha)
        .multiply => c.SDL_ComposeCustomBlendMode(c.SDL_BLENDFACTOR_DST_COLOR, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD, c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD),
        // src + dst·(1 − src)
        .screen => c.SDL_ComposeCustomBlendMode(c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_COLOR, c.SDL_BLENDOPERATION_ADD, c.SDL_BLENDFACTOR_ONE, c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c.SDL_BLENDOPERATION_ADD),
    };
}

/// The images of space `space` on layer `layer`, at their physical size,
/// blended as the layer says.
fn drawImages(area: dvui.Rect.Physical, space: usize, layer: layout.model.ObjectId, blend: layout.model.Blend) void {
    const sp = doc.state.model.spaces.items[space];
    const px = dvui.windowNaturalScale();
    for (sp.images.items, 0..) |im, ii| {
        if ((if (im.layer == .none) sp.base_layer else im.layer) != layer) continue;
        const r = doc.state.view.rect(area, im.box());
        const src: dvui.ImageSource = .{ .imageFile = .{ .bytes = im.data, .name = im.name } };
        const tex = src.getTexture() catch {
            r.stroke(.square, .{ .thickness = px, .color = .{ .color = app.colors.overflow } });
            continue;
        };
        if (dvui.backend.kind == .sdl3) _ = dvui.backend.c.SDL_SetTextureBlendMode(@ptrCast(@alignCast(tex.ptr)), sdlBlend(blend));
        // The layer's opacity in the image's own colour: drawing may be
        // replayed after the current alpha is back to 1.
        const a = dvui.currentWindow().alpha;
        dvui.alphaSet(1);
        // The display's white level dims it; its gamma cannot reach pixels.
        dvui.renderTexture(tex, .{ .r = r, .s = px }, .{ .colormod = app.docColor(.{ .r = 255, .g = 255, .b = 255 }).opacity(a) }) catch {};
        dvui.alphaSet(a);
        const sel = switch (doc.state.context) {
            .image => |c| c.space == space and c.index == ii,
            else => false,
        };
        if (sel) canvas_tracks.marchingBox(area, im.box(), app.colors.select, 2 * px);
    }
}

/// The top-most image of the shown space under `at` on an open layer.
pub fn imageUnder(at: geom.Point) ?app.Context {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const sp = doc.state.model.spaces.items[doc.shown_space];
    var hit: ?app.Context = null;
    var hit_layer: usize = 0;
    for (sp.images.items, 0..) |im, ii| {
        if (!canvas_pick.contains(im.box(), at) or !layerOpen(doc.shown_space, im.layer)) continue;
        const li = sp.layerIndex(im.layer) orelse 0;
        if (hit == null or li >= hit_layer) {
            hit = .{ .image = .{ .space = doc.shown_space, .index = ii } };
            hit_layer = li;
        }
    }
    return hit;
}

/// The layer flags of layer `li` of space `space`, as text lines.
pub fn layerFlags(space: usize, li: usize, n: usize) void {
    for (doc.state.layer_issues) |iss| {
        if (iss.space != space or iss.layer != li) continue;
        const sp = doc.state.model.spaces.items[space];
        const l = sp.layers.items[li];
        var buf: [160]u8 = undefined;
        const text = switch (iss.kind) {
            .blend_ignored => std.fmt.bufPrint(&buf, "Opacity and blending mean nothing to {s}: what is made ignores them.", .{@tagName(l.output)}) catch "",
            .low_resolution => std.fmt.bufPrint(&buf, "{s} prints at {d:.0} dpi, under {d:.0}.", .{ sp.images.items[iss.image.?].name, sp.images.items[iss.image.?].dpi(), layout.model.min_print_dpi }) catch "",
        };
        // Wrapped: a flag is read in full.
        var tl = dvui.textLayout(@src(), .{}, .{ .id_extra = n + 100 * @as(usize, @backingInt(iss.kind)) + (iss.image orelse 0), .expand = .horizontal, .background = false, .margin = .{ .y = 4 } });
        tl.addText(text, .{ .color_text = .{ .color = app.colors.overflow } });
        tl.deinit();
    }
}

// Manufacturing plans and the manufacturing view ---------------------------------
//
// A plan (layout's manufacture.zig) says what a product's parts are made of
// and the operations that make them. Its properties are the plan's editor:
// its parts, each with a material; its operations in order, each a process
// over stackup layers of the parts, with the colour it gives on each (from
// what that process can give on that material); the warnings. A
// manufacturing view shows the parts as the plan makes them, from above,
// each operation a layer shown or hidden; a 3D view through OCCT is to
// follow (blueprint "Manufacturing visualization through OCCT").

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

/// The canvas's axes through its origin, faint, with a mark at the origin.
/// View › Grid: graph paper behind the canvas (grid.zig).
/// How grids are drawn (a preference, kept in the settings): lines, dots
/// or pluses. Whether a canvas or frame has a grid, and its spacing, are
/// the document's (`Space.overlays`, `Space.grid_spacing`).
pub var grid_mode: bg_grid.Mode = .lines;

pub fn gridLook() bg_grid.Mode {
    return if (grid_mode == .none) .lines else grid_mode;
}

/// The grid's levels in the shown space, document units: adaptive
/// decades, or the space's own spacing (lines at it, stronger every ten).
pub fn gridLevels(lo: f64, buf: []bg_grid.Level) []bg_grid.Level {
    const unit_mm = 1 / app.docUnits().perMm();
    const px_per_unit = doc.state.view.ppm * unit_mm;
    const spacing = if (doc.shown_space < doc.state.model.spaces.items.len) doc.state.model.spaces.items[doc.shown_space].grid_spacing else 0;
    if (spacing > 0) return bg_grid.fixed(spacing / unit_mm, px_per_unit, lo, buf);
    return bg_grid.levels(px_per_unit, lo, canvas_events.gridScale(), buf);
}

/// One rectangle of the grid, device pixels, and its colour.
const GridQuad = struct { r: dvui.Rect.Physical, col: dvui.Color.PMA };

/// The background grid across `area`, under everything drawn on it: in the
/// document's units, each line one device pixel wide on the pixel grid
/// (or a dot at each crossing), all of it in a few batched draws.
pub fn drawGrid(area: dvui.Rect.Physical) void {
    if (!(doc.state.view.ppm > 0)) return;
    const look = gridLook();
    const unit_mm = 1 / app.docUnits().perMm();
    const lo = if (look == .lines) bg_grid.fade_lo else bg_grid.dots_lo;
    var buf: [8]bg_grid.Level = undefined;
    const lv = gridLevels(lo, &buf);
    if (lv.len == 0) return;
    const a = dvui.currentWindow().arena();
    var quads: std.ArrayList(GridQuad) = .empty;
    // The visible span, document units.
    const tl = doc.state.view.toMm(area, .{ .x = area.x, .y = area.y });
    const br = doc.state.view.toMm(area, .{ .x = area.x + area.w, .y = area.y + area.h });
    const x0 = tl.x / unit_mm;
    const x1 = br.x / unit_mm;
    const y0 = br.y / unit_mm;
    const y1 = tl.y / unit_mm;
    const t: f32 = @max(1, @round(dvui.windowNaturalScale()));
    const Ctx = struct {
        a: std.mem.Allocator,
        quads: *std.ArrayList(GridQuad),
        area: dvui.Rect.Physical,
        unit_mm: f64,
        t: f32,
        vertical: bool,

        fn col(s: f32) dvui.Color.PMA {
            return .fromColor(app.colors.grid.opacity(app.colors.grid_major * s));
        }

        fn line(c: @This(), at: f64, s: f32) void {
            const p = doc.state.view.toPx(c.area, if (c.vertical) .{ .x = at * c.unit_mm, .y = 0 } else .{ .x = 0, .y = at * c.unit_mm });
            // On the pixel grid: crisp at any pan.
            const r: dvui.Rect.Physical = if (c.vertical)
                .{ .x = @floor(p.x), .y = c.area.y, .w = c.t, .h = c.area.h }
            else
                .{ .x = c.area.x, .y = @floor(p.y), .w = c.area.w, .h = c.t };
            c.quads.append(c.a, .{ .r = r, .col = col(s) }) catch {};
        }
    };
    if (look == .lines) {
        const base: Ctx = .{ .a = a, .quads = &quads, .area = area, .unit_mm = unit_mm, .t = t, .vertical = true };
        bg_grid.lines(lv, x0, x1, base, Ctx.line);
        var h = base;
        h.vertical = false;
        bg_grid.lines(lv, y0, y1, h, Ctx.line);
    } else {
        // Dots at the crossings, each at the strength of the coarsest
        // decade both its lines are on.
        const d: f32 = @max(2, @round(2 * dvui.windowNaturalScale()));
        for (lv, 0..) |l, k| {
            if (l.strength <= 0) continue;
            // Never more dots than a screen could show (a view gone wrong).
            if (!((x1 - x0) / l.step <= bg_grid.max_lines and (y1 - y0) / l.step <= bg_grid.max_lines)) continue;
            const coarser = k + 1 < lv.len;
            var i: i64 = @intFromFloat(@ceil(x0 / l.step));
            while (@as(f64, @floatFromInt(i)) * l.step <= x1) : (i += 1) {
                var j: i64 = @intFromFloat(@ceil(y0 / l.step));
                while (@as(f64, @floatFromInt(j)) * l.step <= y1) : (j += 1) {
                    if (coarser and @mod(i, l.ratio) == 0 and @mod(j, l.ratio) == 0) continue;
                    const p = doc.state.view.toPx(area, .{ .x = @as(f64, @floatFromInt(i)) * l.step * unit_mm, .y = @as(f64, @floatFromInt(j)) * l.step * unit_mm });
                    // A dot is a few pixels where a line is a long run of them:
                    // it needs more contrast to read.
                    const dot: dvui.Color.PMA = .fromColor(app.colors.grid.opacity(@min(0.85, 3 * app.colors.grid_major * @sqrt(l.strength))));
                    if (look == .pluses) {
                        // A plus: two short bars a line's width, crossing.
                        const arm = 3 * d;
                        quads.append(a, .{ .r = .{ .x = @floor(p.x - arm / 2), .y = @floor(p.y), .w = arm, .h = t }, .col = dot }) catch {};
                        quads.append(a, .{ .r = .{ .x = @floor(p.x), .y = @floor(p.y - arm / 2), .w = t, .h = arm }, .col = dot }) catch {};
                    } else quads.append(a, .{ .r = .{ .x = @floor(p.x - d / 2), .y = @floor(p.y - d / 2), .w = d, .h = d }, .col = dot }) catch {};
                }
            }
        }
    }
    // Vertex indices may be 16-bit: in batches.
    const Index = dvui.Vertex.Index;
    const batch = 12000;
    const lifo = dvui.currentWindow().lifo();
    var from: usize = 0;
    while (from < quads.items.len) : (from += batch) {
        const part = quads.items[from..@min(from + batch, quads.items.len)];
        var b = dvui.Triangles.Builder.init(lifo, 4 * part.len, 6 * part.len) catch return;
        defer b.deinit(lifo);
        for (part, 0..) |q, k| {
            const r = q.r;
            b.appendVertex(.{ .pos = .{ .x = r.x, .y = r.y }, .col = q.col });
            b.appendVertex(.{ .pos = .{ .x = r.x, .y = r.y + r.h }, .col = q.col });
            b.appendVertex(.{ .pos = .{ .x = r.x + r.w, .y = r.y + r.h }, .col = q.col });
            b.appendVertex(.{ .pos = .{ .x = r.x + r.w, .y = r.y }, .col = q.col });
            const i: Index = @intCast(4 * k);
            b.appendTriangles(&.{ i, i + 1, i + 2, i, i + 2, i + 3 });
        }
        dvui.renderTriangles(b.build_unowned(), null) catch {};
    }
}

pub fn drawAxes(area: dvui.Rect.Physical) void {
    const px = dvui.windowNaturalScale();
    const o = doc.state.view.toPx(area, .{ .x = 0, .y = 0 });
    const axis: dvui.ColorOrGradient = .{ .color = app.colors.guide.opacity(0.3) };
    if (o.y >= area.y and o.y <= area.y + area.h) dvui.Path.stroke(.{ .points = &.{ .{ .x = area.x, .y = o.y }, .{ .x = area.x + area.w, .y = o.y } } }, .{ .thickness = px, .color = axis });
    if (o.x >= area.x and o.x <= area.x + area.w) dvui.Path.stroke(.{ .points = &.{ .{ .x = o.x, .y = area.y }, .{ .x = o.x, .y = area.y + area.h } } }, .{ .thickness = px, .color = axis });
    const r: f32 = 4 * px;
    const mark: dvui.ColorOrGradient = .{ .color = app.colors.guide.opacity(0.7) };
    dvui.Path.stroke(.{ .points = &.{ .{ .x = o.x - r, .y = o.y }, .{ .x = o.x + r, .y = o.y } } }, .{ .thickness = 1.5 * px, .color = mark });
    dvui.Path.stroke(.{ .points = &.{ .{ .x = o.x, .y = o.y - r }, .{ .x = o.x, .y = o.y + r } } }, .{ .thickness = 1.5 * px, .color = mark });
}

// Snaps a worksheet point to the 1 mm grid the add panel tool uses. A
// panel starts on the sheet but may be drawn past its edge, flagged.
// Snapping to the grid ------------------------------------------------------
//
// A drag puts what it moves on the grid: the engaged point (or a resize
// handle's edges, a moved selection's or panel's origin, a new panel's,
// track's or line art's corners) goes to the nearest line of the finest
// units the grid shows at the zoom (the nudge's minor unit), so the step
// follows the zoom and the document's units (inches by ruler fractions).
// Guides mark the lines it is on while it is dragged. Alt held flips it
// (snapping while it is held if off, free if on; the owner, 2026-12-01); View › Snap to grid (%) turns it
// off; no grid shown, no snapping.

/// This operation's buttons (each an action's effect on the context).
pub const handlers = [_]app.ButtonHandler{
    // A panel's grids.
    app.handler("panel.grids.*", struct {
        fn f(arg: i32) void {
            const pi = app.contextPanel() orelse return;
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = @intCast(arg) } };
        }
    }.f),
    app.handler("panel.grids.add-grid", struct {
        fn f(_: i32) void {
            const pi = app.contextPanel() orelse return;
            const panel = doc.state.model.panels.items[pi];
            // Points 13 mm apart filling the ink area, from its top-left.
            const step: f64 = 13.0;
            const inner_w = panel.w - panel.margins.left - panel.margins.right;
            const inner_h = panel.h - panel.margins.top - panel.margins.bottom;
            const cols: u32 = @intFromFloat(@max(1, @floor(inner_w / step)));
            const rows: u32 = @intFromFloat(@max(1, @floor(inner_h / step)));
            const origin: geom.Point = .{ .x = panel.margins.left + step / 2, .y = panel.h - panel.margins.top - step / 2 };
            const gi = app.act(.addGrid, .{ Parent{ .panel = pi }, origin, layout.model.GridShape{ .cols = cols, .rows = rows, .pitch_x = step, .pitch_y = step } }) catch {
                app.tell("The grid could not be added. ");
                return;
            };
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = gi } };
        }
    }.f),
    app.handler("grid.make-a-legend-sheet", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            var nb: [96]u8 = undefined;
            const name = doc.state.model.freshName(&nb, .sheets, "Legends");
            if (app.act(.makeSheet, .{ name, doc.state.model.gridsIn(g.parent)[g.index].id })) |id| {
                doc.state.context = .{ .sheet = id };
                // Beside the canvas, to see its edits.
                app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
                app.tell("Sheet made, open beside the canvas: the keys' legends now come from it. ");
            } else |_| app.tell("The sheet was not made. ");
        }
    }.f),
    app.handler("grid.show-the-grid-it-follows", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            const link = doc.state.model.gridsIn(g.parent)[g.index].link;
            if (doc.state.model.findGrid(link)) |src| doc.state.context = .{ .grid = .{ .parent = src.parent, .index = src.index } };
        }
    }.f),
    app.handler("grid.stamp.*.fill-empty-points", struct {
        fn f(arg: i32) void {
            const g = app.contextGrid() orelse return;
            const made = app.act(.fillGrid, .{ g.parent, g.index, @as(usize, @intCast(arg)) }) catch 0;
            var buf: [64]u8 = undefined;
            app.tell(dvui.currentWindow().arena().dupe(u8, std.fmt.bufPrint(&buf, "{d} placed. ", .{made}) catch "") catch "");
        }
    }.f),
    app.handler("grid.stamp.*.remove-stamp", struct {
        fn f(arg: i32) void {
            const g = app.contextGrid() orelse return;
            app.act(.removeStamp, .{ g.parent, g.index, @as(usize, @intCast(arg)) }) catch {};
        }
    }.f),
    app.handler("grid.add-stamp.parts", struct {
        fn f(_: i32) void {
            app.addStampKind("Parts", .part, 0.75, 0.75, 0);
        }
    }.f),
    app.handler("grid.add-stamp.holes", struct {
        fn f(_: i32) void {
            app.addStampKind("Holes", .hole, 0.85, 0.85, 0);
        }
    }.f),
    app.handler("grid.add-stamp.legends", struct {
        fn f(_: i32) void {
            app.addStampKind("Legends", .legend, 0.8, 0.25, 0.6);
        }
    }.f),
    app.handler("grid.remove-grid", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            app.act(.removeGrid, .{ g.parent, g.index }) catch return;
            doc.state.context = app.parentContext(g.parent);
        }
    }.f),
    // A tile on a grid.
    app.handler("instance.grid", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            doc.state.context = .{ .grid = .{ .parent = at.parent, .index = at.grid } };
        }
    }.f),
    app.handler("instance.bind-to-the-nearest-point", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            const inst = doc.state.model.gridsIn(at.parent)[at.grid].instances.items[at.index];
            const c = inst.loose orelse return;
            const sh = doc.state.model.gridShape(at.parent, at.grid);
            if (sh.fill) {
                const n = doc.state.model.nearestGridNode(at.parent, at.grid, c, std.math.inf(f64)) orelse return app.tell("The grid fill has no points. ");
                app.act(.bindInstance, .{ at.parent, at.grid, at.index, n.col, n.row }) catch app.tell("It does not fit on the grid. ");
                return;
            }
            const o = doc.state.model.gridPoint(at.parent, at.grid, 0, 0);
            const col = @min(@as(f64, @floatFromInt(sh.cols - inst.cols)), @max(0, @round((c.x - o.x) / sh.stepX())));
            const row = @min(@as(f64, @floatFromInt(sh.rows - inst.rows)), @max(0, @round((o.y - c.y) / sh.stepY())));
            app.act(.bindInstance, .{ at.parent, at.grid, at.index, @as(u32, @intFromFloat(col)), @as(u32, @intFromFloat(row)) }) catch {
                app.tell("It does not fit on the grid. ");
            };
        }
    }.f),
    app.handler("instance.remove-from-the-grid", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            app.act(.removeInstance, .{ at.parent, at.grid, at.index }) catch return;
            doc.state.context = .{ .grid = .{ .parent = at.parent, .index = at.grid } };
        }
    }.f),
};
