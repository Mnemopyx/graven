const std = @import("std");
const signals = @import("../signals.zig");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const in_view = @import("../in_view.zig");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const canvas_select = @import("../canvas/select.zig");
const refId = layout.model.refId;
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const curves = @import("../curves.zig");
const writing = @import("../writing.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const sketch_draw = @import("draw.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_run = @import("run.zig");
const sketch_events = @import("events.zig");

// Sketch mode ------------------------------------------------------------------
//
// A sketch is entered to be drawn and constrained (New sketch, a
// double-click on one, or Edit sketch in its properties); everything else
// is dimmed and cannot be picked meanwhile. The pointer highlights the
// nearest point of interest (a geometry's points first, then the nearest
// place on a curve); Tab locks the pointer onto it, and further Tabs onto
// the next-closest, so a click cannot slip off it (Esc releases the lock,
// which adds no constraint). A held click on a point drags it as far as
// its constraints let it. Drawing tools take clicks and add only the
// geometry drawn: every constraint is added on purpose, from the
// selection, by a palette button or a single key (C coincident, H
// horizontal, V vertical, O on object, D distance, R radius, A angle). Esc
// ends, in turn, the pointer lock, a dimension being entered, a drawing
// tool, the selection; it never leaves sketch mode. Enter shows the
// sketch's summary; there, Enter accepts and leaves, and Esc goes back.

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
    /// Its frame to the space, when a view of it is turned, skewed or
    /// scaled there; null: moved to `at`.
    map: ?geom.Affine = null,
    /// The view it is, if it is one.
    view: layout.model.ObjectId = .none,
    /// The kinds of thing its layer does not draw (`layout.tags`).
    hidden: Tags = .{},

    pub fn of(index: usize, at: geom.Point) ?SkPlace {
        if (index >= doc.state.model.sketches.items.len) return null;
        const it = doc.state.model.sketches.items[index];
        return .{ .item = it, .sketch = &it.sketch, .name = doc.state.model.nameOf(it), .at = at };
    }

    /// Its frame to the space.
    pub fn to(p: SkPlace) geom.Affine {
        return p.map orelse geom.Affine.translate(p.at.x, p.at.y);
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
    const sp = doc.state.model.spaces.items[space].*;
    for (sp.sketch_views.items) |v| {
        if (doc.state.model.sketchIndex(refId(v.sketch)) == sketch and doc.state.model.posOf(v).x == at.x and doc.state.model.posOf(v).y == at.y) return sp.layerIndex(doc.state.model.layerOf(space, v.id));
    }
    return sp.layerIndex(.none);
}

/// What layer `li` of space `space` does not draw.
fn layerHidden(space: usize, li: ?usize) Tags {
    const i = li orelse return .{};
    if (space >= doc.state.model.spaces.items.len or i >= doc.state.model.spaces.items[space].layers.items.len) return .{};
    return doc.state.model.layerLook(space, i).hidden;
}

/// Whether text that is not ink (`TileRegion.annotation`) is drawn in
/// `parent`: in a sketch's own space, unless its layer hides it.
pub fn annotationShown(parent: layout.model.Parent) bool {
    const si = switch (parent) {
        .space => |s| s,
        .panel => return false,
    };
    if (!doc.state.model.isHome(si)) return false;
    const ski = doc.state.model.sketchIndex(refId(doc.state.model.spaces.items[si].home)) orelse return false;
    return layerHidden(si, sketchLayer(si, ski, .{ .x = 0, .y = 0 })).showsTag(.annotation);
}

/// Layer `li` of space `space` hides `hidden`: one step of the document's.
fn setLayerHidden(space: usize, li: usize, hidden: Tags) void {
    if (space >= doc.state.model.spaces.items.len or li >= doc.state.model.spaces.items[space].layers.items.len) return;
    var l = doc.state.model.layerLook(space, li);
    if (l.hidden.eql(hidden)) return;
    l.hidden = hidden;
    app.act(.setLayer, .{ space, li, doc.state.model.nameOf(doc.state.model.spaces.items[space].layers.items[li]), l }) catch {};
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
    var p = SkPlace.of(doc.state.model.sketchIndex(refId(v.sketch)) orelse return null, doc.state.model.posOf(v)) orelse return null;
    p.view = v.id;
    if (doc.state.model.shownMap(v.id)) |x| if (!canvas_select.moves(x)) {
        p.map = x;
    };
    // A view is a use: it shows the sketch as last accepted.
    p.sketch = p.item.used();
    p.hidden = layerHidden(space, doc.state.model.spaces.items[space].layerIndex(doc.state.model.layerOf(space, v.id)));
    return p;
}

pub fn skItem() ?SkPlace {
    const r = doc.sketch_edit orelse return null;
    var p = SkPlace.of(r.sketch, r.at) orelse return null;
    p.hidden = layerHidden(r.space, sketchLayer(r.space, r.sketch, r.at));
    return p;
}

/// The sketch being edited as it is shown: a tool's trial while one is
/// under way, else the document's. To read, not to change: what is changed
/// goes to the document's, by an action.
pub fn skShown() ?SkPlace {
    var p = skItem() orelse return null;
    const m = sketch_run.trial() orelse return p;
    // What is chosen is named by place: only where the trial's geometry
    // still stands in the same places.
    const was = p.sketch.geometry.items;
    const now = m.sketch.geometry.items;
    if (now.len < was.len or m.sketch.constraints.items.len < p.sketch.constraints.items.len) return p;
    for (was, now[0..was.len]) |a, b| if (std.meta.activeTag(a.kind) != b.kind) return p;
    p.sketch = m.sketch;
    return p;
}

/// The analysis of the sketch as shown (`skShown`): a trial's comes with
/// it, made off the event thread.
pub fn skShownAnalysis() ?skl.solver.Analysis {
    if (sketch_run.trial()) |m| if (m.analysis) |x| return x;
    return skAnalysis();
}

pub fn skLocal(it: SkPlace, p: geom.Point) geom.Point {
    if (it.map) |m| if (m.inverse()) |back| return back.apply(p);
    return .{ .x = p.x - it.at.x, .y = p.y - it.at.y };
}

/// Where point `p` of sketch `it` is on the screen, however far off it.
pub fn skAt(area: dvui.Rect.Physical, it: anytype, p: geom.Point) in_view.Px {
    if (@TypeOf(it) == SkPlace) if (it.map) |m| return doc.state.view.at(area, m.apply(p));
    return doc.state.view.at(area, .{ .x = p.x + it.at.x, .y = p.y + it.at.y });
}

/// The same for a mark of the screen's own size (`View.toPx`).
pub fn skPx(area: dvui.Rect.Physical, it: anytype, p: geom.Point) dvui.Point.Physical {
    return in_view.physical(skAt(area, it, p));
}

pub fn skAnalysis() ?skl.solver.Analysis {
    const it = skItem() orelse return null;
    if (doc.sk_an != null and !signals.changed(it.item.id, doc.sk_an_rev)) return doc.sk_an;
    if (doc.sk_an_arena) |*ar| ar.deinit();
    doc.sk_an_arena = .init(doc.state.gpa);
    doc.sk_an = it.sketch.analyse(doc.state.gpa, doc.sk_an_arena.?.allocator()) catch null;
    doc.sk_closed = skClosed(it.sketch, doc.sk_an_arena.?.allocator());
    doc.sk_an_rev = signals.turn();
    return doc.sk_an;
}

/// The areas of `s` closed for certain (their curves' joins held), each
/// by its curves, to fill.
pub fn skClosed(s: *const skl.Sketch, a: std.mem.Allocator) []curves.Shown {
    const bounds = skl.enclosed.curves(s, a) catch return &.{};
    const areas = skl.pieces.closedAreas(s, a, bounds) catch return &.{};
    const out = a.alloc(curves.Shown, areas.len) catch return &.{};
    for (areas, out) |f, *o| {
        const w = a.alloc(geom.Wire, 1) catch return &.{};
        w[0] = .{ .segments = f.segments };
        o.* = .of(.{ .wires = w });
    }
    return out;
}

/// Edits the sketch view `ref` shows, in the sketch's own space (the
/// owner, 2026-12-01: sketches are not made or edited on a canvas; a
/// view there shows one).
pub fn editInOwnSpace(ref: SketchRef) void {
    const v = doc.state.model.sketchView(ref.space, ref.index) catch return;
    app.open_sketch_pending = doc.state.model.sketchIndex(refId(v.sketch)) orelse return;
    redraw.ask();
}

pub fn enterSketch(ref: SketchRef) void {
    const v = doc.state.model.sketchView(ref.space, ref.index) catch return;
    enterSketchAt(doc.state.model.sketchIndex(refId(v.sketch)) orelse return, ref.space, doc.state.model.posOf(v));
    doc.state.context = .{ .sketch = .{ .space = ref.space, .index = ref.index } };
}

/// Edits sketch `index` with its origin at `at` in space `space`.
pub fn enterSketchAt(index: usize, space: usize, at: geom.Point) void {
    doc.sketch_edit = .{ .sketch = index, .space = space, .at = at };
    doc.shown_space = space;
    doc.state.tool = .select;
    sketch_tools.sk_tool = .none;
    sketch_tools.sk_xf = false;
    sketch_pick.sk_nhits = 0;
    doc.sk_sel.clearRetainingCapacity();
    sketch_tools.as_drawn = .{};
    doc.sk_clicked.clearRetainingCapacity();
    doc.sk_lock = null;
    sketch_draw.sk_summary = false;
    doc.sk_dim = null;
    doc.sk_an_rev = 0;
    doc.selection.clearRetainingCapacity();
    writing.leave();
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    app.tell("Sketch mode: draw from the palette; Tab locks the pointer; Enter shows the summary. ");
}

/// Finish (accept and leave): the sketch's changes accepted and its
/// editing left; edited in its own space, that space's tab closes too
/// (at the next frame's start) and the next tab comes up.
pub fn finishSketch() void {
    const home: ?usize = if (doc.sketch_edit) |r| (if (doc.state.model.isHome(r.space)) r.space else null) else null;
    leaveSketch();
    if (home) |h| doc.close_home = h;
}

/// The sketch being edited accepted and made a panel on the canvas (begun
/// if there is none), shown there and chosen: how work begun with a sketch
/// becomes something to make.
pub fn makePanel() void {
    const r = doc.sketch_edit orelse return;
    if (r.sketch >= doc.state.model.sketches.items.len) return;
    const id = doc.state.model.sketches.items[r.sketch].id;
    leaveSketch();
    const m = &doc.state.model;
    if (m.canvasIndex()) |ci| {
        const leaf = app.vl.leafOf(app.vl.active) orelse return;
        _ = app.openInWindow(leaf, .{ .target = app.spaceTarget(ci) }, ci, false);
    } else app.startPartCanvas(m.units);
    const ci = m.canvasIndex() orelse return;
    const pi = app.act(.insertSketchPanel, .{ ci, m.sketchIndex(id) orelse return, .{ .x = 0, .y = 0 } }) catch |err| {
        openHome(m.homeOf(id) orelse return);
        app.tell(if (err == error.NotEnclosed) "Only a sketch with a closed outline makes a panel: close its outline first. " else "The panel was not made. ");
        return;
    };
    doc.state.context = .{ .panel = pi };
    app.tell("The sketch is a panel on the canvas now; its edge follows the sketch. ");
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
    sketch_draw.sk_summary = false;
    doc.sk_dim = null;
    doc.sk_lock = null;
    sketch_run.drop();
    sketch_events.sk_pan = null;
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
    }
    new_drawing = true;
    redraw.ask();
}

pub var new_drawing = false;

pub fn newSketchInOwnSpace() void {
    const idx = app.act(.newSketch, .{}) catch {
        app.tell("The sketch was not started. ");
        return;
    };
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

/// Shows sketch space `home` in the active window (its tab, or a new
/// one); showing it starts editing its sketch (`followHome`).
pub fn openHome(home: usize) void {
    if (doc.sketch_edit != null) leaveSketch();
    const leaf = app.vl.leafOf(app.vl.active) orelse return;
    _ = app.openInWindow(leaf, .{ .target = app.spaceTarget(home) }, home, false);
    // The context the sketch: the shown space follows the context, and
    // the canvas's would take it back.
    if (doc.state.model.sketchIndex(refId(doc.state.model.spaces.items[home].home))) |ski| doc.state.context = .{ .sketch_def = ski };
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
        const ski = doc.state.model.sketchIndex(refId(doc.state.model.spaces.items[doc.shown_space].home)) orelse return;
        enterSketchAt(ski, doc.shown_space, .{ .x = 0, .y = 0 });
        app.tell("The sketch in its own space: draw from the ribbon; U updates its uses. ");
    } else if (doc.sketch_edit) |r| if (doc.state.model.isHome(r.space)) leaveSketch();
}

/// Figure `fi`'s marks as the sketch editor shows them: pending, else
/// its own.
pub fn skMarks(fi: usize) layout.figure.Marks {
    const f = doc.state.model.figures.items[fi].*;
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
    sketch_run.drop();
    app.tell("The sketch's changes since the last update are discarded. ");
}

/// Why the last sketch edit was refused, shown before the sketch's
/// readout (which is written every frame) until `sk_note_until`.
pub var sk_note: []const u8 = "";

pub var sk_note_until: i128 = 0;

/// Tells `text`, kept in the status line over the readout for a while: what
/// a tool wants next, or why it did nothing.
pub fn tellKept(text: []const u8) void {
    app.tell(text);
    sk_note = doc.state.status;
    sk_note_until = platform.monotonicNs() + 5 * std.time.ns_per_s;
}

/// While set, edits are one undo step with those before under the same key.
pub var sk_edit_merge: ?u64 = null;

pub fn skEdit(edit: layout.model.SketchEdit) ?u32 {
    const r = doc.sketch_edit orelse return null;
    const done = if (sk_edit_merge) |k| app.actM(k, .editSketchDraft, .{ r.sketch, edit }) else app.act(.editSketchDraft, .{ r.sketch, edit });
    if (done) |_| skSayWhatGave() else |_| {}
    return done catch |err| {
        defer {
            sk_note = doc.state.status;
            sk_note_until = platform.monotonicNs() + 5 * std.time.ns_per_s;
        }
        app.tell(switch (err) {
            error.NotConstruction => "Infinite lines and rays are construction only. ",
            error.WrongKind, error.NoSuchPoint => "That constraint does not fit what is selected. ",
            error.Sealed => "Part of an object: change it in its properties, or constrain it to geometry outside it. ",
            else => "That change could not be made. ",
        });
        return null;
    };
}

/// After an edit: which object parameters gave so the constraints could
/// hold (Mnemopyx 2026-12-21: say what gave), or that a value would have
/// turned an object inside out and was not taken.
pub fn skSayWhatGave() void {
    const it = skItem() orelse return;
    const last = &it.sketch.last;
    if (last.no_room) {
        app.sayFmt(.warning, "That leaves an object's straight sides no length (too small for its corners): not taken. Make its radius smaller first. ", .{});
        return;
    }
    if (last.turned_over) {
        app.sayFmt(.warning, "That would turn an object inside out: not taken. ", .{});
        return;
    }
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    var n: usize = 0;
    for (last.whatGave()) |g| {
        const grp = it.sketch.groups.get(g.object) catch continue;
        const p = grp.param(g.param) orelse continue;
        w.print("{s}{s} {s}", .{ if (n == 0) "" else ", ", grp.typeName(), p.name }) catch break;
        n += 1;
    }
    if (n == 0) return;
    app.sayFmt(.info, "Changed to fit: {s}. ", .{w.buffered()});
}

/// Whether the sketch being edited is drawn on a canvas or frame (where
/// its box is its container), not in its own space.
pub fn skOnWorkspace() bool {
    const r = doc.sketch_edit orelse return false;
    return !doc.state.model.isHome(r.space);
}
