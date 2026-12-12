const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("../views.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const sketch_draw = @import("draw.zig");
const sketch_ops = @import("ops.zig");
const sketch_palette = @import("palette.zig");
const tracks_edit = @import("../tracks_edit.zig");
const canvas_pointer = @import("../canvas_pointer.zig");
const canvas_grids = @import("../canvas_grids.zig");
const canvas_dims = @import("../canvas_dims.zig");
const flow_view = @import("../flow/root.zig");

const skl = layout.model.sketch_;

/// A view of a sketch in a space.
pub const SketchRef = struct { space: usize, index: usize };

/// The sketch being edited, while sketch mode is on, and where its origin
/// sits in the space shown (its view's place, or its panel's).
pub const SkEdit = struct { sketch: usize, space: usize, at: geom.Point };

/// A sketch with the place its origin sits, as drawn.
pub const SkPlace = struct {
    item: *layout.model.SketchItem,
    sketch: *skl.Sketch,
    name: []const u8,
    at: geom.Point,
    /// The kinds of thing its layer does not draw (`layout.tags`).
    hidden: Tags = .{},

    pub fn of(index: usize, at: geom.Point) ?SkPlace {
        if (index >= doc.state.model.sketches.items.len) return null;
        const it = &doc.state.model.sketches.items[index];
        return .{ .item = it, .sketch = &it.sketch, .name = it.name, .at = at };
    }

    /// Whether things tagged `t` are drawn.
    pub fn shows(p: SkPlace, t: layout.tags.Tag) bool {
        return p.hidden.showsTag(t);
    }
};

const Tags = layout.tags.Tags;

/// The layer (its index in space `space`) that sketch `sketch` drawn at
/// `at` is on: its view's, else the space's base layer.
fn sketchLayer(space: usize, sketch: usize, at: geom.Point) ?usize {
    if (space >= doc.state.model.spaces.items.len) return null;
    const sp = doc.state.model.spaces.items[space];
    for (sp.sketch_views.items) |v| {
        if (doc.state.model.sketchIndex(v.sketch) == sketch and v.at.x == at.x and v.at.y == at.y) return sp.layerIndex(v.layer);
    }
    return sp.layerIndex(.none);
}

/// What layer `li` of space `space` does not draw.
fn layerHidden(space: usize, li: ?usize) Tags {
    const i = li orelse return .{};
    if (space >= doc.state.model.spaces.items.len or i >= doc.state.model.spaces.items[space].layers.items.len) return .{};
    return doc.state.model.spaces.items[space].layers.items[i].hidden;
}

/// Layer `li` of space `space` hides `hidden`: one step of the document's.
fn setLayerHidden(space: usize, li: usize, hidden: Tags) void {
    if (space >= doc.state.model.spaces.items.len or li >= doc.state.model.spaces.items[space].layers.items.len) return;
    var l = doc.state.model.spaces.items[space].layers.items[li];
    if (l.hidden.eql(hidden)) return;
    l.hidden = hidden;
    app.act(.setLayer, .{ space, li, l }) catch {};
}

/// The layer of the sketch being edited.
fn skEditLayer() ?struct { space: usize, li: usize } {
    const r = doc.sketch_edit orelse return null;
    return .{ .space = r.space, .li = sketchLayer(r.space, r.sketch, r.at) orelse return null };
}

/// The sketch editor's Ink only: its layer shows the ink alone, or,
/// showing it alone already, everything.
pub fn skToggleInkOnly() void {
    const l = skEditLayer() orelse return;
    const ink_only = layout.tags.Preset.ink_only.hidden();
    const now = layerHidden(l.space, l.li);
    setLayerHidden(l.space, l.li, if (now.eql(ink_only)) Tags.none else ink_only);
    app.tell(if (now.eql(ink_only)) "Everything shown again (W). " else "Ink only: the drawing as it will be output; W shows everything again. ");
}

/// A sketch view's sketch, placed.
pub fn viewPlace(space: usize, view: usize) ?SkPlace {
    const v = doc.state.model.sketchView(space, view) catch return null;
    var p = SkPlace.of(doc.state.model.sketchIndex(v.sketch) orelse return null, v.at) orelse return null;
    // A view is a use: it shows the sketch as last accepted.
    p.sketch = p.item.used();
    p.hidden = layerHidden(space, doc.state.model.spaces.items[space].layerIndex(v.layer));
    return p;
}

/// The geometry buttons, in order, and each one's sub-options (its tools),
/// the first its default. A button remembers the sub-option last used.
pub const SkGeo = enum { point, line, polyline, arc, circle, polygon, array, tessellate, dial, round_rect, slot, fillet };

pub const sk_geo_tools = [_][]const SkTool{ &.{.point}, &.{ .segment, .ray, .line }, &.{ .polyline, .bezier }, &.{ .arc_centre, .arc_3pt, .arc_tangent, .ellipse_arc }, &.{ .circle, .circle_2pt, .circle_3pt, .circle_tangent, .ellipse_centre, .ellipse_axis }, &.{.polygon}, &.{ .polar_grid, .rect_array }, &.{.tessellate}, &.{.dial}, &.{ .rect_corners, .rect_centre, .round_rect_centre, .round_rect_corners }, &.{ .slot, .arc_slot, .arc_slot_flat }, &.{ .fillet, .chamfer } };

pub var sk_geo_last = [_]SkTool{ .point, .segment, .polyline, .arc_centre, .circle, .polygon, .polar_grid, .tessellate, .dial, .rect_corners, .slot, .fillet };

/// The tessellate tool's tile (its sides) and whether it keeps whole
/// tiles only, for the next tessellation.
pub var tess_sides: u32 = 6;

pub var tess_whole = false;

/// The polygon tool's number of sides.
pub var polygon_sides: u32 = 6;

/// A geometry tool's icon (the click-point rule: its clicks hot).
pub fn skToolIcon(t: SkTool) icons.GIcon {
    return switch (t) {
        .point => .tool_point,
        .segment => .tool_segment,
        .ray => .tool_ray,
        .line => .tool_line,
        .polyline => .tool_polyline,
        .bezier => .tool_bezier,
        .arc_centre => .tool_arc_centre,
        .arc_3pt => .tool_arc_3pt,
        .circle => .tool_circle_centre,
        .circle_3pt => .tool_circle_3pt,
        .circle_2pt => .tool_circle_2pt,
        .circle_tangent => .tool_circle_tangent,
        .arc_tangent => .tool_arc_tangent,
        .ellipse_centre => .tool_ellipse_centre,
        .ellipse_axis => .tool_ellipse_axis,
        .ellipse_arc => .tool_ellipse_arc,
        .polygon => .tool_polygon,
        .polar_grid => .tool_polar_grid,
        .rect_array => .tool_rect_array,
        .tessellate => .tool_tessellate,
        .dial => .tool_dial,
        .rect_corners => .tool_rect_corners,
        .rect_centre => .tool_rect_centre,
        .round_rect_centre => .roundrect_centre,
        .round_rect_corners => .roundrect_corners,
        .slot => .tool_slot,
        .arc_slot => .tool_arc_slot,
        .arc_slot_flat => .tool_arc_slot_flat,
        .fillet => .tool_fillet,
        .chamfer => .tool_chamfer,
        else => .geo_point,
    };
}

/// The geometry button tool `t` belongs to.
pub fn skGeoOf(t: SkTool) ?SkGeo {
    for (sk_geo_tools, 0..) |tools, g| for (tools) |x| {
        if (x == t) return @fromBackingInt(@intCast(g));
    };
    return null;
}

/// Whether tool `t` can be chosen now: rays and lines are construction
/// geometry only.
pub fn skToolAllowed(t: SkTool) bool {
    return (t != .ray and t != .line) or sk_construction;
}

/// Chooses tool `t` (remembered for its button), starting it afresh.
pub fn skChooseTool(t: SkTool) void {
    if (!skToolAllowed(t)) return;
    // An area tool starts at the face under the pointer.
    if (t == .tessellate and sk_tool != .tessellate) sk_area_level = 0;
    sk_tool = t;
    sk_ink_tool = .none;
    doc.sk_nclicks = 0;
    doc.sk_lock = null;
    sk_xf = false;
    if (skGeoOf(t)) |g| sk_geo_last[@backingInt(g)] = t;
    // Selection first: closed paths chosen are tessellated at once.
    if (t == .tessellate) skTessellateSelection();
}

/// Tessellate with closed paths chosen (curves, pieces, an object chosen
/// whole): they are tessellated, combined even-odd. An object's
/// construction (a polygon's circles) is left out when the rest closes by
/// itself.
fn skTessellateSelection() void {
    const it = skItem() orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const all = skFound(&buf);
    if (all.len == 0) return;
    var drawn_buf: [256]skl.pieces.Found = undefined;
    var n: usize = 0;
    for (all) |f| if (f.geom < it.sketch.geometry.items.len and !it.sketch.geometry.items[f.geom].construction) {
        drawn_buf[n] = f;
        n += 1;
    };
    const fs = if (n > 0 and skFoundCloses(it.sketch, drawn_buf[0..n])) drawn_buf[0..n] else all;
    if (!skFoundCloses(it.sketch, fs)) return app.tell("Tessellate: the selection is not a closed path; click inside an area instead. ");
    if (skEdit(.{ .tessellate_pieces = .{ .found = fs, .sides = tess_sides, .whole = tess_whole } })) |g| {
        sk_area_tess = g;
        doc.sk_sel.clearRetainingCapacity();
        if (skl.composite.objectOf(it.sketch, g)) |o| sketch_draw.skSelectObject(it.sketch, o, false, null);
        app.tell("The selection tessellated; Ctrl+click adds more areas to it. ");
    }
}

/// Whether pieces `fs` make closed paths, end to end.
fn skFoundCloses(s: *const skl.Sketch, fs: []const skl.pieces.Found) bool {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (fs) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return false;
    const ch = skl.Sketch.chain(a, segs.items) catch return false;
    return ch.wires.len > 0 and ch.open == 0;
}

/// M: the active button's next sub-option it allows.
pub fn skCycleTool() void {
    const g = skGeoOf(sk_tool) orelse return;
    const tools = sk_geo_tools[@backingInt(g)];
    var k: usize = for (tools, 0..) |x, i| {
        if (x == sk_tool) break i;
    } else 0;
    for (0..tools.len) |_| {
        k = (k + 1) % tools.len;
        if (skToolAllowed(tools[k])) return skChooseTool(tools[k]);
    }
}

/// The geometry selected that has a construction tag to show or change
/// (`skl.composite.tagOf`): curves, and the curves of objects chosen.
fn skTagged(s: *const skl.Sketch, a: std.mem.Allocator) []skl.GeomId {
    var out: std.ArrayList(skl.GeomId) = .empty;
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |g| g,
            .piece => |f| f.geom,
            .point, .constraint, .crossing, .wire => continue,
        };
        if (skl.composite.tagOf(s, g) == null) continue;
        if (std.mem.indexOfScalar(skl.GeomId, out.items, g) != null) continue;
        out.append(a, g) catch break;
    }
    return out.items;
}

/// What the construction key shows (the owner, 2026-12-02: as FreeCAD's
/// toggle): with geometry selected, its tag (`.mixed` when it differs);
/// with none, the tag new geometry gets. Read from the selection each
/// time, never kept.
const SkTagShown = enum { profile, construction, mixed };

pub fn skConstructionShown() SkTagShown {
    const default: SkTagShown = if (sk_construction) .construction else .profile;
    const it = skItem() orelse return default;
    const gs = skTagged(it.sketch, dvui.currentWindow().arena());
    if (gs.len == 0) return default;
    var any_on = false;
    var any_off = false;
    for (gs) |g| {
        if (it.sketch.geometry.items[g].construction) any_on = true else any_off = true;
    }
    return if (any_on and any_off) .mixed else if (any_on) .construction else .profile;
}

/// The construction key (G): with geometry selected, its tag changed
/// (mixed: all made construction), the default for new geometry left as
/// it is; with none, the default for new geometry toggled.
pub fn skToggleConstruction() void {
    if (skItem()) |it| {
        const gs = skTagged(it.sketch, dvui.currentWindow().arena());
        if (gs.len > 0) {
            const on = skConstructionShown() != .construction;
            if (skEdit(.{ .construction = .{ .gs = gs, .on = on } }) != null)
                app.tell(if (on) "Made construction: it guides, never output. " else "Made profile geometry: it is drawn and output. ");
            return;
        }
    }
    skSetConstruction(!sk_construction);
    app.tell(if (sk_construction) "New geometry is construction (G N again: profile). " else "New geometry is profile geometry (G N again: construction). ");
}

/// Sets construction geometry on or off for new geometry; off, a ray or
/// line tool falls back to the segment.
fn skSetConstruction(on: bool) void {
    sk_construction = on;
    if (!on and (sk_tool == .ray or sk_tool == .line)) skChooseTool(.segment);
    if (!on) sk_geo_last[@backingInt(SkGeo.line)] = .segment;
}

pub var sk_tool: SkTool = .none;

/// The Transform tool in the sketch editor (Q): a drag rotates, skews or
/// scales the chosen object about its origin (M switches), as on the
/// canvas; a click with nothing chosen chooses.
pub var sk_xf = false;

pub fn skToggleTransform() void {
    app.xf_drag = null;
    sk_xf = !sk_xf;
    if (sk_xf) {
        sk_tool = .none;
        sk_ink_tool = .none;
        doc.sk_nclicks = 0;
        if (app.xfTarget() == null) app.tell("Transform: choose an object first (a click on it). ");
    }
}

/// New geometry is construction geometry.
pub var sk_construction = false;

/// Something picked in a sketch: a point of a geometry, a curve, or a
/// constraint (from the list).
pub const SkPick = union(enum) {
    point: skl.PointRef,
    curve: skl.GeomId,
    constraint: skl.ConstraintId,
    /// Part of a curve between its cuts (Shift+click): its ends, points
    /// on it, crossings (`skl.pieces`).
    piece: skl.pieces.Found,
    /// Where two curves cross (no point there yet): a constraint tool
    /// makes a point there, held on both, and constrains that (the owner,
    /// 2026-11-26).
    crossing: skl.pieces.Crossing,
    /// A path divided in equal parts (`skl.wires`), by one of its marks.
    wire: u32,
};

/// Points of interest near the pointer, nearest first (points before
/// curves), with where each is (the sketch's frame).
pub const SkHit = struct { pick: SkPick, at: geom.Point };

pub var sk_hits: [24]SkHit = undefined;

pub var sk_nhits: usize = 0;

pub var sk_lock_px: dvui.Point.Physical = .{};

/// Where the pointer was at the last position event in sketch mode.
pub var sk_last_px: dvui.Point.Physical = .{};

pub var sk_lock_index: usize = 0;

/// The pointer, in the sketch's frame.
pub var sk_pointer: ?geom.Point = null;

/// A Bézier curve being pulled by a point along it (the owner,
/// 2026-11-29): its t there, where that point was and where the press was.
pub var sk_pull: ?struct { g: skl.GeomId, t: f64, at: geom.Point, start: geom.Point, moved: bool, seq: u64 } = null;

/// A selected path dragged as a unit (the owner, 2026-12-01): a press on
/// one of its curves moves every curve chosen.
pub var sk_path_drag: ?struct { g: skl.GeomId, start: geom.Point, moved: bool, seq: u64 } = null;

var sk_path_geoms: [256]skl.GeomId = undefined;

var sk_path_n: usize = 0;

/// A straight segment being dragged (the owner, 2026-11-29: a
/// round-rect's sides dragged out or in): where the pointer was last, and
/// (a side of an object) the normal it moves along, else anywhere.
pub var sk_seg_drag: ?struct { g: skl.GeomId, start: geom.Point, normal: ?geom.Point, moved: bool, seq: u64 } = null;

pub var sk_drag_seq: u64 = 0;

/// A plain drag on nothing in the sketch pans: the pointer where it was
/// last, and where it was pressed (device pixels).
pub var sk_pan_px: dvui.Point.Physical = .{};

pub var sk_pan_from: dvui.Point.Physical = .{};

pub var sk_press_ctrl = false;

/// Shift held at the press: a piece of a curve, or the path round an
/// area, is chosen (`skPieceSelect`).
pub var sk_press_shift = false;

/// Shift held at the last pointer event: the piece under the pointer
/// shown.
pub var sk_shift = false;

pub var sk_summary = false;

pub var sk_status_buf: [320]u8 = undefined;

pub var sk_dim_id: ?dvui.Id = null;

pub fn skItem() ?SkPlace {
    const r = doc.sketch_edit orelse return null;
    var p = SkPlace.of(r.sketch, r.at) orelse return null;
    p.hidden = layerHidden(r.space, sketchLayer(r.space, r.sketch, r.at));
    return p;
}

pub fn skLocal(it: SkPlace, p: geom.Point) geom.Point {
    return .{ .x = p.x - it.at.x, .y = p.y - it.at.y };
}

pub fn skPx(area: dvui.Rect.Physical, it: anytype, p: geom.Point) dvui.Point.Physical {
    return doc.state.view.toPx(area, .{ .x = p.x + it.at.x, .y = p.y + it.at.y });
}

pub fn skAnalysis() ?skl.solver.Analysis {
    const it = skItem() orelse return null;
    if (doc.sk_an != null and doc.sk_an_rev == doc.state.model.revision) return doc.sk_an;
    if (doc.sk_an_arena) |*ar| ar.deinit();
    doc.sk_an_arena = .init(doc.state.gpa);
    doc.sk_an = it.sketch.analyse(doc.state.gpa, doc.sk_an_arena.?.allocator()) catch null;
    doc.sk_an_rev = doc.state.model.revision;
    return doc.sk_an;
}

/// Edits the sketch view `ref` shows, in the sketch's own space (the
/// owner, 2026-12-01: sketches are not made or edited on a canvas; a
/// view there shows one).
pub fn editInOwnSpace(ref: SketchRef) void {
    const v = doc.state.model.sketchView(ref.space, ref.index) catch return;
    app.open_sketch_pending = doc.state.model.sketchIndex(v.sketch) orelse return;
    dvui.refresh(null, @src(), null);
}

pub fn enterSketch(ref: SketchRef) void {
    const v = doc.state.model.sketchView(ref.space, ref.index) catch return;
    enterSketchAt(doc.state.model.sketchIndex(v.sketch) orelse return, ref.space, v.at);
    doc.state.context = .{ .sketch = .{ .space = ref.space, .index = ref.index } };
}

/// GRAVEN_SAMPLE=flow-turned: the free columns joined into one flow, text
/// running from the first, turned 15°, into the second and third.
pub fn loadFlowTurned() !void {
    try samples.loadColumnsSampleWith(false);
    const m = &doc.state.model;
    const p: Parent = .{ .panel = m.panels.items.len - 1 };
    try m.joinTracks(p, 0, 1);
    try m.joinTracks(p, 1, 2);
    const words = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. How vexingly quick daft zebras jump. Sphinx of black quartz, judge my vow. ";
    var buf: [words.len * 8]u8 = undefined;
    for (0..8) |k| @memcpy(buf[k * words.len ..][0..words.len], words);
    try m.insertRun(p, 0, 0, .{ .style = try app.labelStyle(), .content = &buf });
    try doc.hist.snapshot(m);
    try app.act(.setRegionTransform, .{ p, 0, geom.Transform{ .rotate = std.math.degreesToRadians(15.0) } });
}

/// `periods` periods of a sine wave `len` mm long, `amp` mm high either
/// side of y = 0, from x = 0, as cubic Béziers: `per` to a period, each
/// the Hermite cubic matching the sine and its slope at both ends (4 to a
/// period: within about 1 % of the amplitude; 8: under 0.1 %).
pub fn sineCubics(a: std.mem.Allocator, len: f64, amp: f64, periods: u32, per: u32) ![]geom.Segment {
    const n = periods * per;
    const out = try a.alloc(geom.Segment, n);
    const k = 2.0 * std.math.pi * @as(f64, @floatFromInt(periods)) / len;
    const h = len / @as(f64, @floatFromInt(n));
    for (out, 0..) |*sg, i| {
        const x0 = h * @as(f64, @floatFromInt(i));
        const x1 = x0 + h;
        const y0 = amp * @sin(k * x0);
        const y1 = amp * @sin(k * x1);
        const d0 = amp * k * @cos(k * x0);
        const d1 = amp * k * @cos(k * x1);
        sg.* = .{ .cubic = .{
            .{ .x = x0, .y = y0 },
            .{ .x = x0 + h / 3, .y = y0 + d0 * h / 3 },
            .{ .x = x1 - h / 3, .y = y1 - d1 * h / 3 },
            .{ .x = x1, .y = y1 },
        } };
    }
    return out;
}

/// Edits sketch `index` with its origin at `at` in space `space`.
pub fn enterSketchAt(index: usize, space: usize, at: geom.Point) void {
    doc.sketch_edit = .{ .sketch = index, .space = space, .at = at };
    doc.shown_space = space;
    doc.state.tool = .select;
    sk_tool = .none;
    sk_xf = false;
    doc.sk_nclicks = 0;
    sk_nhits = 0;
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_clicked.clearRetainingCapacity();
    doc.sk_lock = null;
    sk_summary = false;
    doc.sk_dim = null;
    doc.sk_an_rev = std.math.maxInt(u64);
    doc.selection.clearRetainingCapacity();
    doc.track_cursor = null;
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    app.tell("Sketch mode: draw from the palette; Tab locks the pointer; Enter shows the summary. ");
}

/// A Bézier curve under the press (`target`, a curve), to pull by the
/// point of it nearest `q`: the curve, that point's t, and the point.
/// The drag under way (a point, a straight segment, a Bézier curve
/// pulled): where it started, whether it has moved, what a click on it
/// alone would have chosen.
pub fn skDragMoving() ?struct { start: geom.Point, moved: *bool, pick: SkPick } {
    if (doc.sk_drag) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .point = d.p } };
    if (sk_seg_drag) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .curve = d.g } };
    if (sk_pull) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .curve = d.g } };
    if (sk_path_drag) |*d| return .{ .start = d.start, .moved = &d.moved, .pick = .{ .curve = d.g } };
    return null;
}

/// The drag under way as one edit, the pointer at `at` (sketch
/// coordinates): what it makes of sketch `s` as it was at the press. The
/// same edit makes the sandboxes it is drawn from while it goes and the
/// document's change when let go (the owner, 2026-11-29: drawing and
/// moving through one path).
pub fn skDragEdit(s: *const skl.Sketch, at: geom.Point) ?layout.model.SketchEdit {
    if (doc.sk_drag) |d| {
        // A point whose drag sets its object's parameter (a round-rect's
        // corner centre: its radius).
        if (skl.composite.objectOf(s, d.p.geom)) |o| if (skl.library.dragParam(s, o, d.p, at)) |dp|
            return .{ .param_apply = .{ .object = o, .param = dp.param, .value = dp.value } };
        return .{ .drag = .{ .p = d.p, .to = at } };
    }
    if (sk_seg_drag) |d| {
        var by: geom.Point = .{ .x = at.x - d.start.x, .y = at.y - d.start.y };
        if (d.normal) |n| {
            const k = by.x * n.x + by.y * n.y;
            by = .{ .x = n.x * k, .y = n.y * k };
        }
        return .{ .drag_segment = .{ .g = d.g, .by = by } };
    }
    if (sk_pull) |d| return .{ .bezier_pull = .{ .g = d.g, .t = d.t, .to = .{ .x = d.at.x + at.x - d.start.x, .y = d.at.y + at.y - d.start.y } } };
    if (sk_path_drag) |d| return .{ .drag_geoms = .{ .gs = sk_path_geoms[0..sk_path_n], .by = .{ .x = at.x - d.start.x, .y = at.y - d.start.y } } };
    return null;
}

/// Where the drag under way is taken: the locked point, else the pointer
/// snapped (the pointer itself when snapping is off or Alt is held).
pub fn skDragTo() ?geom.Point {
    if (skDragMoving() == null) return null;
    if (doc.sk_lock) |l| return l.at;
    return skSnap(sk_pointer orelse return null);
}

/// Sketch `s` with the drag under way made in a copy of it, the pointer at
/// `at`; null when no drag has moved (or it cannot be made).
pub fn skDragSandbox(s: *const skl.Sketch, at: geom.Point) ?*skl.Sketch {
    const d = skDragMoving() orelse return null;
    if (!d.moved.*) return null;
    const ed = skDragEdit(s, at) orelse return null;
    const ar = dvui.currentWindow().arena();
    const sb = ar.create(skl.Sketch) catch return null;
    sb.* = s.clone(ar) catch return null;
    _ = layout.model.Model.applySketchEdit(sb, ar, ar, ed) catch return null;
    return sb;
}

/// A straight segment pressed: dragged. A side of an object moves only
/// across itself (sides dragged out or in, the object's shape kept); a
/// free one anywhere.
pub fn skSegDragTarget(s: *const skl.Sketch, target: anytype) ?struct { g: skl.GeomId, normal: ?geom.Point } {
    const tg = target orelse return null;
    if (tg.pick != .curve) return null;
    const g = tg.pick.curve;
    if (g >= s.geometry.items.len) return null;
    if (s.geometry.items[g].kind != .segment or s.geometry.items[g].reference) return null;
    if (skl.composite.objectOf(s, g) == null) return .{ .g = g, .normal = null };
    const a = s.point(.{ .geom = g, .role = .start }) catch return null;
    const b = s.point(.{ .geom = g, .role = .end }) catch return null;
    const len = @sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
    if (!(len > 0)) return null;
    return .{ .g = g, .normal = .{ .x = -(b.y - a.y) / len, .y = (b.x - a.x) / len } };
}

/// A press on a curve of a selected path (two or more curves or pieces
/// chosen, this one among them): the drag that moves them all. Whether
/// it started.
pub fn skPathDragStart(target: anytype, q: geom.Point) bool {
    const tg = target orelse return false;
    if (tg.pick != .curve) return false;
    const g = tg.pick.curve;
    var n: usize = 0;
    var on = false;
    for (doc.sk_sel.items) |p| {
        const pg: skl.GeomId = switch (p) {
            .curve => |c| c,
            .piece => |f| f.geom,
            else => continue,
        };
        if (pg == g) on = true;
        if (std.mem.indexOfScalar(skl.GeomId, sk_path_geoms[0..n], pg) != null) continue;
        if (n == sk_path_geoms.len) break;
        sk_path_geoms[n] = pg;
        n += 1;
    }
    if (!on or n < 2) return false;
    sk_path_n = n;
    sk_drag_seq += 1;
    sk_path_drag = .{ .g = g, .start = q, .moved = false, .seq = sk_drag_seq };
    return true;
}

pub fn skPullTarget(s: *const skl.Sketch, target: anytype, q: geom.Point) ?struct { g: skl.GeomId, t: f64, at: geom.Point } {
    const tg = target orelse return null;
    if (tg.pick != .curve) return null;
    const g = tg.pick.curve;
    if (g >= s.geometry.items.len) return null;
    const bz = switch (s.geometry.items[g].kind) {
        .bezier => |b| b,
        else => return null,
    };
    const p = s.bezierPoints(bz);
    const t = geom.cubicNearest(p, q);
    return .{ .g = g, .t = t, .at = geom.cubicAt(p, t) };
}

/// What a caption may be added to: the one selected point (on a side, a
/// circle or an arc), or the one selected side or curve (which
/// `addCaption` checks).
pub fn skCaptionFrom() ?skl.caption.From {
    const picks = sketch_draw.skEffective(dvui.currentWindow().arena());
    if (picks.len != 1) return null;
    return switch (picks[0]) {
        .point => |r| .{ .point = r },
        .curve => |g| blk: {
            const it = skItem() orelse break :blk null;
            if (g >= it.sketch.geometry.items.len) break :blk null;
            break :blk switch (it.sketch.geometry.items[g].kind) {
                .segment, .circle, .arc => .{ .curve = g },
                else => null,
            };
        },
        else => null,
    };
}

/// The sketch view being edited, by ID.
fn skViewId() ?layout.model.ObjectId {
    const r = doc.sketch_edit orelse return null;
    if (r.space >= doc.state.model.spaces.items.len) return null;
    const sid = doc.state.model.sketches.items[r.sketch].id;
    for (doc.state.model.spaces.items[r.space].sketch_views.items) |v| {
        if (v.sketch == sid and v.at.x == r.at.x and v.at.y == r.at.y) return v.id;
    }
    return null;
}

/// Add caption: a leader from the selected point and a track of text held
/// to its end; the sketch is left, the cursor waiting in the track.
pub fn skAddCaption() void {
    const p = skCaptionFrom() orelse {
        app.tell("Add caption: select a point on a side or curve, or a side or curve. ");
        return;
    };
    const view = skViewId() orelse {
        app.tell("A caption needs the sketch placed on a canvas or panel: this one is only being defined. ");
        return;
    };
    const key = app.mergeKey(.{ "caption", view, std.meta.activeTag(p), doc.state.model.revision });
    const style = app.labelStyleIn(key) catch {
        app.tell("Add caption: no text style for it. ");
        return;
    };
    // A style just made is not set up until the next frame: the face's
    // pitch at the Label style's 3 mm caps meanwhile.
    const pitch = app.styleLinePitch(style) orelse app.styleLinePitch(null) orelse {
        app.tell("Add caption: no text style for it. ");
        return;
    };
    const cap = app.actM(key, .addCaption, .{ view, p, style, pitch, 30 }) catch |err| {
        app.tell(if (err == error.NotOnACurve) "A caption goes on a side, a circle or an arc, or a point on one. " else "The caption could not be added. ");
        return;
    };
    // Its text in the caption's style, with no paragraph style, so the
    // track's alignment (toward the leader) holds.
    if (doc.state.model.trackFlow(cap.parent, cap.region)) |fl| {
        const tid = style_props.defaultTemplate() catch null;
        if (tid) |t| _ = doc.hist.join(&doc.state.model, .setFlowStyle, .{ fl.id, style, @as(?layout.model.ParaId, null), @as(?layout.model.Leading, null), t }) catch {};
    }
    leaveSketch();
    doc.state.context = .{ .region = .{ .parent = cap.parent, .region = cap.region } };
    doc.track_cursor = .{ .parent = cap.parent, .region = cap.region, .index = 0 };
}

/// The selected curves and pieces of curves, as chosen pieces (a curve
/// whole), for ink and fills.
pub fn skFound(buf: []skl.pieces.Found) []skl.pieces.Found {
    var n: usize = 0;
    for (doc.sk_sel.items) |p| {
        const f: skl.pieces.Found = switch (p) {
            .curve => |g| .{ .geom = g },
            .piece => |f| f,
            else => continue,
        };
        if (n < buf.len) {
            buf[n] = f;
            n += 1;
        }
    }
    return buf[0..n];
}

/// Ink (I): the selected curves and pieces of curves drawn in the current
/// stroke style, the sketch's drawing; when every one is inked in it
/// already, the ink comes off. A piece ending where curves cross gets a
/// point there, held on both.
pub fn skInk() void {
    const r = doc.sketch_edit orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = skFound(&buf);
    if (fs.len == 0) {
        app.tell("Ink: select lines or arcs, or pieces of them (Shift+click), first. ");
        return;
    }
    var all = true;
    for (fs) |f| if (!doc.state.model.pieceInked(r.sketch, f)) {
        all = false;
    };
    const key = app.mergeKey(.{ "ink", r.sketch, doc.state.model.revision });
    _ = app.actM(key, .inkPiecesDraft, .{ r.sketch, fs, !all }) catch {};
    app.tell(if (all) "Ink taken off. " else "Inked in the current stroke style. ");
}

/// Whether every one of `fs` is stroked in the sketch's drawing.
pub fn skAllStroked(fs: []const skl.pieces.Found) bool {
    const r = doc.sketch_edit orelse return false;
    for (fs) |f| if (!doc.state.model.pieceInked(r.sketch, f)) return false;
    return true;
}

/// Stroke (K; the owner, 2026-12-01: one key for the selection and the
/// tool, as Fill): curves or pieces chosen, they are stroked in the
/// current stroke style (or, all stroked already, their stroke taken
/// off); none, the stroke tool on (or off, pressed again).
pub fn skStroke() void {
    var buf: [256]skl.pieces.Found = undefined;
    if (skFound(&buf).len > 0) return skInk();
    skToggleInkTool(.stroke);
}

/// The ink tools (the owner, 2026-11-28: inking by tool modes), one at a
/// time. The stroke tool (no key yet): the piece of a curve under the pointer is
/// shown, and Ctrl+click strokes it in the current stroke style or takes
/// that stroke off. The fill tool (B): the area under the pointer (the
/// smallest closed path round it) is shown, and Ctrl+click fills it in
/// the current fill style or takes that fill off. Plain clicks select as
/// ever; a geometry tool, S or Escape leaves either.
const SkInkTool = enum { none, stroke, fill };

pub var sk_ink_tool: SkInkTool = .none;

pub fn skToggleInkTool(t: SkInkTool) void {
    const was = sk_ink_tool == t and sk_tool == .none;
    sk_ink_tool = if (was) .none else t;
    sk_area_level = 0;
    if (sk_ink_tool == .none) return app.tell(if (t == .stroke) "Stroke tool off. " else "Fill tool off. ");
    sk_tool = .none;
    doc.sk_nclicks = 0;
    app.tell(if (t == .stroke) "Stroke tool: click a piece of a line or arc to stroke it in the current stroke style, again to take it off. " else "Fill tool: click inside an area to fill it (again to take it off); Tab for a larger area round the pointer; Ctrl+click adds more to the last fill. ");
}

/// The areas a fill or a tessellation may take (the owner, 2026-11-28):
/// at the pointer, the face it is in, then each closed path round it
/// (`skl.pieces.areasAround`, smallest first). Tab and Shift+Tab step
/// through them; the level reached stays for the clicks after, until
/// Escape (back to the face) or the tool is left.
pub var sk_area_level: u32 = 0;

/// The fill or tessellation the last click made, which a Ctrl+click adds
/// to (or takes from): the fill's index in the drawing, the
/// tessellation's geometry.
var sk_area_fill: ?usize = null;

pub var sk_area_tess: ?u32 = null;

/// Whether a tool that takes areas is on: the fill tool, or Tessellate.
pub fn skAreaTool() bool {
    return (sk_ink_tool == .fill and sk_tool == .none) or sk_tool == .tessellate;
}

/// The areas round `q`, from the frame's arena.
pub fn skAreas(s: *const skl.Sketch, q: geom.Point) []skl.pieces.Area {
    // The fill tool's: to the nearest path of drawn geometry, construction
    // ignored (the owner, 2026-12-01); a tessellation's, every curve.
    const ar = dvui.currentWindow().arena();
    if (sk_tool != .tessellate) return skl.pieces.inkAreasAround(s, ar, q) catch &.{};
    return skl.pieces.areasAround(s, ar, q) catch &.{};
}

/// The area round `q` at the level chosen (the largest when there are
/// fewer).
pub fn skAreaAt(s: *const skl.Sketch, q: geom.Point) ?skl.pieces.Area {
    const all = skAreas(s, q);
    if (all.len == 0) return null;
    return all[@min(sk_area_level, all.len - 1)];
}

/// Tab (or Shift+Tab, `back`) with an area tool: the next area out (or
/// in) round the pointer.
pub fn skAreaStep(back: bool) void {
    const it = skItem() orelse return;
    const q = sk_pointer orelse return;
    const all = skAreas(it.sketch, q);
    if (all.len == 0) return app.tell("No closed path round the pointer. ");
    const now = @min(sk_area_level, @as(u32, @intCast(all.len - 1)));
    sk_area_level = if (back) now -| 1 else @min(now + 1, @as(u32, @intCast(all.len - 1)));
    app.tell(skAreaNote(all, sk_area_level));
}

/// What area level `k` of `all` is, for the status line.
fn skAreaNote(all: []const skl.pieces.Area, k: u32) []const u8 {
    const a = all[@min(k, all.len - 1)];
    return std.fmt.bufPrint(&app.status_buf, "{s} ({d} of {d}): Tab a larger one, Shift+Tab a smaller; click to {s}, Ctrl+click to add it to the last. ", .{
        if (a.kind == .face) "The face here" else "The path round it",
        @min(k, all.len - 1) + 1,
        all.len,
        if (sk_tool == .tessellate) "tessellate it" else "fill it",
    }) catch "";
}

/// A click with the fill tool at `q`: the area round it (at the level
/// chosen) filled in the current fill style, or, filled already, that
/// fill taken off. With Ctrl (`add`), the area goes into the fill the
/// last click made, or comes out of it where it is in it already
/// (even-odd: a face beside it joins it, a path inside it makes a hole).
pub fn skFillAt(s: *const skl.Sketch, q: geom.Point, add: bool) void {
    const r = doc.sketch_edit orelse return;
    // Inside a tessellation's cell (the face level): that cell filled, or
    // its fill taken off; it stays that cell however the pattern changes.
    if (!add and sk_area_level == 0) if (skCellAt(s, q)) |cell| {
        const fi = doc.state.model.sketchFigure(doc.state.model.sketches.items[r.sketch].id);
        const was = if (fi) |f| for (skMarks(f).fills) |fl| {
            if (fl.cell) |c| if (std.meta.eql(c, cell)) break true;
        } else false else false;
        app.act(.setCellFill, .{ r.sketch, cell, !was, true }) catch {
            app.tell("The cell could not be filled. ");
            return;
        };
        app.tell(if (was) "Cell's fill taken off. " else "Cell filled in the current fill style. ");
        return;
    };
    const area = skAreaAt(s, q) orelse {
        app.tell("Fill: no closed path round that place. ");
        return;
    };
    if (add) if (sk_area_fill) |k| {
        app.act(.fillXorDraft, .{ r.sketch, k, area.found }) catch |err| {
            app.tell(if (err == error.NotEnclosed) "Fill: joined so, its path would not close. " else "The fill could not be changed. ");
            return;
        };
        // Taken off whole: nothing left to add to.
        if (doc.state.model.sketchFigure(doc.state.model.sketches.items[r.sketch].id)) |fi| {
            if (k >= skMarks(fi).fills.len) sk_area_fill = null;
        }
        app.tell("Fill changed: the area joined to it, or taken out of it. ");
        return;
    };
    const was = doc.state.model.piecesFill(r.sketch, area.found);
    const on = was == null;
    // A path takes in what is inside it; a face leaves its islands out.
    const enclosed = area.kind == .path or fill_enclosed;
    app.act(.fillPiecesDraft, .{ r.sketch, area.found, enclosed, on }) catch |err| {
        app.tell(if (err == error.NotEnclosed) "Fill: that area's path does not close. " else "The fill could not be made. ");
        return;
    };
    sk_area_fill = if (on) doc.state.model.piecesFill(r.sketch, area.found) else null;
    app.tell(if (on) "Filled in the current fill style; Ctrl+click adds more to it. " else "Fill taken off. ");
}

/// The tessellation cell of sketch `s` round `q`, if any (the last
/// tessellation drawn wins).
pub fn skCellAt(s: *const skl.Sketch, q: geom.Point) ?layout.figure.Fill.Cell {
    const a = dvui.currentWindow().arena();
    var gi = s.geometry.items.len;
    while (gi > 0) {
        gi -= 1;
        const g = s.geometry.items[gi];
        if (g.removed) continue;
        const t = switch (g.kind) {
            .tessellation => |x| x,
            else => continue,
        };
        if (t.grid) continue;
        const c = (skl.tessellation.cellAround(s, a, t, q) catch null) orelse continue;
        return .{ .geom = @intCast(gi), .i = c.i, .j = c.j, .k = c.k };
    }
    return null;
}

/// Ctrl+click with the stroke tool: the piece under the pointer stroked
/// in the current stroke style, or that stroke taken off.
pub fn skStrokeAt(s: *const skl.Sketch) void {
    const r = doc.sketch_edit orelse return;
    const h = sketch_draw.skCurveHit() orelse {
        app.tell("Stroke: no line or arc there. ");
        return;
    };
    const f = skl.pieces.pieceAt(s, dvui.currentWindow().arena(), h.g, h.at) catch |err| {
        app.tell(if (err == error.Unbounded) "That part of the line has no end: it needs a crossing or a point on it each side. " else "Not a piece of a curve. ");
        return;
    };
    const on = !doc.state.model.pieceInked(r.sketch, f);
    _ = app.act(.inkPiecesDraft, .{ r.sketch, &[_]skl.pieces.Found{f}, on }) catch {
        app.tell("That piece could not be stroked. ");
        return;
    };
    app.tell(if (on) "Stroked in the current stroke style. " else "Stroke taken off. ");
}

/// Ink in sketch-mode Properties: inking the selection, and the stroke
/// style it takes (chosen, its width, a new one).
pub fn sketchInkProperties() void {
    const saved_group = app.pushGroup("ink");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Ink"}, 8195);
    var buf: [256]skl.GeomId = undefined;
    _ = &buf;
    const m = &doc.state.model;
    if (m.stroke_styles.items.len > 0) {
        const ar = dvui.currentWindow().arena();
        const names = ar.alloc([]const u8, m.stroke_styles.items.len) catch return;
        for (m.stroke_styles.items, 0..) |st, i| names[i] = st.name;
        const cur = m.currentStroke().?;
        var choice: usize = m.strokeStyleIndex(cur) orelse 0;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8196 });
            defer row.deinit();
            app.propName("Stroke style");
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8196 })) app.actV(.setCurrentStroke, .{m.stroke_styles.items[choice].id});
        }
        const st = m.stroke_styles.items[choice];
        if (canvas_grids.numberProp("Width, mm", st.stroke.width, 0.01, 100, 8197)) |w| {
            var next = st.stroke;
            next.width = w;
            _ = app.actM(app.mergeKey(.{ "stroke-width", st.id }), .setStrokeStyle, .{ st.id, st.name, next }) catch {};
        }
        if (style_props.namedColourEntry("Color", st.stroke.color, st.colour, 8200)) |cp| switch (cp) {
            .value => |c| {
                var next = st.stroke;
                next.color = c;
                app.actV(.setStrokeStyle, .{ st.id, st.name, next });
            },
            .name => |nm| _ = app.act(.setStrokeColourByName, .{ st.id, nm }) catch app.tell(i18n.allocPrint(dvui.currentWindow().arena(), "No color is named \u{201c}{s}\u{201d}: try a CSS name (steelblue, gold) or #rrggbb. ", .{nm}) catch "No color of that name. "),
        };
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8201 });
            defer row.deinit();
            app.propName("Cap");
            const caps = [_][]const u8{ "Butt", "Round", "Square" };
            var cap: usize = @backingInt(st.stroke.cap);
            if (app.tdropdown(@src(), &caps, .{ .choice = &cap }, .{}, .{ .expand = .horizontal, .id_extra = 8201 })) {
                var next = st.stroke;
                next.cap = @fromBackingInt(@intCast(cap));
                // A preset's dashes stay that preset (its lengths for the
                // new caps, which reach past a dash's ends or don't).
                if (dashPreset(st.stroke)) |d| if (d > 0) {
                    const want = if (next.cap != .butt) dash_presets[d].capped else dash_presets[d].butt;
                    const dash = dvui.currentWindow().arena().alloc(f64, want.len) catch return;
                    for (want, dash) |x, *o| o.* = x * next.width;
                    next.dash = dash;
                };
                app.actV(.setStrokeStyle, .{ st.id, st.name, next });
            }
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8202 });
            defer row.deinit();
            app.propName("Join");
            const joins = [_][]const u8{ "Miter", "Round", "Bevel" };
            var join: usize = @backingInt(st.stroke.join);
            if (app.tdropdown(@src(), &joins, .{ .choice = &join }, .{}, .{ .expand = .horizontal, .id_extra = 8202 })) {
                var next = st.stroke;
                next.join = @fromBackingInt(@intCast(join));
                app.actV(.setStrokeStyle, .{ st.id, st.name, next });
            }
        }
        strokeDashProps(st);
    } else app.propText("Pen", "{s}", .{"0.3 mm black, made with the first ink"}, 8196);
    app.keyButton(@src(), "new-stroke-style", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// The dash presets, as multiples of the pen's width (on, off, …), for
/// round or square caps (which reach half a width past each dash's ends)
/// and for butt caps.
const dash_presets = [_]struct { name: []const u8, capped: []const f64, butt: []const f64 }{
    .{ .name = "Solid", .capped = &.{}, .butt = &.{} },
    .{ .name = "Dashed", .capped = &.{ 3, 3 }, .butt = &.{ 4, 2 } },
    .{ .name = "Dotted", .capped = &.{ 0, 2.5 }, .butt = &.{ 1, 1.5 } },
    .{ .name = "Dash-dot", .capped = &.{ 4, 2.5, 0, 2.5 }, .butt = &.{ 5, 1.5, 1, 1.5 } },
};

/// Which of `dash_presets` a stroke's dashes are, for its width and caps.
fn dashPreset(stroke: layout.figure.Stroke) ?usize {
    const capped = stroke.cap != .butt;
    for (dash_presets, 0..) |d, i| {
        const want = if (capped) d.capped else d.butt;
        if (want.len != stroke.dash.len) continue;
        var same = true;
        for (want, stroke.dash) |x, y| if (@abs(x * stroke.width - y) > 1e-6) {
            same = false;
        };
        if (same) return i;
    }
    return null;
}

/// A stroke style's dashes: a preset (scaled to its width), or the
/// pattern typed in mm ("2 1"; "solid" for none).
fn strokeDashProps(st: layout.model.StrokeStyle) void {
    const ar = dvui.currentWindow().arena();
    const w = st.stroke.width;
    const capped = st.stroke.cap != .butt;
    var names: [dash_presets.len + 1][]const u8 = undefined;
    for (dash_presets, 0..) |d, i| names[i] = d.name;
    names[dash_presets.len] = "Custom";
    var choice: usize = dashPreset(st.stroke) orelse dash_presets.len;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8198 });
        defer row.deinit();
        app.propName("Dashes");
        const shown = if (choice == dash_presets.len) names[0..] else names[0..dash_presets.len];
        if (app.tdropdown(@src(), shown, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8198 })) if (choice < dash_presets.len) {
            const want = if (capped) dash_presets[choice].capped else dash_presets[choice].butt;
            const dash = ar.alloc(f64, want.len) catch return;
            for (want, dash) |x, *o| o.* = x * w;
            var next = st.stroke;
            next.dash = dash;
            app.actV(.setStrokeStyle, .{ st.id, st.name, next });
        };
    }
    var text: std.ArrayList(u8) = .empty;
    if (st.stroke.dash.len == 0) text.appendSlice(ar, "solid") catch {};
    for (st.stroke.dash, 0..) |d, i| text.print(ar, "{s}{d}", .{ if (i > 0) " " else "", @round(d * 1000) / 1000 }) catch {};
    if (app.textProp("Dash pattern, mm", text.items, 8199)) |v| {
        var dash: std.ArrayList(f64) = .empty;
        var it = std.mem.tokenizeAny(u8, v, " ,");
        while (it.next()) |tok| {
            if (std.ascii.eqlIgnoreCase(tok, "solid")) continue;
            const x = std.fmt.parseFloat(f64, tok) catch {
                app.tell("Dashes: lengths in mm, on and off in turn (2 1), or solid. ");
                return;
            };
            dash.append(ar, x) catch return;
        }
        var next = st.stroke;
        next.dash = dash.items;
        app.actV(.setStrokeStyle, .{ st.id, st.name, next });
    }
}

/// A new stroke style, like the current one (or a fine black pen), made
/// current.
pub fn newStrokeStyle() void {
    const m = &doc.state.model;
    var stroke: layout.figure.Stroke = .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = 0.3, .cap = .round, .join = .round };
    if (m.currentStroke()) |id| stroke = m.stroke_styles.items[m.strokeStyleIndex(id).?].stroke;
    var buf: [32]u8 = undefined;
    const name = std.fmt.bufPrint(&buf, "Pen {d}", .{m.stroke_styles.items.len + 1}) catch "Pen";
    const key = app.mergeKey(.{ "new-stroke", m.revision });
    const id = app.actM(key, .addStrokeStyle, .{ name, stroke }) catch return;
    _ = app.actM(key, .setCurrentStroke, .{id}) catch {};
}

/// Whether Fill (F) fills the closed paths inside the boundary too
/// (otherwise they are left out, holes).
var fill_enclosed = false;

/// The drawing's fill in the sketch being edited whose boundary is
/// exactly the chosen pieces `fs` (any order), if any.
pub fn skFillOf(fs: []const skl.pieces.Found) ?usize {
    const r = doc.sketch_edit orelse return null;
    return doc.state.model.piecesFill(r.sketch, fs);
}

/// Fill (F): the area the selected curves close filled in the current
/// fill style (its enclosed paths filled or left out as Properties says);
/// a boundary filled already has its fill taken off.
pub fn skFill() void {
    const r = doc.sketch_edit orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = skFound(&buf);
    // No closed path chosen: the choice let go, and the fill tool on (or
    // off, pressed again), a click filling the area round it.
    if (!skSelEncloses(fs)) {
        doc.sk_sel.clearRetainingCapacity();
        if (sk_ink_tool == .fill and sk_tool == .none) return skToggleInkTool(.fill);
        if (sk_ink_tool != .fill or sk_tool != .none) skToggleInkTool(.fill);
        return;
    }
    const on = skFillOf(fs) == null;
    app.act(.fillPiecesDraft, .{ r.sketch, fs, fill_enclosed, on }) catch |err| {
        app.tell(if (err == error.NotEnclosed) "Fill: the selection must close a path (end to end, round to its start). " else "The fill could not be made. ");
        return;
    };
    app.tell(if (on) "Filled in the current fill style. " else "Fill taken off. ");
}

/// Whether the chosen pieces `fs` close a path, end to end (Fill toggles
/// its fill then; otherwise Fill is the fill tool).
pub fn skSelEncloses(fs: []const skl.pieces.Found) bool {
    const it = skItem() orelse return false;
    return skl.pieces.encloses(it.sketch, dvui.currentWindow().arena(), fs) catch false;
}

/// Fill in sketch-mode Properties: filling the selection, the fill style
/// it takes (chosen, its pattern, angle, spacing, line width, what it
/// means), whether enclosed paths are filled, a new style.
pub fn sketchFillProperties() void {
    const saved_group = app.pushGroup("fill");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Fill"}, 8180);
    var buf: [256]skl.pieces.Found = undefined;
    const gs = skFound(&buf);
    // The selection's own fill's setting, when it has one; else the one
    // new fills take.
    const own: ?usize = if (gs.len > 0) skFillOf(gs) else null;
    if (own) |k| {
        const r = doc.sketch_edit.?;
        const fi = doc.state.model.sketchFigure(doc.state.model.sketches.items[r.sketch].id).?;
        var on = skMarks(fi).fills[k].enclosed;
        if (app.tcheckbox(@src(), &on, "Fill enclosed paths", .{ .id_extra = 8181 })) {
            fill_enclosed = on;
            app.actV(.fillPiecesDraft, .{ r.sketch, gs, on, true });
        }
    } else _ = app.tcheckbox(@src(), &fill_enclosed, "Fill enclosed paths", .{ .id_extra = 8181 });
    const m = &doc.state.model;
    if (m.fill_styles.items.len == 0) {
        app.propText("Style", "{s}", .{"Hatch 45°, made with the first fill"}, 8182);
    } else {
        const ar = dvui.currentWindow().arena();
        const names = ar.alloc([]const u8, m.fill_styles.items.len) catch return;
        for (m.fill_styles.items, 0..) |st, i| names[i] = st.name;
        var choice: usize = m.fillStyleIndex(m.currentFill().?) orelse 0;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8182 });
            defer row.deinit();
            app.propName("Fill style");
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8182 })) app.actV(.setCurrentFill, .{m.fill_styles.items[choice].id});
        }
        const st = m.fill_styles.items[choice];
        var next = st;
        var changed = false;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8183 });
            defer row.deinit();
            app.propName("Pattern");
            const kinds = [_][]const u8{ "Solid", "Hatch", "Image" };
            var k: usize = @backingInt(std.meta.activeTag(st.pattern));
            if (app.tdropdown(@src(), &kinds, .{ .choice = &k }, .{}, .{ .expand = .horizontal, .id_extra = 8183 })) {
                if (k == 2) {
                    // The document's first image, or one asked for.
                    if (m.image_files.items.len == 0) {
                        if (app.pickImageFile()) |ii| {
                            next.pattern = .{ .image = .{ .image = m.image_files.items[ii].id } };
                            changed = true;
                        }
                    } else {
                        next.pattern = .{ .image = .{ .image = m.image_files.items[0].id } };
                        changed = true;
                    }
                } else {
                    next.pattern = if (k == 0) .solid else .{ .hatch = .{} };
                    changed = true;
                }
            }
        }
        if (style_props.namedColourEntry("Color", st.color, st.colour, 8188)) |cp| switch (cp) {
            .value => |c| {
                next.color = c;
                changed = true;
            },
            .name => |nm| _ = app.act(.setFillColourByName, .{ st.id, nm }) catch app.tell(i18n.allocPrint(dvui.currentWindow().arena(), "No color is named \u{201c}{s}\u{201d}: try a CSS name (steelblue, gold) or #rrggbb. ", .{nm}) catch "No color of that name. "),
        };
        switch (st.pattern) {
            .solid => {},
            .hatch => |h| {
                var nh = h;
                if (canvas_grids.numberProp("Angle, °", h.angle, -360, 360, 8184)) |v| {
                    nh.angle = v;
                    changed = true;
                }
                if (canvas_grids.numberProp("Spacing, mm", h.spacing, 0.05, 100, 8185)) |v| {
                    nh.spacing = v;
                    changed = true;
                }
                if (canvas_grids.numberProp("Line width, mm", h.width, 0.01, 100, 8186)) |v| {
                    nh.width = v;
                    changed = true;
                }
                if (changed and std.meta.activeTag(next.pattern) == .hatch) next.pattern = .{ .hatch = nh };
            },
            .image => |im| {
                var ni = im;
                const inames = ar.alloc([]const u8, m.image_files.items.len) catch return;
                for (m.image_files.items, 0..) |f, i| inames[i] = f.name;
                var ic: usize = m.imageFileIndex(im.image) orelse 0;
                {
                    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8190 });
                    defer row.deinit();
                    app.propName("Image");
                    if (inames.len > 0 and app.tdropdown(@src(), inames, .{ .choice = &ic }, .{}, .{ .expand = .horizontal, .id_extra = 8190 })) {
                        ni.image = m.image_files.items[ic].id;
                        changed = true;
                    }
                }
                if (canvas_grids.numberProp("Bleed, mm", im.bleed, 0, 50, 8191)) |v| {
                    ni.bleed = v;
                    changed = true;
                }
                if (canvas_grids.numberProp("Scale", im.scale, 0.05, 50, 8192)) |v| {
                    ni.scale = v;
                    changed = true;
                }
                if (canvas_grids.numberProp("Turn, °", im.turn, -360, 360, 8193)) |v| {
                    ni.turn = v;
                    changed = true;
                }
                if (changed and std.meta.activeTag(next.pattern) == .image) next.pattern = .{ .image = ni };
                app.keyButton(@src(), "import-image", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
            },
        }
        // On a piece, its colour from a prototype's colour slot.
        {
            var slots: std.ArrayList([]const u8) = .empty;
            slots.append(ar, "its own") catch return;
            for (m.prototypes.items) |pr| for (pr.colours) |sl| {
                const dup = for (slots.items) |x| {
                    if (std.mem.eql(u8, x, sl.name)) break true;
                } else false;
                if (!dup) slots.append(ar, sl.name) catch return;
            };
            if (st.slot.len > 0) {
                const there = for (slots.items) |x| {
                    if (std.mem.eql(u8, x, st.slot)) break true;
                } else false;
                if (!there) slots.append(ar, st.slot) catch return;
            }
            var from_slot: usize = 0;
            for (slots.items, 0..) |x, i| if (i > 0 and std.mem.eql(u8, x, st.slot)) {
                from_slot = i;
            };
            if (slots.items.len > 1) {
                const was = from_slot;
                var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8194 });
                defer row.deinit();
                app.propName(app.asElement("fill.colour-from"));
                if (app.tdropdown(@src(), slots.items, .{ .choice = &from_slot }, .{}, .{ .expand = .horizontal, .id_extra = 8194 })) if (from_slot != was) {
                    next.slot = if (from_slot == 0) "" else slots.items[from_slot];
                    changed = true;
                };
            }
        }
        // A cutout's holes on a board: plated with a copper ring, or not.
        if (st.cutout) {
            const Mf = layout.model.manufacture;
            const shown = [_][]const u8{ "not plated", "plated (copper ring)" };
            var fc: usize = if (std.mem.eql(u8, st.finish, Mf.pcb_plated)) 1 else 0;
            const was = fc;
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8196 });
            defer row.deinit();
            app.propName(app.asElement("fill.holes-on-a-board"));
            if (app.tdropdown(@src(), &shown, .{ .choice = &fc }, .{}, .{ .expand = .horizontal, .id_extra = 8196 })) if (fc != was) {
                next.finish = if (fc == 1) Mf.pcb_plated else "";
                changed = true;
            };
        }
        // What a board makes where it fills (a PCB's mask-free areas).
        if (!st.cutout) {
            const Mf = layout.model.manufacture;
            const finishes = [_][]const u8{ "", Mf.pcb_silkscreen, Mf.pcb_exposed_copper, Mf.pcb_bare_board, Mf.pcb_copper_under_mask };
            const shown = [_][]const u8{ "as its layer says", "silkscreen", "exposed copper (no mask)", "bare board (no mask)", "copper under mask" };
            var fc: usize = 0;
            for (finishes, 0..) |f, i| if (std.mem.eql(u8, f, st.finish)) {
                fc = i;
            };
            const was = fc;
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8195 });
            defer row.deinit();
            app.propName(app.asElement("fill.on-a-board"));
            if (app.tdropdown(@src(), &shown, .{ .choice = &fc }, .{}, .{ .expand = .horizontal, .id_extra = 8195 })) if (fc != was) {
                next.finish = finishes[fc];
                changed = true;
            };
        }
        var cut = st.cutout;
        if (app.tcheckbox(@src(), &cut, "Means a cutout", .{ .id_extra = 8187 })) {
            next.cutout = cut;
            changed = true;
        }
        if (changed) _ = app.actM(app.mergeKey(.{ "fill-style", st.id }), .setFillStyle, .{ st.id, next }) catch {
            app.tell("A hatch's lines must be narrower than their spacing. ");
        };
    }
    app.keyButton(@src(), "new-fill-style", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// A new fill style, like the current one (or a 45° hatch), made current.
pub fn newFillStyle() void {
    const m = &doc.state.model;
    var st: layout.model.FillStyle = .{ .name = "", .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .{ .hatch = .{} }, .cutout = true };
    if (m.currentFill()) |id| st = m.fill_styles.items[m.fillStyleIndex(id).?];
    var buf: [32]u8 = undefined;
    st.name = std.fmt.bufPrint(&buf, "Fill {d}", .{m.fill_styles.items.len + 1}) catch "Fill";
    const key = app.mergeKey(.{ "new-fill", m.revision });
    const id = app.actM(key, .addFillStyle, .{st}) catch return;
    _ = app.actM(key, .setCurrentFill, .{id}) catch {};
}

/// Finish (accept and leave): the sketch's changes accepted and its
/// editing left; edited in its own space, that space's tab closes too
/// (at the next frame's start) and the next tab comes up.
pub fn finishSketch() void {
    const home: ?usize = if (doc.sketch_edit) |r| (if (doc.state.model.isHome(r.space)) r.space else null) else null;
    leaveSketch();
    if (home) |h| doc.close_home = h;
}

/// Removes sketch `id` with its own space and drawings: its editing left
/// and its space's tabs closed first.
pub fn deleteSketchNow(id: layout.model.ObjectId) void {
    if (doc.sketch_edit) |r| if (r.sketch < doc.state.model.sketches.items.len and doc.state.model.sketches.items[r.sketch].id == id) leaveSketch();
    if (doc.state.model.homeOf(id)) |h| closeSpaceViewports(h);
    const index = doc.state.model.sketchIndex(id) orelse return;
    if (app.act(.removeSketch, .{index})) {
        doc.state.context = .sketches;
        app.tell("The sketch is deleted, with its own space and its drawings. ");
    } else |err| app.tell(if (err == error.SketchInUse) "A panel is made from this sketch: release it first. " else "The sketch was not deleted. ");
}

/// Closes every tab showing space `space`; a last tab shows the canvas.
pub fn closeSpaceViewports(space: usize) void {
    for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (!doc.partView(j) or app.vl.views[j].kind != .canvas or app.viewSpace(j) != space) continue;
        app.closeView(j);
        if (app.vl.open[j] and app.viewSpace(j) == space) {
            // The only view: it shows the canvas instead.
            const to = doc.state.model.canvasIndex() orelse 0;
            if (j == doc.canvas_owner) doc.shown_space = to else app.view_slots[j].space = to;
            if (j == doc.canvas_owner) doc.state.view = app.originView();
        }
    }
    // The context follows the view now active, not the sketch left.
    if (app.vl.views[app.vl.active].kind == .canvas) doc.state.context = .{ .space = app.viewSpace(app.vl.active) };
}

pub fn leaveSketch() void {
    if (doc.sketch_edit) |r| skAccept(r.sketch);
    doc.sketch_edit = null;
    sk_summary = false;
    doc.sk_dim = null;
    doc.sk_lock = null;
    doc.sk_drag = null;
    sk_pull = null;
    sk_path_drag = null;
    sk_seg_drag = null;
    doc.sk_dim_drag = null;
    doc.sk_box = null;
    doc.sk_sel.clearRetainingCapacity();
    doc.state.status = "";
}

/// Accepts sketch `index`'s draft, if one is pending: its uses follow it.
pub fn skAccept(index: usize) void {
    if (index >= doc.state.model.sketches.items.len or doc.state.model.sketches.items[index].accepted == null) return;
    _ = app.act(.acceptSketch, .{index}) catch {
        app.tell("The sketch's changes were not accepted. ");
        return;
    };
    app.tell("The sketch's changes are accepted: what uses it follows them. ");
}

/// Whether the sketch being edited has changes not yet accepted.
pub fn skPending() bool {
    const r = doc.sketch_edit orelse return false;
    return r.sketch < doc.state.model.sketches.items.len and doc.state.model.sketches.items[r.sketch].accepted != null;
}

/// A new sketch in a space of its own, shown in a tab of the active
/// window and edited there.
/// File, New drawing: a sketch in its own space, in the document open (a
/// canvas in the last units first, when there is none). Started at the
/// next frame's start, not in the middle of drawing a menu or the canvas.
pub fn newDrawing() void {
    if (app.canvas_prompt) {
        if (!app.project_open and !builtin.is_test and !app.createProject("Untitled project")) return;
        app.newPart(app.last_units);
        app.keepPartInProject(null);
    }
    new_drawing = true;
    dvui.refresh(null, @src(), null);
}

pub var new_drawing = false;

pub fn newSketchInOwnSpace() void {
    var buf: [32]u8 = undefined;
    const name = doc.state.model.freshName(&buf, .sketches, "Sketch");
    const idx = app.act(.addSketchSpace, .{name}) catch {
        app.tell("The sketch was not started. ");
        return;
    };
    doc.state.model.sketches.items[idx].default_name = true;
    const home = doc.state.model.homeOf(doc.state.model.sketches.items[idx].id) orelse return;
    openHome(home);
}

// Part Design on the canvas (the owner, 2026-12-03: "Bottom outline.
// Extrude. Apply sketch at extruded face. Pocket to apply recesses/holes",
// as FreeCAD's Part Design workbench) ----------------------------------------
//
// All of it is the panel's stack of layers (`model.Fab`), read by the
// canvas in depth and by every plan alike: E pads the panel's outline
// (its holes through), N with it chosen starts a sketch on its top face
// (its edges there as construction to draw against), and D pockets that
// sketch's closed profiles down from the face (Shift+D: through all); E
// with such a sketch pads it up from the face instead.

/// The stock a pad is made of until a plan says otherwise.
const pad_colour = layout.fab.stock_colour;

/// The sketch a pad or pocket is made from: the one chosen or being
/// edited, if it is on a face; else the newest sketch on a face of the
/// chosen panel (or of any) that no layer takes yet.
fn faceSketch() ?usize {
    const m = &doc.state.model;
    const own: ?usize = if (doc.sketch_edit) |r| r.sketch else switch (doc.state.context) {
        .sketch_def => |si| si,
        else => null,
    };
    if (own) |si| if (si < m.sketches.items.len and m.sketches.items[si].support.panel != .none) return si;
    const want: ObjectId = if (app.contextPanel()) |pi| m.panels.items[pi].id else .none;
    var k = m.sketches.items.len;
    while (k > 0) {
        k -= 1;
        const sk = m.sketches.items[k];
        if (sk.support.panel == .none) continue;
        if (want != .none and sk.support.panel != want) continue;
        const pi = m.panelIndex(sk.support.panel) orelse continue;
        const used = for (m.panels.items[pi].fab.layers) |l| {
            if (l.source == .sketch and l.source.sketch == sk.id) break true;
        } else false;
        if (!used) return k;
    }
    return null;
}

/// The topmost face of panel `pi`'s solid: the top of the layer adding
/// highest, else of its base.
fn topFace(pi: usize) layout.model.FabFace {
    const fab = doc.state.model.panels.items[pi].fab;
    var best: layout.model.FabFace = .{};
    var z = fab.thickness;
    for (fab.layers, 0..) |l, li| {
        if (l.op == .subtract or l.depth == null) continue;
        const f: layout.model.FabFace = .{ .layer = @intCast(li) };
        const t = layout.fab.faceZ(fab, f);
        if (t > z + 1e-9) {
            z = t;
            best = f;
        }
    }
    return best;
}

/// The layers given to `pi` as they are, `add` appended.
fn addFabLayer(pi: usize, add: layout.model.FabLayer, key: []const u8) bool {
    const ar = dvui.currentWindow().arena();
    const fab = doc.state.model.panels.items[pi].fab;
    var n = fab;
    const layers = ar.alloc(layout.model.FabLayer, fab.layers.len + 1) catch return false;
    @memcpy(layers[0..fab.layers.len], fab.layers);
    layers[fab.layers.len] = add;
    n.layers = layers;
    _ = key;
    app.act(.setPanelFab, .{ pi, n }) catch {
        app.tell("The panel's layers were not changed. ");
        return false;
    };
    return true;
}

/// The active canvas view shown in depth (after a pad or pocket: what it
/// made is seen at once).
fn showDepth() void {
    if (app.activeKind() != .canvas or app.vl.views[app.vl.active].solid) return;
    _ = otherViewport(false);
    dvui.refresh(null, @src(), null);
}

/// 3: the active view's other viewport onto what it shows (a canvas's
/// space, a plan): a 3D view from a 2D one, a 2D view from a 3D one. One
/// already open is brought forward; else a new one opens beside, side by
/// side. `focus`: it becomes the active view (else the active view stays,
/// the other shown beside it).
pub fn otherViewport(focus: bool) bool {
    const from = app.vl.active;
    const fv = app.vl.views[from];
    if (fv.kind != .canvas and fv.kind != .manufacture) return false;
    const want = !fv.solid;
    const space = app.viewSpace(from);
    for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (!doc.partView(j) or app.vl.views[j].kind != fv.kind or app.vl.views[j].solid != want) continue;
        if (if (fv.kind == .canvas) app.viewSpace(j) != space else app.vl.views[j].target != fv.target) continue;
        // Its window shows it (another tab there gives way).
        if (app.vl.leafOf(j)) |leaf| {
            const n = &app.vl.nodes[leaf];
            n.current = @intCast(std.mem.indexOfScalar(u8, n.tabList(), j) orelse n.current);
        }
        if (focus) app.activateView(j);
        return true;
    }
    var view: docviews.View = .{ .kind = fv.kind, .target = if (fv.kind == .canvas) app.spaceTarget(space) else fv.target, .part = doc.curPartId(), .solid = want };
    view.page = fv.page;
    const look = doc.state.view;
    const nv = app.vl.split(from, .across, view) orelse {
        app.tell("No more viewports fit. ");
        return false;
    };
    app.vl.active = from;
    if (fv.kind == .canvas) {
        app.view_slots[nv] = .{ .view = look, .space = space };
        app.view_slots[nv].view.fit = null;
    }
    camera3d.cams[nv] = .{};
    if (focus) app.activateView(nv) else if (fv.kind == .canvas) app.takeCanvas(from);
    return true;
}

/// E: the chosen panel's outline padded (its holes cut through), or a
/// sketch on a face padded up from it.
pub fn partPad() void {
    const m = &doc.state.model;
    if (app.contextPanel() == null or doc.sketch_edit != null) if (faceSketch()) |si| return padSketch(si, false);
    const pi = app.contextPanel() orelse {
        app.tell("Pad: choose a panel (its outline is padded) or a sketch on a face. ");
        return;
    };
    const pn = m.panels.items[pi];
    if (!pn.promoted) {
        app.tell("Pad: only a panel has depth: promote the shape first (P). ");
        return;
    }
    if (pn.fab.layers.len > 0) {
        if (faceSketch()) |si| return padSketch(si, false);
        app.tell("The panel has depth already: N draws a sketch on its top face, D pockets it. ");
        return;
    }
    const ar = dvui.currentWindow().arena();
    var n = pn.fab;
    n.layers = ar.dupe(layout.model.FabLayer, &.{
        .{ .name = "Pad", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = pn.fab.thickness, .op = .{ .add = pad_colour } },
        .{ .name = "Holes", .source = .cutouts, .op = .subtract },
        // What is printed on it stays printed on its top.
        .{ .name = "Text", .source = .{ .text = "" }, .dir = .up, .depth = layout.fab.print_skin, .op = .{ .add = layout.fab.print_colour } },
        .{ .name = "Ink", .source = .{ .ink = "" }, .dir = .up, .depth = layout.fab.print_skin, .op = .{ .add = layout.fab.print_colour } },
        .{ .name = "Fills", .source = .{ .fills = "" }, .dir = .up, .depth = layout.fab.print_skin, .op = .{ .add = layout.fab.print_colour } },
    }) catch return;
    app.act(.setPanelFab, .{ pi, n }) catch {
        app.tell("The panel was not padded. ");
        return;
    };
    app.sayFmt(.info, "Padded {d} mm (its Pad layer's depth, in Properties). N: a sketch on its top face. ", .{pn.fab.thickness});
    showDepth();
}

/// The chosen panel's top face's edges filleted (`chamfer`: chamfered),
/// 1 mm (Part Design, 2026-12-07): every edge round the face, rounded as
/// OCCT makes the part's solid, in depth; pressed again, the same face's
/// rounding is replaced (a fillet by a chamfer, or the other way).
pub fn partRoundEdges(chamfer: bool) void {
    const m = &doc.state.model;
    const pi = app.contextPanel() orelse {
        app.tell(if (chamfer) "Chamfer: choose a panel: the edges round its top face are bevelled. " else "Fillet: choose a panel: the edges round its top face are rounded. ");
        return;
    };
    const pn = m.panels.items[pi];
    if (!pn.promoted) {
        app.tell("Only a panel has depth: promote the shape first (P), then pad it (E). ");
        return;
    }
    const ar = dvui.currentWindow().arena();
    var n = pn.fab;
    var list: std.ArrayList(layout.model.FabEdges) = .empty;
    const face: layout.model.FabFace = .{};
    for (pn.fab.edges) |e| if (!std.meta.eql(e.face, face)) list.append(ar, e) catch return;
    var nb: [32]u8 = undefined;
    const name = ar.dupe(u8, m.freshName(&nb, .{ .fab = pi }, if (chamfer) "Chamfer" else "Fillet")) catch return;
    list.append(ar, .{ .name = name, .face = face, .kind = if (chamfer) .chamfer else .fillet, .size = 1 }) catch return;
    n.edges = list.items;
    app.act(.setPanelFab, .{ pi, n }) catch {
        app.tell("The edges were not rounded. ");
        return;
    };
    app.tell(if (chamfer) "Chamfered the edges round its top face, 1 mm (shown in depth; Shift+E rounds them instead). " else "Filleted the edges round its top face, radius 1 mm (shown in depth; Shift+C bevels them instead). ");
    showDepth();
}

/// Sketch `si`, on a face, padded up from it (`pocket`: cut down into
/// it; `through`: through all).
fn padSketch(si: usize, pocket: bool) void {
    padOrPocket(si, pocket, false);
}

fn padOrPocket(si: usize, pocket: bool, through: bool) void {
    const m = &doc.state.model;
    const pi = m.panelIndex(m.sketches.items[si].support.panel) orelse {
        app.tell("The sketch's panel is gone. ");
        return;
    };
    // The sketch's draft accepted (whether or not its editor is open): a
    // feature reads the sketch as accepted.
    if (m.sketches.items[si].accepted != null) _ = app.act(.acceptSketch, .{si}) catch {};
    const sk = m.sketches.items[si];
    const prof = sk.usedConst().profiles(dvui.currentWindow().arena()) catch return;
    if (prof.wires.len == 0) {
        app.tell(if (pocket) "Pocket: the sketch has no closed profile (construction is left out). " else "Pad: the sketch has no closed profile (construction is left out). ");
        return;
    }
    var nb: [32]u8 = undefined;
    const ar = dvui.currentWindow().arena();
    const name = ar.dupe(u8, m.freshName(&nb, .{ .fab = pi }, if (pocket) "Pocket" else "Pad")) catch return;
    const depth: ?f64 = if (through) null else if (pocket) 1 else 2;
    const layer: layout.model.FabLayer = .{
        .name = name,
        .source = .{ .sketch = sk.id },
        .on = sk.support.face,
        .dir = if (pocket) .down else .up,
        .depth = depth,
        .op = if (pocket) .subtract else .{ .add = pad_colour },
    };
    if (!addFabLayer(pi, layer, name)) return;
    if (through) {
        app.sayFmt(.info, "{s}: {s}'s profiles cut through all. ", .{ name, sk.name });
    } else app.sayFmt(.info, "{s}: {s}'s profiles, {d} mm {s} (its depth, in the panel's Properties). ", .{ name, sk.name, depth.?, if (pocket) "deep" else "high" });
    // Back on the canvas, the panel chosen, in depth.
    if (doc.sketch_edit != null) leaveSketch();
    if (m.spaceIndex(m.panels.items[pi].space)) |sp| for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (doc.partView(j) and app.vl.views[j].kind == .canvas and !app.vl.views[j].solid and app.viewSpace(j) == sp) {
            app.activateView(j);
            break;
        }
    };
    doc.state.context = .{ .panel = pi };
    showDepth();
}

/// D: the sketch on a face pocketed down into it (`through`: through all).
pub fn partPocket(through: bool) void {
    const si = faceSketch() orelse {
        app.tell("Pocket: draw a sketch on a face first (choose a padded panel, then N). ");
        return;
    };
    padOrPocket(si, true, through);
}

/// N with panel `pi` (one with depth) chosen: a new sketch in its own
/// space on the panel's top face, its origin the panel's, the face's
/// edges (its outline and holes) in it as construction to draw against.
pub fn newSketchOnFace(pi: usize) void {
    const m = &doc.state.model;
    const idx = faceSketchMade(pi, topFace(pi)) orelse {
        app.tell("The sketch was not started. ");
        return;
    };
    const home = m.homeOf(m.sketches.items[idx].id) orelse return;
    openHome(home);
    // Framed on the face: its edges as the sketch has them.
    const b = app.panelBox(pi);
    doc.state.view.fit = .{ .x0 = 0, .y0 = 0, .x1 = b.width(), .y1 = b.height() };
    app.sayFmt(.info, "{s} on {s}'s top face, its edges as construction: draw closed shapes, then D pockets them (Shift+D through all), E pads them. ", .{ m.sketches.items[idx].name, m.panels.items[pi].name });
}

/// A new sketch on panel `pi`'s face `face` (see `newSketchOnFace`), not
/// opened: its index.
fn faceSketchMade(pi: usize, face: layout.model.FabFace) ?usize {
    const m = &doc.state.model;
    // The face's edges, read before the new space shifts the solved parts.
    const ar = dvui.currentWindow().arena();
    var curves: std.ArrayList([]const geom.Point) = .empty;
    if (app.placedOf(.{ .panel = pi })) |placed| {
        var outlines: std.ArrayList(geom.Region) = .empty;
        if (layout.fab.edgeOf(ar, m, pi, placed)) |e| outlines.append(ar, e) catch {} else |_| {}
        for (placed.art) |pa| if (pa.cutout) for (pa.shapes) |sh| outlines.append(ar, sh.outline) catch {};
        for (placed.tiles) |t| if (t.grid == .hole) for (t.shapes) |sh| outlines.append(ar, sh.outline) catch {};
        for (outlines.items) |o| for (o.wires) |c| {
            const pts = geom.grow.flatten(ar, c, 0.02) catch continue;
            if (pts.len < 2) continue;
            const closed = ar.alloc(geom.Point, pts.len + 1) catch continue;
            @memcpy(closed[0..pts.len], pts);
            closed[pts.len] = pts[0];
            curves.append(ar, closed) catch {};
        };
    }
    var buf: [32]u8 = undefined;
    const name = m.freshName(&buf, .sketches, "Sketch");
    const idx = app.act(.addSketchSpace, .{name}) catch return null;
    m.sketches.items[idx].default_name = true;
    _ = app.act(.setSketchSupport, .{ idx, layout.model.SketchSupport{ .panel = m.panels.items[pi].id, .face = face } }) catch {};
    if (curves.items.len > 0) _ = app.act(.editSketch, .{ idx, layout.model.SketchEdit{ .external = .{ .curves = curves.items, .construction = true } } }) catch {};
    return idx;
}

/// GRAVEN_PART=1: the shown canvas's first panel made as Part Design
/// would: padded, a sketch on its top face pocketed 1 mm (a recess), a
/// second through all (holes), a third padded up (a boss), in depth;
/// GRAVEN_ROUND=fillet or chamfer: its top face's edges rounded.
pub fn partDemo() void {
    const m = &doc.state.model;
    const sid = if (doc.shown_space < m.spaces.items.len) m.spaces.items[doc.shown_space].id else ObjectId.none;
    const pi = for (m.panels.items, 0..) |pn, k| {
        if (pn.space == sid and pn.promoted) break k;
    } else return;
    doc.state.context = .{ .panel = pi };
    if (m.panels.items[pi].fab.layers.len == 0) partPad();
    const b = app.panelBox(pi);
    const w = b.width();
    const h = b.height();
    const Sk = layout.model.SketchEdit;
    // A recess: a rectangle in the middle.
    var recess: ?u32 = null;
    if (faceSketchMade(pi, topFace(pi))) |k| {
        const x0 = 0.3 * w;
        const x1 = 0.7 * w;
        const y0 = 0.3 * h;
        const y1 = 0.7 * h;
        const pts = [_]geom.Point{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
        for (0..4) |i| _ = app.act(.editSketch, .{ k, Sk{ .segment = .{ .a = pts[i], .b = pts[(i + 1) % 4] } } }) catch {};
        padOrPocket(k, true, false);
        recess = @intCast(m.panels.items[pi].fab.layers.len - 1);
    }
    // Holes through all: one near each end.
    if (faceSketchMade(pi, topFace(pi))) |k| {
        const r = 0.06 * @min(w, h);
        _ = app.act(.editSketch, .{ k, Sk{ .circle = .{ .c = .{ .x = 0.15 * w, .y = 0.5 * h }, .r = r } } }) catch {};
        _ = app.act(.editSketch, .{ k, Sk{ .circle = .{ .c = .{ .x = 0.85 * w, .y = 0.5 * h }, .r = r } } }) catch {};
        padOrPocket(k, true, true);
    }
    // A boss: a round pad up from the recess's floor, in its middle.
    if (faceSketchMade(pi, .{ .layer = recess, .top = false })) |k| {
        _ = app.act(.editSketch, .{ k, Sk{ .circle = .{ .c = .{ .x = 0.5 * w, .y = 0.5 * h }, .r = 0.12 * @min(w, h) } } }) catch {};
        padOrPocket(k, false, false);
    }
    // GRAVEN_ROUND=fillet or chamfer: then the top face's edges rounded.
    if (platform.env("GRAVEN_ROUND")) |r| {
        doc.state.context = .{ .panel = pi };
        partRoundEdges(std.mem.eql(u8, r, "chamfer"));
    }
}

/// GRAVEN_EXPORT_MESH=file.glb (or .gltf, .obj): once the canvas is in
/// depth, the 3D view exported there (File › Export 3D view).
pub var env_export_mesh_done = false;

/// Shows sketch space `home` in the active window (its tab, or a new
/// one); showing it starts editing its sketch (`followHome`).
pub fn openHome(home: usize) void {
    if (doc.sketch_edit != null) leaveSketch();
    const leaf = app.vl.leafOf(app.vl.active) orelse return;
    _ = app.openInWindow(leaf, .{ .target = app.spaceTarget(home) }, home, false);
    // The context the sketch: the shown space follows the context, and
    // the canvas's would take it back.
    if (doc.state.model.sketchIndex(doc.state.model.spaces.items[home].home)) |ski| doc.state.context = .{ .sketch_def = ski };
}

/// A sketch's own space is only for editing it: shown (in the active
/// view), its sketch is being edited; another space shown, an edit
/// begun there is accepted and left.
pub fn followHome() void {
    if (doc.state.model.isHome(doc.shown_space)) {
        if (doc.sketch_edit) |r| if (r.space == doc.shown_space) return;
        if (doc.sketch_edit != null) leaveSketch();
        // Its caption's text being typed: the sketch waits.
        if (doc.state.context == .region) return;
        const ski = doc.state.model.sketchIndex(doc.state.model.spaces.items[doc.shown_space].home) orelse return;
        enterSketchAt(ski, doc.shown_space, .{ .x = 0, .y = 0 });
        app.tell("The sketch in its own space: draw from the ribbon; U updates its uses. ");
    } else if (doc.sketch_edit) |r| if (doc.state.model.isHome(r.space)) leaveSketch();
}

/// Figure `fi`'s marks as the sketch editor shows them: pending, else
/// its own.
fn skMarks(fi: usize) layout.figure.Marks {
    const f = doc.state.model.figures.items[fi];
    return f.pending orelse .{ .inks = f.inks, .fills = f.fills };
}

/// Drops the sketch being edited's draft (geometry, constraints, ink and
/// fills): back to the sketch as last accepted.
pub fn skDiscard() void {
    const r = doc.sketch_edit orelse return;
    if (!skPending()) {
        app.tell("Nothing to discard. ");
        return;
    }
    _ = app.act(.discardSketchDraft, .{r.sketch}) catch {
        app.tell("The sketch's changes were not discarded. ");
        return;
    };
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_drag = null;
    sk_pull = null;
    sk_path_drag = null;
    sk_seg_drag = null;
    doc.sk_dim_drag = null;
    app.tell("The sketch's changes since the last update are discarded. ");
}

/// Why the last sketch edit was refused, shown before the sketch's
/// readout (which is written every frame) until `sk_note_until`.
pub var sk_note: []const u8 = "";

pub var sk_note_until: i128 = 0;

pub fn skEdit(edit: layout.model.SketchEdit) ?u32 {
    const r = doc.sketch_edit orelse return null;
    const done = if (sketch_ops.sk_edit_merge) |k| app.actM(k, .editSketchDraft, .{ r.sketch, edit }) else app.act(.editSketchDraft, .{ r.sketch, edit });
    return done catch |err| {
        defer {
            sk_note = doc.state.status;
            sk_note_until = platform.monotonicNs() + 5 * std.time.ns_per_s;
        }
        doc.state.status = switch (err) {
            error.NotConstruction => "Infinite lines and rays are construction only. ",
            error.WrongKind, error.NoSuchPoint => "That constraint does not fit what is selected. ",
            error.Sealed => "Part of an object: change it in its properties, or constrain it to geometry outside it. ",
            else => "That change could not be made. ",
        };
        return null;
    };
}

/// Whether the sketch being edited is drawn on a canvas or frame (where
/// its box is its container), not in its own space.
pub fn skOnWorkspace() bool {
    const r = doc.sketch_edit orelse return false;
    return !doc.state.model.isHome(r.space);
}

/// The sketch's box in the space (its own box moved by its origin).
pub fn sketchBox(it: SkPlace) ?geom.Box {
    const b = (it.sketch.box(dvui.currentWindow().arena()) catch return null) orelse return null;
    return .{ .x0 = b.x0 + it.at.x, .y0 = b.y0 + it.at.y, .x1 = b.x1 + it.at.x, .y1 = b.y1 + it.at.y };
}

/// A sketch's curves in the space, each an open line of points (its
/// lines and rays, unbounded, left out): what picks it and what is
/// haloed when it is chosen. No box: a sketch is not bounded.
pub fn sketchBoundary(a: std.mem.Allocator, it: SkPlace) ?Boundary {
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
pub fn sketchExtent(it: SkPlace) ?geom.Box {
    const bd = sketchBoundary(dvui.currentWindow().arena(), it) orelse return null;
    return tracks_edit.pathBounds(bd);
}

/// The sketch under space point `at` in the shown space: one of its
/// curves within reach of the pointer.
pub fn sketchUnder(at: geom.Point) ?SketchRef {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const a = dvui.currentWindow().arena();
    const reach = if (doc.state.view.ppm > 0) canvas_pointer.pick_radius * dvui.windowNaturalScale() / doc.state.view.ppm else 1.0;
    var found: ?SketchRef = null;
    var best = reach;
    for (doc.state.model.spaces.items[doc.shown_space].sketch_views.items, 0..) |_, i| {
        const bd = sketchBoundary(a, viewPlace(doc.shown_space, i) orelse continue) orelse continue;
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
pub fn pickSketch(ref: SketchRef) void {
    doc.state.context = .{ .sketch = .{ .space = ref.space, .index = ref.index } };
    const now = dvui.frameTimeNS();
    if (doc.sk_last_pick) |lp| if (std.meta.eql(lp.ref, ref) and now - lp.ns < 500 * std.time.ns_per_ms) {
        doc.sk_last_pick = null;
        editInOwnSpace(ref);
        return;
    };
    doc.sk_last_pick = .{ .ref = ref, .ns = now };
}

// Geometry questions, in the sketch's frame -------------------------------------

pub fn skVal(s: *const skl.Sketch, p: skl.Pt) geom.Point {
    return .{ .x = s.vars.items[p.x], .y = s.vars.items[p.y] };
}

pub fn skDist(a: geom.Point, b: geom.Point) f64 {
    return @sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

pub fn normAngle(t: f64) f64 {
    var x = @mod(t, 2 * std.math.pi);
    if (x < 0) x += 2 * std.math.pi;
    return x;
}

/// A straight geometry's point and unit direction.
pub fn skLineOf(s: *const skl.Sketch, g: skl.Geometry) ?struct { p: geom.Point, d: geom.Point } {
    switch (g.kind) {
        .segment => |sg| {
            const a = skVal(s, sg.a);
            const b = skVal(s, sg.b);
            const l = skDist(a, b);
            if (l == 0) return null;
            return .{ .p = a, .d = .{ .x = (b.x - a.x) / l, .y = (b.y - a.y) / l } };
        },
        .line => |ln| {
            const th = s.vars.items[ln.theta];
            const rho = s.vars.items[ln.rho];
            return .{ .p = .{ .x = rho * @cos(th), .y = rho * @sin(th) }, .d = .{ .x = -@sin(th), .y = @cos(th) } };
        },
        .ray => |ry| {
            const an = s.vars.items[ry.angle];
            return .{ .p = skVal(s, ry.o), .d = .{ .x = @cos(an), .y = @sin(an) } };
        },
        else => return null,
    }
}

/// The nearest point of geometry `g` as drawn (its curves flattened to a
/// tenth of a pixel, then on the chord there).
fn skNearestDrawn(s: *const skl.Sketch, g: skl.Geometry, q: geom.Point) ?geom.Point {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    s.appendSegments(a, g, &segs) catch return null;
    if (segs.items.len == 0) return null;
    var best: ?geom.Point = null;
    var bd = std.math.inf(f64);
    for (segs.items) |seg| {
        var pts: std.ArrayList(geom.Point) = .empty;
        pts.append(a, seg.start()) catch return null;
        app.flatten(a, &pts, seg, 0.1 / doc.state.view.ppm) catch return null;
        for (pts.items[0 .. pts.items.len - 1], pts.items[1..]) |p0, p1| {
            const vx = p1.x - p0.x;
            const vy = p1.y - p0.y;
            const l2 = vx * vx + vy * vy;
            const t = if (l2 > 0) std.math.clamp(((q.x - p0.x) * vx + (q.y - p0.y) * vy) / l2, 0, 1) else 0;
            const at: geom.Point = .{ .x = p0.x + t * vx, .y = p0.y + t * vy };
            const d = skDist(at, q);
            if (d < bd) {
                bd = d;
                best = at;
            }
        }
    }
    return best;
}

/// The nearest place on geometry `g` to `q`, if it has one there.
fn skNearestOn(s: *const skl.Sketch, g: skl.Geometry, gi: skl.GeomId, q: geom.Point) ?geom.Point {
    // Geometry under its object's transform: the nearest point of it as
    // drawn (mapped), whatever its kind.
    const mapped = s.groups.transformed and !std.meta.eql(s.groups.matrix(g.group), geom.Affine.identity);
    switch (g.kind) {
        .point, .affine, .tessellation => return null,
        .polar_grid => {},
        else => if (mapped) return skNearestDrawn(s, g, q),
    }
    switch (g.kind) {
        .point, .affine, .tessellation => return null,
        // An ellipse: the nearest point of it drawn finely (a tenth of a
        // pixel), then on the chord there.
        .ellipse => return skNearestDrawn(s, g, q),
        .bezier => |bz| return geom.cubicAt(s.bezierPoints(bz), geom.cubicNearest(s.bezierPoints(bz), q)),
        // Its nearest ring or border (indexed curves of it).
        .polar_grid => {
            const n = (skl.pieces.nearestPart(s, dvui.currentWindow().arena(), gi, q) catch null) orelse return null;
            return n.at;
        },
        .segment, .line, .ray => {
            const l = skLineOf(s, g) orelse return null;
            var t = (q.x - l.p.x) * l.d.x + (q.y - l.p.y) * l.d.y;
            switch (g.kind) {
                .segment => |sg| t = std.math.clamp(t, 0, skDist(skVal(s, sg.a), skVal(s, sg.b))),
                .ray => t = @max(t, 0),
                else => {},
            }
            return .{ .x = l.p.x + t * l.d.x, .y = l.p.y + t * l.d.y };
        },
        .circle => |ci| {
            const c = skVal(s, ci.c);
            const r = s.vars.items[ci.r];
            const d = skDist(q, c);
            if (d == 0) return null;
            return .{ .x = c.x + (q.x - c.x) * r / d, .y = c.y + (q.y - c.y) * r / d };
        },
        .arc => |ar| {
            const c = skVal(s, ar.c);
            const a = skVal(s, ar.a);
            const b = skVal(s, ar.b);
            const r = skDist(a, c);
            const d = skDist(q, c);
            if (d == 0) return null;
            const a0 = std.math.atan2(a.y - c.y, a.x - c.x);
            const sweep = normAngle(std.math.atan2(b.y - c.y, b.x - c.x) - a0);
            if (normAngle(std.math.atan2(q.y - c.y, q.x - c.x) - a0) > sweep) return null;
            return .{ .x = c.x + (q.x - c.x) * r / d, .y = c.y + (q.y - c.y) * r / d };
        },
    }
}

/// At most this many points of one geometry are offered (a polar grid's
/// bind points).
pub const sk_points_max = 1024;

/// The points of a geometry, with their roles: a macro's bind points too,
/// the last of each run as `last` (it stays the last as counts change).
pub fn skPointsOf(s: *const skl.Sketch, g: skl.Geometry, buf: *[sk_points_max]skl.PointRef, id: skl.GeomId) []skl.PointRef {
    switch (g.kind) {
        // A grid fill's: its centre and its tiles' corners inside its area.
        .tessellation => |t| if (t.grid) {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            const ns = skl.tessellation.nodes(s, dvui.currentWindow().arena(), t) catch &.{};
            for (ns) |x| {
                if (n >= buf.len) break;
                const r = skl.geometry.Tessellation.nodeRef(x.i, x.j, x.k);
                buf[n] = .{ .geom = id, .role = .node, .i = r[0], .j = r[1] };
                n += 1;
            }
            return buf[0..n];
        },
        // A dial's: each large tick's two ends and label place, each
        // small tick's inner end (the last tick as `last`).
        .polar_grid => |pg| if (pg.dial != null) {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            for (0..pg.cols + 1) |i| {
                if (n + 3 > buf.len) break;
                const ii: u32 = if (i == pg.cols) skl.geometry.last else @intCast(i);
                const k: u32 = @intCast(i);
                // A small tick's inner end only: its outer ends crowd the
                // rim (they are still bind points, on its ring's pieces).
                if (pg.large(k)) {
                    buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = 0 };
                    n += 1;
                }
                buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = pg.innerRing(k) };
                n += 1;
                if (pg.large(k)) {
                    buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = skl.geometry.last };
                    n += 1;
                }
            }
            return buf[0..n];
        } else {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            for (0..pg.rings + 1) |j| for (0..pg.cols + 1) |i| {
                if (n >= buf.len) break;
                const ii: u32 = if (i == pg.cols) skl.geometry.last else @intCast(i);
                const jj: u32 = if (j == pg.rings) skl.geometry.last else @intCast(j);
                buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = jj };
                n += 1;
            };
            return buf[0..n];
        },
        else => {},
    }
    const roles: []const @FieldType(skl.PointRef, "role") = switch (g.kind) {
        .point, .affine => &.{.point},
        .segment => &.{ .start, .end },
        .circle => &.{.centre},
        // As it was drawn (the owner, 2026-12-02): a three-point arc by
        // its three points, a tangent arc by its ends; only an arc drawn
        // about its centre offers its centre.
        .arc => |ar| switch (ar.by) {
            .centre => &.{ .centre, .start, .end },
            .three_points => if (ar.through != null) &.{ .start, .through, .end } else &.{ .start, .end },
            .tangent => &.{ .start, .end },
        },
        .ellipse => |e| if (e.ends != null) &.{ .centre, .major, .minor, .start, .end } else &.{ .centre, .major, .minor },
        .bezier => &.{ .start, .control1, .control2, .end },
        .ray => &.{.origin},
        .line, .polar_grid => &.{},
        .tessellation => &.{.centre},
    };
    for (roles, 0..) |r, i| buf[i] = .{ .geom = id, .role = r };
    return buf[0..roles.len];
}

/// The points of interest within `radius` of `q`: points first, nearest
/// first, then curves.
/// Only what is drawn is hit: nothing of a kind `hidden` hides.
pub fn skFindHits(s: *const skl.Sketch, q: geom.Point, radius: f64, hidden: Tags) void {
    sk_nhits = 0;
    var curves: [24]SkHit = undefined;
    var ncurves: usize = 0;
    var pdist: [24]f64 = undefined;
    var cdist: [24]f64 = undefined;
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed) continue;
        const tags = layout.tags.ofGeometry(g);
        if (!hidden.shows(tags)) continue;
        var buf: [sk_points_max]skl.PointRef = undefined;
        for (skPointsOf(s, g, &buf, @intCast(gi))) |r| {
            if (!hidden.showsTag(.points) and !g.reference) break;
            const p = s.point(r) catch continue;
            const d0 = skDist(p, q);
            if (d0 > radius or sk_nhits >= sk_hits.len) continue;
            // The sketch's own origin after its geometry at the same place
            // (an array's centre sits on it).
            const d = if (g.reference) d0 + radius else d0;
            // Insertion by distance.
            var k = sk_nhits;
            while (k > 0 and pdist[k - 1] > d) : (k -= 1) {
                sk_hits[k] = sk_hits[k - 1];
                pdist[k] = pdist[k - 1];
            }
            sk_hits[k] = .{ .pick = .{ .point = r }, .at = p };
            pdist[k] = d;
            sk_nhits += 1;
        }
        if (skNearestOn(s, g, @intCast(gi), q)) |p| {
            const d = skDist(p, q);
            if (d > radius or ncurves >= curves.len) continue;
            var k = ncurves;
            while (k > 0 and cdist[k - 1] > d) : (k -= 1) {
                curves[k] = curves[k - 1];
                cdist[k] = cdist[k - 1];
            }
            curves[k] = .{ .pick = .{ .curve = @intCast(gi) }, .at = p };
            cdist[k] = d;
            ncurves += 1;
        }
    }
    // Where curves cross (no point there yet), among the points: a
    // constraint's target, made a point when one names it.
    var xs: [8]skl.pieces.Crossing = undefined;
    for (xs[0..skl.pieces.crossingsNear(s, q, radius, &xs)]) |x| {
        if (sk_nhits >= sk_hits.len) break;
        // One inside an object (a polygon's side touching its own
        // inscribed circle) is its own construction: from outside, a
        // click there picks the object by its curve, as anywhere on it.
        if (sketch_draw.skCrossingSealed(s, x)) continue;
        const d = skDist(x.at, q);
        var k = sk_nhits;
        while (k > 0 and pdist[k - 1] > d) : (k -= 1) {
            sk_hits[k] = sk_hits[k - 1];
            pdist[k] = pdist[k - 1];
        }
        sk_hits[k] = .{ .pick = .{ .crossing = x }, .at = x.at };
        pdist[k] = d;
        sk_nhits += 1;
    }
    // Dimensions, by their value or their line (after points, before
    // curves): pressed and dragged, they are placed.
    const px = dvui.windowNaturalScale();
    for (s.constraints.items, 0..) |c, ci| {
        if (sk_nhits >= sk_hits.len) break;
        if (c.place.hidden or !hidden.showsTag(.dimensions)) continue;
        const text_at: geom.Point, const near = if (sketch_ops.skDimMeasure(s, c)) |ms| blk: {
            const d = sketch_ops.cdim.linear(ms, c.place, sketch_ops.cdim.Style.screen(doc.state.view.ppm / px, 0));
            break :blk .{ d.text_at, @min(skDist(d.text_at, q), segPointDist(d.line[0], d.line[1], q)) };
        } else if (sketch_ops.skRound(s, c)) |m| blk: {
            var tb: [64]u8 = undefined;
            const w = strokefont.width(sketch_ops.skDimLabel(&tb, c)) * canvas_dims.dim_cap;
            const d = sketch_ops.cdim.radial(m, c.place, sketch_ops.cdim.Style.screen(doc.state.view.ppm / px, w));
            // The value sits above its line: its middle there picks it too.
            const lift = canvas_dims.dim_cap / 2 / doc.state.view.ppm;
            const mid: geom.Point = .{ .x = d.text_at.x - d.text_dir.y * lift, .y = d.text_at.y + d.text_dir.x * lift };
            break :blk .{ d.text_at, @min(@min(skDist(d.text_at, q), skDist(mid, q)), segPointDist(d.line[0], d.line[1], q)) };
        } else continue;
        if (near > radius) continue;
        sk_hits[sk_nhits] = .{ .pick = .{ .constraint = @intCast(ci) }, .at = text_at };
        sk_nhits += 1;
    }
    // Constraint marks (H, V, ||, a coincidence's ring, an angle's value
    // beside its corner, an equal set's "=" on each member), as drawn:
    // one under the pointer before the curves; one only near it after
    // them (a mark sits beside its curve, which a click there means).
    var near_marks: [8]SkHit = undefined;
    var nnear: usize = 0;
    for (0..s.constraints.items.len) |ci| {
        const spot = skMarkSpot(s, @intCast(ci), hidden) orelse continue;
        skMarkHit(spot, .{ .constraint = @intCast(ci) }, q, radius, &near_marks, &nnear);
    }
    if (hidden.showsTag(.constraints)) {
        var eq_sets: sketch_ops.EqualSets = .{};
        eq_sets.build(dvui.currentWindow().arena(), s);
        for (eq_sets.members.items) |m| {
            const ci = skEqualMemberConstraint(s, m) orelse continue;
            const at = sketch_ops.skMemberAt(s, m) orelse continue;
            const mark: []const u8 = if (m.kind == .angle) "≅" else "=";
            const hw = strokefont.width(mark) * canvas_dims.dim_cap * px / 2 / doc.state.view.ppm;
            const hh = canvas_dims.dim_cap * px / 2 / doc.state.view.ppm;
            skMarkHit(.{ .at = at, .hw = hw, .hh = hh }, .{ .constraint = ci }, q, radius, &near_marks, &nnear);
        }
    }
    // A divided path's marks (after points and dimensions, before
    // curves): a click on one chooses the path's marks; Tab locks on.
    if (hidden.showsTag(.constraints)) {
        const ar = dvui.currentWindow().arena();
        for (s.wires.items, 0..) |w, wi| {
            if (w.removed) continue;
            for (skl.wires.marks(s, ar, w) catch continue) |mk| {
                if (sk_nhits >= sk_hits.len) break;
                if (skDist(mk.at, q) > radius) continue;
                sk_hits[sk_nhits] = .{ .pick = .{ .wire = @intCast(wi) }, .at = mk.at };
                sk_nhits += 1;
            }
        }
    }
    for (curves[0..ncurves]) |c| {
        if (sk_nhits >= sk_hits.len) break;
        sk_hits[sk_nhits] = c;
        sk_nhits += 1;
    }
    for (near_marks[0..nnear]) |c| {
        if (sk_nhits >= sk_hits.len) break;
        sk_hits[sk_nhits] = c;
        sk_nhits += 1;
    }
}

/// A constraint's mark where it is drawn: its middle in the sketch's
/// frame and its half width and height (mm). Null for one drawn as a
/// dimension line (picked by its line and value), an equal one (its
/// set's marks stand for it), or one not shown.
const SkMarkSpot = struct { at: geom.Point, hw: f64, hh: f64 };

fn skMarkSpot(s: *const skl.Sketch, ci: skl.ConstraintId, hidden: Tags) ?SkMarkSpot {
    const c = s.constraints.items[ci];
    if (!hidden.showsTag(sketch_draw.skConstraintTag(c))) return null;
    if (sketch_ops.skConstraintTucked(s, ci)) return null;
    switch (c.kind) {
        .equal, .equal_angle => return null,
        .distance, .distance_x, .distance_y => if (sketch_ops.skDimMeasure(s, c) != null) return null,
        .radius, .diameter => if (sketch_ops.skRound(s, c) != null) return null,
        else => {},
    }
    const anchor = sketch_ops.skAnchor(s, c) orelse return null;
    const px = dvui.windowNaturalScale();
    const ppm = @max(doc.state.view.ppm, 1e-6);
    if (c.kind == .coincident) return .{ .at = anchor, .hw = 5 * px / ppm, .hh = 5 * px / ppm };
    var tb: [64]u8 = undefined;
    const text = skMarkText(&tb, c);
    // Drawn from 6 px right of its anchor, hanging from it.
    const hw = strokefont.width(text) * canvas_dims.dim_cap * px / 2 / ppm;
    const hh = canvas_dims.dim_cap * px / 2 / ppm;
    return .{ .at = .{ .x = anchor.x + 6 * px / ppm + hw, .y = anchor.y - hh }, .hw = hw, .hh = hh };
}

/// A mark's hit: before the curves when the pointer is on it (within
/// 3 px), kept in `near` (after them) when it is only within `radius`.
fn skMarkHit(spot: SkMarkSpot, what: SkPick, q: geom.Point, radius: f64, near: []SkHit, nnear: *usize) void {
    const dx = @max(@abs(q.x - spot.at.x) - spot.hw, 0);
    const dy = @max(@abs(q.y - spot.at.y) - spot.hh, 0);
    const d = @sqrt(dx * dx + dy * dy);
    if (d > radius) return;
    if (d * doc.state.view.ppm <= 3 * dvui.windowNaturalScale()) {
        if (sk_nhits >= sk_hits.len) return;
        sk_hits[sk_nhits] = .{ .pick = what, .at = spot.at };
        sk_nhits += 1;
    } else if (nnear.* < near.len) {
        near[nnear.*] = .{ .pick = what, .at = spot.at };
        nnear.* += 1;
    }
}

/// The equal constraint a set's member mark stands for: the latest
/// naming it as its second (where its "=" is drawn when chosen), else
/// as its first.
fn skEqualMemberConstraint(s: *const skl.Sketch, m: sketch_ops.EqualSets.Member) ?skl.ConstraintId {
    var first: ?skl.ConstraintId = null;
    var i = s.constraints.items.len;
    while (i > 0) {
        i -= 1;
        if (sketch_ops.skConstraintTucked(s, @intCast(i))) continue;
        const pr = sketch_ops.EqualSets.pair(s.constraints.items[i], s) orelse continue;
        if (std.meta.eql(pr[1], m)) return @intCast(i);
        if (first == null and std.meta.eql(pr[0], m)) first = @intCast(i);
    }
    return first;
}

/// A constraint's mark as text (a coincidence's is a ring, drawn apart):
/// what `drawSketchMode` writes beside its anchor, and what is picked.
pub fn skMarkText(buf: *[64]u8, c: skl.Constraint) []const u8 {
    return switch (c.kind) {
        .coincident => "",
        .horizontal => "H",
        .vertical => "V",
        // Marks drawn in the stroke font's private glyphs: a point on
        // an arc, a line touching an arc (the owner's, 2026-11-24).
        .point_on => "\u{E001}",
        .fixed => "lock",
        .parallel => "||",
        .perpendicular => "perp",
        .tangent => "\u{E000}",
        .equal_angle => "≅",
        .equal => "=",
        .symmetric => "sym",
        .normal => "\u{E000}",
        .direction => "dir",
        .equal_distance => "=",
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length, .joint_angle => sketch_ops.skDimLabel(buf, c),
    };
}

/// How far point `q` is from the segment `a`–`b`.
fn segPointDist(a: geom.Point, b: geom.Point, q: geom.Point) f64 {
    const vx = b.x - a.x;
    const vy = b.y - a.y;
    const len2 = vx * vx + vy * vy;
    const t = if (len2 > 0) std.math.clamp(((q.x - a.x) * vx + (q.y - a.y) * vy) / len2, 0, 1) else 0;
    return skDist(.{ .x = a.x + t * vx, .y = a.y + t * vy }, q);
}

/// What the pointer is on: the locked hit, else the nearest.
pub fn skTarget() ?SkHit {
    if (doc.sk_lock) |l| return l;
    if (sk_nhits > 0) return sk_hits[0];
    return null;
}

/// Where a click lands: on the locked point of interest, else at the
/// pointer.
pub fn skClickPoint() ?geom.Point {
    sk_auto_on = null;
    sk_auto_level = null;
    if (doc.sk_lock) |l| return l.at;
    const p = sk_pointer orelse return null;
    return skAutoPoint(skTypedTarget(skSnap(p)));
}

// Auto constraints (the owner, 2026-11-29: joined and closed paths made
// easier) ------------------------------------------------------------------

/// The auto-constraint modes: a click landing exactly on another
/// element's point is held there (coincident); one placed on a curve is
/// held on it (point on); a line drawn within `level_pct` (its slope, in
/// percent) of horizontal or vertical is made so and held so. Not for
/// composite or macro objects for now, neither made nor landed on. Alt
/// held: none.
pub const SkAuto = struct { coincide: bool = true, on_curve: bool = true, level: bool = true, level_pct: f32 = 5 };

pub var sk_auto: SkAuto = .{};

/// What the last `skClickPoint` put the click on, and the level it made
/// the line (0: horizontal, 90: vertical): given to the click.
pub var sk_auto_on: ?SkPick = null;

pub var sk_auto_level: ?f64 = null;

/// Whether drawing tool `t` takes auto constraints: not the tools that
/// make composite or macro objects.
fn skAutoTool(t: SkTool) bool {
    return switch (t) {
        .none, .polygon, .polar_grid, .rect_array, .dial, .tessellate => false,
        else => true,
    };
}

/// Whether geometry `g` may be auto-constrained to: not a member of a
/// composite or macro object (library objects, such as circles and arcs,
/// are basic shapes and may).
fn skAutoTarget(s: *const skl.Sketch, g: skl.GeomId) bool {
    if (g < 3) return true;
    const o = skl.composite.objectOf(s, g) orelse return true;
    const grp = s.groups.get(o) catch return false;
    return grp.kind == .library or grp.kind == .plain;
}

/// Click point `q` (snapped) as the auto-constraint modes take it.
fn skAutoPoint(q0: geom.Point) geom.Point {
    var q = q0;
    if (!skAutoTool(sk_tool) or app.altHeld()) return q;
    const it = skItem() orelse return q;
    const s = it.sketch;
    const typed = sketch_palette.sk_step_of.tool == sk_tool and sketch_palette.sk_step_of.n == doc.sk_nclicks;
    // On a point already there: held to it.
    if (sk_auto.coincide) {
        const eps = 1e-6;
        for (sk_hits[0..sk_nhits]) |h| switch (h.pick) {
            .point => |r| if (skDist(h.at, q) < eps and skAutoTarget(s, r.geom)) {
                sk_auto_on = h.pick;
                return q;
            },
            .crossing => |x| if (skDist(x.at, q) < eps and skAutoTarget(s, x.a) and skAutoTarget(s, x.b)) {
                sk_auto_on = h.pick;
                return q;
            },
            else => {},
        };
    }
    // A line's second end near level: made level.
    var level_from: ?geom.Point = null;
    if (sk_auto.level and doc.sk_nclicks > 0 and (sk_tool == .segment or sk_tool == .polyline or (sk_tool == .slot and doc.sk_nclicks == 1)) and
        !(typed and (sketch_palette.sk_step_typed[2] != null or sketch_palette.sk_step_typed[3] != null)))
    {
        const b = doc.sk_clicks[doc.sk_nclicks - 1];
        const dx = q.x - b.x;
        const dy = q.y - b.y;
        const k = sk_auto.level_pct / 100.0;
        if (@abs(dx) > 1e-9 and @abs(dy) <= k * @abs(dx)) {
            q.y = b.y;
            sk_auto_level = 0;
            level_from = b;
        } else if (@abs(dy) > 1e-9 and @abs(dx) <= k * @abs(dy)) {
            q.x = b.x;
            sk_auto_level = 90;
            level_from = b;
        }
    }
    // Near a curve: placed on it (where a level line meets it, when the
    // line was made level), and held on it.
    if (sk_auto.on_curve) {
        const reach = 6 * dvui.windowNaturalScale() / doc.state.view.ppm;
        for (sk_hits[0..sk_nhits]) |h| switch (h.pick) {
            .curve => |cv| {
                if (cv < 3 or cv >= s.geometry.items.len or !skAutoTarget(s, cv)) continue;
                const g = s.geometry.items[cv];
                if (g.removed) continue;
                var on = skNearestOn(s, g, cv, q) orelse continue;
                if (level_from) |b| {
                    // Alternate between the curve and the level line
                    // until they meet (they cross there).
                    var t = q;
                    for (0..40) |_| {
                        const n = skNearestOn(s, g, cv, t) orelse break;
                        t = if (sk_auto_level.? == 0) .{ .x = n.x, .y = b.y } else .{ .x = b.x, .y = n.y };
                    }
                    on = skNearestOn(s, g, cv, t) orelse continue;
                    if (skDist(on, t) > 1e-7) continue;
                    on = t;
                }
                if (skDist(on, q) > reach) continue;
                sk_auto_on = .{ .curve = cv };
                return on;
            },
            else => {},
        };
    }
    return q;
}

/// Sketch point `p` (in the sketch's frame) snapped, through the shared
/// snapper (`geom.snap`, as the canvas's drags): onto the sketch's other
/// points (and lined up with them across either axis), segments'
/// midpoints, its infinite lines and their crossings; else the grid of the
/// space the sketch is placed in. Alt held flips grid and object snapping. `moving`: the point
/// being dragged (it and what lies on it are no targets).
pub fn skSnap(p: geom.Point) geom.Point {
    const it = skItem() orelse return p;
    const moving: ?geom.Point = if (doc.sk_drag) |d| (it.sketch.point(d.p) catch null) else null;
    const s = skSnapper(it, moving);
    const r = s.point(.{ .x = p.x + it.at.x, .y = p.y + it.at.y }, true, true, app.snapTol());
    app.snap_guide = r;
    return .{ .x = p.x + r.dx, .y = p.y + r.dy };
}

var sk_snap_cache: struct { frame: i128 = -1, s: geom.snap.Snapper = .{} } = .{};

fn skSnapper(it: SkPlace, moving: ?geom.Point) *const geom.snap.Snapper {
    const now_frame = dvui.frameTimeNS();
    if (sk_snap_cache.frame == now_frame) return &sk_snap_cache.s;
    const a = dvui.currentWindow().arena();
    var s: geom.snap.Snapper = .{ .grid = app.snapStep() };
    if (app.snapObjectsOn() and doc.state.view.ppm > 0) {
        const sk = it.sketch;
        const o = it.at;
        const Add = struct {
            fn pt(sn: *geom.snap.Snapper, al: std.mem.Allocator, q: geom.Point, off: geom.Point, mv: ?geom.Point) void {
                if (mv) |m| if (@abs(m.x - q.x) < 1e-9 and @abs(m.y - q.y) < 1e-9) return;
                sn.addAligned(al, .{ .x = q.x + off.x, .y = q.y + off.y }) catch {};
            }
        };
        for (sk.geometry.items, 0..) |g, gi| {
            if (g.removed) continue;
            const id: skl.GeomId = @intCast(gi);
            const P = struct {
                fn at(skk: *const skl.Sketch, gid: skl.GeomId, role: @FieldType(skl.PointRef, "role")) ?geom.Point {
                    return skk.point(.{ .geom = gid, .role = role }) catch null;
                }
            };
            switch (g.kind) {
                .point, .affine => if (P.at(sk, id, .point)) |q| Add.pt(&s, a, q, o, moving),
                .segment => {
                    const p0 = P.at(sk, id, .start);
                    const p1 = P.at(sk, id, .end);
                    if (p0) |q| Add.pt(&s, a, q, o, moving);
                    if (p1) |q| Add.pt(&s, a, q, o, moving);
                    if (p0 != null and p1 != null) {
                        const mid: geom.Point = .{ .x = (p0.?.x + p1.?.x) / 2, .y = (p0.?.y + p1.?.y) / 2 };
                        if (moving == null or (skDist(moving.?, p0.?) > 1e-9 and skDist(moving.?, p1.?) > 1e-9)) s.addPoint(a, .{ .x = mid.x + o.x, .y = mid.y + o.y }) catch {};
                    }
                },
                .circle => if (P.at(sk, id, .centre)) |q| Add.pt(&s, a, q, o, moving),
                .arc => for ([_]@FieldType(skl.PointRef, "role"){ .centre, .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                .ellipse => for ([_]@FieldType(skl.PointRef, "role"){ .centre, .major, .minor, .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                // Its ends snap; its handles do not (they are shape, not
                // place).
                .bezier => for ([_]@FieldType(skl.PointRef, "role"){ .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                .ray => |r| if (P.at(sk, id, .origin)) |q| {
                    Add.pt(&s, a, q, o, moving);
                    const ang = sk.vars.items[r.angle];
                    s.addLine(a, .{ .x = q.x + o.x, .y = q.y + o.y }, .{ .x = @cos(ang), .y = @sin(ang) }) catch {};
                },
                .line => |l| {
                    const th = sk.vars.items[l.theta];
                    const rho = sk.vars.items[l.rho];
                    s.addLine(a, .{ .x = rho * @cos(th) + o.x, .y = rho * @sin(th) + o.y }, .{ .x = -@sin(th), .y = @cos(th) }) catch {};
                },
                // A macro's centre and bind points.
                .polar_grid, .tessellation => {
                    var buf: [sk_points_max]skl.PointRef = undefined;
                    for (skPointsOf(sk, g, &buf, id)) |r| if (sk.point(r) catch null) |q| Add.pt(&s, a, q, o, moving);
                },
            }
        }
        // Divided paths' marks: a grid along each path.
        for (sk.wires.items) |w| {
            if (w.removed) continue;
            for (skl.wires.marks(sk, a, w) catch continue) |mk| s.addPoint(a, .{ .x = mk.at.x + o.x, .y = mk.at.y + o.y }) catch {};
        }
        s.addCrossings(a) catch {};
    }
    sk_snap_cache = .{ .frame = now_frame, .s = s };
    return &sk_snap_cache.s;
}

/// What the step being placed measures from: the click before (or, for
/// an arc's end, its centre), and which typed values it has.
const SkStepBase = struct { base: ?geom.Point, from_prev: bool, arc_end: bool };

fn skStepBase() SkStepBase {
    const n = doc.sk_nclicks;
    const arc_end = sk_tool == .arc_centre and n == 2;
    const from_prev = n > 0 and switch (sk_tool) {
        .segment, .ray, .line, .polyline, .circle => true,
        .arc_centre => n == 1,
        else => false,
    };
    const base: ?geom.Point = if (arc_end) doc.sk_clicks[0] else if (n > 0) doc.sk_clicks[n - 1] else null;
    return .{ .base = base, .from_prev = from_prev, .arc_end = arc_end };
}

/// Point `p` as the values typed for the step being placed have it: a
/// typed length or angle (from the click before) wins over a typed x or
/// y; what is not typed follows `p`.
fn skTypedTarget(p: geom.Point) geom.Point {
    if (sketch_palette.sk_step_of.tool != sk_tool or sketch_palette.sk_step_of.n != doc.sk_nclicks) return p;
    const t = sketch_palette.sk_step_typed;
    const sb = skStepBase();
    if ((sb.from_prev or sb.arc_end) and (t[2] != null or t[3] != null)) if (sb.base) |b| {
        const r = if (sb.arc_end) skDist(doc.sk_clicks[0], doc.sk_clicks[1]) else t[2] orelse skDist(b, p);
        const a = if (t[3]) |deg| deg * std.math.pi / 180 else std.math.atan2(p.y - b.y, p.x - b.x);
        return .{ .x = b.x + r * @cos(a), .y = b.y + r * @sin(a) };
    };
    return .{ .x = t[0] orelse p.x, .y = t[1] orelse p.y };
}

// Drawing tools -----------------------------------------------------------------
