const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const skl = layout.model.sketch_;
const construction_style = @import("../canvas/construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const canvas_colours = @import("../canvas/colours.zig");
const canvas_theme = @import("../canvas/theme.zig");
const colours = @import("colours.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const builtin = @import("builtin");
const icons = @import("../icons.zig");
const docviews = @import("../views.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
const style_props = @import("../style_props.zig");
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const sketch_session = @import("session.zig");
const sketch_draw = @import("draw.zig");
const canvas_paint = @import("../canvas/paint.zig");
const canvas_figures = @import("../canvas/figures.zig");
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// The sketch's box in the space (its own box moved by its origin).
pub fn sketchBox(it: sketch_session.SkPlace) ?geom.Box {
    const b = (it.sketch.box(dvui.currentWindow().arena()) catch return null) orelse return null;
    return .{ .x0 = b.x0 + it.at.x, .y0 = b.y0 + it.at.y, .x1 = b.x1 + it.at.x, .y1 = b.y1 + it.at.y };
}

/// A sketch's curves in the space, each an open line of points (its
/// lines and rays, unbounded, left out): what picks it and what is
/// haloed when it is chosen. No box: a sketch is not bounded.
pub fn sketchBoundary(a: std.mem.Allocator, it: sketch_session.SkPlace) ?Boundary {
    var rings: std.ArrayList(geom.path.Ring) = .empty;
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (it.sketch.geometry.items) |g| {
        if (g.removed or g.reference) continue;
        switch (g.kind) {
            .point, .affine, .line, .ray => continue,
            else => {},
        }
        segs.clearRetainingCapacity();
        it.sketch.appendSegments(a, g, &segs) catch continue;
        for (segs.items) |seg| {
            const n: usize = if (seg == .line) 1 else 24;
            const pts = a.alloc(geom.Point, n + 1) catch return null;
            for (pts, 0..) |*q, k| {
                const p = seg.at(@as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n)));
                q.* = .{ .x = p.x + it.at.x, .y = p.y + it.at.y };
            }
            rings.append(a, .{ .pts = pts, .closed = false }) catch return null;
        }
    }
    if (rings.items.len == 0) return null;
    return .{ .rings = rings.items };
}

/// How far a sketch's curves reach, across and up (no margin added).
pub fn sketchExtent(it: sketch_session.SkPlace) ?geom.Box {
    const bd = sketchBoundary(dvui.currentWindow().arena(), it) orelse return null;
    return canvas_tracks.pathBounds(bd);
}

/// The sketch under space point `at` in the shown space: one of its
/// curves within reach of the pointer.
pub fn sketchUnder(at: geom.Point) ?sketch_session.SketchRef {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const a = dvui.currentWindow().arena();
    const reach = if (doc.state.view.ppm > 0) canvas_pointer.pick_radius * dvui.windowNaturalScale() / doc.state.view.ppm else 1.0;
    var found: ?sketch_session.SketchRef = null;
    var best = reach;
    for (doc.state.model.spaces.items[doc.shown_space].sketch_views.items, 0..) |_, i| {
        const bd = sketchBoundary(a, sketch_session.viewPlace(doc.shown_space, i) orelse continue) orelse continue;
        const n = bd.nearest(at) orelse continue;
        if (n.d <= best) {
            best = n.d;
            found = .{ .space = doc.shown_space, .index = i };
        }
    }
    return found;
}

/// Picks a sketch for its properties; a second pick on it soon after
/// enters it.
pub fn pickSketch(ref: sketch_session.SketchRef) void {
    doc.state.context = .{ .sketch = .{ .space = ref.space, .index = ref.index } };
    const now = dvui.frameTimeNS();
    if (doc.sk_last_pick) |lp| if (std.meta.eql(lp.ref, ref) and now - lp.ns < 500 * std.time.ns_per_ms) {
        doc.sk_last_pick = null;
        sketch_session.editInOwnSpace(ref);
        return;
    };
    doc.sk_last_pick = .{ .ref = ref, .ns = now };
}

// Geometry questions, in the sketch's frame -------------------------------------

/// The shown space's sketches, other than the one being edited: what is
/// output, and their construction faintly within their boxes.
pub fn drawSketches(area: dvui.Rect.Physical) void {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return;
    const px = dvui.windowNaturalScale();
    for (doc.state.model.spaces.items[doc.shown_space].sketch_views.items, 0..) |v, i| {
        const ref: sketch_session.SketchRef = .{ .space = doc.shown_space, .index = i };
        const it = sketch_session.viewPlace(doc.shown_space, i) orelse continue;
        // The one being edited draws in sketch mode.
        if (doc.sketch_edit) |e| if (e.space == doc.shown_space and doc.state.model.sketchIndex(refId(v.sketch)) == e.sketch and e.at.x == doc.state.model.posOf(v).x and e.at.y == doc.state.model.posOf(v).y) continue;
        const b = sketchBox(it) orelse continue;
        drawSketchPictures(area, it, 1);
        // Construction, clipped to the box (display only).
        {
            const r = doc.state.view.rect(area, b);
            const clip = dvui.clip(r);
            defer dvui.clipSet(clip);
            for (it.sketch.geometry.items) |g| {
                if (g.removed or g.reference or !g.construction or !it.hidden.shows(layout.tags.ofGeometry(g))) continue;
                sketch_draw.skDrawGeometry(area, it, g, (if (canvas_theme.in_sketch) colours.now.construction else canvas_colours.now.construction).opacity(0.5), px, true);
            }
        }
        for (it.sketch.geometry.items) |g| {
            if (g.removed or g.reference or g.construction or !it.hidden.shows(layout.tags.ofGeometry(g))) continue;
            sketch_draw.skDrawGeometry(area, it, g, if (canvas_theme.in_sketch) colours.now.geometry_held else canvas_colours.now.ink, 1.5 * px, false);
        }
        if (it.shows(.ink)) drawSketchFigure(area, it, 1);
        const picked = switch (doc.state.context) {
            .sketch => |sc| sc.space == ref.space and sc.index == ref.index,
            else => false,
        };
        // Chosen: its curves haloed (a sketch has no box round it).
        if (picked) if (sketchBoundary(dvui.currentWindow().arena(), it)) |bd| canvas_tracks.haloPath(area, bd, canvas_colours.now.selected);
    }
}

/// A sketch's pictures: each its image through its frame, clipped to its
/// window and frame (the image it shows when no sheet row names another).
pub fn drawSketchPictures(area: dvui.Rect.Physical, it: sketch_session.SkPlace, alpha: f32) void {
    const s = it.sketch;
    if (s.picture_links.items.len == 0) return;
    const a = dvui.currentWindow().arena();
    const lib = skl.library;
    const pics = lib.pictures(s, a) catch return;
    for (pics) |g| {
        const link = s.pictureLink(g) orelse continue;
        if (link.image == 0) continue;
        const tex = canvas_paint.imageFileTexture(@fromBackingInt(@intCast(@as(u32, @intCast(link.image))))) orelse continue;
        const shp = lib.pictureShape(s, g) orelse continue;
        const uv = shp.uv() orelse continue;
        const quad = [4]geom.Point{ shp.bl, shp.br, .{ .x = shp.br.x + shp.tl.x - shp.bl.x, .y = shp.br.y + shp.tl.y - shp.bl.y }, shp.tl };
        const Loop = struct {
            pub fn of(al: std.mem.Allocator, p: []const geom.Point) ?geom.Region {
                const segs = al.alloc(geom.Segment, p.len) catch return null;
                for (segs, 0..) |*sg, i| sg.* = .{ .line = .{ p[i], p[(i + 1) % p.len] } };
                const cs = al.alloc(geom.Wire, 1) catch return null;
                cs[0] = .{ .segments = segs };
                return .{ .wires = cs };
            }
        };
        const clipped = geom.boolean.clip(a, &.{Loop.of(a, &shp.window) orelse continue}, Loop.of(a, &quad) orelse continue) catch continue;
        if (clipped.len == 0) continue;
        for (clipped[0].wires) |c| {
            // Convex (two convex quadrilaterals' overlap): a fan.
            if (c.segments.len < 3) continue;
            const lifo = dvui.currentWindow().lifo();
            const n = c.segments.len;
            var tb = dvui.Triangles.Builder.init(lifo, n, 3 * (n - 2)) catch continue;
            defer tb.deinit(lifo);
            const pma: dvui.Color.PMA = .fromColor(dvui.Color.white.opacity(alpha * dvui.currentWindow().alpha));
            var v: std.ArrayList(dvui.Point.Physical) = .empty;
            for (c.segments) |sg| {
                const q = sg.start();
                const pos = sketch_session.skPx(area, it, q);
                v.append(a, pos) catch break;
                tb.appendVertex(.{ .pos = pos, .col = pma, .uv = canvas_paint.uvOf(uv, q) });
            }
            if (v.items.len != n) continue;
            for (1..n - 1) |k| tb.appendTriangles(&canvas_paint.ccw(v.items[0], v.items[k], v.items[k + 1], 0, @intCast(k), @intCast(k + 1)));
            dvui.renderTriangles(tb.build_unowned(), tex) catch {};
        }
    }
}

/// The figure drawn over a sketch, if it has one: its ink where the
/// sketch is.
pub fn drawSketchFigure(area: dvui.Rect.Physical, it: sketch_session.SkPlace, alpha: f32) void {
    const fi = doc.state.model.sketchFigure(it.item.id) orelse return;
    // The editor shows the draft's ink; views, the accepted ink.
    const draft = it.sketch == &it.item.sketch and it.item.accepted != null;
    const ft = (if (draft) canvas_figures.figureDraftTris(fi) else canvas_figures.figureTris(fi)) orelse return;
    const fb = ft.bounds;
    if (fb.isEmpty()) return;
    canvas_figures.drawFigureTris(area, ft, .{ .x0 = fb.x0 + it.at.x, .x1 = fb.x1 + it.at.x, .y0 = fb.y0 + it.at.y, .y1 = fb.y1 + it.at.y }, alpha);
}
