const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const construction_style = @import("construction.zig");
const gen_objects = @import("../gen_objects.zig");
const placed_models = @import("../placed_models.zig");
const sheet_view = @import("../sheet/root.zig");
const eq_edit = @import("../eq_edit.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const canvas_dims = @import("dims.zig");
const canvas_grids = @import("grids.zig");
const canvas_select = @import("select.zig");
const app = @import("../main.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("../sketch/session.zig");
const sketch_draw = @import("../sketch/draw.zig");
const sketch_on_canvas = @import("../sketch/on_canvas.zig");
const canvas_paint = @import("paint.zig");
const canvas_insets = @import("insets.zig");
const canvas_snap = @import("snap.zig");
const canvas_navigate = @import("navigate.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_layers = @import("layers.zig");

/// How near an outline counts as on it, in screen pixels.
const edge_px: f64 = 5;

/// What the pointer is over.
pub const HoverTarget = union(enum) {
    /// Near a container's outline: the container.
    tile: struct { id: TileId, box: geom.Box },
    track: struct { parent: Parent, region: usize, box: geom.Box },
    /// A segment of a track that holds content (an empty one has no
    /// boundary until it does): `panel` and `region` name the track holding
    /// the flow, `row` the segment's index in it.
    row: struct { parent: Parent, region: usize, row: usize, box: geom.Box },
    panel: struct { panel: usize, box: geom.Box },
    /// A grid on a panel (keys placed on a pitch grid): its whole extent.
    grid: struct { parent: Parent, index: usize },
    art: struct { panel: usize, index: usize, box: geom.Box },
    /// A placed figure, by its boundary.
    figure_place: struct { space: usize, index: usize, box: geom.Box },
    /// Near a construction line: the line (its part in view).
    guide: struct { space: usize, index: usize, seg: [2]geom.Point },
    /// The shown frame, by its boundary's edge.
    frame: usize,
    /// A view of another space, a raster image, a sketch's view: by their
    /// boundaries.
    view: struct { space: usize, index: usize },
    image: struct { space: usize, index: usize },
    sketch: struct { space: usize, index: usize },
    /// A generated object (an extension's result), by its box seen from
    /// above.
    generated: ObjectId,
    /// A placed 3D model, by its footprint's box.
    placed_model: ObjectId,
    /// Inside a tile, a slot's text: its label, and where in its source.
    slot: struct { tile: TileId, parent: Parent, label: usize, box: geom.Box, offset: u32 },
    /// In an expression being edited: near an object's box (chosen by a
    /// press), or inside text (the caret put there).
    eq_object: struct { start: u32, end: u32, corners: [4]geom.Point, at: geom.Point, lin: geom.Affine = .identity },
    eq_caret: struct { offset: u32 },
};

/// The edge tolerance in mm at the view's zoom.
pub fn edgeMm() f64 {
    return edge_px / @max(doc.state.view.ppm, 1e-6);
}

/// How far `p` is from box `b`'s outline (inside or out), mm.
fn outlineDistance(b: geom.Box, p: geom.Point) f64 {
    const inside = p.x >= b.x0 and p.x <= b.x1 and p.y >= b.y0 and p.y <= b.y1;
    if (inside) return @min(@min(p.x - b.x0, b.x1 - p.x), @min(p.y - b.y0, b.y1 - p.y));
    const dx = @max(@max(b.x0 - p.x, 0), p.x - b.x1);
    const dy = @max(@max(b.y0 - p.y, 0), p.y - b.y1);
    return @sqrt(dx * dx + dy * dy);
}

/// A label's box on the worksheet (its design box, the ink's where wider).
pub fn labelBox(pi: Parent, l: layout.place.PlacedLabel) geom.Box {
    const o = app.parentOrigin(pi);
    const d = l.render.design.join(l.render.ink);
    return .{ .x0 = d.x0 + l.origin.x + o.x, .y0 = d.y0 + l.origin.y + o.y, .x1 = d.x1 + l.origin.x + o.x, .y1 = d.y1 + l.origin.y + o.y };
}

/// Where the caret at source offset `off` stands in render `r`: at the
/// edge of the innermost object or field that starts or ends there (so
/// every place inside an expression's braces has one: after the last of
/// a script's characters, before its `}`), else where the render's own
/// stops put it.
pub fn caretAt(r: *const layout.render.Render, off: u32) ?layout.render.Caret {
    var best: ?struct { c: layout.render.Caret, nest: u8 } = null;
    for (r.boxes) |b| {
        if (b.kind == .structure) continue;
        // A leaf's edges are its characters' (inside \mathrm{…}'s braces).
        const at_start = (if (b.kind == .leaf) b.inner_start else b.start) == off;
        const at_end = (if (b.kind == .leaf) b.inner_end else b.end) == off;
        if (!at_start and !at_end) continue;
        if (best != null and best.?.nest >= b.nest) continue;
        const bb = eq_edit.boxBounds(b);
        // A field's height is its contents'; an empty one keeps a little.
        const y0 = @min(bb.y0, b.baseline[0].y);
        const y1 = @max(bb.y1, b.baseline[0].y + 0.3);
        best = .{ .c = .{ .x = if (at_end) bb.x1 else bb.x0, .y0 = y0, .y1 = y1 }, .nest = b.nest };
    }
    if (best) |x| return x.c;
    return r.caret(off);
}

/// The source offset in label `l` of panel `pi` (counted from `base` in
/// what it is part of) whose caret is nearest worksheet point `p`.
fn nearestCaret(pi: Parent, l: layout.place.PlacedLabel, p: geom.Point, src_len: u32) u32 {
    const local = eq_edit.eqLocal(l, app.parentOrigin(pi), p);
    var best: u32 = 0;
    var best_d: f64 = std.math.inf(f64);
    var off: u32 = 0;
    while (off <= src_len) : (off += 1) {
        const c = caretAt(l.render, off) orelse continue;
        const dy = if (local.y < c.y0) c.y0 - local.y else if (local.y > c.y1) local.y - c.y1 else 0;
        const d = @abs(c.x - local.x) + 4 * dy;
        if (d < best_d) {
            best_d = d;
            best = off;
        }
    }
    return best;
}

/// The end of the source label `l` draws (its elements' last byte).
fn renderEnd(l: layout.place.PlacedLabel) u32 {
    var end: u32 = 0;
    for (l.render.elements) |e| end = @max(end, e.end);
    return end;
}

/// What the pointer at worksheet point `p` is over (see "Pointing").
pub fn hoverTargetAt(p: geom.Point) ?HoverTarget {
    const tol = edgeMm();
    // In an expression being edited: its objects first.
    if (doc.canvas_eq) |q| {
        var best: ?struct { b: layout.render.ObjectBox, base: u32, pi: Parent, l: layout.place.PlacedLabel } = null;
        for (doc.state.solved.items, 0..) |placed, k| for (placed.labels) |l| {
            const pi = doc.state.model.parentAt(k);
            const piece = eq_edit.eqPiece(pi, l) orelse continue;
            const o = app.parentOrigin(pi);
            const local = eq_edit.eqLocal(l, o, p);
            for (l.render.boxes) |b| {
                if (b.kind == .field) continue;
                const bb = eq_edit.boxBounds(b);
                const grown: geom.Box = .{ .x0 = bb.x0 - tol, .y0 = bb.y0 - tol, .x1 = bb.x1 + tol, .y1 = bb.y1 + tol };
                if (!canvas_pick.contains(grown, local)) continue;
                if (best == null or b.nest > best.?.b.nest) best = .{ .b = b, .base = piece.base, .pi = pi, .l = l };
            }
        };
        if (best) |h| {
            const o = app.parentOrigin(h.pi);
            const local = eq_edit.eqLocal(h.l, o, p);
            if (outlineDistance(eq_edit.boxBounds(h.b), local) <= tol)
                return .{ .eq_object = .{ .start = h.b.start + h.base, .end = h.b.end + h.base, .corners = h.b.corners, .at = .{ .x = h.l.origin.x + o.x, .y = h.l.origin.y + o.y }, .lin = h.l.lin } };
            _ = q;
            return .{ .eq_caret = .{ .offset = h.base + nearestCaret(h.pi, h.l, p, renderEnd(h.l)) } };
        }
    }
    // A construction line, drawn over everything: near it, the line.
    if (doc.canvas_px) |area| if (guideNear(area, p)) |g| return .{ .guide = .{ .space = doc.shown_space, .index = g.index, .seg = g.seg } };
    // A tile: near its outline, the tile; inside, the slot nearest.
    for (doc.state.solved.items, 0..) |placed, pk| {
        const pi = doc.state.model.parentAt(pk);
        if (!app.shownIn(pi)) continue;
        for (placed.tiles) |t| {
            if (t.spacer) continue;
            const body = sheet_view.onSheet(pi, t.body);
            const grown: geom.Box = .{ .x0 = body.x0 - tol, .y0 = body.y0 - tol, .x1 = body.x1 + tol, .y1 = body.y1 + tol };
            if (!canvas_pick.contains(grown, p)) continue;
            if (outlineDistance(body, p) <= tol) return .{ .tile = .{ .id = t.id, .box = body } };
            var best: ?struct { k: usize, d: f64, box: geom.Box } = null;
            for (placed.labels, 0..) |l, k| {
                if (l.tile == null or l.tile.? != t.id) continue;
                const lb = labelBox(pi, l);
                const d = outlineDistance(lb, p) * @as(f64, if (canvas_pick.contains(lb, p)) -1 else 1);
                if (best == null or d < best.?.d) best = .{ .k = k, .d = d, .box = lb };
            }
            const hit = best orelse return .{ .tile = .{ .id = t.id, .box = body } };
            const l = placed.labels[hit.k];
            return .{ .slot = .{ .tile = t.id, .parent = pi, .label = hit.k, .box = hit.box, .offset = nearestCaret(pi, l, p, renderEnd(l)) } };
        }
    }
    // Any other boundary by its path (a track round all its rows, a
    // panel's edge path, line art's outlines, a grid, a placed figure, the
    // shown frame's edge): the nearest within the edge's width. Images,
    // views and sketches pick by their whole area here (a press inside
    // moves them); Select boundaries reaches them by their edges too.
    if (nearestBoundaryWithin(p, tol, false, .default)) |h| return h.target;
    return null;
}

/// Whether worksheet point `p` is on one of the selection's resize
/// handles (a press there drags it).
pub fn selectionHandleAt(p: geom.Point) bool {
    var hb: [8]canvas_select.Handle = undefined;
    const tol = 6 / doc.state.view.ppm;
    for (hb[0..canvas_select.resizeHandles(&hb)]) |h| {
        if (@abs(h.at.x - p.x) <= tol and @abs(h.at.y - p.y) <= tol) return true;
    }
    return false;
}

/// Boundaries' halos (`haloBox`, `haloSegment`), logical pixels: half the
/// core stroke, the glow's opacity at the core and its falloff radius
/// (a(t) = a0 / (1 + (t/r0)²)), and the opacity it is cut off at. The
/// owner, 2026-11-21, twice: too wide (core 3 px, r0 5 then 3 px, reaching
/// some 19 px); now a 1.5 px core and a glow gone within 6 px.
const halo_core_half: f64 = 0.75;

const halo_a0: f64 = 0.45;

const halo_r0: f64 = 1.5;

const halo_cut: f64 = 0.03;

/// A line's halo (device pixels, `p0` to `p1`): the inverse-square glow of
/// `haloBox` round a segment, its rings stadiums (a segment offset).
fn haloSegment(p0: dvui.Point.Physical, p1: dvui.Point.Physical, colour: dvui.Color) void {
    const Index = dvui.Vertex.Index;
    const ns: f64 = dvui.windowNaturalScale();
    const dx: f64 = p1.x - p0.x;
    const dy: f64 = p1.y - p0.y;
    const len = @sqrt(dx * dx + dy * dy);
    if (!(len > 0)) return;
    const base = std.math.atan2(dy, dx);
    const hw = halo_core_half * ns;
    const a0: f64 = halo_a0;
    const r0 = halo_r0 * ns;
    const t_max = r0 * @sqrt(a0 / halo_cut - 1);
    var rings: [26]struct { r: f64, a: f64 } = undefined;
    var n: usize = 0;
    rings[n] = .{ .r = 0.01, .a = 0.95 };
    n += 1;
    rings[n] = .{ .r = hw, .a = 0.95 };
    n += 1;
    rings[n] = .{ .r = hw + 0.8 * ns, .a = a0 };
    n += 1;
    var k: f64 = 1;
    while (n < rings.len - 1) : (k += 1) {
        const t = r0 * (std.math.pow(f64, 2, k * 0.5) - 1);
        if (t >= t_max) break;
        rings[n] = .{ .r = hw + 0.8 * ns + t, .a = a0 / (1 + (t / r0) * (t / r0)) };
        n += 1;
    }
    rings[n] = .{ .r = hw + 0.8 * ns + t_max, .a = 0 };
    n += 1;
    const K = 8;
    const per = 2 * K;
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, n * per, (n - 1) * per * 6) catch return;
    defer tb.deinit(lifo);
    const ends = [2][2]f64{ .{ p1.x, p1.y }, .{ p0.x, p0.y } };
    for (rings[0..n]) |r| {
        const col: dvui.Color.PMA = .fromColor(colour.opacity(@floatCast(r.a)));
        for (0..2) |e| for (0..K) |i| {
            const th = base - 0.5 * std.math.pi + @as(f64, @floatFromInt(e)) * std.math.pi + std.math.pi * @as(f64, @floatFromInt(i)) / (K - 1);
            tb.appendVertex(.{ .pos = .{ .x = @floatCast(ends[e][0] + r.r * @cos(th)), .y = @floatCast(ends[e][1] + r.r * @sin(th)) }, .col = col });
        };
    }
    for (0..n - 1) |j| for (0..per) |i| {
        const a: Index = @intCast(j * per + i);
        const b: Index = @intCast(j * per + (i + 1) % per);
        const c: Index = @intCast((j + 1) * per + i);
        const d: Index = @intCast((j + 1) * per + (i + 1) % per);
        const v = tb.vertexes.items;
        tb.appendTriangles(&canvas_paint.ccw(v[a].pos, v[b].pos, v[c].pos, a, b, c));
        tb.appendTriangles(&canvas_paint.ccw(v[b].pos, v[d].pos, v[c].pos, b, d, c));
    };
    dvui.renderTriangles(tb.build_unowned(), null) catch {};
}

/// A drag point's halo: the same inverse-square glow as `haloBox`, round
/// about a grip of half size `half` at `q` (device pixels), drawn under it.
pub fn haloPoint(q: dvui.Point.Physical, half: f32, colour: dvui.Color) void {
    const Index = dvui.Vertex.Index;
    const ns: f64 = dvui.windowNaturalScale();
    // Grab points: a fuller glow than boundaries' (the owner: subtle at 4 px).
    const a0: f64 = 0.7;
    const r0 = 5 * ns;
    const t_max = r0 * @sqrt(a0 / 0.012 - 1);
    const inner: f64 = @as(f64, half) * 1.2;
    var radii: [24]struct { r: f64, a: f64 } = undefined;
    var n: usize = 0;
    radii[n] = .{ .r = inner, .a = a0 };
    n += 1;
    var k: f64 = 1;
    while (n < radii.len - 1) : (k += 1) {
        const t = r0 * (std.math.pow(f64, 2, k * 0.5) - 1);
        if (t >= t_max) break;
        radii[n] = .{ .r = inner + t, .a = a0 / (1 + (t / r0) * (t / r0)) };
        n += 1;
    }
    radii[n] = .{ .r = inner + t_max, .a = 0 };
    n += 1;
    const seg = 28;
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, n * seg, (n - 1) * seg * 6) catch return;
    defer tb.deinit(lifo);
    for (radii[0..n]) |r| {
        const col: dvui.Color.PMA = .fromColor(colour.opacity(@floatCast(r.a)));
        for (0..seg) |i| {
            const th = 2 * std.math.pi * @as(f64, @floatFromInt(i)) / seg;
            tb.appendVertex(.{ .pos = .{ .x = q.x + @as(f32, @floatCast(r.r * @cos(th))), .y = q.y + @as(f32, @floatCast(r.r * @sin(th))) }, .col = col });
        }
    }
    for (0..n - 1) |j| for (0..seg) |i| {
        const a: Index = @intCast(j * seg + i);
        const b: Index = @intCast(j * seg + (i + 1) % seg);
        const c: Index = @intCast((j + 1) * seg + i);
        const d: Index = @intCast((j + 1) * seg + (i + 1) % seg);
        const v = tb.vertexes.items;
        tb.appendTriangles(&canvas_paint.ccw(v[a].pos, v[b].pos, v[c].pos, a, b, c));
        tb.appendTriangles(&canvas_paint.ccw(v[b].pos, v[d].pos, v[c].pos, b, d, c));
    };
    dvui.renderTriangles(tb.build_unowned(), null) catch {};
}

// Construction lines ------------------------------------------------------
//
// Infinite guide lines in a space (decided 2026-11-21): made with the
// Construction line tool, from two points (a drag, or a click, release and
// a click), Shift turning by 15° steps. On a canvas a line runs on without
// end: it is drawn where it crosses the view. In a frame it ends at the
// frame's boundary. Never output; a guide for alignment and attachment.

pub var guide_press_px: dvui.Point.Physical = .{};

/// The first point was a click: the next click is the second.
pub var guide_pending = false;

/// What a space's lines are drawn within: a frame's boundary, or (the
/// canvas) the view as it is now.
pub fn guideClipBox(area: dvui.Rect.Physical, space: usize) geom.Box {
    if (space < doc.state.model.spaces.items.len) if (doc.state.model.spaces.items[space].bound) |b| return b;
    const a = doc.state.view.toMm(area, .{ .x = area.x, .y = area.y });
    const b = doc.state.view.toMm(area, .{ .x = area.x + area.w, .y = area.y + area.h });
    return .{ .x0 = @min(a.x, b.x), .y0 = @min(a.y, b.y), .x1 = @max(a.x, b.x), .y1 = @max(a.y, b.y) };
}

/// A line through `p0` and `p1` added to the shown space (`steps`: its
/// angle to the nearest 15°), and made the context.
pub fn addGuideThrough(p0: geom.Point, p1: geom.Point, steps: bool) void {
    if (p0.x == p1.x and p0.y == p1.y) return;
    var angle = layout.model.lineAngle(p0, p1);
    angle = if (steps) @round(angle / 15) * 15 else @round(angle * 1000) / 1000;
    const i = app.act(.addGuide, .{ doc.shown_space, p0, angle }) catch return;
    doc.state.context = .{ .guide = .{ .space = doc.shown_space, .index = i } };
    doc.selection.clearRetainingCapacity();
    app.tell("Construction line added. ");
}

/// The shown space's construction lines, where they cross what is drawn.
pub fn drawGuides(area: dvui.Rect.Physical) void {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return;
    const ns = dvui.windowNaturalScale();
    const clip = guideClipBox(area, doc.shown_space);
    for (doc.state.model.spaces.items[doc.shown_space].guides.items, 0..) |g, gi| {
        const seg = g.clip(doc.state.model.placeOf(g.id), clip) orelse continue;
        const chosen = switch (doc.state.context) {
            .guide => |c| c.space == doc.shown_space and c.index == gi,
            else => false,
        };
        const c = if (chosen) app.colors.select else app.colors.construction;
        if (app.fluorescent(c)) app.glowUnder(&.{ doc.state.view.toPx(area, seg[0]), doc.state.view.toPx(area, seg[1]) }, false, ns, c);
        construction_style.line(&.{ doc.state.view.toPx(area, seg[0]), doc.state.view.toPx(area, seg[1]) }, c, (if (chosen) @as(f32, 1.6) else 1) * ns);
    }
}

/// The line being made: through its first point and the pointer.
pub fn drawConstructionPreview(area: dvui.Rect.Physical) void {
    if (doc.state.tool != .construction) return;
    const p0 = doc.guide_start orelse return;
    const m = doc.state.mouse orelse return;
    if (p0.x == m.x and p0.y == m.y) return;
    const ns = dvui.windowNaturalScale();
    var angle = layout.model.lineAngle(p0, m);
    if (shiftHeld()) angle = @round(angle / 15) * 15;
    const g: layout.model.Guide = .{ .angle = layout.model.measure.deg(angle) };
    const seg = g.clip(p0, guideClipBox(area, doc.shown_space)) orelse return;
    construction_style.line(&.{ doc.state.view.toPx(area, seg[0]), doc.state.view.toPx(area, seg[1]) }, app.colors.construction, ns);
    construction_style.point(doc.state.view.toPx(area, p0), app.colors.construction, 5);
}

/// Whether Shift is held now.
fn shiftHeld() bool {
    return dvui.currentWindow().modifiers.shift();
}

/// The construction line nearest worksheet point `p` in the shown space,
/// within the edge tolerance.
const GuideHit = struct { index: usize, seg: [2]geom.Point };

fn guideNear(area: dvui.Rect.Physical, p: geom.Point) ?GuideHit {
    if (doc.shown_space >= doc.state.model.spaces.items.len or !canvas_layers.ViewLayer.guides.shown()) return null;
    const clip = guideClipBox(area, doc.shown_space);
    var best: ?GuideHit = null;
    var best_d = edgeMm();
    for (doc.state.model.spaces.items[doc.shown_space].guides.items, 0..) |g, gi| {
        const seg = g.clip(doc.state.model.placeOf(g.id), clip) orelse continue;
        const d = g.distance(doc.state.model.placeOf(g.id), p);
        if (d <= best_d) {
            best_d = d;
            best = .{ .index = gi, .seg = seg };
        }
    }
    return best;
}

/// A construction line's properties: name, a point it passes through,
/// its angle and what holds it; Remove.
pub fn guideProperties(space: usize, index: usize) void {
    const saved_group = app.pushGroup("guide");
    defer app.popGroup(saved_group);
    if (space >= doc.state.model.spaces.items.len or index >= doc.state.model.spaces.items[space].guides.items.len) return;
    const g = doc.state.model.spaces.items[space].guides.items[index];
    const g_at = doc.state.model.placeOf(g.id);
    app.propText("Name", "{s}", .{doc.state.model.nameOf(g)}, 1);
    if (canvas_grids.measureProp("Through across, mm", g_at.x, -1e6, 1e6, 2)) |v| app.actM(app.mergeKey(.{ "guide", g.id }), .setGuide, .{ space, index, geom.Point{ .x = v, .y = g_at.y }, layout.model.measure.degOf(g.angle), g.lock }) catch {};
    if (canvas_grids.measureProp("Through up, mm", g_at.y, -1e6, 1e6, 3)) |v| app.actM(app.mergeKey(.{ "guide", g.id }), .setGuide, .{ space, index, geom.Point{ .x = g_at.x, .y = v }, layout.model.measure.degOf(g.angle), g.lock }) catch {};
    if (g.lock == .free) {
        if (canvas_grids.measureProp("Angle, °", g.angle, -360, 360, 4)) |v| app.actM(app.mergeKey(.{ "guide", g.id }), .setGuide, .{ space, index, g_at, layout.model.measure.degOf(v), g.lock }) catch {};
    } else app.propText("Angle, °", "{d:.2}", .{layout.model.measure.degOf(g.angle)}, 4);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 5 });
        defer row.deinit();
        app.propName("Held");
        const names = [_][]const u8{ "free", "its angle", "horizontal", "vertical" };
        var c: usize = @backingInt(g.lock);
        if (app.tdropdown(@src(), &names, .{ .choice = &c }, .{}, .{ .expand = .horizontal }) and c != @backingInt(g.lock)) {
            app.actM(app.mergeKey(.{ "guide lock", g.id }), .setGuide, .{ space, index, g_at, layout.model.measure.degOf(g.angle), @as(layout.model.GuideLock, @fromBackingInt(@intCast(c))) }) catch {};
        }
    }
    app.keyButton(@src(), "remove", 0, .{ .expand = .horizontal, .id_extra = 6, .margin = .{ .y = 6 }, .tag = "guide.remove" });
}

/// Select boundaries: what the pointer would pick, its whole boundary (an
/// object's path, `geom.path`), and the nearest point on it.
const BoundaryHit = struct {
    target: HoverTarget,
    boundary: Boundary,
    at: geom.Point,
    /// The ring and edge of `boundary` that `at` lies on.
    ring: usize = 0,
    edge: usize = 0,
};

/// Select boundaries: the object whose boundary path is nearest worksheet
/// point `p` (tiles, tracks with all their rows, line art, panels by their
/// edge, construction lines, the shown frame's edge, views, images,
/// sketches), within reach of it (the pointer inside, or near: 40 px); the
/// smaller of two as near. Each object gives its whole boundary
/// (`eachBoundary`), so any part of it picks the object.
pub fn nearestBoundary(p: geom.Point) ?BoundaryHit {
    return nearestBoundaryWithin(p, 40 * edgeMm() / edge_px, true, .all);
}

/// Which objects a search for boundaries looks at: all of them (Select
/// boundaries), or those plain pointing picks by their outlines (images,
/// views and sketches are picked by their areas, so a press inside drags).
const BoundaryKinds = enum { all, default };

/// The object whose boundary is nearest `p` within `reach` mm (or, with
/// `inside_counts`, with `p` inside it); see `nearestBoundary`.
fn nearestBoundaryWithin(p: geom.Point, reach: f64, inside_counts: bool, kinds: BoundaryKinds) ?BoundaryHit {
    var best: ?BoundaryHit = null;
    var best_d: f64 = std.math.inf(f64);
    var best_area: f64 = std.math.inf(f64);
    var best_inside = false;
    const Pick = struct {
        p: geom.Point,
        reach: f64,
        inside_counts: bool,
        kinds: BoundaryKinds,
        best: *?BoundaryHit,
        best_d: *f64,
        best_area: *f64,
        best_inside: *bool,
        /// Nearest wins. Where boundaries coincide (a track and its first
        /// row share a top edge; a panel and a tile may touch), nesting
        /// decides: a line first (it has no inside), then the one the
        /// pointer is inside, the smallest of those (from inside a track,
        /// its row); from outside them all, the largest (the container).
        /// An edge only (a frame's) counts only near its edge.
        fn consider(k: @This(), t: HoverTarget, bd: Boundary, edge_only: bool) void {
            if (k.kinds == .default) switch (t) {
                // A track is pointed at by its outline (its segments by
                // Select boundaries).
                .view, .image, .sketch, .row => return,
                else => {},
            };
            const n = bd.nearest(k.p) orelse return;
            const inside = k.inside_counts and !edge_only and bd.contains(k.p);
            if (n.d > k.reach and !inside) return;
            const ar = bd.area();
            const tie = @abs(n.d - k.best_d.*) <= 1e-6;
            const better = if (!tie) n.d < k.best_d.* else if (ar == 0 or k.best_area.* == 0)
                ar == 0 and k.best_area.* != 0
            else if (inside != k.best_inside.*)
                inside
            else if (inside)
                ar < k.best_area.*
            else
                ar > k.best_area.*;
            if (better) {
                k.best.* = .{ .target = t, .boundary = bd, .at = n.at, .ring = n.ring, .edge = n.edge };
                k.best_d.* = n.d;
                k.best_area.* = ar;
                k.best_inside.* = inside;
            }
        }
    };
    eachBoundary(Pick{ .p = p, .reach = reach, .inside_counts = inside_counts, .kinds = kinds, .best = &best, .best_d = &best_d, .best_area = &best_area, .best_inside = &best_inside });
    return best;
}

/// Every object of the shown space that can be pointed at, with its
/// boundary path (`geom.path`), handed to `k.consider(target, boundary,
/// edge_only)`: the one hit-test behind pointing, Select boundaries, the
/// halos and segment picks (the owner's item 48, 2026-11-27: irregular
/// paths are picked and haloed by their real outlines, never a box
/// standing in for them).
fn eachBoundary(k: anytype) void {
    const a = dvui.currentWindow().arena();
    // Curves flattened to a tenth of a pixel.
    const tol = 0.1 * edgeMm() / edge_px;
    for (doc.state.solved.items, 0..) |placed, pk| {
        const pi = doc.state.model.parentAt(pk);
        if (!app.shownIn(pi)) continue;
        const o = app.parentOrigin(pi);
        for (placed.tiles) |t| {
            if (t.spacer) continue;
            const b = sheet_view.onSheet(pi, t.body);
            // Its body: the back layer of its art (a key cap's outline),
            // else its body box.
            const bd = (if (t.shapes.len > 0 and t.shapes[0].outline.wires.len > 0)
                Boundary.outline(a, t.shapes[0].outline, tol, o)
            else
                Boundary.box(a, b)) catch continue;
            k.consider(.{ .tile = .{ .id = t.id, .box = b } }, bd, false);
        }
        // Each track once, whole: every row (or column) it has, filled or
        // not, inside one outline.
        for (0..doc.state.model.regionsIn(pi).len) |ri| {
            const pts = trackOutline(pi, ri);
            if (pts.len < 3) continue;
            var b = geom.Box.empty;
            for (pts) |q| b = b.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
            const bd = Boundary.polygon(a, pts) catch continue;
            k.consider(.{ .track = .{ .parent = pi, .region = ri, .box = b } }, bd, false);
        }
        // Grids: the outline round all their cells (half a cell beyond
        // the outer rows and columns, as they are drawn).
        for (0..doc.state.model.gridsIn(pi).len) |gi| {
            const sh = doc.state.model.gridShape(pi, gi);
            if (sh.cols == 0 or sh.rows == 0) continue;
            const cols: f64 = @floatFromInt(sh.cols);
            const rows: f64 = @floatFromInt(sh.rows);
            const corners = [4][2]f64{ .{ -0.5, -0.5 }, .{ cols - 0.5, -0.5 }, .{ cols - 0.5, rows - 0.5 }, .{ -0.5, rows - 0.5 } };
            const pts = a.alloc(geom.Point, 4) catch continue;
            for (corners, pts) |c, *q| {
                const g = doc.state.model.gridPoint(pi, gi, c[0], c[1]);
                q.* = .{ .x = g.x + o.x, .y = g.y + o.y };
            }
            const bd = Boundary.polygon(a, pts) catch continue;
            k.consider(.{ .grid = .{ .parent = pi, .index = gi } }, bd, false);
        }
        // Its segments that hold content, each a boundary within it.
        for (placed.tracks) |t| {
            const b = sheet_view.onSheet(pi, t.box);
            const bd = (if (t.map) |mx| blk: {
                const u = t.band;
                const pts = a.alloc(geom.Point, 4) catch continue;
                for ([_]geom.Point{ .{ .x = u.x0, .y = u.y0 }, .{ .x = u.x1, .y = u.y0 }, .{ .x = u.x1, .y = u.y1 }, .{ .x = u.x0, .y = u.y1 } }, pts) |c, *q| {
                    const m = mx.apply(c);
                    q.* = .{ .x = m.x + o.x, .y = m.y + o.y };
                }
                break :blk Boundary.polygon(a, pts);
            } else Boundary.box(a, b)) catch continue;
            k.consider(.{ .row = .{ .parent = t.flow_parent, .region = t.region, .row = t.track, .box = b } }, bd, false);
        }
        if (pi.panelIndex()) |ai| for (placed.art) |pa| {
            const b = sheet_view.onSheet(pi, pa.box);
            var rings: std.ArrayList(geom.path.Ring) = .empty;
            for (pa.shapes) |sh| {
                const one = Boundary.outline(a, sh.outline, tol, o) catch continue;
                rings.appendSlice(a, one.rings) catch {};
            }
            var bd: Boundary = if (rings.items.len > 0) .{ .rings = rings.items } else Boundary.box(a, b) catch continue;
            // Laid out before an edit removed it (the placement is a frame
            // behind): nothing to consider.
            if (pa.index >= doc.state.model.panels.items[ai].art.items.len) continue;
            // A figure's with a wrap: its border.
            {
                const ma = doc.state.model.panels.items[ai].art.items[pa.index];
                if (ma.figure.obj() != null and ma.border.fractions() != null) {
                    if (ma.borderOutline(a)) |ol| {
                        bd = Boundary.outline(a, ol, tol, o) catch bd;
                    } else |_| {}
                }
            }
            k.consider(.{ .art = .{ .panel = ai, .index = pa.index, .box = b } }, bd, false);
        };
    }
    for (0..doc.state.model.panels.items.len) |pi| {
        if (!app.shownPanel(pi)) continue;
        const b = app.panelBox(pi);
        // Its edge path when it has one (a sketch made a panel), else its
        // rectangle.
        const edge: ?geom.Region = if (app.placedOf(.{ .panel = pi })) |pl| pl.edge else null;
        const bd = (if (edge) |e| Boundary.outline(a, e, tol, app.panelOrigin(pi)) else Boundary.box(a, b)) catch continue;
        k.consider(.{ .panel = .{ .panel = pi, .box = b } }, bd, false);
    }
    // Placed figures: their boundaries.
    if (doc.shown_space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[doc.shown_space].figure_places.items, 0..) |fp, fk| {
        if (!canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, fp.id))) continue;
        const b = fp.box(doc.state.model.posOf(fp));
        const bd = (if (fp.border.fractions() != null)
            Boundary.outline(a, fp.border.outline(a, fp.inkBox(doc.state.model.posOf(fp)), layout.model.measure.mmOf(fp.margin)) catch continue, tol, .{ .x = 0, .y = 0 })
        else
            Boundary.box(a, b)) catch continue;
        k.consider(.{ .figure_place = .{ .space = doc.shown_space, .index = fk, .box = b } }, bd, false);
    };
    // Construction lines in the shown space (while their layer shows): a
    // boundary too, by their distance from the pointer; a line has no
    // area, so it wins a tie with a box's edge it lies on.
    if (doc.shown_space < doc.state.model.spaces.items.len and canvas_layers.ViewLayer.guides.shown()) {
        const far = 1e5;
        const clip: geom.Box = if (doc.canvas_free) |cf| guideClipBox(cf.area, doc.shown_space) else .{ .x0 = -far, .x1 = far, .y0 = -far, .y1 = far };
        for (doc.state.model.spaces.items[doc.shown_space].guides.items, 0..) |g, gi| {
            const seg = g.clip(doc.state.model.placeOf(g.id), clip) orelse continue;
            const bd = Boundary.segment(a, seg[0], seg[1]) catch continue;
            k.consider(.{ .guide = .{ .space = doc.shown_space, .index = gi, .seg = seg } }, bd, false);
        }
    }
    // The shown frame: its boundary's edge (inside it is the frame's
    // content; a press there chooses the frame as a plain click does).
    if (doc.shown_space < doc.state.model.spaces.items.len) if (doc.state.model.spaces.items[doc.shown_space].bound) |fb| {
        if (Boundary.box(a, fb)) |bd| k.consider(.{ .frame = doc.shown_space }, bd, true) else |_| {}
    };
    if (doc.shown_space < doc.state.model.spaces.items.len) {
        const sp = doc.state.model.spaces.items[doc.shown_space].*;
        // Views of other spaces, by the window they show.
        for (sp.views.items, 0..) |sv, vi| {
            if (!canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, sv.id))) continue;
            const bd = Boundary.box(a, canvas_insets.insetBox(sv)) catch continue;
            k.consider(.{ .view = .{ .space = doc.shown_space, .index = vi } }, bd, false);
        }
        // Raster images, by their boxes (an image is its rectangle).
        for (sp.images.items, 0..) |im, ii| {
            if (!canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, im.id))) continue;
            const bd = Boundary.box(a, im.box(doc.state.model.posOf(im))) catch continue;
            k.consider(.{ .image = .{ .space = doc.shown_space, .index = ii } }, bd, false);
        }
        // Generated objects, by their boxes seen from above.
        for (sp.generated.items) |g| {
            const gc = gen_objects.genCache(g) orelse continue;
            const bd = Boundary.box(a, gen_objects.genBox(g, gc)) catch continue;
            k.consider(.{ .generated = g.id }, bd, false);
        }
        // Placed 3D models, by their footprints' boxes.
        for (sp.models.items) |pm| {
            if (!canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, pm.id))) continue;
            const bd = Boundary.box(a, placed_models.current(pm.*).bounds(doc.state.model.posOf(placed_models.current(pm.*)))) catch continue;
            k.consider(.{ .placed_model = pm.id }, bd, false);
        }
        // Sketches' views, by their curves: a sketch has no box round it
        // (the owner, 2026-12-01: sketches are not bounded).
        for (sp.sketch_views.items, 0..) |_, i| {
            const bd = sketch_on_canvas.sketchBoundary(a, sketch_session.viewPlace(doc.shown_space, i) orelse continue) orelse continue;
            k.consider(.{ .sketch = .{ .space = doc.shown_space, .index = i } }, bd, false);
        }
    }
}

/// The context a pointed-at object is (what a press on its boundary
/// chooses); null for what is inside an expression or a slot.
fn targetContext(t: HoverTarget) ?app.Context {
    return switch (t) {
        .tile => |x| .{ .tile = x.id },
        .track => |x| .{ .region = .{ .parent = x.parent, .region = x.region } },
        .row => |x| .{ .row = .{ .parent = x.parent, .region = x.region, .row = x.row } },
        .panel => |x| .{ .panel = x.panel },
        .grid => |x| .{ .grid = .{ .parent = x.parent, .index = x.index } },
        .art => |x| .{ .art = .{ .panel = x.panel, .index = x.index } },
        .figure_place => |x| .{ .figure_place = .{ .space = x.space, .index = x.index } },
        .guide => |x| .{ .guide = .{ .space = x.space, .index = x.index } },
        .frame => |si| .{ .space = si },
        .view => |x| .{ .view = .{ .space = x.space, .index = x.index } },
        .image => |x| .{ .image = .{ .space = x.space, .index = x.index } },
        .sketch => |x| .{ .sketch = .{ .space = x.space, .index = x.index } },
        .generated => |id| .{ .generated = id },
        .placed_model => |id| .{ .placed_model = id },
        .slot, .eq_object, .eq_caret => null,
    };
}

/// The boundary path of the object context `c` names, in the shown space
/// (the same paths pointing measures: `eachBoundary`).
fn boundaryOf(c: app.Context) ?Boundary {
    var found: ?Boundary = null;
    const Find = struct {
        want: app.Context,
        found: *?Boundary,
        fn consider(k: @This(), t: HoverTarget, bd: Boundary, _: bool) void {
            if (k.found.* != null) return;
            const tc = targetContext(t) orelse return;
            if (std.meta.eql(tc, k.want)) k.found.* = bd;
        }
    };
    eachBoundary(Find{ .want = c, .found = &found });
    return found;
}

/// Whether `at` is inside the boundary path of `c`, or on it (within the
/// edge's width); true when it has none to measure.
pub fn insideBoundary(c: app.Context, at: geom.Point) bool {
    const bd = boundaryOf(c) orelse return true;
    if (bd.contains(at)) return true;
    const n = bd.nearest(at) orelse return true;
    return n.d <= edgeMm();
}

/// The boundary paths of containers `ids` (panels, tracks, line art,
/// images, placed figures) as shown, into `out` (null where not shown):
/// one walk of `eachBoundary` for them all.
pub fn boundariesOfObjects(ids: []const layout.model.ObjectId, out: []?Boundary) void {
    @memset(out, null);
    const Find = struct {
        ids: []const layout.model.ObjectId,
        out: []?Boundary,
        fn consider(k: @This(), t: HoverTarget, bd: Boundary, _: bool) void {
            switch (t) {
                .row => return, // a track's segment: the track is the object
                else => {},
            }
            const tc = targetContext(t) orelse return;
            const oid = canvas_levels.objectOfContext(tc) orelse return;
            const i = std.mem.indexOfScalar(layout.model.ObjectId, k.ids, oid) orelse return;
            if (k.out[i] == null) k.out[i] = bd;
        }
    };
    eachBoundary(Find{ .ids = ids, .out = out });
}

// Segments of paths (the owner's item 48, 2026-11-27): Shift+click on an
// object's boundary picks the segment of it there, the smooth run between
// its corners (`geom.path.segmentRun`: a side of a panel's edge path, an
// arc of line art's outline, a frame's side, a construction line), and
// adds it to the segment picks, or takes it out; each is haloed along its
// real path. Shift held near a boundary previews the segment a click
// would pick. As in a sketch, Shift+click on a curve is its piece; away
// from every boundary, Shift+click keeps its meaning (the container there
// into the selection). A pick is held by its object and its place
// relative to the object's boundary, so it follows the object when it
// moves, and is found again from it each frame.

/// A turn sharper than this ends a segment.
const segment_corner_deg: f64 = 20;

pub const SegmentPick = struct {
    owner: app.Context,
    /// The picked place, from the corner of the owner's boundary's bounds.
    rel: geom.Point,
};

pub fn pathBounds(bd: Boundary) geom.Box {
    var b = geom.Box.empty;
    for (bd.rings) |r| for (r.pts) |q| {
        b = b.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
    };
    return b;
}

/// The segment of boundary `bd` at its ring `ring`, edge `edge`.
fn segmentOf(bd: Boundary, ring: usize, edge: usize) ?geom.path.Ring {
    return (geom.path.segmentRun(dvui.currentWindow().arena(), bd, ring, edge, segment_corner_deg) catch return null) orelse null;
}

/// A pick's segment as it is now (its owner's boundary found again).
fn pickedSegment(sp: SegmentPick) ?geom.path.Ring {
    const bd = boundaryOf(sp.owner) orelse return null;
    const b = pathBounds(bd);
    const n = bd.nearest(.{ .x = b.x0 + sp.rel.x, .y = b.y0 + sp.rel.y }) orelse return null;
    return segmentOf(bd, n.ring, n.edge);
}

/// The boundary under `p` near enough for a segment pick (the edge's
/// width), and its segment there.
fn segmentAt(p: geom.Point) ?struct { hit: BoundaryHit, run: geom.path.Ring } {
    const h = nearestBoundaryWithin(p, edgeMm(), false, .all) orelse return null;
    if (targetContext(h.target) == null) return null;
    const run = segmentOf(h.boundary, h.ring, h.edge) orelse return null;
    return .{ .hit = h, .run = run };
}

/// Shift+click at `p`: the segment there in or out of the picks. Whether
/// there was one.
pub fn segmentPress(p: geom.Point) bool {
    const s = segmentAt(p) orelse return false;
    const owner = targetContext(s.hit.target).?;
    // Already picked (the same run of the same object): out.
    for (doc.segment_picks.items, 0..) |sp, i| {
        if (!std.meta.eql(sp.owner, owner)) continue;
        const run = pickedSegment(sp) orelse continue;
        if (sameRun(run, s.run)) {
            _ = doc.segment_picks.orderedRemove(i);
            doc.state.status = "Segment taken out of the picks. ";
            dvui.refresh(null, @src(), null);
            return true;
        }
    }
    const b = pathBounds(s.hit.boundary);
    doc.segment_picks.append(doc.state.gpa, .{ .owner = owner, .rel = .{ .x = s.hit.at.x - b.x0, .y = s.hit.at.y - b.y0 } }) catch return false;
    const B = struct {
        var buf: [128]u8 = undefined;
    };
    const len = geom.path.ringLength(s.run);
    const chord = if (s.run.pts.len >= 2) std.math.hypot(s.run.pts[s.run.pts.len - 1].x - s.run.pts[0].x, s.run.pts[s.run.pts.len - 1].y - s.run.pts[0].y) else 0;
    const shape = if (s.run.closed) "closed" else if (@abs(len - chord) <= 1e-6 * @max(len, 1)) "straight" else "curved";
    doc.state.status = std.fmt.bufPrint(&B.buf, "Segment of {s} picked: {d:.2} mm, {s} ({d} picked; Shift+click again takes it out). ", .{ owner.kindName(), len, shape, doc.segment_picks.items.len }) catch "";
    dvui.refresh(null, @src(), null);
    return true;
}

fn sameRun(x: geom.path.Ring, y: geom.path.Ring) bool {
    if (x.pts.len == 0 or y.pts.len == 0 or x.closed != y.closed) return false;
    const eq = struct {
        fn f(u: geom.Point, v: geom.Point) bool {
            return @abs(u.x - v.x) < 1e-6 and @abs(u.y - v.y) < 1e-6;
        }
    }.f;
    if (x.closed) return x.pts.len == y.pts.len and eq(x.pts[0], y.pts[0]);
    const xa = x.pts[0];
    const xb = x.pts[x.pts.len - 1];
    const ya = y.pts[0];
    const yb = y.pts[y.pts.len - 1];
    return (eq(xa, ya) and eq(xb, yb)) or (eq(xa, yb) and eq(xb, ya));
}

/// The segment picks haloed along their paths, and with Shift held the
/// segment a click would pick, fainter.
pub fn drawSegmentPicks(area: dvui.Rect.Physical) void {
    for (doc.segment_picks.items) |sp| {
        const run = pickedSegment(sp) orelse continue;
        haloPath(area, .{ .rings = &.{run} }, app.colors.select);
    }
    if (doc.state.tool != .select or !shiftHeld() or doc.state.drag != null or doc.sketch_edit != null) return;
    const m = doc.state.mouse orelse return;
    const s = segmentAt(m) orelse return;
    haloPath(area, .{ .rings = &.{s.run} }, app.colors.select.opacity(0.55));
}

/// A highlighted boundary path that is not a plain rectangle: the core
/// stroke and the inverse-square glow of `haloBox`, made as strokes of the
/// path stacked from widest to narrowest, each adding the opacity that
/// brings the glow to a(t) at its edge (so they compose to the falloff in
/// steps), and the inward glow kept (a stroke is centred on the path).
pub fn haloPath(area: dvui.Rect.Physical, bd: Boundary, colour: dvui.Color) void {
    const ns: f64 = dvui.windowNaturalScale();
    const hw = halo_core_half * ns;
    const r0 = halo_r0 * ns;
    const t_max = r0 * @sqrt(halo_a0 / halo_cut - 1);
    const lifo = dvui.currentWindow().lifo();
    // Ring radii (from the core's edge) and the glow there, widest first.
    var ts: [16]f64 = undefined;
    var n: usize = 0;
    ts[n] = t_max;
    n += 1;
    {
        var k: f64 = 8;
        while (k >= 1 and n < ts.len) : (k -= 1) {
            const t = r0 * (std.math.pow(f64, 2, k * 0.5) - 1);
            if (t < t_max) {
                ts[n] = t;
                n += 1;
            }
        }
    }
    const glow = struct {
        fn f(t: f64, a0: f64, r: f64, tm: f64) f64 {
            return if (t >= tm) 0 else a0 / (1 + (t / r) * (t / r));
        }
    }.f;
    for (bd.rings) |r| {
        if (r.pts.len < 2) continue;
        if (!r.closed and r.pts.len == 2) {
            haloSegment(doc.state.view.toPx(area, r.pts[0]), doc.state.view.toPx(area, r.pts[1]), colour);
            continue;
        }
        const q = lifo.alloc(dvui.Point.Physical, r.pts.len) catch continue;
        defer lifo.free(q);
        for (r.pts, q) |p, *o| o.* = doc.state.view.toPx(area, p);
        // Opacity so far beneath (composited from the outside in).
        var below: f64 = 0;
        for (0..n) |i| {
            const inner = if (i + 1 < n) ts[i + 1] else 0;
            const want = glow(inner, halo_a0, r0, t_max);
            if (want <= below) continue;
            const step = (want - below) / (1 - below);
            below = want;
            const w = 2 * (hw + 0.8 * ns + ts[i]);
            dvui.Path.stroke(.{ .points = q }, .{ .thickness = @floatCast(w), .color = .{ .color = colour.opacity(@floatCast(step)) }, .closed = r.closed });
        }
        dvui.Path.stroke(.{ .points = q }, .{ .thickness = @floatCast(2 * hw), .color = .{ .color = colour.opacity(0.95) }, .closed = r.closed });
    }
}

/// A boundary's halo: the box halo for a plain rectangle, else the path's.
pub fn haloBoundary(area: dvui.Rect.Physical, bd: Boundary, colour: dvui.Color) void {
    if (bd.asBox()) |b| haloBox(area, b, colour) else haloPath(area, bd, colour);
}

/// A highlighted boundary: a medium stroke along box `b` (worksheet mm)
/// with a translucent halo either side whose opacity falls off as the
/// inverse square of the distance from the stroke's edge,
/// a(t) = a0 / (1 + (t / r0)²). DVUI has no shaders to blur or shade a
/// distance field, so the halo is geometry: rings of the outline offset
/// outward (rounded, as an offset rectangle is) and inward, each vertex
/// coloured with the falloff's opacity at its distance, the opacity
/// interpolated between rings, blended over what is beneath (premultiplied).
/// Rings are closer where the falloff is steep.
pub fn haloBox(area: dvui.Rect.Physical, b: geom.Box, colour: dvui.Color) void {
    const Index = dvui.Vertex.Index;
    const ns: f64 = dvui.windowNaturalScale();
    const p0 = doc.state.view.toPx(area, .{ .x = b.x0, .y = b.y0 });
    const p1 = doc.state.view.toPx(area, .{ .x = b.x1, .y = b.y1 });
    const x0: f64 = @min(p0.x, p1.x);
    const x1: f64 = @max(p0.x, p1.x);
    const y0: f64 = @min(p0.y, p1.y);
    const y1: f64 = @max(p0.y, p1.y);
    const hw = halo_core_half * ns; // half the core stroke
    const aa = 0.8 * ns; // the core's anti-aliased edge
    const core: f64 = 0.95;
    const a0: f64 = halo_a0;
    const r0 = halo_r0 * ns;
    const t_max = r0 * @sqrt(a0 / halo_cut - 1);
    const inner_room = @min(x1 - x0, y1 - y0) / 2;
    // The rings: signed distance from the outline, and opacity there.
    var rings: [48]struct { d: f64, a: f64 } = undefined;
    var n: usize = 0;
    const falloff = struct {
        fn f(t: f64, a: f64, r: f64) f64 {
            return a / (1 + (t / r) * (t / r));
        }
    }.f;
    // Inward, from the halo's inner end to the core.
    var steps: [20]f64 = undefined;
    var ns_steps: usize = 0;
    {
        var k: f64 = 1;
        while (ns_steps < steps.len) : (k += 1) {
            const t = r0 * (std.math.pow(f64, 2, k * 0.5) - 1);
            if (t >= t_max) break;
            steps[ns_steps] = t;
            ns_steps += 1;
        }
    }
    {
        // Inner glow, deepest first (only as far as the box has room).
        var i: usize = ns_steps + 1;
        while (i > 0) {
            i -= 1;
            const t = if (i == ns_steps) t_max else steps[i];
            const d = -(hw + aa + t);
            if (-d >= inner_room) continue;
            rings[n] = .{ .d = d, .a = if (i == ns_steps) 0 else falloff(t, a0, r0) };
            n += 1;
        }
        if (hw + aa < inner_room) {
            rings[n] = .{ .d = -(hw + aa), .a = a0 };
            n += 1;
        }
        rings[n] = .{ .d = -@min(hw, inner_room), .a = core };
        n += 1;
        rings[n] = .{ .d = hw, .a = core };
        n += 1;
        rings[n] = .{ .d = hw + aa, .a = a0 };
        n += 1;
        for (0..ns_steps + 1) |j| {
            const t = if (j == ns_steps) t_max else steps[j];
            rings[n] = .{ .d = hw + aa + t, .a = if (j == ns_steps) 0 else falloff(t, a0, r0) };
            n += 1;
        }
    }
    // Each ring: 4 corners, K points each (an outward ring's corners are
    // arcs; an inward ring's are its corners, repeated).
    const K = 6;
    const per = 4 * K;
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, n * per, (n - 1) * per * 6) catch return;
    defer tb.deinit(lifo);
    const corner = [4][2]f64{ .{ x0, y0 }, .{ x1, y0 }, .{ x1, y1 }, .{ x0, y1 } };
    const arc_from = [4]f64{ std.math.pi, 1.5 * std.math.pi, 0, 0.5 * std.math.pi };
    const inward = [4][2]f64{ .{ 1, 1 }, .{ -1, 1 }, .{ -1, -1 }, .{ 1, -1 } };
    for (rings[0..n]) |r| {
        const col: dvui.Color.PMA = .fromColor(colour.opacity(@floatCast(r.a)));
        for (0..4) |c| for (0..K) |k| {
            var x = corner[c][0];
            var y = corner[c][1];
            if (r.d >= 0) {
                const th = arc_from[c] + 0.5 * std.math.pi * @as(f64, @floatFromInt(k)) / (K - 1);
                x += r.d * @cos(th);
                y += r.d * @sin(th);
            } else {
                x += -r.d * inward[c][0];
                y += -r.d * inward[c][1];
            }
            tb.appendVertex(.{ .pos = .{ .x = @floatCast(x), .y = @floatCast(y) }, .col = col });
        };
    }
    for (0..n - 1) |j| for (0..per) |i| {
        const a: Index = @intCast(j * per + i);
        const bb: Index = @intCast(j * per + (i + 1) % per);
        const c: Index = @intCast((j + 1) * per + i);
        const d: Index = @intCast((j + 1) * per + (i + 1) % per);
        const va = tb.vertexes.items[a].pos;
        const vb = tb.vertexes.items[bb].pos;
        const vc = tb.vertexes.items[c].pos;
        const vd = tb.vertexes.items[d].pos;
        tb.appendTriangles(&canvas_paint.ccw(va, vb, vc, a, bb, c));
        tb.appendTriangles(&canvas_paint.ccw(vb, vd, vc, bb, d, c));
    };
    dvui.renderTriangles(tb.build_unowned(), null) catch {};
}

/// A pointer action is running: a drag on the canvas or in a sketch has
/// gone past a few pixels and is not yet let go (a pan, a move, a box), or
/// a quick zoom is held. Nothing the pointer passes over is highlighted
/// meanwhile (the owner, 2026-12-05); when it ends, the hover is found
/// again where the pointer is.
pub var pointer_dragged = false;

pub var press_px: dvui.Point.Physical = .{};

pub fn noteDrag(p: dvui.Point.Physical) void {
    if (@abs(p.x - press_px.x) + @abs(p.y - press_px.y) > 3 * dvui.windowNaturalScale()) pointer_dragged = true;
}

pub fn actionRunning() bool {
    return pointer_dragged or canvas_navigate.zoom_hold != null;
}

/// Draws what the pointer is over: a container's outline, a slot's text,
/// an object's box; and sets the pointer's shape.
pub fn drawHover(area: dvui.Rect.Physical) void {
    doc.hover_target = null;
    if (doc.state.tool != .select or actionRunning()) return;
    if (doc.state.drag != null or doc.panel_edit != null or doc.sketch_edit != null or app.canvas_prompt or canvas_select.engagingPoint()) return;
    const m = doc.state.mouse orelse return;
    const hit: ?BoundaryHit = if (canvas_snap.boundary_mode) nearestBoundary(m) else null;
    const over_text: ?HoverTarget = if (canvas_snap.boundary_mode and doc.canvas_eq == null) (if (slotTextAt(m)) |x| HoverTarget{ .slot = x } else null) else null;
    const t = over_text orelse (if (canvas_snap.boundary_mode) (if (hit) |h| h.target else null) else hoverTargetAt(m)) orelse return;
    doc.hover_target = t;
    const px = dvui.windowNaturalScale();
    const hover = app.colors.select.opacity(0.75);
    // Halos mark what can be selected only while Select boundaries is on
    // (off, hovering shows only a slot's text; the owner, 2026-11-22), and
    // only while nothing is selected: with a selection its drag points
    // glow (drawSelection); while content is edited, nothing does (the
    // caret is the speckle).
    const halo_ok = canvas_snap.boundary_mode and doc.selection.items.len == 0 and doc.canvas_eq == null and doc.track_cursor == null;
    // Select boundaries: the picked object's whole boundary haloed, and
    // the point on it nearest the pointer marked.
    if (over_text == null) if (hit) |h| if (halo_ok) {
        haloBoundary(area, h.boundary, app.colors.select);
        const c = doc.state.view.toPx(area, h.at);
        sketch_draw.skRing(c, 3 * px, app.colors.select, 1.5 * px);
    };
    switch (t) {
        .tile, .track, .row, .panel, .grid, .art, .guide, .figure_place, .frame, .view, .image, .sketch, .generated, .placed_model => {},
        .slot => |x| {
            doc.state.view.rect(area, x.box).fill(.square, .{ .color = .{ .color = app.colors.select.opacity(0.08) } });
            doc.state.view.rect(area, x.box).stroke(.square, .{ .thickness = px, .color = .{ .color = hover } });
            dvui.cursorSet(.ibeam);
        },
        .eq_object => |x| eq_edit.strokeQuad(area, x.corners, x.at, x.lin, hover, 2.5 * px),
        .eq_caret => dvui.cursorSet(.ibeam),
    }
}

/// A plain press at worksheet point `p`: what the pointer is over, taken
/// (a container selected, a slot's text edited there, an object chosen,
/// the caret put). Whether it took the press.
pub fn hoverPress(p: geom.Point) bool {
    const t = (if (canvas_snap.boundary_mode) (if (nearestBoundary(p)) |h| h.target else null) else hoverTargetAt(p)) orelse return false;
    return pressTarget(t);
}

/// A press right on the outline of something drawn inside a text track's
/// segment (line art, a placed figure, an image, a construction line …):
/// that thing, before the press would go into the text (item 48: what is
/// drawn there is picked by its real outline). Whether it took the press.
pub fn outlinePress(p: geom.Point) bool {
    const h = nearestBoundaryWithin(p, edgeMm(), false, if (canvas_snap.boundary_mode) .all else .default) orelse return false;
    switch (h.target) {
        .art, .figure_place, .grid, .guide, .image, .view, .sketch, .generated, .placed_model => return pressTarget(h.target),
        else => return false,
    }
}

/// Takes what pointing found (see `hoverPress`).
pub fn pressTarget(t: HoverTarget) bool {
    switch (t) {
        .tile => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .tile = x.id });
        },
        .track => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .region = .{ .parent = x.parent, .region = x.region } });
            // The container is the selection: its drag points show.
            if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        },
        .panel => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .panel = x.panel });
            // The container is the selection: its drag points show.
            if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        },
        .grid => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .grid = .{ .parent = x.parent, .index = x.index } });
        },
        .row => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .row = .{ .parent = x.parent, .region = x.region, .row = x.row } });
        },
        .guide => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .guide = .{ .space = x.space, .index = x.index } });
        },
        .figure_place => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .figure_place = .{ .space = x.space, .index = x.index } });
            // The container is the selection: its drag points show.
            if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        },
        .art => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .art = .{ .panel = x.panel, .index = x.index } });
            // The container is the selection: its drag points show.
            if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        },
        .frame => |si| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .space = si });
        },
        .view => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .view = .{ .space = x.space, .index = x.index } });
        },
        .image => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            canvas_levels.levelSet(.{ .image = .{ .space = x.space, .index = x.index } });
            if (canvas_levels.objectOfContext(doc.state.context)) |id| doc.selection.append(doc.state.gpa, id) catch {};
        },
        .sketch => |x| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            doc.selection.clearRetainingCapacity();
            sketch_on_canvas.pickSketch(.{ .space = x.space, .index = x.index });
        },
        .generated => |id| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            doc.selection.clearRetainingCapacity();
            canvas_levels.levelSet(.{ .generated = id });
        },
        .placed_model => |id| {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            doc.track_cursor = null;
            doc.selection.clearRetainingCapacity();
            canvas_levels.levelSet(.{ .placed_model = id });
        },
        .slot => |x| return slotPress(x),
        .eq_object => |x| {
            eq_edit.canvas_eq_seq += 1;
            eq_edit.eqPick(x.start, x.end);
        },
        .eq_caret => |x| {
            eq_edit.canvas_eq_seq += 1;
            eq_edit.eqMove(x.offset, null);
        },
    }
    dvui.refresh(null, @src(), null);
    return true;
}

const SlotHit = @FieldType(HoverTarget, "slot");

/// A press on a slot's text: that slot's text edited, the caret where
/// pressed. Whether it took the press.
pub fn slotPress(x: SlotHit) bool {
    const l = (app.placedOf(x.parent) orelse return false).labels[x.label];
    const k = l.slot;
    const tracks = doc.state.model.prototypeOf(x.tile).tracks.items;
    if (k >= tracks.len) return false;
    if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
    doc.track_cursor = null;
    doc.flow_anchor = null;
    canvas_levels.levelSet(.{ .tile = x.tile });
    doc.expr_track = tracks[k].id;
    eq_edit.enterTileTrack(x.tile);
    if (doc.canvas_eq == null) return true;
    // The caret: the press's place in this piece, past what comes before
    // the piece in the slot's text.
    const base: u32 = if (eq_edit.eqPiece(x.parent, l)) |pc| pc.base else 0;
    eq_edit.canvas_eq_seq += 1;
    eq_edit.eqMove(base + x.offset, null);
    dvui.refresh(null, @src(), null);
    return true;
}

/// The slot text clearly under worksheet point `p`: inside a tile, away
/// from its outline (that is the tile's), within the box of one of its
/// slots' text (the smallest, where they overlap). Text is text wherever
/// it sits: a press on it edits it, in Select boundaries too.
pub fn slotTextAt(p: geom.Point) ?SlotHit {
    const tol = edgeMm();
    var best: ?SlotHit = null;
    var best_area: f64 = std.math.inf(f64);
    for (doc.state.solved.items, 0..) |placed, pk| {
        const pi = doc.state.model.parentAt(pk);
        if (!app.shownIn(pi) or !app.parentLayerOpen(pi)) continue;
        for (placed.tiles) |t| {
            if (t.spacer) continue;
            const body = sheet_view.onSheet(pi, t.body);
            if (!canvas_pick.contains(body, p) or outlineDistance(body, p) <= tol) continue;
            for (placed.labels, 0..) |l, k| {
                if (l.tile == null or l.tile.? != t.id) continue;
                const lb = labelBox(pi, l);
                if (!canvas_pick.contains(lb, p)) continue;
                const ar = lb.width() * lb.height();
                if (ar >= best_area) continue;
                best_area = ar;
                best = .{ .tile = t.id, .parent = pi, .label = k, .box = lb, .offset = nearestCaret(pi, l, p, renderEnd(l)) };
            }
        }
    }
    return best;
}

/// Whether worksheet point `p` is on a tile's body (a sort in a flow is
/// the tile's to take, not the flow's text).
pub fn tileBodyAt(p: geom.Point) bool {
    for (doc.state.solved.items, 0..) |placed, pk| {
        const pi = doc.state.model.parentAt(pk);
        if (!app.shownIn(pi) or !app.parentLayerOpen(pi)) continue;
        for (placed.tiles) |t| {
            if (!t.spacer and canvas_pick.contains(sheet_view.onSheet(pi, t.body), p)) return true;
        }
    }
    return false;
}

/// A press at worksheet point `p` while an expression is edited on the
/// canvas: the innermost object box there (not a field's) chosen, a
/// structure with a head by its head, anything else with the caret at its
/// start. Whether one was there.
fn eqBoxPress(p: geom.Point) bool {
    if (doc.canvas_eq == null) return false;
    var best: ?struct { b: layout.render.ObjectBox, base: u32 } = null;
    for (doc.state.solved.items, 0..) |placed, k| {
        const pi = doc.state.model.parentAt(k);
        const o = app.parentOrigin(pi);
        for (placed.labels) |l| {
            const piece = eq_edit.eqPiece(pi, l) orelse continue;
            const local = eq_edit.eqLocal(l, o, p);
            for (l.render.boxes) |b| {
                if (b.kind == .field or !insideQuad(b.corners, local)) continue;
                if (best == null or b.nest > best.?.b.nest) best = .{ .b = b, .base = piece.base };
            }
        }
    }
    const hit = best orelse return false;
    eq_edit.canvas_eq_seq += 1;
    eq_edit.eqPick(hit.b.start + hit.base, hit.b.end + hit.base);
    return true;
}

/// Whether `p` is inside the quadrilateral `c` (convex, either winding).
fn insideQuad(c: [4]geom.Point, p: geom.Point) bool {
    var sign: f64 = 0;
    for (0..4) |i| {
        const a = c[i];
        const b = c[(i + 1) % 4];
        const cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
        if (cross == 0) continue;
        if (sign == 0) sign = cross else if ((cross > 0) != (sign > 0)) return false;
    }
    return true;
}

/// The cursor: a bar across its row or column between items.
pub fn drawCursor(area: dvui.Rect.Physical, pi: Parent, placed: *const layout.place.Placed, c: flow_view.TrackCursor) void {
    flow_view.drawFlowSelection(area, pi, placed, c);
    const stops = flow_view.flowStops(c.parent, c.region);
    const at: struct { segment: usize, along: f64 } = if (flow_view.stopAt(stops, c.index, c.offset)) |k| blk: {
        if (!stops[k].parent.eql(pi)) return;
        break :blk .{ .segment = stops[k].segment, .along = stops[k].along };
    } else blk: {
        const p = flow_view.cursorPlace(c) orelse return;
        break :blk .{ .segment = p.segment, .along = p.along };
    };
    for (placed.tracks) |t| {
        if (!t.flow_parent.eql(c.parent) or t.region != c.region or t.track != at.segment) continue;
        const pos = at.along;
        // In the track's own frame (a turned track's band as placed before
        // its turn), mapped to the sheet after.
        const b = sheet_view.onSheet(pi, t.unmapped());
        const po = app.parentOrigin(pi);
        const tm: ?geom.Affine = if (t.map) |mx| geom.Affine.translate(-po.x, -po.y).then(mx).then(geom.Affine.translate(po.x, po.y)) else null;
        // The cursor pulses: it is where typing goes.
        const focus = app.colors.select.opacity(pulse());
        // The segment, faintly, then the bar a little past its edges.
        if (tm == null) doc.state.view.rect(area, b).fill(.square, .{ .color = .{ .color = focus.opacity(0.06) } });
        const over = 1.0;
        var p0: geom.Point = if (t.major == .row) .{ .x = b.x0 + pos, .y = b.y0 - over } else .{ .x = b.x0 - over, .y = b.y1 - pos };
        var p1: geom.Point = if (t.major == .row) .{ .x = b.x0 + pos, .y = b.y1 + over } else .{ .x = b.x1 + over, .y = b.y1 - pos };
        // What typing here takes, shown by the caret: wider for bold,
        // slanted (12°, about its middle) for italic.
        const ar = dvui.currentWindow().arena();
        const here = flow_view.flowPos(c);
        const bold = doc.state.model.emphasisOver(ar, c.parent, c.region, here, here, .bold) catch false;
        const italic = doc.state.model.emphasisOver(ar, c.parent, c.region, here, here, .italic) catch false;
        if (italic) {
            const lean = std.math.tan(12.0 * std.math.pi / 180.0) * (if (t.major == .row) p1.y - p0.y else p1.x - p0.x) / 2;
            if (t.major == .row) {
                p0.x -= lean;
                p1.x += lean;
            } else {
                p0.y += lean;
                p1.y -= lean;
            }
        }
        if (tm) |mx| {
            p0 = mx.apply(p0);
            p1 = mx.apply(p1);
        }
        speckleCaretWide(doc.state.view.toPx(area, p0), doc.state.view.toPx(area, p1), if (bold) 2.5 else 1);
        app.markCaret(doc.state.view.toPx(area, p0), doc.state.view.toPx(area, p1));
        return;
    }
}

/// A box outlined in dashes, about 2 mm long, on the worksheet.
/// The active selection's outline: dashes that march round box `b`,
/// fixed in screen size whatever the zoom. Keeps the canvas redrawing
/// while it shows.
pub fn marchingBox(area: dvui.Rect.Physical, b: geom.Box, colour: dvui.Color, width: f32) void {
    const r = doc.state.view.rect(area, b);
    marchingQuad(.{ .{ .x = r.x, .y = r.y }, .{ .x = r.x + r.w, .y = r.y }, .{ .x = r.x + r.w, .y = r.y + r.h }, .{ .x = r.x, .y = r.y + r.h } }, colour, width);
}

/// A transformed object's selection: its box as made, mapped by `m` (its
/// own frame to the sheet), marching like `marchingBox`.
pub fn marchingMapped(area: dvui.Rect.Physical, b: geom.Box, m: geom.Affine, colour: dvui.Color, width: f32) void {
    const c = [_]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } };
    var pts: [4]dvui.Point.Physical = undefined;
    for (c, &pts) |q, *o| o.* = doc.state.view.toPx(area, m.apply(q));
    marchingQuad(pts, colour, width);
}

fn marchingQuad(pts: [4]dvui.Point.Physical, colour: dvui.Color, width: f32) void {
    const ns = dvui.windowNaturalScale();
    const dash: f32 = 6 * ns;
    const phase: f32 = @floatCast(@mod(@as(f64, @floatFromInt(@divTrunc(dvui.frameTimeNS(), std.time.ns_per_ms))) * 0.03 * ns, 2 * dash));
    app.glowUnder(&pts, true, width, colour);
    // Under the dashes, a faint solid line, so the box reads between them.
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = width, .color = .{ .color = colour.opacity(0.25) }, .closed = true });
    var walked: f32 = -phase;
    for (0..4) |i| {
        const a = pts[i];
        const z = pts[(i + 1) % 4];
        const len = @sqrt((z.x - a.x) * (z.x - a.x) + (z.y - a.y) * (z.y - a.y));
        if (len <= 0) continue;
        // Dashes start every 2·dash along the whole perimeter.
        var d: f32 = @mod(-walked, 2 * dash);
        if (d > dash) d -= 2 * dash;
        while (d < len) : (d += 2 * dash) {
            const s0 = @max(0, d);
            const s1 = @min(len, d + dash);
            if (s1 <= s0) continue;
            const p0: dvui.Point.Physical = .{ .x = a.x + (z.x - a.x) * s0 / len, .y = a.y + (z.y - a.y) * s0 / len };
            const p1: dvui.Point.Physical = .{ .x = a.x + (z.x - a.x) * s1 / len, .y = a.y + (z.y - a.y) * s1 / len };
            dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = width, .color = .{ .color = colour } });
        }
        walked += len;
    }
    animate();
}

/// How strongly the flow cursor shows now, 0.55 to 1: a slow pulse.
/// The caret's colour: a laser's red, unlike anything else drawn.
const laser: dvui.Color = .{ .r = 0xff, .g = 0x1f, .b = 0x2d };

/// The caret drawn as laser speckle (decided 2026-11-21: in content
/// editing the caret attracts the eye, and nothing is haloed): from `p0` to
/// `p1` (device pixels), a faint core line under grains whose brightness
/// follows laser speckle's statistics, negative exponential (most grains
/// dim, a few blazing: I = −ln U), peaked across the bar, the pattern
/// re-drawn 25 times a second so it boils as a laser spot does.
pub fn speckleCaret(p0: dvui.Point.Physical, p1: dvui.Point.Physical) void {
    speckleCaretWide(p0, p1, 1);
}

/// The caret `wide` times its usual width (a bold caret: 2.5).
fn speckleCaretWide(p0: dvui.Point.Physical, p1: dvui.Point.Physical, wide: f32) void {
    const Index = dvui.Vertex.Index;
    animate();
    const ns: f32 = dvui.windowNaturalScale();
    const dx = p1.x - p0.x;
    const dy = p1.y - p0.y;
    const len = @sqrt(dx * dx + dy * dy);
    if (!(len > 0)) return;
    const u: [2]f32 = .{ dx / len, dy / len };
    const nrm: [2]f32 = .{ -u[1], u[0] };
    // The core: where the caret is, always legible.
    dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = 1.2 * ns * wide, .color = .{ .color = laser.opacity(0.55) } });
    const cell: f32 = 1.3 * ns;
    const along: usize = @intFromFloat(@ceil(len / cell));
    const across: usize = if (wide > 1) 9 else 5;
    const sigma: f32 = 1.4 * ns * wide;
    // The pattern: one per 40 ms, the same within a frame.
    const tick: u64 = @intCast(@divTrunc(@max(0, platform.monotonicNs()), 40 * std.time.ns_per_ms));
    var prng = std.Random.DefaultPrng.init(tick *% 0x9E3779B97F4A7C15 +% @as(u64, @intFromFloat(@abs(p0.x) * 7 + @abs(p0.y))));
    const rnd = prng.random();
    const n = along * across;
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, 4 * n, 6 * n) catch return;
    defer tb.deinit(lifo);
    var k: usize = 0;
    for (0..along) |i| for (0..across) |jj| {
        const j: f32 = @as(f32, @floatFromInt(jj)) - @as(f32, @floatFromInt(across - 1)) / 2.0;
        const off = j * cell * 0.8;
        const env = @exp(-(off * off) / (2 * sigma * sigma));
        const intensity: f32 = -@log(1 - rnd.float(f32) * 0.999);
        const a = std.math.clamp(0.75 * intensity * env, 0, 1);
        if (a < 0.04) continue;
        const t = (@as(f32, @floatFromInt(i)) + 0.5 + (rnd.float(f32) - 0.5) * 0.6) * cell;
        if (t > len) continue;
        const cx = p0.x + u[0] * t + nrm[0] * (off + (rnd.float(f32) - 0.5) * 0.5 * cell);
        const cy = p0.y + u[1] * t + nrm[1] * (off + (rnd.float(f32) - 0.5) * 0.5 * cell);
        const h = 0.5 * cell * (0.6 + 0.4 * @min(1, intensity / 2));
        const col: dvui.Color.PMA = .fromColor(laser.opacity(a));
        const base: Index = @intCast(4 * k);
        tb.appendVertex(.{ .pos = .{ .x = cx - h, .y = cy - h }, .col = col });
        tb.appendVertex(.{ .pos = .{ .x = cx + h, .y = cy - h }, .col = col });
        tb.appendVertex(.{ .pos = .{ .x = cx + h, .y = cy + h }, .col = col });
        tb.appendVertex(.{ .pos = .{ .x = cx - h, .y = cy + h }, .col = col });
        const v = tb.vertexes.items;
        tb.appendTriangles(&canvas_paint.ccw(v[base].pos, v[base + 1].pos, v[base + 2].pos, base, base + 1, base + 2));
        tb.appendTriangles(&canvas_paint.ccw(v[base].pos, v[base + 2].pos, v[base + 3].pos, base, base + 2, base + 3));
        k += 1;
    };
    if (k > 0) dvui.renderTriangles(tb.build_unowned(), null) catch {};
}

fn pulse() f32 {
    animate();
    const t: f64 = @as(f64, @floatFromInt(@divTrunc(dvui.frameTimeNS(), std.time.ns_per_ms))) / 1000;
    return @floatCast(0.775 + 0.225 * @sin(t * 2 * std.math.pi / 1.4));
}

/// Keeps the canvas redrawing about 25 times a second while something on
/// it moves.
pub fn animate() void {
    const id = flow_view.caret.canvas_id orelse return;
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, 40_000);
}

pub fn guideBox(area: dvui.Rect.Physical, b: geom.Box, colour: dvui.Color, px: f32) void {
    const corners = [_]geom.Point{ .{ .x = b.x0, .y = b.y1 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x0, .y = b.y0 } };
    guideOutline(area, &corners, colour, px);
}

/// Track `ri`'s boundary in panel `pi`, sheet mm: down one edge and back up
/// the other, each a segment's half length from the path.
pub fn trackOutline(pi: Parent, ri: usize) []const geom.Point {
    const r = doc.state.model.regionsIn(pi)[ri];
    const a = dvui.currentWindow().arena();
    const reach = r.crossLength();
    const n: usize = @intFromFloat(@min(1000, @max(8, @ceil(reach * 8))));
    var pts: std.ArrayList(geom.Point) = .empty;
    for (0..2) |side| for (0..n + 1) |k0| {
        const k = if (side == 0) k0 else n - k0;
        const across = reach * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n));
        const e = r.edgesAt(across);
        // `pathToMm` puts a place across mid-row; the edges run the whole
        // reach, from the first row's top to the last row's bottom.
        const p = canvas_dims.pathToMm(pi, ri, e[side], across - 0.5);
        pts.append(a, p) catch return &.{};
    };
    return pts.items;
}

/// The selected tile's tracks: their boxes on its face, outlined; the one
/// the expression line edits stronger.
pub fn drawTileTracks(area: dvui.Rect.Physical, pi: Parent, t: layout.place.PlacedTile) void {
    const px = dvui.windowNaturalScale();
    const edited = app.exprTrackOf(t.id);
    // A turned tile (a closed track's piece, a turned track's): its slots
    // laid out on its upright face, then turned with it, as its text is.
    const mx: ?geom.Affine = if (t.face_upright != null) t.xf orelse regionMatrix(pi, t.region) else null;
    const face = if (mx != null) t.face_upright.? else t.face;
    for (doc.state.model.prototypeOf(t.id).tracks.items) |tt| {
        const b = tt.place.inset.inset(face);
        if (!(b.width() > 0 and b.height() > 0)) continue;
        const strong = edited != null and edited.? == tt.id;
        const colour = if (strong) app.colors.select.opacity(0.8) else app.colors.construction.opacity(0.7);
        if (mx) |m| {
            var pts = [_]geom.Point{ .{ .x = b.x0, .y = b.y1 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x0, .y = b.y0 } };
            for (&pts) |*q| q.* = canvas_select.onSheetPoint(pi, m.apply(q.*));
            guideOutline(area, &pts, colour, px);
        } else guideBox(area, sheet_view.onSheet(pi, b), colour, px);
    }
}

/// Track `ri`'s transform in `pi` (its turn and its transform), if any.
fn regionMatrix(pi: Parent, ri: usize) ?geom.Affine {
    const regs = doc.state.model.regionsIn(pi);
    if (ri >= regs.len) return null;
    return regs[ri].matrix(doc.state.model.posOf(regs[ri]));
}

/// A closed outline through `pts` (sheet mm), thin, as construction
/// geometry: a layout aid (a content layout's extent, a text slot, a
/// view's frame) is never output, so it is drawn in the construction
/// style (the owner, 2026-12-03; it was solid guide green from
/// 2026-11-21).
pub fn guideOutline(area: dvui.Rect.Physical, pts: []const geom.Point, colour: dvui.Color, px: f32) void {
    if (pts.len < 2) return;
    const lifo = dvui.currentWindow().lifo();
    const q = lifo.alloc(dvui.Point.Physical, pts.len + 1) catch return;
    defer lifo.free(q);
    for (pts, q[0..pts.len]) |p, *o| o.* = doc.state.view.toPx(area, p);
    q[pts.len] = q[0];
    app.glowUnder(q[0..pts.len], true, px, colour);
    construction_style.line(q, colour, px);
}

/// Whether text is being typed (the flow cursor is in a track, not in an
/// equation edited on the canvas) and Ctrl is not held: the canvas then
/// shows content layouts as soft bands, without outlines, centre lines
/// or origin marks.
pub fn quietText() bool {
    if (doc.track_cursor == null or doc.canvas_eq != null) return false;
    return !canvas_select.primaryMod(dvui.currentWindow().modifiers);
}

/// Content layout `ri` of panel `pi` while text is typed: a soft band
/// around the area its content may take (half a row wide, 1 to 4 mm),
/// the area itself left clear; a little deeper for the one typed in.
pub fn contentBand(area: dvui.Rect.Physical, pi: Parent, ri: usize, on: bool) void {
    const pts = trackOutline(pi, ri);
    if (pts.len < 2) return;
    var b: geom.Box = .{ .x0 = pts[0].x, .x1 = pts[0].x, .y0 = pts[0].y, .y1 = pts[0].y };
    for (pts) |q| {
        b.x0 = @min(b.x0, q.x);
        b.x1 = @max(b.x1, q.x);
        b.y0 = @min(b.y0, q.y);
        b.y1 = @max(b.y1, q.y);
    }
    const r = doc.state.model.regionsIn(pi)[ri];
    const w = std.math.clamp(0.5 * r.pitchMm(), 1, 4);
    const tint: dvui.Color = app.colors.construction.opacity(if (on) 0.16 else 0.09);
    const sides = [_]geom.Box{
        .{ .x0 = b.x0 - w, .x1 = b.x1 + w, .y0 = b.y1, .y1 = b.y1 + w },
        .{ .x0 = b.x0 - w, .x1 = b.x1 + w, .y0 = b.y0 - w, .y1 = b.y0 },
        .{ .x0 = b.x0 - w, .x1 = b.x0, .y0 = b.y0, .y1 = b.y1 },
        .{ .x0 = b.x1, .x1 = b.x1 + w, .y0 = b.y0, .y1 = b.y1 },
    };
    for (sides) |sd| doc.state.view.rect(area, sd).fill(.square, .{ .color = .{ .color = tint } });
}

/// Box `b` in a track's own frame, mapped by `tm`: its corners in pixels,
/// closed (the first again at the end).
pub fn mappedBoxPx(area: dvui.Rect.Physical, tm: ?geom.Affine, b: geom.Box) [5]dvui.Point.Physical {
    const c = [_]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 }, .{ .x = b.x0, .y = b.y0 } };
    var o: [5]dvui.Point.Physical = undefined;
    for (c, &o) |q, *r| r.* = mapPx(area, tm, q);
    return o;
}

/// Sheet point `q` in a track's own frame, mapped by `tm`, in pixels.
fn mapPx(area: dvui.Rect.Physical, tm: ?geom.Affine, q: geom.Point) dvui.Point.Physical {
    return doc.state.view.toPx(area, if (tm) |m| m.apply(q) else q);
}

/// What the flow holds that output leaves out, drawn faintly while editing:
/// each hard break as a down-and-left arrow (a carriage return) at the end
/// of its segment's content, each paragraph separator as a pilcrow, each
/// empty run as a dashed slot, and each forced wrap (a word cut to fit its
/// line) as a hooked arrow, right then down, at the end of its line.
pub fn drawFlowMarks(area: dvui.Rect.Physical, pi: Parent, placed: *const layout.place.Placed) void {
    const px = dvui.windowNaturalScale();
    const ghost = app.colors.guide.opacity(0.55);
    for (placed.wraps) |w| {
        const r = doc.state.model.regionsIn(w.flow_parent)[w.region];
        if (r.major() != .row) continue;
        const ft = for (placed.tracks) |t| {
            if (t.region == w.region and t.flow_parent.eql(w.flow_parent) and t.track == w.segment) break t;
        } else continue;
        // In the track's own frame, mapped after (a turned track).
        const band = sheet_view.onSheet(pi, ft.unmapped());
        const tm = sheet_view.sheetMap(pi, ft);
        const u = r.pitchMm() * 0.32;
        const x0 = band.x0 + w.along + u * 0.25;
        const mid = (band.y0 + band.y1) / 2 + u * 0.35;
        const right = x0 + u * 0.8;
        const low = mid - u;
        const pts = [_]geom.Point{ .{ .x = x0, .y = mid }, .{ .x = right, .y = mid }, .{ .x = right, .y = low } };
        var phys: [3]dvui.Point.Physical = undefined;
        for (pts, &phys) |q, *o| o.* = mapPx(area, tm, q);
        dvui.Path.stroke(.{ .points = &phys }, .{ .thickness = 1.5 * px, .color = .{ .color = ghost } });
        const h = u * 0.3;
        const head = [_]geom.Point{ .{ .x = right - h, .y = low + h }, .{ .x = right, .y = low }, .{ .x = right + h, .y = low + h } };
        var hp: [3]dvui.Point.Physical = undefined;
        for (head, &hp) |q, *o| o.* = mapPx(area, tm, q);
        dvui.Path.stroke(.{ .points = &hp }, .{ .thickness = 1.5 * px, .color = .{ .color = ghost } });
    }
    // Groups: a tie along the foot of the row (or the side of the column)
    // from each item to the next one it is bound to.
    for (placed.items, 0..) |it, k| {
        const item = flow_view.modelItem(pi, it) orelse continue;
        if (k + 1 >= placed.items.len) break;
        const nx = placed.items[k + 1];
        if (nx.region != it.region or !nx.flow_parent.eql(it.flow_parent) or nx.segment != it.segment) continue;
        _ = flow_view.modelItem(pi, nx) orelse continue;
        _ = item;
        const r = doc.state.model.regionsIn(it.flow_parent)[it.region];
        // Bound by hand, or a letter tile to its word.
        if (nx.index != it.index + 1 or !doc.state.model.bound(doc.state.model.flowItems(it.flow_parent, it.region), it.index)) continue;
        const ft = for (placed.tracks) |t| {
            if (t.region == it.region and t.flow_parent.eql(it.flow_parent) and t.track == it.segment) break t;
        } else continue;
        // In the track's own frame, mapped after (a turned track).
        const band = sheet_view.onSheet(pi, ft.unmapped());
        const tm = sheet_view.sheetMap(pi, ft);
        const a_mid = (it.span[0] + it.span[1]) / 2;
        const b_mid = (nx.span[0] + nx.span[1]) / 2;
        const inset = r.pitchMm() * 0.08;
        const p0: geom.Point = if (r.major() == .row) .{ .x = band.x0 + a_mid, .y = band.y0 + inset } else .{ .x = band.x1 - inset, .y = band.y1 - a_mid };
        const p1: geom.Point = if (r.major() == .row) .{ .x = band.x0 + b_mid, .y = band.y0 + inset } else .{ .x = band.x1 - inset, .y = band.y1 - b_mid };
        dvui.Path.stroke(.{ .points = &.{ mapPx(area, tm, p0), mapPx(area, tm, p1) } }, .{ .thickness = 2 * px, .color = .{ .color = app.colors.select.opacity(0.7) } });
    }
    for (placed.items) |it| {
        const what = (flow_view.modelItem(pi, it) orelse continue).what;
        const r = doc.state.model.regionsIn(it.flow_parent)[it.region];
        if (what != .hard_break and what != .paragraph and !(what == .run and what.run.content.len == 0)) continue;
        const ft = for (placed.tracks) |t| {
            if (t.region == it.region and t.flow_parent.eql(it.flow_parent) and t.track == it.segment) break t;
        } else continue;
        // In the track's own frame, mapped after (a turned track).
        const band = sheet_view.onSheet(pi, ft.unmapped());
        const tm = sheet_view.sheetMap(pi, ft);
        const rows = r.major() == .row;
        if (what == .run) {
            const box: geom.Box = if (rows)
                .{ .x0 = band.x0 + it.span[0], .x1 = band.x0 + it.span[1], .y0 = band.y0 + r.pitchMm() * 0.2, .y1 = band.y1 - r.pitchMm() * 0.2 }
            else
                .{ .x0 = band.x0 + r.pitchMm() * 0.2, .x1 = band.x1 - r.pitchMm() * 0.2, .y1 = band.y1 - it.span[0], .y0 = band.y1 - it.span[1] };
            const corners = [_]geom.Point{ .{ .x = box.x0, .y = box.y0 }, .{ .x = box.x1, .y = box.y0 }, .{ .x = box.x1, .y = box.y1 }, .{ .x = box.x0, .y = box.y1 }, .{ .x = box.x0, .y = box.y0 } };
            var cp: [5]dvui.Point.Physical = undefined;
            for (corners, &cp) |q, *o| o.* = mapPx(area, tm, q);
            dvui.Path.stroke(.{ .points = &cp }, .{ .thickness = px, .color = .{ .color = ghost } });
            continue;
        }
        const u = r.pitchMm() * 0.32;
        if (what == .paragraph) {
            // A pilcrow just past the content: its bowl and two stems.
            const x0 = if (rows) band.x0 + it.span[0] + u * 0.4 else (band.x0 + band.x1) / 2 - u / 2;
            const top = if (rows) (band.y0 + band.y1) / 2 + u * 0.6 else band.y1 - it.span[0] - u * 0.4;
            const bottom = top - u * 1.2;
            const s1 = x0 + u * 0.55;
            const s2 = x0 + u * 0.85;
            const bowl_r = u * 0.28;
            var bowl: [10]dvui.Point.Physical = undefined;
            for (&bowl, 0..) |*o, k| {
                const t = std.math.pi * (0.5 + @as(f64, @floatFromInt(k)) / 9.0);
                o.* = mapPx(area, tm, .{ .x = s1 + bowl_r * @cos(t), .y = top - bowl_r + bowl_r * @sin(t) });
            }
            dvui.Path.stroke(.{ .points = &bowl }, .{ .thickness = 1.5 * px, .color = .{ .color = ghost } });
            const lines = [_][2]geom.Point{
                .{ .{ .x = s1, .y = top }, .{ .x = s2, .y = top } },
                .{ .{ .x = s1, .y = top }, .{ .x = s1, .y = bottom } },
                .{ .{ .x = s2, .y = top }, .{ .x = s2, .y = bottom } },
            };
            for (lines) |ln| dvui.Path.stroke(.{ .points = &.{ mapPx(area, tm, ln[0]), mapPx(area, tm, ln[1]) } }, .{ .thickness = 1.5 * px, .color = .{ .color = ghost } });
            continue;
        }
        // The arrow, about a third of a unit, just past the content: down
        // from the top, then left, with a head.
        const x0 = if (rows) band.x0 + it.span[0] + u * 0.4 else (band.x0 + band.x1) / 2 - u / 2;
        const ytop = if (rows) (band.y0 + band.y1) / 2 + u / 2 else band.y1 - it.span[0] - u * 0.4;
        const right = x0 + u;
        const low = ytop - u;
        const pts = [_]geom.Point{ .{ .x = right, .y = ytop }, .{ .x = right, .y = low }, .{ .x = x0, .y = low } };
        var phys: [3]dvui.Point.Physical = undefined;
        for (pts, &phys) |q, *o| o.* = mapPx(area, tm, q);
        dvui.Path.stroke(.{ .points = &phys }, .{ .thickness = 1.5 * px, .color = .{ .color = ghost } });
        const h = u * 0.3;
        const head = [_]geom.Point{ .{ .x = x0 + h, .y = low + h }, .{ .x = x0, .y = low }, .{ .x = x0 + h, .y = low - h } };
        var hp: [3]dvui.Point.Physical = undefined;
        for (head, &hp) |q, *o| o.* = mapPx(area, tm, q);
        dvui.Path.stroke(.{ .points = &hp }, .{ .thickness = 1.5 * px, .color = .{ .color = ghost } });
    }
}

// Moving tracks ------------------------------------------------------------
//
// With a track (a row or a column) as the context, the arrow keys move it in its prototype's smallest
// step: along its length, or across. Its origin moves and the path bends
// through it, so rows that only continue the path follow; kept ones stay.

/// The step a region's tracks move in: the finer of its prototype's size
/// steps along and across (0.25 u for keyboard keys).
pub fn moveStep(panel: Parent, region: usize) f64 {
    const r = doc.state.model.regionsIn(panel)[region];
    if (doc.state.model.prototypes.items.len == 0) return 0.25;
    const p = doc.state.model.proto(if (r.prototype.obj() != null) layout.model.refId(r.prototype) else doc.state.model.prototypes.items[0].id).*;
    return @min(p.step(r.major(), .along), p.step(r.major(), .across));
}

const Arrow = enum { up, left, down, right };

/// Moves the selected track one step the way an arrow points, on screen.
pub fn moveTrackArrow(arrow: Arrow) void {
    const t = switch (doc.state.context) {
        .row => |r| r,
        else => return,
    };
    const major = doc.state.model.regionsIn(t.parent)[t.region].major();
    const s = moveStep(t.parent, t.region);
    // Rows run right and stack down; columns run down and set right.
    var along: f64 = 0;
    var across: f64 = 0;
    switch (arrow) {
        .left => if (major == .row) {
            along = -s;
        } else {
            across = -s;
        },
        .right => if (major == .row) {
            along = s;
        } else {
            across = s;
        },
        .up => if (major == .row) {
            across = -s;
        } else {
            along = -s;
        },
        .down => if (major == .row) {
            across = s;
        } else {
            along = s;
        },
    }
    // Rows keep their pitch: a row moves along, bending the track's path
    // where it attaches (a control point there); the rows around it follow
    // the curve.
    if (across != 0) {
        app.tell("Rows keep an even pitch: move a row along, or set paragraph spacing. ");
        return;
    }
    const pt = flow_view.placedTrack(t.parent, t.region, t.row) orelse return;
    const o = pt.origin;
    _ = app.actM(app.mergeKey(.{ "bend", pt.parent, pt.member, t.row }), .bendPath, .{ pt.parent, pt.member, o.across, o.along + along, o.across }) catch {
        app.tell("It did not move. ");
        return;
    };
    doc.state.status = "";
}

fn moveTrackKey(code: dvui.enums.Key) bool {
    const arrow: Arrow = switch (code) {
        .up => .up,
        .left => .left,
        .down => .down,
        .right => .right,
        else => return false,
    };
    moveTrackArrow(arrow);
    return true;
}

/// Where a row or column sits from where a straight path would put it, in
/// plain words: "0.25 u up · 1.5 u left" (a row) or "1 u right · 0.5 u
/// down" (a column).
pub fn trackWhere(buf: []u8, pi: Parent, region: usize, t: usize) []const u8 {
    const pt = flow_view.placedTrack(pi, region, t) orelse return "";
    const o = pt.origin;
    const member = doc.state.model.regionsIn(pt.parent)[pt.member];
    // Straight on from its track's origin, one thickness each.
    const across = o.across - @as(f64, @floatFromInt(pt.local));
    // Along, from where an unshaped track's segment sits (its middle on
    // the track's middle).
    const along = o.along - member.middle();
    const rows = member.major() == .row;
    const across_word = if (rows) (if (across < 0) "up" else "down") else (if (across < 0) "left" else "right");
    const along_word = if (rows) (if (along < 0) "left" else "right") else (if (along < 0) "up" else "down");
    return std.fmt.bufPrint(buf, "{d} u {s} · {d} u {s}", .{ @abs(across), across_word, @abs(along), along_word }) catch "";
}
