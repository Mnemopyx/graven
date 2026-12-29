const std = @import("std");
const signals = @import("../signals.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const skl = layout.model.sketch_;
const marks = layout.sketch_marks;
const construction_style = @import("../canvas/construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const canvas_paint = @import("../canvas/paint.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const canvas_panels = @import("../canvas/panels.zig");
const flow_view = @import("../flow/root.zig");
const builtin = @import("builtin");
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const style_props = @import("../style_props.zig");
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const canvas_theme = @import("../canvas/theme.zig");
const SkTool = @import("tools.zig").SkTool;
const sketch_session = @import("session.zig");
const colours = @import("colours.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_place = @import("place.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_sigils = @import("sigils.zig");
const sketch_select = @import("select.zig");
const sketch_run = @import("run.zig");
const sketch_guides = @import("guides.zig");
const sketch_ink = @import("ink.zig");
const sketch_paths = @import("paths.zig");
const sketch_events = @import("events.zig");
const sketch_properties = @import("properties.zig");
const sketch_on_canvas = @import("on_canvas.zig");
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// Red flags (Mnemopyx, 2026-12-23): each parallel its original turns too
/// tightly for, and that turn, lit in red.
pub fn skDrawTight(area: dvui.Rect.Physical, it: sketch_session.SkPlace, px: f32) void {
    const s = it.sketch;
    const tight = skl.offset.tight(s, dvui.currentWindow().arena()) catch return;
    if (tight.len == 0) return;
    for (s.offsets.items) |y| if (!y.removed) for (y.members.items) |m| if (tight[m.g]) {
        skDrawGeometry(area, it, s.geometry.items[m.of], colours.now.problem.opacity(0.3), 9 * px, false);
        skDrawGeometry(area, it, s.geometry.items[m.g], colours.now.problem.opacity(0.3), 9 * px, false);
        skDrawGeometry(area, it, s.geometry.items[m.g], colours.now.problem, 3 * px, false);
    };
}

/// A line drawn with a pen: glowing, where the theme's lamp makes it (a
/// halo, or a faint line, does not again).
fn stroke(pts: []const dvui.Point.Physical, thick: f32, colour: dvui.Color) void {
    if (colour.a == 255) app.glowUnder(pts, false, thick, colour);
    dvui.Path.stroke(.{ .points = pts }, .{ .thickness = thick, .color = .{ .color = colour } });
}

/// One geometry, stroked: infinite lines and rays across the view.
pub fn skDrawGeometry(area: dvui.Rect.Physical, it: sketch_session.SkPlace, g: skl.Geometry, colour: dvui.Color, thick: f32, dashed: bool) void {
    const s = it.sketch;
    const a = dvui.currentWindow().arena();
    switch (g.kind) {
        .point => |p| if (dashed)
            construction_style.point(sketch_session.skPx(area, it, sketch_pick.skVal(s, p)), colour, 4)
        else
            skDot(sketch_session.skPx(area, it, sketch_pick.skVal(s, p)), 2.5 * dvui.windowNaturalScale(), colour),
        .affine => {},
        // A macro's sections (a tessellation's edges), each stroked on
        // its own.
        .polar_grid, .tessellation => {
            var segs: std.ArrayList(geom.Segment) = .empty;
            s.appendSegments(a, g, &segs) catch return;
            for (segs.items) |seg| {
                var pts: std.ArrayList(geom.Point) = .empty;
                pts.append(a, seg.start()) catch return;
                app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
                const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
                for (pts.items, phys) |p, *o| o.* = sketch_session.skPx(area, it, p);
                if (dashed) {
                    skDashed(phys, colour, thick);
                } else stroke(phys, thick, colour);
            }
        },
        .segment, .circle, .arc, .ellipse, .bezier => {
            var segs: std.ArrayList(geom.Segment) = .empty;
            s.appendSegments(a, g, &segs) catch return;
            var pts: std.ArrayList(geom.Point) = .empty;
            if (segs.items.len == 0) return;
            pts.append(a, segs.items[0].start()) catch return;
            for (segs.items) |seg| app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
            const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
            for (pts.items, phys) |p, *o| o.* = sketch_session.skPx(area, it, p);
            if (dashed) {
                skDashed(phys, colour, thick);
            } else stroke(phys, thick, colour);
        },
        .line, .ray => {
            const l = marks.lineOf(s, g) orelse return;
            // Far enough to cross the whole view.
            const far = (area.w + area.h) / doc.state.view.ppm * 2 + sketch_pick.skDist(sketch_session.skLocal(it, .{ .x = doc.state.view.cx, .y = doc.state.view.cy }), l.p);
            const t0: f64 = if (g.kind == .ray) 0 else -far;
            const p0: geom.Point = .{ .x = l.p.x + t0 * l.d.x, .y = l.p.y + t0 * l.d.y };
            const p1: geom.Point = .{ .x = l.p.x + far * l.d.x, .y = l.p.y + far * l.d.y };
            if (dashed) {
                skDashed(&.{ sketch_session.skPx(area, it, p0), sketch_session.skPx(area, it, p1) }, colour, thick);
            } else stroke(&.{ sketch_session.skPx(area, it, p0), sketch_session.skPx(area, it, p1) }, thick, colour);
        },
    }
}

/// The external-geometry object geometry `g` is in, if it is in one.
fn skExternalObject(s: *const skl.Sketch, g: skl.GeomId) ?skl.GroupId {
    const obj = skl.composite.objectOf(s, g) orelse return null;
    const grp = s.groups.get(obj) catch return null;
    return if (grp.kind == .external) obj else null;
}

/// Whether constraint `c` is one of an external-geometry object's own
/// (the joins between its pieces).
pub fn skExternalOwn(s: *const skl.Sketch, c: skl.Constraint) bool {
    if (c.driving) return false;
    const ps = switch (c.kind) {
        .coincident => |x| x,
        else => return false,
    };
    const o = skExternalObject(s, ps[0].geom) orelse return false;
    return skExternalObject(s, ps[1].geom) == o;
}

/// Whether point `p`, an end of segment `g` of external object `obj`, is
/// a corner: no other segment of it goes on from there within 20°, or
/// none goes on at all.
fn skExternalCorner(s: *const skl.Sketch, obj: skl.GroupId, g: skl.GeomId, p: geom.Point) bool {
    const grp = s.groups.get(obj) catch return true;
    const sg = switch (s.geometry.items[g].kind) {
        .segment => |x| x,
        else => return true,
    };
    const a = s.vars.items;
    const pa: geom.Point = .{ .x = a[sg.a.x], .y = a[sg.a.y] };
    const pb: geom.Point = .{ .x = a[sg.b.x], .y = a[sg.b.y] };
    // Its direction away from p.
    const far = if (@abs(pa.x - p.x) + @abs(pa.y - p.y) < 1e-9) pb else pa;
    const d0 = geom.Point{ .x = far.x - p.x, .y = far.y - p.y };
    for (grp.geometry.items) |h| {
        if (h == g) continue;
        const o = switch (s.geometry.items[h].kind) {
            .segment => |x| x,
            else => continue,
        };
        const qa: geom.Point = .{ .x = a[o.a.x], .y = a[o.a.y] };
        const qb: geom.Point = .{ .x = a[o.b.x], .y = a[o.b.y] };
        const other = if (@abs(qa.x - p.x) + @abs(qa.y - p.y) < 1e-6) qb else if (@abs(qb.x - p.x) + @abs(qb.y - p.y) < 1e-6) qa else continue;
        const d1 = geom.Point{ .x = other.x - p.x, .y = other.y - p.y };
        // Going straight on: the two directions away from p opposed.
        const l = @sqrt((d0.x * d0.x + d0.y * d0.y) * (d1.x * d1.x + d1.y * d1.y));
        if (l == 0) continue;
        return (d0.x * d1.x + d0.y * d1.y) / l > -0.94;
    }
    return true;
}

/// An open polyline in the construction style's pattern.
pub fn skDashed(pts: []const dvui.Point.Physical, colour: dvui.Color, thick: f32) void {
    construction_style.line(pts, colour, thick);
}

/// The selected pieces of curves, and with Shift held (no tool), what a
/// click would choose: the piece under the pointer, or the path round
/// the area it is in.
fn skDrawPieces(area: dvui.Rect.Physical, it: sketch_session.SkPlace) void {
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    for (doc.sk_sel.items) |p| switch (p) {
        .piece => |f| skDrawFound(area, it, f, colours.now.selected, 3 * px),
        .crossing => |x| {
            const q = sketch_session.skPx(area, it, x.at);
            skRing(q, 6 * px, colours.now.selected, 2 * px);
            skDot(q, 3 * px, colours.now.selected);
        },
        else => {},
    };
    // Tessellate shows the area its pattern will fill, by where its centre
    // goes.
    if (sketch_tools.sk_tool == .tessellate and sketch_ink.skAreaTool() and !sketch_run.holding()) {
        skDrawAreaPreview(area, it);
        return;
    }
    // Selecting, the pointer over no geometry: the region it is in (the
    // smallest bounded by drawn geometry, or larger by Tab), which a click
    // selects the boundary of.
    if (sketch_select.skRegionPicking()) {
        skDrawAreaPreview(area, it);
        return;
    }
    if (!(sketch_events.sk_shift or sketch_ink.sk_ink_tool != .none) or sketch_tools.sk_tool != .none or sketch_run.holding()) return;
    // The fill tool shows the area a click takes (at the level chosen).
    if (sketch_ink.sk_ink_tool == .fill and !sketch_events.sk_shift) {
        skDrawAreaPreview(area, it);
        return;
    }
    if (sketch_select.skHoverPiece(s)) |f| {
        skDrawFound(area, it, f, colours.now.hover.opacity(0.3), 9 * px);
        skDrawFound(area, it, f, colours.now.hover.opacity(0.8), 2 * px);
        for ([_]?skl.pieces.Cut{ f.from, f.to }) |c| {
            const cut = c orelse continue;
            const q = skl.pieces.cutPoint(s, cut) orelse continue;
            skRing(sketch_session.skPx(area, it, q), 5 * px, colours.now.hover, 1.5 * px);
        }
    } else if (sketch_select.skCurveHit() == null) {
        const q = sketch_pick.sk_pointer orelse return;
        const loop = (skl.pieces.loopAround(s, ar, q) catch null) orelse return;
        for (loop) |f| skDrawFound(area, it, f, colours.now.hover.opacity(0.5), 4 * px);
    }
}

// Divided paths (the owner, 2026-11-30: a path's length, and equal parts
// marked along it as a grid, not as points) ------------------------------

/// The area a click of the fill or tessellate tool takes, at the pointer:
/// its path, and its level beside the pointer (Face, or Path n of m).
fn skDrawAreaPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace) void {
    const q = (if (sketch_tools.sk_tool == .tessellate and !sketch_run.joining()) sketch_place.skClickPoint() else sketch_pick.sk_pointer) orelse return;
    const px = dvui.windowNaturalScale();
    // A tessellation's cell, at the face level (the fill tool's).
    if (sketch_ink.sk_ink_tool == .fill and sketch_ink.sk_area_level == 0) if (sketch_ink.skCellAt(it.sketch, q)) |c| {
        const t = it.sketch.geometry.items[c.geom].kind.tessellation;
        const ar = dvui.currentWindow().arena();
        if (skl.tessellation.cell(it.sketch, ar, t, c.i, c.j, c.k) catch null) |o| for (o.wires) |ct| {
            if (ct.segments.len == 0) continue;
            const phys = ar.alloc(dvui.Point.Physical, ct.segments.len + 1) catch return;
            for (ct.segments, 0..) |sg, i| phys[i] = sketch_session.skPx(area, it, sg.start());
            phys[ct.segments.len] = phys[0];
            dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 9 * px, .color = .{ .color = colours.now.hover.opacity(0.3) } });
            dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 2 * px, .color = .{ .color = colours.now.hover.opacity(0.9) } });
        };
        skAreaLabel(area, it, q, "Tile cell  ·  Tab: larger");
        return;
    };
    const all = sketch_ink.skAreas(it.sketch, q);
    if (all.len == 0) return;
    const k = @min(sketch_ink.sk_area_level, @as(u32, @intCast(all.len - 1)));
    if (sketch_tools.sk_tool == .tessellate) if (skRegionOf(it.sketch, all[k].found)) |r| canvas_paint.fillRegion(area, r, it.at, .{ .flat = colours.now.hover.opacity(0.18) });
    for (all[k].found) |f| {
        skDrawFound(area, it, f, colours.now.hover.opacity(0.3), 9 * px);
        skDrawFound(area, it, f, colours.now.hover.opacity(0.9), 2 * px);
    }
    var lb: [48]u8 = undefined;
    const text = if (all[k].round) "Round the hole  ·  Tab: the hole" else if (all.len == 1) "Fills this" else if (all[k].kind == .face) std.fmt.bufPrint(&lb, "Face  ·  Tab: larger", .{}) catch "" else std.fmt.bufPrint(&lb, "Path {d} of {d}  ·  Tab", .{ k + 1, all.len }) catch "";
    skAreaLabel(area, it, q, text);
}

/// The area pieces `found` go round, even-odd, to fill.
fn skRegionOf(s: *const skl.Sketch, found: []const skl.pieces.Found) ?geom.fill.Region {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (found) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return null;
    const ch = skl.Sketch.chain(a, segs.items) catch return null;
    if (ch.wires.len == 0 or ch.open > 0) return null;
    const loops = a.alloc([]geom.Point, ch.wires.len) catch return null;
    for (ch.wires, loops) |w, *l| {
        var pts: std.ArrayList(geom.Point) = .empty;
        if (w.segments.len == 0) return null;
        pts.append(a, w.segments[0].start()) catch return null;
        for (w.segments) |g| app.flatten(a, &pts, g, 0.5 / doc.state.view.ppm) catch return null;
        l.* = pts.items;
    }
    // Every second loop in turned the other way, so its inside is not filled.
    for (loops, 0..) |l, i| {
        var within = false;
        for (ch.wires, 0..) |o, k| if (k != i and geom.boolean.contains(.{ .wires = &.{o} }, l[0])) {
            within = !within;
        };
        if ((ch.wires[i].signedArea() < 0) != within) std.mem.reverse(geom.Point, l);
    }
    return geom.fill.nonzero(a, loops, 1e-3) catch null;
}

/// The area tools' note beside the pointer: above it, the values being below.
fn skAreaLabel(area: dvui.Rect.Physical, it: sketch_session.SkPlace, q: geom.Point, text: []const u8) void {
    const px = dvui.windowNaturalScale();
    const at = sketch_session.skPx(area, it, q);
    const font = words.font(.small);
    const sz = font.textSize(text);
    const r: dvui.Rect.Physical = .{ .x = at.x + 14 * px, .y = at.y - (18 + sz.h) * px, .w = (sz.w + 8) * px, .h = (sz.h + 4) * px };
    r.fill(.all(3 * px), .{ .color = .{ .color = colours.now.readout.opacity(0.95) } });
    dvui.renderText(.{ .font = font, .text = text, .rs = .{ .r = r, .s = px }, .p = .{ .x = r.x + 4 * px, .y = r.y + 2 * px }, .color = colours.now.readout_text }) catch {};
}

/// A chosen piece of a curve, stroked on the screen.
pub fn skDrawFound(area: dvui.Rect.Physical, it: sketch_session.SkPlace, f: skl.pieces.Found, colour: dvui.Color, thick: f32) void {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    skl.pieces.foundSegments(it.sketch, a, f, &segs) catch return;
    if (segs.items.len == 0) return;
    var pts: std.ArrayList(geom.Point) = .empty;
    pts.append(a, segs.items[0].start()) catch return;
    for (segs.items) |seg| app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
    for (pts.items, phys) |p, *o| o.* = sketch_session.skPx(area, it, p);
    stroke(phys, thick, colour);
}

/// The primitive picked in Properties' constraint list: haloed.
fn skDrawFlash(area: dvui.Rect.Physical, it: sketch_session.SkPlace) void {
    const r = doc.sk_flash orelse return;
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const hi = colours.now.listed;
    switch (r) {
        .geom => |g| {
            if (g >= s.geometry.items.len or s.geometry.items[g].removed) return;
            const geo = s.geometry.items[g];
            skDrawGeometry(area, it, geo, hi.opacity(0.35), 9 * px, false);
            skDrawGeometry(area, it, geo, hi, 3 * px, false);
        },
        .point => |pr| {
            const p = s.point(pr) catch return;
            const q = sketch_session.skPx(area, it, p);
            // A curve's end or centre: the curve too, fainter, so a point
            // shared by several (coincident) says whose it is.
            if (pr.role != .point and pr.geom < s.geometry.items.len and !s.geometry.items[pr.geom].removed)
                skDrawGeometry(area, it, s.geometry.items[pr.geom], hi.opacity(0.6), 2.5 * px, false);
            skDot(q, 9 * px, hi.opacity(0.35));
            skRing(q, 7 * px, hi, 2 * px);
            skDot(q, 3.5 * px, hi);
        },
    }
}

pub fn skDot(c: dvui.Point.Physical, r: f32, colour: dvui.Color) void {
    var pts: [12]dvui.Point.Physical = undefined;
    for (&pts, 0..) |*p, k| {
        const t: f32 = @as(f32, @floatFromInt(k)) / 12 * 2 * std.math.pi;
        p.* = .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
    }
    dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
}

pub fn skRing(c: dvui.Point.Physical, r: f32, colour: dvui.Color, thick: f32) void {
    var pts: [16]dvui.Point.Physical = undefined;
    for (&pts, 0..) |*p, k| {
        const t: f32 = @as(f32, @floatFromInt(k)) / 16 * 2 * std.math.pi;
        p.* = .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
    }
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = thick, .color = .{ .color = colour }, .closed = true });
}

/// The sketch being edited, over the dimmed canvas.
pub fn drawSketchMode(area: dvui.Rect.Physical) void {
    sketch_run.tick();
    const it_doc = sketch_session.skItem() orelse return;
    // Where it is edited on a canvas, not in its own space, too.
    const was = canvas_theme.in_sketch;
    canvas_theme.in_sketch = true;
    defer canvas_theme.in_sketch = was;
    // A drag under way is drawn as letting go there would leave it; the
    // document changes when it is let go.
    var it = it_doc;
    if (sketch_run.holding()) if (sketch_run.shown()) |m| {
        it.sketch = m.sketch;
    };
    signals.sketch(it.item.id, it.sketch);
    const px = dvui.windowNaturalScale();
    area.fill(.square, .{ .color = .{ .color = colours.now.page.opacity(0.72) } });
    // The ink alone (Ink only), at full strength: as it will be output.
    const ink_alone = it.hidden.eql(layout.tags.Preset.ink_only.hidden());
    sketch_on_canvas.drawSketchPictures(area, it, if (ink_alone) 1 else 0.85);
    if (it.shows(.ink)) sketch_on_canvas.drawSketchFigure(area, it, if (ink_alone) 1 else 0.85);
    // Its text, over the dimming too: part of what is edited.
    const here: Parent = .{ .space = doc.shown_space };
    if (doc.sketch_edit) |se| if (se.space == doc.shown_space) if (app.placedOf(here)) |pl| canvas_panels.drawLabels(area, here, pl, .sketch_texts);
    const an = sketch_session.skAnalysis();
    drawGeometryLayer(area, it, an, px);
    skDrawPieces(area, it);
    sketch_paths.skDrawWires(area, it);
    skDrawFlash(area, it);
    drawConstraintLayer(area, it, an, px);
    // Collected, set in rows, and drawn over the rest of the sketch.
    sketch_sigils.draw(area, it, an);
    drawPointerTarget(area, it, px);
    drawPlacing(area, it, px);
    // The status line is the active view's: a sketch shown beside a
    // sheet or flow being worked in leaves it alone.
    if (app.activeKind() != .sheet and !flow_view.galleyShown()) writeReadout(it, sketch_session.skShownAnalysis());
    sketch_constrain.skDimEntry(area);
    if (sk_summary) skSummary(area);
}

/// The geometry, each curve as its layer, freedom and construction say,
/// with its points (external geometry's corners only), handles of Béziers.
fn drawGeometryLayer(area: dvui.Rect.Physical, it: sketch_session.SkPlace, an: ?skl.solver.Analysis, px: f32) void {
    const s = it.sketch;
    // Geometry the conflicting constraints touch.
    const conflicted = struct {
        fn f(anl: ?skl.solver.Analysis, sk_: *const skl.Sketch, g: skl.GeomId) bool {
            const x = anl orelse return false;
            for (x.conflicting) |ci| if (ci < sk_.constraints.items.len and sketch_paths.skTouches(sk_, sk_.constraints.items[ci], g)) return true;
            return false;
        }
    }.f;
    const isFree = struct {
        fn f(anl: ?skl.solver.Analysis, g: skl.GeomId) bool {
            const x = anl orelse return true;
            for (x.free) |fg| if (fg == g) return true;
            return false;
        }
    }.f;
    // The origin and axes, faintly; the box.
    if (it.shows(.frame)) {
        for (s.geometry.items[0..3]) |g| skDrawGeometry(area, it, g, colours.now.axis.opacity(0.4), px, true);
        // The box only on a canvas or frame, where it is the sketch's
        // container; in its own space a sketch needs none.

    }
    // The areas closed for certain, tinted; while something is dragged, as
    // it goes (left out of a large sketch then: worked out every frame).
    {
        const dragged = sketch_run.holding() and sketch_run.shown() != null;
        const closed = if (!dragged) doc.sk_closed else if (s.geometry.items.len <= 200) sketch_session.skClosed(s, dvui.currentWindow().arena()) else &.{};
        for (closed) |r| canvas_paint.fillRegion(area, r, it.at, .{ .flat = colours.now.area_closed.opacity(0.16) });
    }
    if (it.shows(.construction)) sketch_guides.draw(area, it, 0, px);
    const faded = sketch_guides.faded(s, s.geometry.items.len);
    const misfits = sketch_guides.misfits(s);
    // Parallels their originals turn too tightly for: in red.
    skDrawTight(area, it, px);
    const tight = skl.offset.tight(s, dvui.currentWindow().arena()) catch &.{};
    const alike = heldAlike(s);
    // Points chosen, drawn over the rest (others may be where they are).
    var chosen: std.ArrayList(geom.Point) = .empty;
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference) continue;
        // Each kind of thing drawn as its layer says (`layout.tags`).
        const tags = layout.tags.ofGeometry(g);
        if (!it.hidden.shows(tags)) continue;
        const id: skl.GeomId = @intCast(gi);
        // Free or held fully.
        var colour = if (isFree(an, id)) colours.now.geometry_free else colours.now.geometry_held;
        // Construction in the construction style: its colour (deeper
        // when held fully), its pattern; a conflict or the selection
        // still shows over it.
        if (g.guides()) colour = if (isFree(an, id)) colours.now.construction else colours.now.construction_held;
        if (gi < faded.len and faded[gi]) colour = colour.opacity(sketch_guides.fade);
        if (conflicted(an, s, id) or (gi < tight.len and tight[gi]) or (gi < misfits.len and misfits[gi])) colour = colours.now.problem;
        // What a set's mark pointed at or chosen holds alike.
        if (std.mem.indexOfScalar(skl.GeomId, alike, id) != null) skDrawGeometry(area, it, g, colours.now.related.opacity(0.16), 8 * px, false);
        // The selection: its colour, and a halo (free curves are blue too).
        if (sketch_select.skSelected(.{ .curve = id })) {
            colour = colours.now.selected;
            skDrawGeometry(area, it, g, colour.opacity(0.25), 8 * px, false);
        }
        const lit = signals.light(layout.reactive.curveId(it.item.id, gi));
        if (lit > 0) skDrawGeometry(area, it, g, colours.now.signal.opacity(0.5 * lit), 9 * px, false);
        // (A fill in thin whole lines.)
        skDrawGeometry(area, it, g, colour, if (g.construction) px else 2 * px, g.guides());
        if (!it.shows(.points)) continue;
        // A Bézier curve's handles: construction lines from its ends to
        // their control points (dragged to shape it), never output.
        if (g.kind == .bezier) skBezierHandles(area, it, s, g.kind.bezier, px);
        var buf: [marks.most_points]skl.PointRef = undefined;
        const ext = skExternalObject(s, id);
        for (marks.pointsOf(s, g, &buf, id, dvui.currentWindow().arena())) |r| {
            const p = s.point(r) catch continue;
            const sel = sketch_select.skSelected(.{ .point = r });
            // External geometry's curves come as many short pieces: only
            // their corners and loose ends are drawn as points.
            if (ext) |obj| if (!sel and !skExternalCorner(s, obj, id, p)) continue;
            // Construction geometry's points and a curve's handles are
            // construction points.
            if (!sel and (g.construction or r.role == .control1 or r.role == .control2)) {
                construction_style.point(sketch_session.skPx(area, it, p), if (g.construction) colour else colours.now.construction, 4);
                continue;
            }
            if (sel) chosen.append(dvui.currentWindow().arena(), .{ .x = p.x, .y = p.y }) catch {};
            skDot(sketch_session.skPx(area, it, p), 3.25 * px, colour);
        }
    }
    for (chosen.items) |p| skDot(sketch_session.skPx(area, it, p), 5 * px, colours.now.selected);
}

/// Coincidences' rings, and dimensions after drafting practice.
fn drawConstraintLayer(area: dvui.Rect.Physical, it: sketch_session.SkPlace, an: ?skl.solver.Analysis, px: f32) void {
    const s = it.sketch;
    // Coincidences and dimensions, each as the layer says.
    for (s.constraints.items, 0..) |c, ci| {
        if (!it.shows(sketch_annotate.skConstraintTag(c))) continue;
        if (sketch_annotate.skConstraintTucked(s, @intCast(ci))) continue;
        const anchor = sketch_annotate.skAnchor(s, c) orelse continue;
        const q = sketch_session.skPx(area, it, anchor);
        if (signals.shown) {
            const lit = signals.light(layout.reactive.constraintId(it.item.id, c));
            if (lit > 0) skDot(q, 9 * px, colours.now.signal.opacity(0.5 * lit));
        }
        var colour = if (c.isDimension()) colours.now.dimension else colours.now.constraint;
        if (an) |x| {
            for (x.conflicting) |k| if (k == ci) {
                colour = colours.now.problem;
            };
            for (x.redundant) |k| if (k == ci) {
                colour = colours.now.redundant;
            };
        }
        // Implied (not solved: it follows from the rest), fainter.
        if (!c.driving and !c.isDimension()) colour = colour.opacity(0.55);
        // Under the pointer (what a click picks): lit; chosen: the
        // selection's colour.
        const hover = if (doc.sk_lock == null and !canvas_tracks.actionRunning()) if (sketch_pick.skTarget()) |t| t.pick == .constraint and t.pick.constraint == ci else false else false;
        if (hover) colour = colours.now.hover.opacity(0.7);
        if (sketch_select.skSelected(.{ .constraint = @intCast(ci) })) colour = colours.now.selected;
        // A distance draws its line, its value along it; a radius a leader
        // from the centre through the curve, its value turned along it; a
        // coincidence a ring. The rest are sigils (`sigils.zig`).
        var tb: [64]u8 = undefined;
        const dragged = sketch_run.holdsMark(@intCast(ci));
        // An informational dimension in parentheses, in a neutral grey: it
        // holds nothing (Mnemopyx, 2026-12-24).
        if (!c.driving and !hover and c.isDimension() and !sketch_select.skSelected(.{ .constraint = @intCast(ci) })) colour = colours.now.dimension_informational;
        switch (c.kind) {
            // Wider round a chosen point, which shows inside it.
            .coincident => |pq| {
                const chosen = sketch_select.skSelected(.{ .point = pq[0] }) or sketch_select.skSelected(.{ .point = pq[1] });
                skRing(q, if (chosen) 7.5 * px else 5.5 * px, colour, if (hover) 2.5 * px else 1.5 * px);
            },
            .distance, .distance_x, .distance_y, .line_distance => if (marks.measure(s, c)) |ms| {
                if (!c.place.hidden) sketch_annotate.drawDimension(area, it.at, ms, sketch_annotate.skPlaceOf(c), sketch_annotate.skDimLabel(&tb, c), colour, dragged);
            },
            .radius, .diameter => if (marks.round(s, c)) |m| {
                if (!c.place.hidden) sketch_annotate.drawRound(area, it.at, m, c.place, sketch_annotate.skDimLabel(&tb, c), colour, dragged);
            },
            .angle => if (sketch_annotate.skAngled(s, c)) |d| {
                if (!c.place.hidden) sketch_annotate.drawAngle(area, it.at, d, sketch_annotate.skDimLabel(&tb, c), colour, dragged);
            },
            else => {},
        }
    }
}

/// The curves of the sets whose marks are pointed at or chosen, for the
/// frame.
fn heldAlike(s: *const skl.Sketch) []const skl.GeomId {
    var out: std.ArrayList(skl.GeomId) = .empty;
    const a = dvui.currentWindow().arena();
    for (doc.sk_sel.items) |p| out.appendSlice(a, alikeWith(s, a, p)) catch {};
    if (doc.sk_lock == null and !canvas_tracks.actionRunning()) if (sketch_pick.skTarget()) |t| out.appendSlice(a, alikeWith(s, a, t.pick)) catch {};
    return out.items;
}

/// The curves of the set `p` is a member's mark of.
pub fn alikeWith(s: *const skl.Sketch, a: std.mem.Allocator, p: sketch_pick.SkPick) []const skl.GeomId {
    const cons = s.constraints.items;
    if (p != .constraint or p.constraint >= cons.len or cons[p.constraint].kind != .member) return &.{};
    var out: std.ArrayList(skl.GeomId) = .empty;
    for (cons, 0..) |c, i| if (skl.sets.together(cons, p.constraint, @intCast(i))) switch (c.kind.member.who) {
        .geom => |g| out.append(a, g) catch break,
        .angle => |w| out.appendSlice(a, &.{ w.a, w.b }) catch break,
        .span => {},
    };
    return out.items;
}

/// The pointer's point of interest.
fn drawPointerTarget(area: dvui.Rect.Physical, it: sketch_session.SkPlace, px: f32) void {
    const s = it.sketch;
    // The pointer's point of interest: a ring; locked, a ring and a cross.
    // None while an action runs (a drag, a pan, a box).
    if (if (canvas_tracks.actionRunning()) null else sketch_pick.skTarget()) |t| {
        const q = sketch_session.skPx(area, it, t.at);
        const locked = doc.sk_lock != null;
        // Locked, it stands in for the pointer: it scintillates (drawn
        // beside the drawn pointer).
        if (locked) {
            if (canvas_pointer.drawnPointerWanted() or !canvas_pointer.sparkCursor(q, true)) canvas_pointer.scintillate(q, 8 * px);
        } else {
            // Within the pick radius: what a click picks, highlighted (a
            // curve along its length, a point ringed).
            // The ring pointer marks the reach itself: a curve is not
            // ringed as well, a point gets a dot.
            const ring = canvas_pointer.drawnPointerWanted();
            if (t.pick == .curve and sketch_tools.sk_tool != .trim and sketch_tools.sk_tool != .split and t.pick.curve < s.geometry.items.len) skDrawGeometry(area, it, s.geometry.items[t.pick.curve], colours.now.hover.opacity(0.55), 4 * px, false);
            // A constraint is lit where it is drawn.
            if (!ring) skRing(q, 4 * px, colours.now.hover, 1.5 * px) else if (t.pick != .curve and t.pick != .constraint) skDot(q, 3.5 * px, colours.now.hover);
        }
    }
}

/// What a tool is placing or a drag moving, where it lands, and a box
/// being chosen.
fn drawPlacing(area: dvui.Rect.Physical, it: sketch_session.SkPlace, px: f32) void {
    // What is being drawn or dragged is drawn where a click (or letting
    // go) puts it: snapped when snapping is on, else at the pointer (the
    // owner, 2026-11-30). The pointer is a ring (`drawPointer`), showing
    // how far that is against the pick radius; the snapped place gets a ring.
    var to: ?geom.Point = if (sketch_run.snapping()) sketch_run.dragTo() else if (sketch_tools.sk_tool != .none) sketch_place.skClickPoint() else null;
    if (to != null) if (sketch_run.shown()) |m| if (m.marks.len > 0) {
        to = m.marks[0];
    };
    const clicks = sketch_run.clicks();
    // The guide follows at once, whatever the preview takes; from the third
    // place on, what is drawn shows what is being asked.
    if (clicks.len == 1 and sketch_run.asked() != .side) if (to) |p| skDashed(&.{ sketch_session.skPx(area, it, clicks[0]), sketch_session.skPx(area, it, p) }, colours.now.assist, px);
    if (sketch_run.shown()) |m| {
        if (m.guide) |g| skDashed(&.{ sketch_session.skPx(area, it, g[0]), sketch_session.skPx(area, it, g[1]) }, colours.now.assist, px);
        for (m.lit) |g| if (g < it.sketch.geometry.items.len) skDrawGeometry(area, it, it.sketch.geometry.items[g], colours.now.hover.opacity(0.55), 4 * px, false);
        if (m.gone.len > 0) {
            for (m.gone) |f| skDrawFound(area, it, f, colours.now.removed, 3.5 * px);
        } else if (m.gained.len > 0) {
            for (m.gained) |sg| skPreview(area, it, &.{sg}, 1);
        } else skDrawMade(area, it, m.sketch, m.first_new, px);
        for (m.marks) |p| {
            const c = sketch_session.skPx(area, it, p);
            skDot(c, 5.5 * px, colours.now.page);
            skDot(c, 4 * px, colours.now.removed);
        }
    }
    if (to != null) for (clicks) |c| construction_style.point(sketch_session.skPx(area, it, c), colours.now.assist, 5);
    if (to) |p| if (sketch_pick.sk_pointer) |raw| if (doc.sk_lock == null and sketch_pick.skDist(raw, p) * doc.state.view.ppm > 0.5)
        construction_style.point(sketch_session.skPx(area, it, p), colours.now.assist, 5);
    // What it would lie to, lit.
    if (to != null) for (sketch_run.offers()) |o| if (o) |x| if (x.to) |g| if (g < it.sketch.geometry.items.len)
        skDrawGeometry(area, it, it.sketch.geometry.items[g], colours.now.offer.opacity(if (x.kept) 0.45 else 0.25), 7 * px, false);
    if (to) |p| sketch_sigils.drawOffers(area, sketch_session.skPx(area, it, p));
    if (to) |p| drawReadout(area, it, p, px) else if (sketch_place.skBox() == .selection) drawSelectionBox(area, it, px);
    if (sketch_run.boxed()) |b| {
        const r = doc.state.view.rect(area, .{ .x0 = @min(b[0].x, b[1].x) + it.at.x, .y0 = @min(b[0].y, b[1].y) + it.at.y, .x1 = @max(b[0].x, b[1].x) + it.at.x, .y1 = @max(b[0].y, b[1].y) + it.at.y });
        r.fill(.square, .{ .color = .{ .color = colours.now.select_box.opacity(0.1) } });
        r.stroke(.square, .{ .thickness = px, .color = .{ .color = colours.now.select_box } });
    }
}

/// What a tool would make: sketch `sb`, a copy it was made in, against the
/// sketch as it is; geometry from `n0` on is new.
pub fn skDrawMade(area: dvui.Rect.Physical, it: sketch_session.SkPlace, sb: *skl.Sketch, n0: usize, px: f32) void {
    const ar = dvui.currentWindow().arena();
    const tight = skl.offset.tight(sb, ar) catch &.{};
    var in_sb = it;
    in_sb.sketch = sb;
    sketch_guides.draw(area, in_sb, n0, px);
    const faded = sketch_guides.faded(sb, n0);
    // What it changes of what was there (a fillet's trimmed edges), as
    // what it makes.
    for (sb.geometry.items[0..@min(n0, sb.geometry.items.len)], 0..) |g, gi| {
        if (g.removed or g.reference) continue;
        var vb: [10]skl.VarId = undefined;
        const changed = for (sb.varsOf(g, &vb)) |v| {
            if (v < it.sketch.vars.items.len and sb.vars.items[v] != it.sketch.vars.items[v]) break true;
        } else false;
        if (!changed) continue;
        var segs: std.ArrayList(geom.Segment) = .empty;
        if (gi < tight.len and tight[gi]) {
            skDrawGeometry(area, in_sb, g, colours.now.problem, 2.5 * px, false);
            continue;
        }
        sb.appendSegments(ar, sb.geometry.items[gi], &segs) catch continue;
        for (segs.items) |sg| skPreview(area, it, &.{sg}, if (gi < faded.len and faded[gi]) sketch_guides.fade else 1);
    }
    // What it makes as construction (a polygon's circle, construction
    // mode's lines) in the construction style; the rest as the selection.
    for (sb.geometry.items[@min(n0, sb.geometry.items.len)..], n0..) |g, gi| {
        if (g.removed) continue;
        if (gi < tight.len and tight[gi]) {
            skDrawGeometry(area, in_sb, g, colours.now.problem, 2.5 * px, false);
            continue;
        }
        if (g.isFill()) {
            skDrawGeometry(area, in_sb, g, colours.now.preview, px, false);
            continue;
        }
        if (g.construction) {
            // Drawn from the copy (its unknowns are the copy's).
            skDrawGeometry(area, in_sb, g, colours.now.construction.opacity(if (gi < faded.len and faded[gi]) sketch_guides.fade else 1), px, true);
            continue;
        }
        if (g.kind == .bezier) skBezierHandles(area, it, sb, g.kind.bezier, px);
        var segs: std.ArrayList(geom.Segment) = .empty;
        switch (g.kind) {
            .point => |q| skDot(sketch_session.skPx(area, it, .{ .x = sb.vars.items[q.x], .y = sb.vars.items[q.y] }), 2.5 * px, colours.now.preview.opacity(if (gi < faded.len and faded[gi]) sketch_guides.fade else 1)),
            else => sb.appendSegments(ar, g, &segs) catch {},
        }
        for (segs.items) |sg| skPreview(area, it, &.{sg}, if (gi < faded.len and faded[gi]) sketch_guides.fade else 1);
    }
    skDrawTight(area, in_sb, px);
}

/// A Bézier curve's handles: construction lines from its ends to their
/// control points, never output.
pub fn skBezierHandles(area: dvui.Rect.Physical, it: sketch_session.SkPlace, s: anytype, bz: anytype, px: f32) void {
    const q = s.bezierPoints(bz);
    skDashed(&.{ sketch_session.skPx(area, it, q[0]), sketch_session.skPx(area, it, q[1]) }, colours.now.assist, px);
    skDashed(&.{ sketch_session.skPx(area, it, q[3]), sketch_session.skPx(area, it, q[2]) }, colours.now.assist, px);
}

/// Geometry being drawn or dragged, in the selection's colour.
fn skPreview(area: dvui.Rect.Physical, it: sketch_session.SkPlace, segs: []const geom.Segment, strength: f32) void {
    const a = dvui.currentWindow().arena();
    var pts: std.ArrayList(geom.Point) = .empty;
    pts.append(a, segs[0].start()) catch return;
    for (segs) |seg| app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
    for (pts.items, phys) |p, *o| o.* = sketch_session.skPx(area, it, p);
    stroke(phys, 1.5 * dvui.windowNaturalScale(), colours.now.preview.opacity(strength));
}

/// Beside the pointer while drawing or dragging (Mnemopyx 2026-12-21): a
/// translucent readout of where the point lands on the sketch's axes,
/// x and y, and once a line is under way its length d (from the last click;
/// a dragged end from its segment's other end; a dragged segment its own,
/// x and y then its start's). Kept inside the view, flipping sides near
/// its edges.
fn drawReadout(area: dvui.Rect.Physical, it: sketch_session.SkPlace, to: geom.Point, px: f32) void {
    const s = it.sketch;
    var at = to;
    var d: ?f64 = null;
    if (sketch_run.held()) |h| {
        switch (h.on) {
            .point => |r| if (r.geom < s.geometry.items.len) switch (s.geometry.items[r.geom].kind) {
                .segment => |sg| if (r.role == .start or r.role == .end) {
                    const other = sketch_pick.skVal(s, if (r.role == .start) sg.b else sg.a);
                    d = sketch_pick.skDist(other, to);
                },
                else => {},
            },
            // (`s` is as it is dragged to.)
            .curve => |g| if (g < s.geometry.items.len) switch (s.geometry.items[g].kind) {
                .segment => |sg| {
                    at = sketch_pick.skVal(s, sg.a);
                    d = sketch_pick.skDist(at, sketch_pick.skVal(s, sg.b));
                },
                else => {},
            },
            else => {},
        }
    } else if (sketch_tools.sk_tool != .none and sketch_run.clicks().len > 0) {
        d = if (sketch_run.sized() == .made) (if (sketch_run.shown()) |m| m.size else null) else sketch_pick.skDist(sketch_run.clicks()[sketch_run.clicks().len - 1], to);
    }
    const k = app.lenPerMm();
    // A rectangle under way: its width and height.
    if (sketch_place.skBox() == .drawing and sketch_place.skStepBoxed()) {
        const b = sketch_run.clicks()[0];
        const m = sketch_place.skBoxedTimes() * k;
        var w = @abs(to.x - b.x) * m;
        var h = @abs(to.y - b.y) * m;
        if (sketch_run.squared()) {
            w = @max(w, h);
            h = w;
        }
        const c = sketch_session.skPx(area, it, to);
        return drawValuesBox(area, .{ .x0 = c.x, .y0 = c.y, .x1 = c.x, .y1 = c.y }, .{ at.x * k, at.y * k, w, h }, "w", true, px);
    }
    // One value a line, stacked (Mnemopyx 2026-12-21): x, y, then d and,
    // from the click before, the angle a.
    const drawing = sketch_place.skBox() == .drawing;
    var ang: ?f64 = null;
    if (drawing and sketch_place.skStepFromPrev()) {
        const b = sketch_run.clicks()[sketch_run.clicks().len - 1];
        ang = std.math.atan2(to.y - b.y, to.x - b.x) * 180 / std.math.pi;
    }
    if (drawing and sketch_run.turns()) if (sketch_run.shown()) |m| {
        ang = m.way;
    };
    const q = sketch_session.skPx(area, it, to);
    drawValuesBox(area, .{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y }, .{ at.x * k, at.y * k, if (d) |v| v * k else null, if (ang) |v| v * app.angPerDeg() else null }, "d", drawing, px);
}

/// The values box beside the one element selected (`sketch_place.skBoxPick`):
/// a point's x and y; a segment's start, length and angle, and whether it
/// is held level or upright on the ribbon's H and V; a circle's or
/// arc's centre and radius.
fn drawSelectionBox(area: dvui.Rect.Physical, it: sketch_session.SkPlace, px: f32) void {
    const s = it.sketch;
    const pick = sketch_place.skBoxPick(s) orelse return;
    sketch_place.skTypingSync();
    const of = sketch_place.skValuesOf(s, pick) orelse return;
    const p0 = sketch_session.skPx(area, it, of.lo);
    const p1 = sketch_session.skPx(area, it, of.hi);
    drawValuesBox(area, .{ .x0 = @min(p0.x, p1.x), .y0 = @min(p0.y, p1.y), .x1 = @max(p0.x, p1.x), .y1 = @max(p0.y, p1.y) }, of.vals, of.dname, true, px);
}

/// The values box (Mnemopyx 2026-12-22): a tight round-rect beside `near`
/// (window pixels), its ground contrasting with the sketch's and partly
/// clear so what is behind still shows, its text contrasting with its
/// ground, set in the interface's font (Mnemopyx: a drawing aid, not
/// drawing). Its border shows whether Tab has chosen it; the value being
/// typed is underlined, values typed and not yet applied are in the
/// accent. (A segment's H and V show on the ribbon's constraint keys.)
fn drawValuesBox(area: dvui.Rect.Physical, near: struct { x0: f32, y0: f32, x1: f32, y1: f32 }, vals: [4]?f64, dname: []const u8, typeable: bool, px: f32) void {
    var bufs: [4][40]u8 = undefined;
    var texts: [4][]const u8 = undefined;
    var names: [4][]const u8 = undefined;
    var field: [4]u2 = undefined;
    var n: usize = 0;
    // A width goes with a height; a length or radius with an angle.
    const sized = std.mem.eql(u8, dname, "w");
    const labels = [_][]const u8{ "x", "y", dname, if (sized) "h" else "a" };
    const typed = sketch_place.skTyped();
    for (vals, labels, 0..) |v, nm, fi| if (v) |x| {
        const f: u2 = @intCast(fi);
        const per = if (f == 3 and !sized) app.angPerDeg() else app.lenPerMm();
        texts[n] = if (typeable and sketch_place.sk_typing == f)
            sketch_place.sk_typing_buf[0..sketch_place.sk_typing_len]
        else if (typeable and typed[f] != null)
            std.fmt.bufPrint(&bufs[n], "{d:.2}", .{typed[f].? * per}) catch return
        else
            std.fmt.bufPrint(&bufs[n], "{d:.2}", .{x}) catch return;
        names[n] = nm;
        field[n] = f;
        n += 1;
    };
    if (n == 0) return;
    const font = words.font(.note);
    const lh = font.textSize("0").h * px;
    const name_w = font.textSize(if (sized) "w" else "d").w * px;
    var val_w: f32 = font.textSize("-0000.00").w * px;
    for (texts[0..n]) |t| val_w = @max(val_w, font.textSize(t).w * px);
    const padx = 9 * px;
    const pady = 5 * px;
    const gapc = 8 * px;
    // The keys that step a value, beside it: + and -, < and > (as
    // `sketch_place.skAdjust` has them).
    const stepped = typeable and sketch_place.skBox() == .drawing and sketch_run.clicks().len > 0;
    const keys: [4][]const u8 = .{ "", "", if (sketch_run.sized() != .none) "+ −" else "", if (sized) "" else if (sketch_run.turns() or sketch_run.sized() == .last) "< >" else "" };
    var key_w: f32 = 0;
    if (stepped) for (field[0..n]) |f| if (keys[f].len > 0) {
        key_w = @max(key_w, gapc + font.textSize(keys[f]).w * px);
    };
    const bw = padx + name_w + gapc + val_w + key_w + padx;
    const bh = pady * 2 + lh * @as(f32, @floatFromInt(n));
    const gap = 16 * px;
    var x = near.x1 + gap;
    var y = near.y1 + gap;
    if (x + bw > area.x + area.w) x = near.x0 - gap - bw;
    if (y + bh > area.y + area.h) y = near.y0 - gap - bh;
    x = @max(x, area.x + px);
    y = @max(y, area.y + px);
    const ground = colours.now.readout;
    const text = colours.now.readout_text;
    const held = colours.now.readout_held;
    const active = typeable and sketch_place.sk_box_active;
    const box: dvui.Rect.Physical = .{ .x = x, .y = y, .w = bw, .h = bh };
    // Round whatever the theme's corners (Mnemopyx: obviously rounded).
    const rad: dvui.CornerRect.Physical = .round(@min(9 * px, bh / 2));
    box.fill(rad, .{ .color = .{ .color = ground.opacity(0.78) } });
    if (active)
        box.stroke(rad, .{ .thickness = 2 * px, .color = .{ .color = colours.now.readout_typing } })
    else
        box.stroke(rad, .{ .thickness = px, .color = .{ .color = text.opacity(0.25) } });
    for (texts[0..n], names[0..n], field[0..n], 0..) |t, nm, f, i| {
        const ly = y + pady + lh * @as(f32, @floatFromInt(i));
        dvui.renderText(.{ .font = font, .text = nm, .rs = .{ .r = .{ .x = x + padx, .y = ly, .w = name_w, .h = lh }, .s = px }, .color = text.opacity(0.6) }) catch {};
        if (stepped and keys[f].len > 0) {
            const kw = font.textSize(keys[f]).w * px;
            dvui.renderText(.{ .font = font, .text = keys[f], .rs = .{ .r = .{ .x = x + bw - padx - kw, .y = ly, .w = kw, .h = lh }, .s = px }, .color = text.opacity(0.5) }) catch {};
        }
        const tw = font.textSize(t).w * px;
        // Values right-aligned in their column.
        const vx = x + padx + name_w + gapc + val_w - tw;
        const typing = typeable and sketch_place.sk_typing == f;
        const is_held = typeable and typed[f] != null;
        if (typing) {
            const u: dvui.Rect.Physical = .{ .x = x + padx + name_w + gapc, .y = ly + lh - 1.5 * px, .w = val_w, .h = 1.5 * px };
            u.fill(.{}, .{ .color = .{ .color = colours.now.readout_typing } });
            const c: dvui.Rect.Physical = .{ .x = vx + tw + px, .y = ly + 2 * px, .w = 1.5 * px, .h = lh - 4 * px };
            c.fill(.{}, .{ .color = .{ .color = text } });
        }
        if (t.len > 0) dvui.renderText(.{ .font = font, .text = t, .rs = .{ .r = .{ .x = vx, .y = ly, .w = tw, .h = lh }, .s = px }, .color = if (is_held or typing) held else text }) catch {};
    }
}

/// The status line's readout: conflicts, or freedom left, and a note.
fn writeReadout(it: sketch_session.SkPlace, an: ?skl.solver.Analysis) void {
    // The readout.
    if (an) |x| {
        doc.state.status = if (!x.solved)
            i18n.format(&sk_status_buf, "{s}: {d} conflicting constraint{s} · Enter for the summary ", .{ it.name, x.conflicting.len, if (x.conflicting.len == 1) "" else "s" })
        else if (x.fully_constrained)
            i18n.format(&sk_status_buf, "{s}: fully constrained · Enter for the summary ", .{it.name})
        else
            i18n.format(&sk_status_buf, "{s}: {d} degree{s} of freedom left · Enter for the summary ", .{ it.name, x.dof, if (x.dof == 1) "" else "s" });
        if (sketch_session.sk_note.len > 0 and platform.monotonicNs() < sketch_session.sk_note_until) {
            const readout = dvui.currentWindow().arena().dupe(u8, doc.state.status) catch "";
            // Shown, not logged again: the note went into the log when
            // it was said, and the readout is redrawn every frame.
            doc.state.status = std.fmt.bufPrint(&sk_status_buf, "{s}· {s}", .{ sketch_session.sk_note, readout }) catch doc.state.status;
            app.logged_status = app.statusKey(doc.state.status);
        }
    }
}

/// The summary: what holds the sketch, before leaving it.
fn skSummary(area: dvui.Rect.Physical) void {
    const saved_group = app.pushGroup("sketch.summary");
    defer app.popGroup(saved_group);
    const it = sketch_session.skItem() orelse return;
    const an = sketch_session.skAnalysis();
    const ns = dvui.windowNaturalScale();
    const w: f32 = 430;
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{}, .{ .rect = .{ .x = (area.x + area.w / 2) / ns - w / 2, .y = (area.y + area.h / 3) / ns, .w = w, .h = 0 }, .background = true, .border = .all(1), .corners = .all(8), .padding = .all(12), .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } });
    defer fw.deinit();
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
    defer col.deinit();
    dvui.label(@src(), "{s}", .{it.name}, .{ .font = dvui.Font.theme(.heading) });
    var n_geo: usize = 0;
    for (it.sketch.geometry.items) |g| {
        if (!g.removed and !g.reference) n_geo += 1;
    }
    if (an) |x| {
        if (x.fully_constrained)
            words.text(@src(), "Fully constrained.", .{}, .{})
        else
            words.label(@src(), "Not fully constrained: {d} degree{s} of freedom left.", .{ x.dof, if (x.dof == 1) "" else "s" }, .{ .color_text = .{ .color = app.colors.overflow } });
        if (x.conflicting.len > 0) words.label(@src(), "Conflicting: {d} constraint{s}, marked in the list.", .{ x.conflicting.len, if (x.conflicting.len == 1) "" else "s" }, .{ .color_text = .{ .color = app.colors.overflow } });
        if (x.redundant.len > 0) words.label(@src(), "Redundant: {d} constraint{s}, marked in the list.", .{ x.redundant.len, if (x.redundant.len == 1) "" else "s" }, .{ .color_text = .{ .color = app.colors.overflow } });
    }
    words.label(@src(), "{d} geometr{s}, {d} constraint{s}.", .{ n_geo, if (n_geo == 1) "y" else "ies", it.sketch.constraints.items.len, if (it.sketch.constraints.items.len == 1) "" else "s" }, .{});
    if (sketch_session.skOnWorkspace()) if (sketch_on_canvas.sketchExtent(it)) |b| words.label(@src(), "Extent {d:.2} × {d:.2} {s}.", .{ b.width() * app.lenPerMm(), b.height() * app.lenPerMm(), app.lenSymbol() }, .{});
    words.text(@src(), "Enter accepts and leaves · Esc goes back to sketching", .{}, .{ .margin = .{ .y = 8 }, .color_text = .{ .color = words.ink(.quiet) } });
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.keyButton(@src(), "make-a-panel", 0, .{});
    app.keyButton(@src(), "accept-and-leave", 0, .{});
    app.keyButton(@src(), "back-to-sketching", 0, .{});
}

// Palette and properties ----------------------------------------------------------

pub var sk_summary = false;

pub var sk_status_buf: [320]u8 = undefined;

pub var sk_dim_id: ?dvui.Id = null;
