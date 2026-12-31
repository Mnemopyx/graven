//! The canvas's side of the tool kit (`lib/tools/canvas`, docs/tools.md):
//! presses, the pointer and escape given to the one `Session` as events,
//! and what it makes shown, then given to the document. Nothing here knows
//! one tool from another but for what is chosen after; a tool is a file in
//! `lib/tools/canvas`.
//!
//! What is under way is shown by putting the document it makes in the
//! document's place (`trial`), the real one kept beside it; it is put back
//! when the tool is let go of. Nothing is in the history until the last
//! answer.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const writing = @import("../writing.zig");
const clipboard = @import("../clipboard.zig");
const following = @import("../following.zig");
const off_thread = @import("../off_thread.zig");
const gen_objects = @import("../gen_objects.zig");
const placed_models = @import("../placed_models.zig");
const flow_view = @import("../flow/root.zig");
const sketch_run = @import("../sketch/run.zig");
const project_tool = @import("../view3d/project_tool.zig");
const canvas_arrays = @import("arrays.zig");
const canvas_dims = @import("dims.zig");
const canvas_figures = @import("figures.zig");
const canvas_groups = @import("groups.zig");
const canvas_layers = @import("layers.zig");
const canvas_panel_edit = @import("panel_edit.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_pointer = @import("pointer.zig");
const canvas_select = @import("select.zig");
const canvas_snap = @import("snap.zig");
const canvas_transform = @import("transform.zig");
const canvas_values = @import("values.zig");
const i18n = @import("../i18n.zig");
const geom = layout.geom;
const constrain = layout.constrain;
const ext_tools = @import("../ext_tools.zig");
const kit = tools.canvas;
const Point = geom.Point;
const ObjectId = layout.model.ObjectId;

comptime {
    for (std.enums.values(app.Tool)) |t| if (t != .select and t != .extension and kit.byName(@tagName(t)) == null)
        @compileError("canvas tool '" ++ @tagName(t) ++ "' is to be made with the kit: a file in lib/tools/canvas and a line in its `all` (docs/tools.md)");
}

var made: ?kit.Session = null;
/// The document the session is about.
var about: u64 = 0;

/// The document as it is, while one being tried is in its place.
var trial: ?layout.Model = null;
/// The highest revision a tried document has had: the next is above it, as
/// what is worked out from a document is kept by its revision.
var top: u64 = 0;

/// Documents that were in its place until this frame: what was laid out
/// from them may still be read until it is laid out again.
var retired: std.ArrayList(layout.Model) = .empty;

/// Where the pointer was last, canvas mm.
var pointer: ?Point = null;
/// The press under way is the kit's; where it was, in device pixels, on
/// the canvas and as answered.
pub var pressed = false;
var pressed_px: dvui.Point.Physical = .{};
var pressed_at: Point = .{ .x = 0, .y = 0 };
var strayed = false;
/// The box of what is held, as it was pressed, canvas mm.
var held_box: geom.Box = .empty;
/// The engagement point held, if it was one.
pub var engaged: ?canvas_select.EngageHit = null;
/// The sketch whose points the Hole tool's holes are at, once one is made;
/// chosen again, it begins others.
var holes: ObjectId = .none;
/// The tool an extension made, while `.extension` is the one chosen, and what
/// it keeps from one use to the next.
var of_extension: ?*const kit.Tool = null;
var memory: []const u8 = "";
/// What it last offered to be set to, until taken, or something is made: it
/// stays while the pointer goes to where it is offered (the HUD).
var offered: kit.Suggestion = .{};
var offered_turn: u64 = 0;
/// The feature the constrain tool was given first.
var first_feature: ?canvas_select.FeatureHit = null;

fn session() *kit.Session {
    if (made == null) made = .init(doc.state.gpa, off_thread.host());
    return &made.?;
}

/// At the end, before the host it works on.
pub fn deinit() void {
    drop();
    laidOut();
    retired.clearAndFree(doc.state.gpa);
    if (made) |*s| s.deinit();
    made = null;
}

/// Another document, or another way of working: whatever is under way goes.
pub fn drop() void {
    putBack();
    if (made) |*s| s.drop();
    letGo();
}

/// Nothing is held any more.
fn letGo() void {
    pressed = false;
    if (engaged != null) doc.engage_lock = null;
    engaged = null;
}

fn kitTool(t: app.Tool) ?*const kit.Tool {
    return switch (t) {
        .select => null,
        .extension => of_extension,
        inline else => |x| comptime kit.byName(@tagName(x)),
    };
}

/// The kit's tool in use: panel editing has one of its own.
fn inUse() ?*const kit.Tool {
    return if (doc.panel_edit != null) &kit.stamp else kitTool(doc.state.tool);
}

/// The tool chosen is the session's too.
fn sync() *kit.Session {
    const s = session();
    if (about != doc.doc_generation) {
        drop();
        about = doc.doc_generation;
    }
    const want = inUse();
    const has = s.chosen();
    if (want != has and !(want == null and has.?.held)) s.choose(want);
    return s;
}

/// Tool `t` chosen, from its first question; `first` is already answered.
pub fn choose(t: app.Tool, first: ?kit.Answer) void {
    settle();
    holes = .none;
    memory = "";
    offered = .{};
    doc.state.tool = t;
    const s = sync();
    s.choose(kitTool(t));
    if (first) |a| _ = s.answer(view(), a);
}

/// The constrain tool, its first feature given.
pub fn constrainFrom(f: canvas_select.FeatureHit) void {
    choose(.constrain, .{ .at = f.p0, .on = .{ .feature = f.end } });
    first_feature = f;
}

/// Tool `t` chosen, or let go of when it is.
pub fn toggle(t: app.Tool) void {
    choose(if (doc.state.tool == t) .select else t, null);
}

/// An extension's tool chosen, or let go of when it is.
pub fn toggleExtension(t: *const kit.Tool) void {
    if (extensionTool() == t) return choose(.select, null);
    of_extension = t;
    choose(.extension, null);
}

/// The extension's tool in use, if one is.
pub fn extensionTool() ?*const kit.Tool {
    return if (doc.state.tool == .extension) of_extension else null;
}

/// Its name.
pub fn extensionTitle() []const u8 {
    return if (extensionTool()) |t| ext_tools.titleOf(t) else "";
}

/// What the tool in use asks now.
pub fn asked() []const u8 {
    const s = if (made) |*x| x else return "";
    return if (s.question()) |q| q.ask else "";
}

// The document, and the one tried ------------------------------------------

/// The document as it is, whatever is shown in its place.
fn truth() *layout.Model {
    if (following.document()) |m| return m;
    return if (trial) |*m| m else &doc.state.model;
}

/// The document as it is, to be written: never what is being tried.
pub fn committed() *const layout.Model {
    return truth();
}

pub fn trying() bool {
    return trial != null;
}

/// `m` in the document's place; what was there goes, or is `trial`.
fn putInPlace(m: layout.Model) void {
    top = @max(top, doc.state.model.revision, truth().revision) + 1;
    doc.state.model = m;
    doc.state.model.revision = top;
}

/// What was made is shown in the document's place.
fn show(x: *kit.Made) void {
    const m = x.handOver() orelse return;
    const was = doc.state.model;
    putInPlace(m);
    if (trial == null) trial = was else retire(was);
}

fn retire(m: layout.Model) void {
    retired.append(doc.state.gpa, m) catch {
        var x = m;
        x.deinit();
    };
}

/// Once what is shown has been laid out: nothing reads those before it.
pub fn laidOut() void {
    for (retired.items) |*m| m.deinit();
    retired.clearRetainingCapacity();
}

fn putBack() void {
    const m = trial orelse return;
    retire(doc.state.model);
    putInPlace(m);
    trial = null;
    canvas_snap.snap_guide = .{};
}

/// `f` with the document as it is in its place: what is dragged snaps to
/// what is there, not to where the drag has put things.
fn ofTruth(comptime f: anytype, args: anytype) @TypeOf(@call(.auto, f, args)) {
    if (trial) |*m| std.mem.swap(layout.Model, m, &doc.state.model);
    defer if (trial) |*m| std.mem.swap(layout.Model, m, &doc.state.model);
    return @call(.auto, f, args);
}

/// Before anything else changes the document: what is being tried goes.
pub fn settle() void {
    following.out();
    if (trial == null) return;
    _ = session().escape(.cancel);
    putBack();
    letGo();
}

fn view() kit.Session.View {
    return .{ .of = truth(), .rev = truth().revision, .conditions = .{ .options = options(), .chosen = if (doc.state.tool == .paste) clipboard.placingObjects().ids else doc.selection.items } };
}

fn options() kit.Options {
    const a = &app.array_tool;
    var o: kit.Options = .{
        .space = doc.shown_space,
        .layer = canvas_layers.newObjectLayer(),
        .stamp = if (canvas_panel_edit.target()) |t| .{ .parent = t.parent, .grid = t.grid, .stamp = t.stamp } else null,
        .steps = dvui.currentWindow().modifiers.shift(),
        .shape = switch (app.shape_kind) {
            .rect => .rect,
            .rounded => .round_rect,
            .circle => .circle,
            .ellipse => .ellipse,
            .polygon => .polygon,
        },
        .sides = app.shape_sides,
        .polar = a.polar,
        .cols = a.cols,
        .rows = a.rows,
        .around = a.around,
        .rings = a.rings,
        .sweep = a.sweep,
        .holes = holes,
        .memory = memory,
        .settings = if (extensionTool()) |t| ext_tools.settingsOf(t) else "",
        .figure = doc.insert_figure,
        // (One only being tried is not the document's yet.)
        .sketch = if (project_tool.projSketch()) |k| if (k < truth().sketches.items.len) truth().sketches.items[k].id else .none else .none,
        .target = canvas_transform.target(),
        .turns = canvas_transform.xf_mode,
        .measure = canvas_pointer.constrain_measure,
        .reach = canvas_dims.dimReach(),
    };
    if (doc.state.tool == .paste) {
        const p = clipboard.placingObjects();
        o.taken = p.at;
        o.cut = p.cut;
        o.copied = p.serial;
    }
    switch (doc.state.context) {
        .panel => |pi| if (pi < truth().panels.items.len) {
            o.on = truth().panels.items[pi].id;
            o.space = truth().spaceOf(pi);
        },
        .space => |si| o.space = si,
        else => {},
    }
    if (doc.state.tool == .add_tracks) {
        canvas_arrays.validTracksSizeTo();
        const t = &app.tracks_tool;
        o.tracks = .{ .major = t.major, .kind = t.kind };
        switch (t.size_to) {
            .prototype => |id| o.tracks.prototype = id,
            .style => |id| {
                o.tracks.style = id orelse doc.state.label_style;
                o.tracks.pitch = canvas_arrays.styleLinePitch(id) orelse 0;
                o.tracks.step = app.text_track_step;
            },
        }
    }
    return o;
}

// Events ---------------------------------------------------------------------

/// The pointer is at canvas point `p` (null: off the canvas).
pub fn point(p: ?Point, px: dvui.Point.Physical) void {
    pointer = p;
    const d = @max(@abs(px.x - pressed_px.x), @abs(px.y - pressed_px.y));
    if (pressed and d > 3 * dvui.windowNaturalScale()) strayed = true;
}

/// Where a click at `p` is, as an answer to a question of kind `k`.
fn answerOf(k: kit.Kind, p: Point) ?kit.Answer {
    return switch (k) {
        .place => .{
            .at = canvas_values.place(ofTruth(canvas_snap.snap, .{p})),
            .pointed = if (doc.state.tool == .extension) p else null,
            .on = if (doc.state.tool == .insert_figure) if (ofTruth(canvas_figures.panelUnderForFigure, .{p})) |pi| .{ .panel = truth().panels.items[pi].id } else .nothing else .nothing,
        },
        .free, .grip => .{ .at = p },
        .goes => .{ .at = ofTruth(goesTo, .{p}) },
        .feature => .{ .at = p, .on = if (doc.constrain_hover) |h| .{ .feature = h.end } else .nothing },
        // Answered in a 3D view (`answerFace`).
        .face => null,
        .node => .{ .at = p, .on = if (canvas_panel_edit.nodeAt(p)) |n| .{ .node = n } else .nothing },
        .track => .{ .at = p, .on = if (canvas_select.trackUnder(p)) |t| .{ .track = .{ .parent = t.parent, .region = t.region } } else .nothing },
    };
}

/// A press at `p` with a tool chosen: an answer to what it asks.
pub fn press(p: Point, px: dvui.Point.Physical) void {
    const s = sync();
    const v = view();
    pressed = true;
    // (Its release is no click, whatever comes of the tool before it.)
    doc.state.press_consumed = true;
    pressed_px = px;
    pressed_at = p;
    strayed = false;
    const k = if (s.making) (s.chosen() orelse return).question(&.{}, &v.conditions.options).?.kind else (s.run.question(&v.conditions.options) orelse return).kind;
    if (k == .place and s.run.n == 0 and !startsHere(p)) return;
    if (k == .feature and doc.constrain_hover == null) return;
    if (k == .feature and s.run.n == 0) doc.constrain_batch = null;
    const a = answerOf(k, p) orelse return;
    const n = s.run.n;
    if (s.answer(v, a)) |why| return app.tell(why);
    if (k == .feature and n == 0) first_feature = doc.constrain_hover;
}

/// What is being placed put where the values typed for it have it: Enter.
pub fn place() void {
    const s = sync();
    const p = pointer orelse return;
    // (A press held ends where it is let go.)
    if (pressed or placing() == null) return;
    const a = answerOf(.place, p).?;
    if (s.run.n == 0 and !startsHere(a.at)) return;
    if (s.answer(view(), a)) |why| app.tell(why);
}

/// The tool in use, if one is.
pub fn using() ?*const kit.Tool {
    return if (made) |*s| s.run.tool else null;
}

/// The question a place is asked for by, if one is now.
pub fn placing() ?kit.Question {
    const s = if (made) |*x| x else return null;
    const t = s.run.tool orelse return null;
    if (t.held or s.making) return null;
    const q = s.question() orelse return null;
    return if (q.kind == .place) q else null;
}

/// Where a click now would put it.
pub fn aimed() ?Point {
    if (placing() == null) return null;
    return (answerOf(.place, pointer orelse return null) orelse return null).at;
}

/// How many of what the tool in use makes several of.
pub fn counted() ?kit.Counted {
    const f = (using() orelse return null).count orelse return null;
    var o = options();
    return f(&o, 0);
}

/// [ and ]: `by` more of it; false: it does not. (What is being drawn
/// follows: its options are part of a preview's key.)
pub fn count(by: i32) bool {
    const f = (using() orelse return false).count orelse return false;
    var o = options();
    const c = f(&o, by) orelse return false;
    app.array_tool.cols = o.cols;
    app.array_tool.around = o.around;
    app.shape_sides = o.sides;
    app.tellFmt("{s}: {d}. ", .{ i18n.text(c.what), c.n });
    return true;
}

/// + and -: an extension's tool, one step on in what its keys go through;
/// false: it has nothing of the kind.
pub fn resize(up: bool) bool {
    const t = extensionTool() orelse return false;
    if (!ext_tools.step(t, up)) return false;
    offered = .{};
    return true;
}

/// What the tool in use offers to be set to, if anything.
pub fn suggestion() ?[]const u8 {
    return if (extensionTool() != null and offered.text.len > 0) offered.text else null;
}

/// It is set so; false: nothing is offered.
pub fn takeSuggestion() bool {
    if (suggestion() == null) return false;
    ext_tools.set(extensionTool().?, offered.set);
    offered = .{};
    return true;
}

/// The face `f`, touched at `p`, for the tool chosen: a click in a 3D view.
pub fn answerFace(p: Point, f: kit.Face) void {
    const s = sync();
    if (s.answer(view(), .{ .at = p, .on = .{ .face = f } })) |why| app.tell(why);
}

/// Whether something new can start at `p`: with a panel chosen, on it.
fn startsHere(p: Point) bool {
    return switch (doc.state.tool) {
        .add_art, .add_array, .add_tracks => switch (doc.state.context) {
            .panel => |pi| ofTruth(canvas_pick.panelHolds, .{ pi, p }) or no("Start on the panel chosen, or choose the canvas first. "),
            .space => true,
            else => no("Choose the canvas or a panel first. "),
        },
        else => true,
    };
}

fn no(why: []const u8) bool {
    app.tell(why);
    return false;
}

/// A press at `p` took hold of `on`: whether it can be moved. `box` is
/// what snaps as it goes, canvas mm.
pub fn hold(on: kit.On, p: Point, px: dvui.Point.Physical, box: geom.Box) bool {
    return begin(&kit.drag, .{ .at = p, .on = on }, px, box);
}

/// A box begun at `p`, to choose what is in it.
pub fn holdBox(p: Point, px: dvui.Point.Physical) void {
    _ = begin(&kit.box, .{ .at = p }, px, .empty);
}

fn begin(t: *const kit.Tool, a: kit.Answer, px: dvui.Point.Physical, box: geom.Box) bool {
    settle();
    const s = sync();
    s.choose(t);
    pressed = s.answer(view(), a) == null;
    if (!pressed) s.choose(null) else doc.state.press_consumed = true;
    pressed_px = px;
    pressed_at = a.at;
    strayed = false;
    held_box = box;
    return pressed;
}

/// What is chosen held at `p`, all of it.
pub fn holdChosen(p: Point, px: dvui.Point.Physical) bool {
    var all: geom.Box = .empty;
    for (doc.selection.items) |id| all = all.join(canvas_select.containerBox(id) orelse continue);
    return hold(.chosen, p, px, all);
}

/// What is held being at `p` had it not snapped: where it goes.
fn goesTo(p: Point) Point {
    const h = held() orelse return p;
    const dx = p.x - h.at.x;
    const dy = p.y - h.at.y;
    const b = held_box;
    canvas_snap.snap_guide = .{};
    const by: Point = switch (h.on) {
        // Placed, or bent, where the pointer is.
        .dimension, .path, .nothing, .feature, .track, .face, .node => return p,
        .chosen => canvas_snap.snapMove(b, dx, dy, 0, 2, doc.selection.items),
        .generated => canvas_snap.snapMove(b, dx, dy, 0, 2, &.{}),
        .model => canvas_snap.snapMove(b, dx, dy, 0, 2, &.{}),
        .panel => |id| canvas_snap.snapMove(b, dx, dy, 0, 0, &.{id}),
        .object => |o| blk: {
            const sn = canvas_snap.dragSnapper(&.{o.id});
            const tol = canvas_snap.snapTol();
            // Its edges and middle, else the point of it held, to the grid.
            const from = if (engaged) |e| e.at else h.at;
            var d: Point = .{ .x = if (o.x) dx else 0, .y = if (o.y) dy else 0 };
            const m: geom.Box = .{ .x0 = b.x0 + d.x, .x1 = b.x1 + d.x, .y0 = b.y0 + d.y, .y1 = b.y1 + d.y };
            if (o.x) if (sn.axis(false, &.{ m.x0, (m.x0 + m.x1) / 2, m.x1 }, .{ m.y0, m.y1 }, tol) orelse sn.gridAxis(from.x + d.x)) |t| {
                d.x += t.shift;
                canvas_snap.snap_guide.x = t.guide;
            };
            if (o.y) if (sn.axis(true, &.{ m.y0, (m.y0 + m.y1) / 2, m.y1 }, .{ m.x0, m.x1 }, tol) orelse sn.gridAxis(from.y + d.y)) |t| {
                d.y += t.shift;
                canvas_snap.snap_guide.y = t.guide;
            };
            break :blk d;
        },
        // The edges it moves, each onto what is near it.
        .edges => |o| blk: {
            const mv: []const ObjectId = &.{o.id};
            const e = o.edges;
            var d: Point = .{ .x = 0, .y = 0 };
            if (e.left or e.right) {
                const x = if (e.left) b.x0 else b.x1;
                d.x = canvas_snap.snapEdge(x + dx, false, .{ b.y0, b.y1 }, mv) - x;
            }
            if (e.bottom or e.top) {
                const y = if (e.bottom) b.y0 else b.y1;
                d.y = canvas_snap.snapEdge(y + dy, true, .{ b.x0, b.x1 }, mv) - y;
            }
            break :blk d;
        },
    };
    return .{ .x = h.at.x + by.x, .y = h.at.y + by.y };
}

/// The press let go of, the pointer at `p`.
pub fn release(p: Point, px: dvui.Point.Physical) void {
    point(p, px);
    pressed = false;
    doc.state.press_consumed = false;
    const s = session();
    const v = view();
    const t = s.chosen() orelse return;
    const first = (t.question(&.{}, &v.conditions.options) orelse return).kind;
    const k: kit.Kind = if (s.making) (if (first == .node) first else .free) else (s.run.question(&v.conditions.options) orelse return).kind;
    // Let go where it was pressed, it is a click there, which snaps.
    const a = answerOf(if (!strayed and t.click == .both and k != .node) .place else k, p) orelse return;
    if (s.release(v, a, if (strayed) -1 else std.math.inf(f64))) |c| clicked(c);
    if (s.refused) |why| {
        app.tell(why);
        // (Off the grid: a tile is dragged out or not at all.)
        if (k == .node) _ = s.escape(.cancel);
    }
    s.refused = null;
    if (!s.making) letGo();
}

/// What was pressed at `a` was let go of there: a click on it.
fn clicked(a: kit.Answer) void {
    letGo();
    switch (a.on) {
        .dimension => |d| canvas_dims.pickConstraint(d.id),
        .path => |p| canvas_dims.clickPath(p.parent, p.region, p.point, p.across),
        else => if (a.on == .nothing and canvas_select.primaryMod(dvui.currentWindow().modifiers)) canvas_pick.shiftClick(a.at) else canvas_pick.clickAt(a.at, pressed_px),
    }
}

/// Escape, for the tool chosen or what is held: whether there was one.
pub fn escape() bool {
    const s = sync();
    const t = s.run.tool orelse return false;
    _ = s.escape(sketch_run.escape_does);
    putBack();
    letGo();
    doc.constrain_hover = null;
    if (s.run.n == 0) doc.constrain_batch = null;
    if (s.run.tool == null and !t.held) doc.state.tool = .select;
    return true;
}

/// Undo asked for while something is being shown or made: that is what
/// goes.
pub fn undone() bool {
    const s = if (made) |*x| x else return false;
    if (!s.making and trial == null and !holding()) return false;
    // (Shown before a first click, it is nothing anyone did: the step before
    // is what is undone.)
    const begun = s.making or s.run.n > 0;
    _ = s.escape(.cancel);
    putBack();
    letGo();
    return begun;
}

// What others ask ------------------------------------------------------------

/// Something is held, moved yet or not.
pub fn holding() bool {
    return held() != null;
}

/// What is held, and where it was pressed.
pub fn held() ?kit.Answer {
    const s = if (made) |*x| x else return null;
    const t = s.run.tool orelse return null;
    return if (t.held and s.run.n > 0) s.run.given[0] else null;
}

/// Whether constraint `id`'s dimension is held.
pub fn holdsDimension(id: ObjectId) bool {
    const h = held() orelse return false;
    return h.on == .dimension and h.on.dimension.id == id;
}

/// Something held has moved.
pub fn dragging() bool {
    return holding() and (made.?.run.moved or made.?.making);
}

/// Something is under way that hides what hovering would show.
pub fn underWay() bool {
    return holding() or given().len > 0;
}

/// What is under way snaps where it goes.
pub fn snapping() bool {
    const s = if (made) |*x| x else return false;
    if (s.run.n == 0) return false;
    if (held()) |h| return dragging() and switch (h.on) {
        .dimension, .path, .nothing => false,
        else => true,
    };
    return if (s.making) true else (s.question() orelse return false).kind == .place;
}

/// Where a click now puts a hole, snapped, and the size it has: shown there
/// before it is one (`panels.drawHoles`).
pub fn nextHole() ?struct { at: Point, like: ?layout.model.FabHoles } {
    if (doc.state.tool != .hole) return null;
    const m = truth();
    const like = if (m.holeLayer(holes)) |h| m.panels.items[h.panel].part.fab.layers[h.layer].source.holes else null;
    return .{ .at = ofTruth(canvas_snap.snap, .{pointer orelse return null}), .like = like };
}

/// The answers given so far.
pub fn given() []const kit.Answer {
    const s = if (made) |*x| x else return &.{};
    return if (s.run.tool == null) &.{} else s.run.given[0..s.run.n];
}

/// The feature given first, while the second is asked for.
pub fn firstFeature() ?canvas_select.FeatureHit {
    return if (doc.state.tool == .constrain and given().len > 0) first_feature else null;
}

/// A box is being dragged out to choose what is in it: its corners.
pub fn boxed() ?geom.Box {
    const g = given();
    if (g.len == 0) return null;
    const t = made.?.run.tool.?;
    if (!t.only_chooses or (t.held and !dragging())) return null;
    return canvas_snap.dragBox(g[0].at, if (g.len > 1) g[1].at else pointer orelse return null);
}

/// The tracks being laid out, as last shown.
pub fn plan() ?kit.Plan {
    const s = if (made) |*x| x else return null;
    return if (s.shown) |m| m.plan else null;
}

/// What is under way moves what is held this far, as last answered or
/// snapped now.
pub fn goneBy() Point {
    const h = held() orelse return .{ .x = 0, .y = 0 };
    const to = if (made.?.run.n > 1) made.?.run.given[1].at else ofTruth(goesTo, .{pointer orelse return .{ .x = 0, .y = 0 }});
    return .{ .x = to.x - h.at.x, .y = to.y - h.at.y };
}

/// Work under way, or its result not taken yet.
pub fn busy() bool {
    return if (made) |*s| s.busy() else false;
}

/// Once a frame, before the document is laid out: the pointer followed,
/// and what is done shown, or given to the document.
pub fn tick() void {
    // (Elsewhere the canvas's tools are not in use.)
    if (!doc.part_open or doc.state.model.spaces.items.len == 0 or doc.sketch_edit != null) return drop();
    const s = sync();
    if (s.tick(view())) |o| switch (o) {
        .refused => |why| {
            putBack();
            app.tell(why);
        },
        .made => |m| {
            var x = m;
            defer x.drop();
            give(&x);
            const leaves = x.tool.after == .leave and s.chosen() == x.tool;
            s.handedOver(view());
            if (leaves and inUse() == x.tool) doc.state.tool = .select;
            if (!holding()) letGo();
        },
    };
    if (s.clicked) |a| {
        s.clicked = null;
        clicked(a);
    }
    if (s.refused) |why| {
        s.refused = null;
        app.tell(why);
    }
    // (An extension's is shown from before its first click: Graven does not
    // know what it makes, to draw it itself. So is what is pasted.)
    if (s.run.tool != null and (s.run.n > 0 or doc.state.tool == .extension or s.run.tool.?.pastes) and !s.making) {
        const v = view();
        const q = s.run.question(&v.conditions.options) orelse return;
        if (!s.run.tool.?.held or strayed)
            s.aim(v, if (pointer) |p| answerOf(q.kind, p) else null, if (strayed) -1 else std.math.inf(f64));
    }
    // What it shows, or nothing any more.
    if (s.shown) |*m| {
        // (Once from each: taken, it is not offered again by the same.)
        if (offered_turn != s.shown_turn and m.suggest.text.len > 0) offered = m.suggest;
        offered_turn = s.shown_turn;
        if (m.changes()) show(m) else putBack();
    } else if (!s.making) putBack();
}

/// The document given what was made, as one step.
fn give(x: *kit.Made) void {
    if (x.changes()) {
        const m = x.handOver() orelse return;
        retire(doc.state.model);
        putInPlace(m);
        if (trial) |was| retire(was);
        trial = null;
        doc.hist.adopt(&doc.state.model, &x.done) catch {
            // Not logged, it cannot stay either.
            doc.hist.rebuild(&doc.state.model) catch {};
            return app.tell("That change could not be recorded. ");
        };
    } else putBack();
    canvas_snap.snap_guide = .{};
    if (x.label_style) |id| doc.state.label_style = id;
    if (x.ask) |q| {
        const k = app.docUnits().perMm();
        doc.constrain_prompt = .{ .a = q.a, .b = q.b, .value = @round(@abs(q.value) * k * 10) / 10, .side = if (q.value < 0) -1 else 1, .batch = doc.constrain_batch != null };
    }
    if (std.mem.eql(u8, x.tool.name, "constrain")) {
        doc.constrain_hover = null;
        canvas_pointer.constrain_measure = false;
    }
    memory = x.memory;
    offered = .{};
    chooseAfter(x.choose);
    if (x.note.len > 0) app.tell(x.note);
}

/// What is chosen once it is made.
fn chooseAfter(c: kit.Choice) void {
    switch (c) {
        .nothing => {},
        .panel => |i| doc.state.context = .{ .panel = i },
        .holes => |h| {
            doc.state.context = .{ .panel = h.panel };
            holes = h.sketch;
        },
        .grid => |g| doc.state.context = .{ .grid = .{ .parent = g.parent, .index = g.index } },
        .guide => |g| {
            doc.state.context = .{ .guide = .{ .space = g.space, .index = g.index } };
            doc.selection.clearRetainingCapacity();
        },
        .art => |a| chosen(.{ .art = .{ .panel = a.panel, .index = a.index } }),
        .figure => |f| chosen(.{ .figure_place = .{ .space = f.space, .index = f.index } }),
        .track => |t| {
            // A text layout's new flow: the styles of the template chosen in
            // the tool's options (the Default), in the same undo step.
            if (app.tracks_tool.size_to == .style) flow_view.styleNewFlow(t.parent, t.region) catch {};
            // Empty tracks, the user fills them: the cursor waits at the
            // start.
            doc.state.context = .{ .region = .{ .parent = t.parent, .region = t.region } };
            writing.put(.{ .parent = t.parent, .region = t.region, .index = 0 });
        },
        .ref_plane => |id| doc.state.context = .{ .ref_plane = id },
        .generated => |id| doc.state.context = .{ .generated = id },
        .tile => |id| doc.state.context = .{ .tile = id },
        .path_point => |id| {
            doc.path_selected = id;
            doc.state.status = "";
        },
        .pasted => |p| clipboard.pasted(p.ids, p.of, p.at),
        .area => |b| {
            canvas_groups.selectArea(b);
            doc.last_click = null;
        },
    }
}

fn chosen(c: app.Context) void {
    doc.state.context = c;
    doc.selection.clearRetainingCapacity();
    if (canvas_levels.objectOfContext(c)) |id| doc.selection.append(doc.state.gpa, id) catch {};
}
