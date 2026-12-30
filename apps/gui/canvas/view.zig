const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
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
const placed_models = @import("../placed_models.zig");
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
const canvas_run = @import("run.zig");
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
const hud = @import("../hud.zig");
const sketch_strip = @import("../sketch/strip.zig");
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
const canvas_loupe = @import("loupe.zig");
const canvas_magnify = @import("magnify.zig");
const canvas_panels = @import("panels.zig");
const canvas_groups = @import("groups.zig");
const canvas_shapes = @import("shapes.zig");
const canvas_transform = @import("transform.zig");
const canvas_insets = @import("insets.zig");
const canvas_snap = @import("snap.zig");
const canvas_events = @import("events.zig");
const canvas_arrays = @import("arrays.zig");
const app = @import("../main.zig");
const tabs = @import("../tabs.zig");
const canvas_colours = @import("colours.zig");
const signals = @import("../signals.zig");
const sketch_colours = @import("../sketch/colours.zig");
const canvas_unhandled = @import("unhandled.zig");
const canvas_paint = @import("paint.zig");
const canvas_layers = @import("layers.zig");
const canvas_values = @import("values.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_rulers = @import("rulers.zig");
const canvas_panel_edit = @import("panel_edit.zig");
const canvas_images = @import("images.zig");
const canvas_figures = @import("figures.zig");

/// Draws canvas view `v`: the owner of the canvas's state as the canvas
/// always was (taking input when it is active); another with its own
/// state swapped in for the drawing.
pub fn canvasView(v: u8) void {
    if (doc.state.model.isEmptyPart()) return app.partStartChooser(v == app.vl.active);
    // In depth (3): the canvas's panels as solids on its plane.
    if (app.vl.views[v].solid) {
        if (v != doc.canvas_owner) app.swapView(v);
        defer if (v != doc.canvas_owner) app.swapView(v);
        return draw3d.canvasDepth(v);
    }
    if (v == doc.canvas_owner) return canvas(v == app.vl.active, v);
    app.swapView(v);
    if (doc.shown_space >= @max(1, doc.state.model.spaces.items.len)) doc.shown_space = 0;
    canvas(false, v);
    app.swapView(v);
}

fn canvas(active: bool, view: u8) void {
    if (active) sketch_session.followHome();
    var box = dvui.box(@src(), .{}, .{ .expand = .both, .background = true, .color_fill = .{ .color = app.colors.desk }, .id_extra = view });
    defer box.deinit();
    const area = box.data().contentRectScale().r;
    const rw: f32 = app.ruler_size * dvui.windowNaturalScale();
    if (area.w <= 3 * rw or area.h <= 3 * rw) return;
    const sheet = doc.state.model.sheet;
    const open = app.openCanvas();

    // The first frame fits the worksheet, leaving room for its rulers; a
    // canvas shows the space around its origin.
    if (doc.state.view.ppm == 0 and doc.state.view.fit == null) doc.state.view.fit = if (open) app.canvas_default_box else sheet.box();
    const ns = dvui.windowNaturalScale();
    doc.canvas_rect = .{ .x = area.x / ns, .y = area.y / ns, .w = area.w / ns, .h = area.h / ns };
    {
        // The part of the canvas overlays leave clear, for fitting.
        const ins = app.overlayInsets();
        doc.canvas_free = .{
            .area = area,
            .free = .{ .x = area.x + ins.left * ns, .y = area.y, .w = @max(1, area.w - (ins.left + ins.right) * ns), .h = @max(1, area.h - ins.bottom * ns) },
            .rw = rw,
        };
    }
    if (view < app.fit_content.len and app.fit_content[view]) {
        app.fit_content[view] = false;
        const b = app.workspaceContent();
        if (!b.isEmpty()) doc.state.view.fit = b;
    }
    if (doc.state.view.origin) {
        doc.state.view.origin = false;
        doc.state.view.fit = null;
        doc.state.view.ppm = display.pxPerMm(ns);
        app.centreOn(.{ .x = 0, .y = 0 });
    }
    if (doc.state.view.fit) |b| {
        doc.state.view.ppm = app.fitPpm(b);
        app.centreOn(.{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 });
    }
    if (view == doc.canvas_owner) if (doc.reveal_pending) |b| {
        doc.reveal_pending = null;
        app.revealNow(b, area);
    };
    // Drawn last, over everything: the rulers, by the pointer.
    defer if (active and canvas_rulers.show_rulers) if (doc.canvas_free) |cf| canvas_rulers.drawRulers(area, app.centralArea(cf.free));
    const clip = dvui.clip(area);
    defer dvui.clipSet(clip);
    // A sketch's own space, being edited or only shown: drawn in the
    // sketch's colours.
    canvas_theme.in_sketch = open and doc.state.model.isHome(doc.shown_space);
    defer canvas_theme.in_sketch = false;

    // With a panel or the canvas as the context, typed text makes a
    // label, at the flow cursor it goes into the flow, and in an equation
    // or a tile's text edited on the canvas, into that (a sketch's values
    // box takes it too): ask for text
    // input, which the backend sends only on request.
    if (active and ((doc.state.context == .panel and writing.flow() == null) or writing.flow() != null or writing.expression() != null or (doc.sketch_edit != null and sketch_place.sk_entry.chosen) or canvas_values.chosen()) and !app.canvas_prompt and flow_view.cursorKeysReach()) {
        const ns_ = dvui.windowNaturalScale();
        dvui.wantTextInput(.{ .x = area.x / ns_, .y = area.y / ns_, .w = area.w / ns_, .h = area.h / ns_ });
    }
    // (Before the events, which are placed by the view as it is now.)
    if (active) canvas_magnify.tick(view, area);
    // The loupe's pointer: inside it, the hand moves the canvas pointer at
    // a third of its speed, so what is under the reticle moves with it.
    if (active) canvas_loupe.loupePointer(box, area);
    // DVUI stamps the next frame's button and position events with the
    // window's pointer: give it back the real one when the canvas is done.
    defer if (active and canvas_loupe.loupe_anchor != null) {
        dvui.currentWindow().mouse_pt = canvas_loupe.loupe_real;
    };
    // An inactive view only shows: a press in it makes it the active one.
    if (active) canvas_events.canvasEvents(box, area) else for (dvui.events()) |*e| {
        if (!dvui.eventMatchSimple(e, box.data())) continue;
        if (e.evt == .mouse and e.evt.mouse.action == .press) {
            e.handle(@src(), box.data());
            tabs.choose(view);
        }
    }
    if (flow_view.galleyShown()) {
        flow_view.drawGalley(box, area, active);
        return;
    }
    const px = dvui.windowNaturalScale();
    if (!open) {
        // Work happens on the worksheet: the view's centre stays on the sheet.
        doc.state.view.cx = std.math.clamp(doc.state.view.cx, 0, sheet.w);
        doc.state.view.cy = std.math.clamp(doc.state.view.cy, 0, sheet.h);
    }

    // Re-flatten label outlines when the zoom has moved more than 2x.
    const tol = 0.2 / doc.state.view.ppm;
    if (doc.state.flat.tol == 0 or tol < doc.state.flat.tol / 2 or tol > doc.state.flat.tol * 2) doc.state.flat.reset(tol);

    // The quick zoom, over everything but the rulers (deferred after them,
    // so it runs first, while the canvas's clip still holds).
    defer if (active) canvas_loupe.drawLoupe(area);
    drawDocument(area, active);
    // What only the active view shows: modes and the pointer's marks.
    if (!active) {
        canvas_groups.drawPicked(area);
        canvas_dims.drawConstraintMarks(area);
        return;
    }
    if (doc.sketch_edit != null) {
        sketch_draw.drawSketchMode(area);
        sketch_strip.draw(area);
        hud.draw(area);
        canvas_snap.drawSnapGuides(area);
        canvas_transform.drawPivot(area);
        canvas_pointer.drawPointer(area);
        return;
    }
    if (doc.panel_edit != null) {
        canvas_panel_edit.drawPanelEdit(area);
        return;
    }

    // A flow's workspace is its content alone (the owner, 2026-12-05):
    // the cursor and the text selection, nothing of the canvas's.
    if (flow_view.galleyShown()) {
        canvas_pointer.drawPointer(area);
        return;
    }
    canvas_groups.drawPicked(area);
    canvas_pointer.drawSelection(area);
    canvas_tracks.drawSegmentPicks(area);
    canvas_dims.drawTrackPath(area);
    canvas_dims.drawConstraintMarks(area);
    canvas_pointer.drawPointerMark();
    canvas_tracks.drawHover(area);
    canvas_select.drawEngagement(area);
    canvas_snap.drawSnapGuides(area);
    canvas_transform.drawPivot(area);
    canvas_dims.drawLock(area);
    hud.draw(area);
    canvas_pointer.drawPointer(area);

    // What the tool in use would make is in the document shown
    // (`canvas_run`); what is not of the document: how many tracks and how
    // long, the area chosen, and the points given.
    if (canvas_run.plan()) |p| canvas_arrays.drawTrackPlan(area, p);
    if (canvas_run.boxed()) |b| {
        const r = doc.state.view.rect(area, b);
        r.fill(.square, .{ .color = .{ .color = canvas_colours.now.preview.opacity(0.12) } });
        r.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = canvas_colours.now.preview } });
    }
    if (!canvas_run.holding()) for (canvas_run.given()) |g| switch (g.on) {
        .nothing, .panel => construction_style.point(doc.state.view.toPx(area, g.at), canvas_colours.now.assist, 3.5),
        else => {},
    };
    canvas_values.draw(area);
}

/// The surface and the document's own drawing, as the view shows it: the
/// sheet or open canvas, the layers, frames, sketches and problems.
pub fn drawDocument(area: dvui.Rect.Physical, active: bool) void {
    const px = dvui.windowNaturalScale();
    const sheet = doc.state.model.sheet;
    const open = app.openCanvas();
    if (open) {
        // An open canvas: drafting surface everywhere, and its axes
        // through the origin.
        area.fill(.square, .{ .color = .{ .color = if (canvas_theme.in_sketch) sketch_colours.now.page else canvas_colours.now.page } });
    } else {
        const sheet_rect = doc.state.view.rect(area, sheet.box());
        sheet_rect.fill(.square, .{ .color = .{ .color = canvas_colours.now.page } });
        // The grid across the whole canvas, desk and sheet alike.
        canvas_grids.drawGrid(area);
        canvas_panels.drawMargins(area, sheet);
        sheet_rect.stroke(.square, .{ .thickness = px, .color = .{ .color = canvas_colours.now.page_edge } });
    }
    // An open canvas: the document's layers and the view's own (grid,
    // axes, check results, construction lines) in their stacking order;
    // then a frame's bound, over them.
    if (open) canvas_layers.drawStack(area, doc.shown_space, active) else {
        drawSpacePanels(area, null, null);
        app.drawChecks(area, null, null);
    }
    if (open) drawFrameBound(area);
    if (open) sketch_on_canvas.drawSketches(area);
    app.drawProblems(area);
    signals.draw(area);
}

// The quick zoom (Z): a loupe round the pointer showing what is under it
// three times larger (the wheel over it: 1.5 to 12), on every design space
// (canvas, frame, sketch), the pointer slowed inside it to match. Z
// tapped (let go within 300 ms) turns it on or off; Z held longer shows
// it until let go; Z held and dragged zooms the view instead, as before.

/// The shown frame's boundary, with its name above it: in the warning colour
/// when a panel's manufacture reaches past it (an `outside_work_area`
/// problem; annotations and construction never count).
fn drawFrameBound(area: dvui.Rect.Physical) void {
    if (doc.state.model.isCanvas(doc.shown_space) or doc.shown_space >= doc.state.model.spaces.items.len) return;
    const sp = doc.state.model.spaces.items[doc.shown_space].*;
    const b = sp.bound orelse return;
    const px = dvui.windowNaturalScale();
    const past = app.workAreaPast(doc.shown_space);
    const colour = if (past) canvas_colours.now.problem else canvas_colours.now.work_area;
    doc.state.view.rect(area, b).stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = colour } });
    const corner = doc.state.view.toPx(area, .{ .x = b.x0, .y = b.y1 });
    const font = words.font(.note);
    dvui.labelNoFmt(@src(), doc.state.model.nameOf(sp), .{}, .{
        .rect = canvas_insets.annotationRect(area, corner, font, 240),
        .padding = .{ .x = 0, .w = 0, .y = app.annotation_pad, .h = app.annotation_pad },
        .color_text = .{ .color = colour },
        .font = font,
    });
}

/// What the shown space holds, in its coordinates: its panels' outlines
/// and every solved bound of its panels.
pub fn spaceExtents() geom.Box {
    return canvas_insets.extentsOf(doc.shown_space, 0);
}

/// `spaceExtents` with the space's construction lines, for a view that is
/// to show everything (Mnemopyx, 2026-12-30: "construction and guide
/// geometry counts as geometry"): each, having no end, where it is nearest
/// the middle of the rest.
pub fn viewExtents() geom.Box {
    var b = spaceExtents();
    if (doc.shown_space >= doc.state.model.spaces.items.len or !canvas_layers.ViewLayer.guides.shown()) return b;
    const mid: ?geom.Point = if (b.isEmpty()) null else .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
    for (doc.state.model.spaces.items[doc.shown_space].guides.items) |g| {
        const at = doc.state.model.placeOf(g.id);
        const m = mid orelse at;
        const d = g.dir();
        const k = (m.x - at.x) * d.x + (m.y - at.y) * d.y;
        b = b.addPoint(.{ .x = at.x + k * d.x, .y = at.y + k * d.y });
    }
    return b;
}

/// The panels of `space` (or, when null, of the shown space), with their
/// outlines and content, as the view maps them.
pub fn drawSpacePanels(area: dvui.Rect.Physical, space: ?usize, layer: ?layout.model.ObjectId) void {
    const px = dvui.windowNaturalScale();
    // The workspace's own content layouts and grids, on its base layer.
    if (space orelse if (app.shownParent()) |_| doc.shown_space else null) |si| if (si < doc.state.model.spaces.items.len) {
        const on_base = if (layer) |l| l == doc.state.model.spaces.items[si].baseLayer() else true;
        if (on_base) if (app.placedOf(.{ .space = si })) |pl| canvas_panels.drawPanel(area, .{ .space = si }, pl);
    };
    for (0..doc.state.model.panels.items.len) |pi| {
        if (space) |sp| {
            if (doc.state.model.spaceOf(pi) != sp) continue;
        } else if (!app.shownPanel(pi)) continue;
        if (layer) |l| if (canvas_layers.panelLayer(pi) != l) continue;
        const outline = doc.state.view.rect(area, app.panelBox(pi));
        const is_context = switch (doc.state.context) {
            .panel => |c| c == pi,
            else => false,
        };
        const off = canvas_panels.panelIssue(pi) != null;
        // A panel past the sheet's edge is outlined in the warning colour;
        // a shape not promoted (a container only), as construction is.
        const promoted = doc.state.model.panels.items[pi].part.on;
        const edge = if (is_context) canvas_colours.now.selected else if (off) canvas_colours.now.problem else if (!promoted) canvas_colours.now.boundary.opacity(0.8) else canvas_colours.now.panel_edge;
        const thickness = if (is_context or off) 2 * px else px;
        // A panel made from a closed path is drawn as that path; its
        // margins (still a band inside its box) are not shown.
        const pl = app.placedOf(.{ .panel = pi });
        const shaped = pl != null and doc.state.model.panels.items[pi].edge != null and pl.?.edge != null;
        // Its body: the edge with its holes and cutouts cut out (notches
        // where they cross it).
        const body: ?geom.Region = if (pl) |q| q.body else null;
        const turned = doc.state.model.faceMap(pi);
        const own = doc.state.model.panels.items[pi].box(.{ .x = 0, .y = 0 });
        const to = doc.state.model.frameIn(.{ .panel = pi });
        if (shaped) {
            app.strokeOutline(area, body orelse pl.?.edge.?, app.panelOrigin(pi), thickness, edge);
            // Its ink area: its outline moved in by its margins.
            if (app.inkRegionCached(pi)) |ink| app.strokeOutline(area, if (turned) |f| ink.transformed(dvui.currentWindow().arena(), f) catch ink else ink, app.panelOrigin(pi), px, canvas_colours.now.margin.opacity(0.45));
        } else {
            canvas_panels.drawPanelMargins(area, pi);
            // The selected panel's outline marches; others are content edges.
            if (body) |b| {
                app.strokeOutline(area, b, app.panelOrigin(pi), thickness, edge);
                if (is_context and !off) canvas_tracks.marchingMapped(area, own, to, edge, thickness);
            } else if (is_context and !off) canvas_tracks.marchingMapped(area, own, to, edge, thickness) else if (turned != null) dvui.Path.stroke(.{ .points = canvas_tracks.mappedBoxPx(area, to, own)[0..4] }, .{ .thickness = thickness, .color = .{ .color = edge }, .closed = true }) else outline.stroke(.square, .{ .thickness = thickness, .color = .{ .color = edge } });
        }
        // A sketch's panel's drawing is its art (`sketch_ink`), drawn with it.
        if (pl) |q| canvas_panels.drawPanel(area, .{ .panel = pi }, q);
        canvas_panels.drawPanelFolds(area, pi);
    }
}

/// Space `space`'s layers, bottom first, each at its opacity: its images,
/// views and panels on that layer.
pub fn drawSpace(area: dvui.Rect.Physical, space: usize, depth: usize) void {
    if (space >= doc.state.model.spaces.items.len) return;
    for (0..doc.state.model.spaces.items[space].layers.items.len) |li| drawSpaceLayer(area, space, depth, li);
}

/// Layer `li` of space `space`, at its opacity (nothing when hidden).
pub fn drawSpaceLayer(area: dvui.Rect.Physical, space: usize, depth: usize, li: usize) void {
    const l = doc.state.model.spaces.items[space].layers.items[li];
    const look = doc.state.model.layerLook(space, li);
    if (!look.visible) return;
    const prev = dvui.alpha(@floatCast(look.opacity));
    defer dvui.alphaSet(prev);
    canvas_images.drawImages(area, space, l.id, look.blend);
    if (li == 0) app.drawGenerated(area, space);
    placed_models.drawModels(area, space, l.id);
    canvas_figures.drawFigurePlaces(area, space, l.id);
    canvas_insets.drawViews(area, space, depth, l.id);
    drawSpacePanels(area, space, l.id);
    drawUnhandled(area, space, li);
}

/// Objects on layer `li` of a kind this Graven does not handle (a newer
/// one's: `LogicKind.unhandled`), as their version described them: their
/// outline, else their bounding box, moved by any pending move, marked
/// "unhandled" with their kind's name (Mnemopyx, 2026-12-16).
fn drawUnhandled(area: dvui.Rect.Physical, space: usize, li: usize) void {
    const m = &doc.state.model;
    const sp = m.spaces.items[space].*;
    const ms = m.logic.s.membersOf(sp.layers.items[li].id) orelse return;
    const px = dvui.windowNaturalScale();
    const colour = canvas_colours.now.problem;
    const arena = dvui.currentWindow().arena();
    for (0..ms.len()) |i| {
        const id = ms.at(@intCast(i));
        if (m.logic.s.kindOf(id).? != .unhandled) continue;
        const fb = m.logic.fallback.get(id) orelse continue;
        const d = fb.moved.mm();
        var corner: ?dvui.Point.Physical = null;
        if (canvas_unhandled.chosen(space, id)) if (canvas_unhandled.pickBox(space, fb)) |b| canvas_tracks.marchingBox(area, b, canvas_colours.now.selected, 2 * px);
        // Its cached drawing, if its version saved one, over the outline.
        for (fb.drawn) |path| {
            var pts: std.ArrayList(dvui.Point.Physical) = .empty;
            for (path.pieces) |piece| switch (piece) {
                .line => |l| for (l) |q| pts.append(arena, doc.state.view.toPx(area, .{ .x = q.x + d.x, .y = q.y + d.y })) catch {},
                .arc => |c| for (0..33) |k| {
                    const t = c.a0 + (c.a1 - c.a0) * @as(f64, @floatFromInt(k)) / 32.0;
                    pts.append(arena, doc.state.view.toPx(area, .{ .x = c.centre.x + c.r * @cos(t) + d.x, .y = c.centre.y + c.r * @sin(t) + d.y })) catch {};
                },
                .cubic => |c| for (0..17) |k| {
                    const t = @as(f64, @floatFromInt(k)) / 16.0;
                    const u = 1 - t;
                    const x = u * u * u * c[0].x + 3 * u * u * t * c[1].x + 3 * u * t * t * c[2].x + t * t * t * c[3].x;
                    const y = u * u * u * c[0].y + 3 * u * u * t * c[1].y + 3 * u * t * t * c[2].y + t * t * t * c[3].y;
                    pts.append(arena, doc.state.view.toPx(area, .{ .x = x + d.x, .y = y + d.y })) catch {};
                },
            };
            if (path.closed and pts.items.len > 0) pts.append(arena, pts.items[0]) catch {};
            if (pts.items.len < 2) continue;
            const rgba = if (path.stroke) |st| st.rgba else path.fill orelse 0x808080ff;
            const c: dvui.Color = .{ .r = @truncate(rgba >> 24), .g = @truncate(rgba >> 16), .b = @truncate(rgba >> 8), .a = @truncate(rgba) };
            dvui.Path.stroke(.{ .points = pts.items }, .{ .thickness = 1.5 * px, .color = .{ .color = c } });
        }
        // Lines and rays without end, clipped to the view.
        for (fb.unbounded) |ray| {
            const len = @sqrt(ray.dir.x * ray.dir.x + ray.dir.y * ray.dir.y);
            if (!(len > 0)) continue;
            const far = 1e5 / len;
            const a0: geom.Point = if (ray.both) .{ .x = ray.at.x - ray.dir.x * far, .y = ray.at.y - ray.dir.y * far } else ray.at;
            const a1: geom.Point = .{ .x = ray.at.x + ray.dir.x * far, .y = ray.at.y + ray.dir.y * far };
            const p0 = doc.state.view.toPx(area, .{ .x = a0.x + d.x, .y = a0.y + d.y });
            const p1 = doc.state.view.toPx(area, .{ .x = a1.x + d.x, .y = a1.y + d.y });
            dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = 1.5 * px, .color = .{ .color = colour } });
            if (corner == null) corner = doc.state.view.toPx(area, .{ .x = ray.at.x + d.x, .y = ray.at.y + d.y });
        }
        if (fb.outline.len >= 2) {
            const pts = arena.alloc(dvui.Point.Physical, fb.outline.len + 1) catch continue;
            for (fb.outline, 0..) |q, k| pts[k] = doc.state.view.toPx(area, .{ .x = q.x + d.x, .y = q.y + d.y });
            pts[fb.outline.len] = pts[0];
            dvui.Path.stroke(.{ .points = pts }, .{ .thickness = 1.5 * px, .color = .{ .color = colour } });
            var top = pts[0];
            for (pts) |q| if (q.y < top.y or (q.y == top.y and q.x < top.x)) {
                top = q;
            };
            corner = top;
        } else if (fb.unbounded.len == 0) {
            // Its box, inset edges from the space's bound; an infinite edge
            // runs to the view's edge (clipped when drawn).
            const b = fb.extent.moved(fb.moved).resolve(sp.bound);
            const big = 1e5;
            const box: geom.Box = .{ .x0 = @max(b.x0, -big), .y0 = @max(b.y0, -big), .x1 = @min(b.x1, big), .y1 = @min(b.y1, big) };
            if (!(box.x1 >= box.x0 and box.y1 >= box.y0)) continue;
            doc.state.view.rect(area, box).stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = colour } });
            corner = doc.state.view.toPx(area, .{ .x = box.x0, .y = box.y1 });
        }
        const at = corner orelse continue;
        const font = words.font(.small);
        const text = std.fmt.allocPrint(arena, "unhandled: {s}", .{fb.name}) catch continue;
        dvui.labelNoFmt(@src(), text, .{}, .{
            .id_extra = i,
            .rect = canvas_insets.annotationRect(area, at, font, 240),
            .padding = .{ .x = 0, .w = 0, .y = app.annotation_pad, .h = app.annotation_pad },
            .color_text = .{ .color = colour },
            .font = font,
        });
    }
}
