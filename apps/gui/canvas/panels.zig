const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const canvas_run = @import("run.zig");
const refId = layout.model.refId;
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
const writing = @import("../writing.zig");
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
const canvas_paint = @import("paint.zig");
const app = @import("../main.zig");
const canvas_colours = @import("colours.zig");
const canvas_transform = @import("transform.zig");
const canvas_layers = @import("layers.zig");
const canvas_insets = @import("insets.zig");
const canvas_events = @import("events.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_panel_edit = @import("panel_edit.zig");

/// The margins as translucent bands inside the sheet's edge, and the ink
/// area's boundary as a thin line.
pub fn drawMargins(area: dvui.Rect.Physical, sheet: layout.model.Sheet) void {
    const px = dvui.windowNaturalScale();
    const s = sheet.box();
    const ink = sheet.inkArea();
    const band: dvui.ColorOrGradient = .{ .color = canvas_colours.now.margin.opacity(0.10) };
    for ([_]geom.Box{
        .{ .x0 = s.x0, .y0 = s.y0, .x1 = ink.x0, .y1 = s.y1 },
        .{ .x0 = ink.x1, .y0 = s.y0, .x1 = s.x1, .y1 = s.y1 },
        .{ .x0 = ink.x0, .y0 = ink.y1, .x1 = ink.x1, .y1 = s.y1 },
        .{ .x0 = ink.x0, .y0 = s.y0, .x1 = ink.x1, .y1 = ink.y0 },
    }) |b| {
        if (b.width() > 0 and b.height() > 0) doc.state.view.rect(area, b).fill(.square, .{ .color = band });
    }
    doc.state.view.rect(area, ink).stroke(.square, .{ .thickness = px, .color = .{ .color = canvas_colours.now.margin.opacity(0.7) } });
}

/// Panel `pi`'s compliance issue, if it has one.
pub fn panelIssue(pi: usize) ?layout.drc.PanelIssue {
    for (doc.state.panel_issues) |i| if (i.panel == pi) return i;
    return null;
}

/// A panel's margins as a light translucent band inside its outline, and
/// its ink area's boundary as a thin line.
pub fn drawPanelMargins(area: dvui.Rect.Physical, pi: usize) void {
    const px = dvui.windowNaturalScale();
    const p = doc.state.model.panels.items[pi].*;
    const b = p.box(.{ .x = 0, .y = 0 });
    const ink = p.content.margins.inset(b);
    const to = doc.state.model.frameIn(.{ .panel = pi });
    const band: dvui.ColorOrGradient = .{ .color = canvas_colours.now.margin.opacity(0.07) };
    for ([_]geom.Box{
        .{ .x0 = b.x0, .y0 = b.y0, .x1 = ink.x0, .y1 = b.y1 },
        .{ .x0 = ink.x1, .y0 = b.y0, .x1 = b.x1, .y1 = b.y1 },
        .{ .x0 = ink.x0, .y0 = ink.y1, .x1 = ink.x1, .y1 = b.y1 },
        .{ .x0 = ink.x0, .y0 = b.y0, .x1 = ink.x1, .y1 = ink.y0 },
    }) |r| {
        if (r.width() > 0 and r.height() > 0) fillMapped(area, r, to, band);
    }
    if (ink.width() > 0 and ink.height() > 0) dvui.Path.stroke(.{ .points = canvas_tracks.mappedBoxPx(area, to, ink)[0..4] }, .{ .thickness = px, .color = .{ .color = canvas_colours.now.margin.opacity(0.45) }, .closed = true });
}

/// Box `b` filled as `map` shows it.
fn fillMapped(area: dvui.Rect.Physical, b: geom.Box, map: geom.Affine, colour: dvui.ColorOrGradient) void {
    if (canvas_select.moves(map)) return doc.state.view.rect(area, layout.model.mappedBox(b, map)).fill(.square, .{ .color = colour });
    var q = canvas_tracks.mappedBoxPx(area, map, b);
    // Wound one way, however it is mirrored.
    if (map.a * map.d - map.b * map.c > 0) std.mem.reverse(dvui.Point.Physical, q[0..4]);
    dvui.Path.fillConvex(.{ .points = q[0..4] }, .{ .color = colour });
}

/// Panel `pi`'s folds in its Properties (plan 8): none, a bifold either
/// way or a quad-fold, and the hinges' gap.
pub fn panelFoldProps(pi: usize) void {
    const p = doc.state.model.panels.items[pi].*;
    const F = layout.model.Fold;
    const presets = [_]F.Preset{ .none, .bifold_upright, .bifold_level, .quad };
    const names = [_][]const u8{ "None", "Bifold, upright", "Bifold, level", "Quad-fold", "Custom" };
    const gap: f64 = if (p.part.folds.len > 0) p.part.folds[0].gap else 4;
    const ar = dvui.currentWindow().arena();
    var current: usize = 4;
    for (presets, 0..) |pr, j| {
        const want = F.preset(ar, pr, p.wMm(), p.hMm(), gap) catch continue;
        if (want.len == p.part.folds.len and for (want, p.part.folds) |x, y| {
            if (x.upright != y.upright or @abs(x.at - y.at) > 1e-6 or @abs(x.gap - y.gap) > 1e-6) break false;
        } else true) current = j;
    }
    const shown = if (current == 4) names[0..5] else names[0..4];
    if (app.choiceRow(app.asElement("panel.folds"), shown, current, 33)) |c| if (c < 4) {
        const f = F.preset(ar, presets[c], p.wMm(), p.hMm(), gap) catch return;
        app.act(.setPanelFolds, .{ pi, f }) catch app.tell("Those folds do not fit the panel. ");
    };
    if (p.part.folds.len > 0) if (canvas_grids.numberProp(app.asElement("panel.hinge-gap"), gap, 0, 50, 34)) |v| {
        const f = ar.dupe(F, p.part.folds) catch return;
        for (f) |*x| x.gap = v;
        app.actM(app.mergeKey(.{ "hinge gap", pi }), .setPanelFolds, .{ pi, f }) catch app.tell("That gap does not fit. ");
    };
}

/// Panel `pi`'s folds (plan 8): each hinge's gap a faint band, its line
/// in the construction style; never printed.
pub fn drawPanelFolds(area: dvui.Rect.Physical, pi: usize) void {
    const p = doc.state.model.panels.items[pi].*;
    if (p.part.folds.len == 0) return;
    const px = dvui.windowNaturalScale();
    const to = doc.state.model.frameIn(.{ .panel = pi });
    for (p.part.folds) |f| {
        if (f.gap > 0) fillMapped(area, f.band(p.wMm(), p.hMm()), to, .{ .color = canvas_colours.now.fold.opacity(0.12) });
        const p0: geom.Point = if (f.upright) .{ .x = f.at, .y = 0 } else .{ .x = 0, .y = f.at };
        const p1: geom.Point = if (f.upright) .{ .x = f.at, .y = p.hMm() } else .{ .x = p.wMm(), .y = f.at };
        const pts = [_]dvui.Point.Physical{ doc.state.view.toPx(area, to.apply(p0)), doc.state.view.toPx(area, to.apply(p1)) };
        construction_style.line(&pts, canvas_colours.now.fold, 1.5 * px);
    }
}

fn inMargin(pi: Parent, tile: ?TileId, slot: usize, run_region: ?usize) bool {
    for (doc.state.intrusions) |i| if (i.parent.eql(pi) and i.tile == tile and i.slot == slot and i.run_region == run_region) return true;
    return false;
}

/// Tiles and legends of panel `pi`, moved onto the worksheet.
pub fn drawPanel(area: dvui.Rect.Physical, pi: Parent, placed: *const layout.place.Placed) void {
    const px = dvui.windowNaturalScale();
    const radius: f32 = @floatCast(1.0 * doc.state.view.ppm);
    const o = app.parentOrigin(pi);
    // While text is typed, the scaffolding steps back (the owner,
    // 2026-11-23): each content layout is a soft band around where its
    // content may go, with no outlines; holding Ctrl shows them again.
    const quiet = canvas_tracks.quietText();
    // The flow editor's galley is content only (the owner, 2026-12-05):
    // no bands, outlines or tints.
    const galley = flow_view.galleyShown();
    // Every track's band, faintly, so empty tracks show where tiles go.
    for (placed.tracks) |t| {
        if (quiet or galley) break;
        // A dial's labels are its own, not scaffolding to fill.
        if (t.parent.eql(pi) and t.member < doc.state.model.regionsIn(pi).len and doc.state.model.regionsIn(pi)[t.member].dial.obj() != null) continue;
        // Past the panel's edge: in the warning colour.
        const outside = for (placed.issues) |i| {
            if (i.kind == .region_outside and i.region == t.region) break true;
        } else false;
        // Past its track's soft area: in the warning colour, lighter.
        const past_soft = for (placed.issues) |i| {
            if (i.kind == .past_soft_area and i.region == t.region and i.row == t.track) break true;
        } else false;
        const colour = if (outside) canvas_colours.now.problem else if (past_soft) canvas_colours.now.problem.opacity(0.5) else canvas_colours.now.track.opacity(0.45);
        const seg_px = canvas_tracks.mappedBoxPx(area, sheet_view.sheetMap(pi, t), sheet_view.onSheet(pi, t.unmapped()));
        construction_style.line(&seg_px, colour, if (outside) 1.5 * px else px);
    }
    // Every track's full extent, which its rows or columns expand into,
    // as a thin outline (a segment's length centred on its path, as far
    // across as the space it was drawn out for): faint, and stronger for
    // the context's track.
    const soft_region: ?usize = switch (doc.state.context) {
        .region => |r| if (r.parent.eql(pi)) r.region else null,
        .row => |r| if (flow_view.placedTrack(r.parent, r.region, r.row)) |pt| (if (pt.parent.eql(pi)) pt.member else null) else (if (r.parent.eql(pi)) r.region else null),
        else => null,
    };
    for (0..doc.state.model.regionsIn(pi).len) |ri| {
        if (galley) break;
        const on = soft_region != null and soft_region.? == ri;
        if (!on and doc.state.model.regionsIn(pi)[ri].dial.obj() != null) continue;
        if (quiet) {
            canvas_tracks.contentBand(area, pi, ri, on);
            continue;
        }
        canvas_tracks.guideOutline(area, canvas_tracks.trackOutline(pi, ri), canvas_colours.now.track.opacity(if (on) 0.8 else 0.45), px);
    }
    // Flow marks are a view layer of their own; a document without spaces
    // (no layer stack) draws them with its panels.
    if (doc.state.model.spaces.items.len == 0) canvas_select.drawThreads(area, pi, placed);
    canvas_grids.drawGrids(area, pi);
    for (placed.tiles) |t| {
        const in_context = app.inContext(pi, t);
        // Bound to a grid: a hole is outlined in the panel's edge colour;
        // a legend's box shows faintly while editing (its label is drawn
        // with the others).
        if (t.grid) |role| if (role != .part) {
            const sel = in_context and doc.state.context == .tile;
            if (role == .hole) {
                // A hole: marked as one; its outline is the panel body's
                // unless it is in context (or there is no body).
                const pieces = app.flatTile(&doc.state.flat, t.shapes) catch &.{};
                var style = canvas_paint.InfoFill.cutout();
                if (!in_context and placed.body != null) style.edge = 0;
                if (in_context) style.colour = canvas_colours.now.selected;
                for (pieces) |piece| canvas_paint.infoFill(area, piece.lines, o, style);
            } else {
                canvas_tracks.guideBox(area, sheet_view.onSheet(pi, t.pitch_box), if (in_context) canvas_colours.now.selected else canvas_colours.now.track.opacity(0.45), px);
            }
            if (sel) canvas_tracks.marchingBox(area, sheet_view.onSheet(pi, t.pitch_box), canvas_colours.now.selected, 1.5 * px);
            continue;
        };
        // A blank (a spacer tile): a faint outline while editing, nothing in
        // output.
        if (t.spacer) {
            const sel = in_context and doc.state.context == .tile;
            canvas_tracks.guideBox(area, sheet_view.onSheet(pi, t.pitch_box), if (sel) canvas_colours.now.selected else canvas_colours.now.track.opacity(0.4), (if (sel) @as(f32, 2) else 1) * px);
            continue;
        }
        // The galley shows content, not problems (they show where the flow is placed).
        const flagged: Flags = if (galley) .{} else tileFlag(placed, t.id);
        const body = doc.state.view.rect(area, sheet_view.onSheet(pi, t.body));
        const face = doc.state.view.rect(area, sheet_view.onSheet(pi, t.face));
        // The tile's art, as placement stretched it: fills, then edges.
        const pieces = app.flatTile(&doc.state.flat, t.shapes) catch &.{};
        for (pieces) |piece| {
            if (piece.shape.paint.fill != .none) canvas_paint.fillRegion(area, piece.region, o, .of(piece.shape.paint));
            const edge = piece.shape.paint.edge orelse continue;
            const width: f32 = @max(px, @as(f32, @floatCast(piece.shape.paint.edge_width * doc.state.view.ppm)));
            for (piece.lines) |line| app.strokeLoop(area, line, o, width, app.lineColor(.{ .r = edge.r, .g = edge.g, .b = edge.b, .a = edge.a }));
        }
        if (flagged.missing) face.fill(.round(radius), .{ .color = .{ .color = canvas_colours.now.missing } });
        if (flagged.overflow) face.stroke(.round(radius), .{ .thickness = 1.5 * px, .color = .{ .color = canvas_colours.now.problem } });
        // A size its prototype does not allow: the body outlined in warning.
        if (flagged.size and !in_context) body.stroke(.round(radius), .{ .thickness = 1.5 * px, .color = .{ .color = canvas_colours.now.problem } });
        if (in_context) {
            const w = (if (doc.state.context == .tile) @as(f32, 3) else 2) * px;
            if (t.body_upright) |up| {
                // Turned: its own box, turned with it.
                canvas_tracks.guideMapped(area, up, (t.xf orelse geom.Affine.identity).then(geom.Affine.translate(o.x, o.y)), canvas_colours.now.selected, w);
            } else {
                app.glowRect(body, radius, w, canvas_colours.now.selected);
                body.stroke(.round(radius), .{ .thickness = w, .color = .{ .color = canvas_colours.now.selected } });
            }
        }
        if (in_context and doc.state.context == .tile) canvas_tracks.drawTileTracks(area, pi, t);
    }
    drawHoles(area, pi, o);
    // Line art, over the tracks; the selected piece outlined.
    for (placed.art) |pa| {
        const pieces = app.flatTile(&doc.state.flat, pa.shapes) catch &.{};
        if (pa.cutout) {
            // A hole: marked as one (an informational fill, in screen
            // units); its edge is the panel body's, which draws it, or on a
            // canvas (no body) the mark's own outline.
            var style = canvas_paint.InfoFill.cutout();
            if (placed.body != null) style.edge = 0;
            for (pieces) |piece| canvas_paint.infoFill(area, piece.lines, o, style);
        } else for (pieces) |piece| {
            if (piece.shape.paint.fill != .none) canvas_paint.fillRegion(area, piece.region, o, .of(piece.shape.paint));
            const edge = piece.shape.paint.edge orelse continue;
            const width: f32 = @max(px, @as(f32, @floatCast(piece.shape.paint.edge_width * doc.state.view.ppm)));
            for (piece.lines) |line| app.strokeLoop(area, line, o, width, app.lineColor(.{ .r = edge.r, .g = edge.g, .b = edge.b, .a = edge.a }));
        }
        const sel = switch (doc.state.context) {
            .art => |l| pi.eql(.{ .panel = l.panel }) and l.index == pa.index,
            else => false,
        };
        if (sel) {
            const ma = doc.state.model.panels.items[pi.panelIndex().?].content.art.items[pa.index];
            const map = doc.state.model.artMap(pi.panelIndex().?, pa.index);
            if (canvas_select.moves(map)) canvas_tracks.marchingBox(area, sheet_view.onSheet(pi, pa.box), canvas_colours.now.selected, 1.5 * px) else canvas_tracks.marchingMapped(area, ma.localBox(), map.then(geom.Affine.translate(o.x, o.y)), canvas_colours.now.selected, 1.5 * px);
        }
    }
    // Paragraph rules, in their pens' ink.
    for (placed.rules) |r| {
        const pieces = app.flatTile(&doc.state.flat, r.shapes) catch &.{};
        for (pieces) |piece| if (piece.shape.paint.fill != .none) canvas_paint.fillRegion(area, piece.region, o, .of(piece.shape.paint));
    }
    drawLabels(area, pi, placed, .all);
    if (doc.state.model.spaces.items.len == 0) canvas_tracks.drawFlowMarks(area, pi, placed);
    // On whichever panel its segment lies: a thread runs across panels.
    if (writing.flow()) |c| if (writing.expression() == null) canvas_tracks.drawCursor(area, pi, placed, c);
}

/// The placed text of panel or space `pi`: all of it, or a sketch's own
/// texts only, which are drawn again over the canvas dimmed under the
/// sketch being edited.
pub fn drawLabels(area: dvui.Rect.Physical, pi: Parent, placed: *const layout.place.Placed, which: enum { all, sketch_texts }) void {
    const px = dvui.windowNaturalScale();
    const o = app.parentOrigin(pi);
    const regions = doc.state.model.regionsIn(pi);
    const lifo = dvui.currentWindow().lifo();
    const notes = sketch_session.annotationShown(pi);
    for (placed.labels) |l| {
        if (which == .sketch_texts and !(if (l.run) |r| r.region < regions.len and regions[r.region].isSketchText() else false)) continue;
        // Text not inked: a sketch's note, in its own space only.
        if (l.annotation and !notes) continue;
        // Ink in the sheet's margins is drawn in the warning colour.
        const ink = if (inMargin(pi, l.tile, l.slot, if (l.run) |r| r.region else null)) canvas_colours.now.problem else if (l.annotation) canvas_colours.now.construction else if (l.color) |c| app.lineColor(.{ .r = c.r, .g = c.g, .b = c.b, .a = c.a }) else canvas_colours.now.ink;
        const at: geom.Point = .{ .x = l.origin.x + o.x, .y = l.origin.y + o.y };
        // Glyphs from the atlas, rules and marks from their outlines;
        // exact outlines throughout when construction is shown or a glyph
        // is too large to raster.
        if (app.dump_path != null) for (l.render.items) |item| switch (item) {
            .glyph => |g| if (g.face < app.faceTable().len) app.dumpGlyph(area, app.faceTable()[g.face], g, at),
            .path => {},
        };
        // A turned track's glyphs from their outlines, mapped.
        const turned = l.mapped();
        const fr = canvas_paint.PxFrame.ofView(area, at).mapped(l.lin);
        const from_atlas = !turned and !canvas_paint.show_construction and !app.exact_text and canvas_paint.drawLabelGlyphs(area, l.render, at, ink);
        const pieces = doc.state.flat.getWith(l.render, app.faceTable(), from_atlas) catch continue;
        for (pieces) |piece| {
            const color: dvui.Color = switch (piece.kind) {
                .ink => ink,
                .faint => ink.opacity(0.35),
                .placeholder => canvas_colours.now.placeholder.opacity(0.7),
            };
            if (canvas_paint.show_construction and piece.kind == .ink) {
                // Outlines over a translucent fill, so the lines show through.
                canvas_paint.fillRegionIn(piece.region, fr, .{ .flat = color.opacity(0.18) });
                for (piece.region.loops) |loop| {
                    const pts = lifo.alloc(dvui.Point.Physical, loop.len) catch break;
                    defer lifo.free(pts);
                    for (loop, pts) |q, *out| out.* = fr.px(q);
                    dvui.Path.stroke(.{ .points = pts }, .{ .thickness = px, .color = .{ .color = color }, .closed = true });
                }
            } else {
                canvas_paint.fillRegionIn(piece.region, fr, .{ .flat = color });
            }
        }
        if (canvas_paint.show_construction) canvas_paint.drawConstruction(area, l, o);
        eq_edit.drawCanvasEq(area, pi, l, o);
        if (caretIn(pi, l)) |c| {
            const f = l.frame().then(geom.Affine.translate(o.x, o.y));
            const a = doc.state.view.toPx(area, f.apply(.{ .x = c.x, .y = c.y0 }));
            const b = doc.state.view.toPx(area, f.apply(.{ .x = c.x, .y = c.y1 }));
            dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = 1.5 * px, .color = .{ .color = canvas_colours.now.text_cursor } });
        }
    }
}

/// The expression line's cursor in placed label `l` of panel `pi`, if it
/// is the one being edited.
fn caretIn(pi: Parent, l: layout.place.PlacedLabel) ?layout.render.Caret {
    const c = app.expr_caret orelse return null;
    const mine = switch (c.target) {
        // A tile track's text is set piece by piece with no offsets kept:
        // no caret in it yet.
        .tile_track => false,
        .run => |t| t.parent.eql(pi) and l.run != null and l.run.?.region == t.region and l.run.?.item == t.item,
    };
    if (!mine) return null;
    // A run set piece by piece: the piece the caret is in (or just after)
    // draws it. Pieces keep the run's source offsets.
    if (l.run) |run| if (run.len > 0) {
        const off: u32 = @intCast(c.offset);
        if (off < run.from or off > run.from + run.len) return null;
    };
    return l.render.caret(@intCast(c.offset));
}

const Flags = struct { missing: bool = false, overflow: bool = false, size: bool = false };

fn tileFlag(placed: *const layout.place.Placed, id: TileId) Flags {
    var f: Flags = .{};
    for (placed.issues) |i| {
        if (i.tile != id) continue;
        switch (i.kind) {
            // A face lacking a character, or a weight or slant: both
            // the font's to fix.
            .missing_glyph, .variant_missing => f.missing = true,
            .label_overflow => f.overflow = true,
            // Reaching back into rows already filled: outlined as a size
            // problem is, in the warning colour.
            .tile_size, .tall_item => f.size = true,
            else => {},
        }
    }
    return f;
}

/// This operation's buttons (each an action's effect on the context).
pub const handlers = [_]app.ButtonHandler{
    // Panel editing.
    app.handler("panel.editing.grid-settings", struct {
        fn f(_: i32) void {
            const p = doc.panel_edit orelse return;
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = p.panel }, .index = p.grid } };
        }
    }.f),
    app.handler("panel.editing.leave-panel-editing", struct {
        fn f(_: i32) void {
            canvas_panel_edit.leavePanelEdit();
        }
    }.f),
};

/// The holes a panel's layers make at sketches' points: marked as cutouts
/// are, what is cut wider where they start outlined round them; and with
/// the Hole tool, the next one, faint, where a click puts it.
fn drawHoles(area: dvui.Rect.Physical, parent: Parent, o: geom.Point) void {
    const pi = parent.panelIndex() orelse return;
    const m = &doc.state.model;
    const pn = m.panels.items[pi];
    // A drill goes round holes whatever the panel does: only their places
    // are mapped.
    const to = m.faceMap(pi) orelse geom.Affine.identity;
    for (pn.part.fab.layers) |l| {
        if (l.source != .holes) continue;
        const h = l.source.holes;
        for (m.holePlaces(dvui.currentWindow().arena(), refId(h.sketch)) catch return) |p| drawHole(area, to.apply(p), h, o);
    }
    const next = canvas_run.nextHole() orelse return;
    const p = m.inFace(pi, next.at);
    if (!pn.part.on or p.x < 0 or p.y < 0 or p.x > pn.wMm() or p.y > pn.hMm()) return;
    const was = dvui.alpha(0.5);
    defer dvui.alphaSet(was);
    drawHole(area, to.apply(p), next.like orelse .{}, o);
}

fn drawHole(area: dvui.Rect.Physical, p: geom.Point, h: layout.model.FabHoles, o: geom.Point) void {
    const ar = dvui.currentWindow().arena();
    const mmOf = layout.model.measure.mmOf;
    canvas_paint.infoFill(area, &.{circle(ar, p, mmOf(h.diameter) / 2) catch return}, o, .cutout());
    if (h.cut != .none) app.strokeLoop(area, circle(ar, p, mmOf(h.cut_diameter) / 2) catch return, o, dvui.windowNaturalScale(), canvas_colours.now.cutout);
}

fn circle(ar: std.mem.Allocator, c: geom.Point, r: f64) ![]const geom.Point {
    const pts = try ar.alloc(geom.Point, 48);
    for (pts, 0..) |*p, k| {
        const t = 2 * std.math.pi * @as(f64, @floatFromInt(k)) / 48;
        p.* = .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
    }
    return pts;
}

/// Holes' own part of a layer: where they are, how wide and deep, and what
/// is cut wider where they start. A size is a length or an expression
/// (`Model.typeHoleSize`), given to the document as it is typed; whether
/// anything else of `l` changed is returned.
fn holeProps(l: *layout.model.FabLayer, n: usize) bool {
    const h = &l.source.holes;
    var changed = false;
    app.keyButton(@src(), "edit-places", @intCast(doc.state.model.sketchIndex(refId(h.sketch)) orelse 0), .{ .expand = .horizontal, .id_extra = n + 12, .margin = .{ .y = 2 } });
    holeSize("Diameter, mm", h.*, .diameter, n + 13);
    {
        var through = l.depth == null;
        if (app.tcheckbox(@src(), &through, "Through the whole part", .{ .id_extra = n + 14 })) {
            // Blind, deep enough for what is cut where it starts.
            l.depth = if (through) null else layout.model.measure.mm(@max(3, @ceil(h.cutDepthMm() + 1)));
            changed = true;
        }
    }
    if (l.depth != null) {
        holeSize("Depth, mm", h.*, .depth, n + 15);
        if (canvas_grids.numberProp("Drill point, \u{b0} (0: flat)", h.point, 0, 179, n + 16)) |v| {
            h.point = v;
            changed = true;
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 17 });
        defer row.deinit();
        app.propName("Opening");
        const kinds = [_][]const u8{ "plain", "counterbored", "countersunk" };
        var choice: usize = @backingInt(h.cut);
        if (app.tdropdown(@src(), &kinds, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(h.cut)) {
            h.cut = @fromBackingInt(@intCast(choice));
            // The sizes it had, or some these holes can have.
            if (h.problem(l.depth) != null) {
                const mm = layout.model.measure.mm;
                const d = layout.model.measure.mmOf(h.diameter);
                h.cut_diameter = mm(2 * d);
                h.cut_angle = 90;
                h.cut_depth = mm(d);
                if (l.depth) |x| if (h.problem(x) != null) {
                    const deep = layout.model.measure.mmOf(x) / 2;
                    h.cut_depth = mm(deep);
                    if (h.cut == .countersink) h.cut_diameter = mm(d + 2 * deep);
                };
            }
            changed = true;
        }
    }
    if (h.cut == .none) return changed;
    holeSize("Its diameter, mm", h.*, .cut_diameter, n + 18);
    if (h.cut == .counterbore) {
        holeSize("Counterbore depth, mm", h.*, .cut_depth, n + 19);
    } else if (canvas_grids.numberProp("Countersink angle, \u{b0}", h.cut_angle, 1, 179, n + 20)) |v| {
        h.cut_angle = v;
        changed = true;
    }
    return changed;
}

/// One of holes' sizes: its expression where it has one, else its length.
fn holeSize(name: []const u8, h: layout.model.FabHoles, size: layout.model.HoleSize, n: usize) void {
    const m = &doc.state.model;
    const id = refId(h.sketch);
    const v = m.holeSizeOf(id, size) orelse return;
    const bound = m.bindingOf(.{ .hole = .{ .sketch = id, .size = size } });
    var buf: [96]u8 = undefined;
    const shown = if (bound) |k| m.bindings.items[k].formula.source else v.format(&buf);
    if (app.textProp(name, shown, n)) |typed| {
        const t = m.arena.allocator().dupe(u8, typed) catch return;
        app.act(.typeHoleSize, .{ id, size, t }) catch |e| app.tell(if (e == error.BadSize)
            "These holes cannot have that size: a counterbore or countersink is wider than its hole, and not as deep. "
        else
            "That size cannot be used: a length (3.4 mm), or an expression naming a cell (=Mine.M3.Clearance_normal). ");
        return;
    }
    // What an expression gives, or why it is not followed.
    if (bound) |k| {
        const want = m.bindingValue(k);
        const follows = want != null and @abs(want.? - layout.model.measure.mmOf(v)) < 1e-9;
        const what = std.mem.cutScalar(u8, name, ',').?[0];
        app.propText(std.fmt.allocPrint(dvui.currentWindow().arena(), "{s} gives", .{what}) catch what, "{s}{s}", .{ v.format(&buf), if (follows) "" else m.bindingFault(k) orelse ", kept: the expression's value is not one these holes can have" }, n + 200);
    }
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
    const m = &doc.state.model;
    const fab: Fab = m.panels.items[pi].part.fab;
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
    app.keyButton(@src(), "make-a-manufacturing-plan", 0, .{ .expand = .horizontal, .id_extra = 397, .margin = .{ .y = 2 } });
    app.keyButton(@src(), "make-as-a-pcb", 0, .{ .expand = .horizontal, .id_extra = 399, .margin = .{ .y = 2 } });
    // The thickness keeps the unit it was given (gom4z's units, the first
    // field on them).
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId("Thickness, mm", 401) });
        defer row.deinit();
        app.propName("Thickness, mm");
        if (accepted.lengthField(@src(), fab.thickness, 0.01, 1000.0, .{ .expand = .horizontal, .id_extra = title_bar.nameId("Thickness, mm", 401) })) |v| {
            next.thickness = v;
            changed = true;
            key = app.mergeKey(.{ "fab", pi, "thickness" });
        }
    }
    // The slots text may come from: every prototype's track names.
    var slots: std.ArrayList([]const u8) = .empty;
    try slots.append(ar, "every label");
    for (doc.state.model.prototypes.items) |pr| for (pr.tracks.items) |tt| {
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
            const kinds = [_][]const u8{ "the outline", "holes and cutouts", "grid parts", "text", "line art's ink", "line art's fills", "a sketch on a face", "holes at a sketch's points", "one kind of tile" };
            var choice: usize = @backingInt(std.meta.activeTag(l.source));
            // A sketch is chosen by drawing it on the face (N), not here.
            if (app.tdropdown(@src(), &kinds, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(std.meta.activeTag(l.source)) and choice != 6 and choice != 7) {
                l.source = switch (choice) {
                    0 => .edge,
                    1 => .cutouts,
                    2 => .parts,
                    3 => .{ .text = "" },
                    4 => .{ .ink = "" },
                    5 => .{ .fills = "" },
                    else => .{ .prototype = if (m.prototypes.items.len > 0) m.protoRef(m.prototypes.items[0].id) else .{} },
                };
                changed = true;
            }
        }
        if (l.source == .prototype) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 7 });
            defer row.deinit();
            app.propName("Tile");
            const names = try ar.alloc([]const u8, m.prototypes.items.len + 1);
            // (The first: none, when its tile is gone.)
            names[0] = "none";
            var choice: usize = 0;
            for (m.prototypes.items, names[1..], 1..) |pr, *nm, k| {
                nm.* = m.nameOf(pr);
                if (pr.id == layout.model.refId(l.source.prototype)) choice = k;
            }
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) {
                l.source = .{ .prototype = if (choice == 0) .{} else m.protoRef(m.prototypes.items[choice - 1].id) };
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
                for (doc.state.model.panels.items[pi].content.art.items) |pa| {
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
        if (l.source == .holes) {
            if (holeProps(l, n)) {
                changed = true;
                key = app.mergeKey(.{ "fab", pi, li, "hole" });
            }
            continue;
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
        if (canvas_grids.measureProp("Offset, mm", l.offset, -1000, 1000, n + 8)) |v| {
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
                l.depth = if (through) null else layout.model.measure.mm(@min(fab.thicknessMm(), 0.6));
                changed = true;
            }
        }
        if (l.depth) |d| if (canvas_grids.measureProp("Depth, mm", d, 0.001, 1000, n + 11)) |v| {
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
