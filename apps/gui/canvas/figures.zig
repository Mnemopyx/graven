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

pub fn figurePlaceAt(space: usize, index: usize) ?layout.model.FigurePlace {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].figure_places.items;
    return if (index < list.len) list[index].* else null;
}

/// The placement with id `id`, if it is one.
fn figurePlaceOf(id: layout.model.ObjectId) ?layout.model.FigurePlace {
    for (doc.state.model.spaces.items) |sp| for (sp.figure_places.items) |fp| if (fp.id == id) return fp.*;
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
    const f = doc.state.model.figures.items[fi].*;
    if (doc.figure_tris.get(f.id)) |t| if (t.paths == f.paths.ptr) return t;
    const out = trisOfFigure(f) orelse return null;
    doc.figure_tris.put(doc.state.gpa, f.id, out) catch {};
    return out;
}

pub fn figureDraftTris(fi: usize) ?FigureTris {
    var f = doc.state.model.figures.items[fi].*;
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
pub fn drawFigurePlaces(area: dvui.Rect.Physical, space: usize, layer: layout.model.ObjectId) void {
    const sp = doc.state.model.spaces.items[space].*;
    const px = dvui.windowNaturalScale();
    for (sp.figure_places.items, 0..) |fp, k| {
        if ((if (doc.state.model.layerOf(space, fp.id) == .none) sp.baseLayer() else doc.state.model.layerOf(space, fp.id)) != layer) continue;
        if (doc.state.model.figureIndex(layout.model.refId(fp.figure))) |fi| {
            drawFigureInk(area, fi, fp.inkBox(doc.state.model.posOf(fp)), 1);
        } else {
            // Its figure removed: where it was.
            doc.state.view.rect(area, fp.inkBox(doc.state.model.posOf(fp))).stroke(.square, .{ .thickness = px, .color = .{ .color = app.colors.overflow } });
        }
        const sel = switch (doc.state.context) {
            .figure_place => |c| c.space == space and c.index == k,
            else => false,
        };
        if (!sel) continue;
        if (fp.border.fractions() != null) {
            const a = dvui.currentWindow().arena();
            const ol = fp.border.outline(a, fp.inkBox(doc.state.model.posOf(fp)), layout.model.measure.mmOf(fp.margin)) catch continue;
            const bd = Boundary.outline(a, ol, 0.1 / doc.state.view.ppm, .{ .x = 0, .y = 0 }) catch continue;
            canvas_tracks.haloBoundary(area, bd, app.colors.select);
        } else canvas_tracks.marchingBox(area, fp.box(doc.state.model.posOf(fp)), app.colors.select, 2 * px);
    }
}

/// The top-most placed figure of the shown space whose boundary holds `at`.
pub fn figurePlaceUnder(at: geom.Point) ?app.Context {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const sp = doc.state.model.spaces.items[doc.shown_space].*;
    var hit: ?app.Context = null;
    var hit_layer: usize = 0;
    for (sp.figure_places.items, 0..) |fp, k| {
        if (!canvas_pick.contains(fp.box(doc.state.model.posOf(fp)), at) or !canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, fp.id))) continue;
        const li = sp.layerIndex(doc.state.model.layerOf(doc.shown_space, fp.id)) orelse 0;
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
        const o = doc.state.model.posOf(doc.state.model.panels.items[pi]);
        const ai = app.act(.placeFigureOnPanel, .{ pi, fi, geom.Point{ .x = b.x0 - o.x, .y = b.y0 - o.y }, b.width() }) catch {
            app.tell("The figure was not placed. ");
            return;
        };
        doc.state.context = .{ .art = .{ .panel = pi, .index = ai } };
        doc.selection.clearRetainingCapacity();
        if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        return;
    }
    const k = app.act(.placeFigure, .{ doc.shown_space, fi, geom.Point{ .x = b.x0, .y = b.y0 }, b.width(), canvas_layers.newObjectLayer() }) catch {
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
    if (figurePlaceOf(id)) |fp| return if (layout.model.measure.mmOf(fp.h) > 0) .{ .aspect = layout.model.measure.mmOf(fp.w) / layout.model.measure.mmOf(fp.h), .margin = layout.model.measure.mmOf(fp.margin) } else null;
    for (doc.state.model.panels.items) |p| for (p.art.items) |x| if (x.id == id and x.figure.obj() != null) {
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
    if (doc.border_pending.obj != obj) doc.border_pending = .{ .obj = obj, .kind = b.kind, .radius = layout.model.measure.mmOf(b.radius) };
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
    const fname = if (doc.state.model.figureIndex(layout.model.refId(fp.figure))) |fi| doc.state.model.nameOf(doc.state.model.figures.items[fi]) else "(removed)";
    app.propText("Figure", "{s}", .{fname}, 1);
    if (canvas_layers.layerChoice(space, doc.state.model.layerOf(space, fp.id), 2)) |l| app.act(.setFigurePlace, .{ space, index, doc.state.model.posOf(fp), layout.model.measure.mmOf(fp.w), layout.model.measure.mmOf(fp.margin), l }) catch {};
    app.propText("Place", "({d:.2}, {d:.2}) mm", .{ doc.state.model.posOf(fp).x, doc.state.model.posOf(fp).y }, 3);
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Width, mm", std.fmt.bufPrint(&buf, "{d:.2}", .{layout.model.measure.mmOf(fp.w)}) catch "", 4)) |list| if (list.len == 1) {
        app.act(.setFigurePlace, .{ space, index, doc.state.model.posOf(fp), list[0], layout.model.measure.mmOf(fp.margin), doc.state.model.layerOf(space, fp.id) }) catch {
            app.tell("A width must be more than 0. ");
        };
    };
    app.propText("Height", "{d:.2} mm (keeps its proportions)", .{layout.model.measure.mmOf(fp.h)}, 5);
    app.keyButton(@src(), "show-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    var mb: [32]u8 = undefined;
    if (app.sizesProp("Margin, mm", std.fmt.bufPrint(&mb, "{d:.2}", .{layout.model.measure.mmOf(fp.margin)}) catch "", 6)) |list| if (list.len == 1) {
        app.act(.setFigurePlace, .{ space, index, doc.state.model.posOf(fp), layout.model.measure.mmOf(fp.w), list[0], doc.state.model.layerOf(space, fp.id) }) catch {
            app.tell("A margin cannot be negative. ");
        };
    };
    borderProps(fp.id, fp.border, 7);
    app.keyButton(@src(), "remove-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}
