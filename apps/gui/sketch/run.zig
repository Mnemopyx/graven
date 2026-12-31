//! The sketch editor's side of the tool kit (`lib/tools`, docs/tools.md):
//! the pointer, the clicks and escape given to the one `Session` as events,
//! and what it makes given to the document. Nothing here knows one tool
//! from another; a tool is a file in `lib/tools`.

const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const i18n = @import("../i18n.zig");
const following = @import("../following.zig");
const off_thread = @import("../off_thread.zig");
const sketch_tools = @import("tools.zig");
const sketch_session = @import("session.zig");
const sketch_pick = @import("pick.zig");
const sketch_place = @import("place.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_captions = @import("captions.zig");
const sketch_draw = @import("draw.zig");
const sketch_events = @import("events.zig");
const sketch_ink = @import("ink.zig");
const clipboard = @import("../clipboard.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_snap = @import("../canvas/snap.zig");
const canvas_magnify = @import("../canvas/magnify.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const canvas_dims = @import("../canvas/dims.zig");
const canvas_transform = @import("../canvas/transform.zig");
const canvas_events = @import("../canvas/events.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const geom = layout.geom;
const skl = layout.model.sketch_;
const SkTool = sketch_tools.SkTool;

/// What is not made with the kit: no tool; the switch of "Offset as you draw";
/// and text, which puts a track in the sketch's space, not geometry in the
/// sketch (`captions.zig`). This list does not grow: a tool is made with
/// the kit.
const others = [_]SkTool{ .none, .draw_offset, .text };

comptime {
    @setEvalBranchQuota(20_000);
    for (std.enums.values(SkTool)) |t| {
        const other = std.mem.indexOfScalar(SkTool, &others, t) != null;
        if (other == (tools.byName(@tagName(t)) != null))
            @compileError("sketch tool '" ++ @tagName(t) ++ "' is to be made with the kit: a file in lib/tools and a line in its `all` (docs/tools.md)");
    }
}

/// What escape does part way through a tool (Settings).
pub var escape_does: tools.Escape = .back;

var made: ?tools.Session = null;

/// The document and sketch the session is about.
var about: struct { doc: u64 = 0, sketch: usize = 0 } = .{};

/// The press under way is a held tool's; where it was.
pub var pressed = false;
var pressed_at: geom.Point = .{ .x = 0, .y = 0 };
/// It is taken where the pointer is, not where that snaps.
var pressed_free = false;
/// What is held is held by the Transform tool.
var turning = false;

fn session() *tools.Session {
    if (made == null) made = .init(doc.state.gpa, off_thread.host());
    return &made.?;
}

/// At the end, before the host it works on.
pub fn deinit() void {
    if (made) |*s| s.deinit();
    made = null;
}

/// The sketch is left: whatever is under way goes.
pub fn drop() void {
    if (made) |*s| s.drop();
    pressed = false;
}

/// The kit's tool that `t` is, if it is one.
fn kitTool(t: SkTool) ?*const tools.Tool {
    return switch (t) {
        inline else => |x| comptime tools.byName(@tagName(x)),
    };
}

/// The tool the editor has chosen is the session's too.
fn sync() *tools.Session {
    const s = session();
    const index = if (doc.sketch_edit) |r| r.sketch else 0;
    if (about.doc != doc.doc_generation or about.sketch != index) {
        drop();
        about = .{ .doc = doc.doc_generation, .sketch = index };
        sketch_place.sk_touched = null;
    }
    const want = kitTool(sketch_tools.sk_tool);
    const has = s.chosen();
    if (want != has and !(want == null and has.?.held)) s.choose(want);
    return s;
}

/// Tool `t` chosen: from its first question, whatever was given before.
pub fn chose(t: SkTool) void {
    settled_at = null;
    sketch_place.sk_touched = null;
    if (made) |*s| if (kitTool(t)) |k| s.choose(k);
}

/// `more`: Ctrl is held, for what adds to what is there.
fn view(it: sketch_session.SkPlace, more: bool) tools.Session.View {
    const w = &sketch_tools.as_drawn;
    const now = chosen();
    const pasted = clipboard.toPlace();
    return .{ .of = it.sketch, .rev = doc.state.model.revision, .conditions = .{
        .construction = sketch_tools.sk_construction,
        .copies = if (w.offset) copiesNow() else .{},
        .options = options(more),
        .chosen = now.curves,
        .points = now.points,
        .clip = pasted.clip,
        .own = pasted.own,
    } };
}

fn options(more: bool) tools.Options {
    var o = sketch_tools.options;
    // The canvas's arrays have the same counts.
    o.cols = app.array_tool.cols;
    o.rows = app.array_tool.rows;
    o.sectors = app.array_tool.around;
    o.rings = app.array_tool.rings;
    o.area = sketch_ink.sk_area_level;
    // (Part way through a pattern of its own, it joins nothing.)
    o.joins = if (more and (clicks().len == 0 or made.?.making)) sketch_ink.sk_area_tess else null;
    o.zero = canvas_snap.snapTol();
    o.reach = canvas_dims.dimReach();
    o.stand_off = sketch_annotate.skStandOff();
    o.add = sketch_events.sk_press_shift;
    o.object = if (sketch_tools.sk_xf) app.skSelectedObject(sketch_session.skItem().?) else null;
    o.turns = canvas_transform.xf_mode;
    o.steps = dvui.currentWindow().modifiers.shift();
    o.orphans = o.steps;
    return o;
}

fn ctrlHeld() bool {
    return canvas_select.primaryMod(dvui.currentWindow().modifiers);
}

/// The linked copies "As you draw" has on.
pub fn copiesNow() tools.copies.Copies {
    const w = &sketch_tools.as_drawn;
    return .{
        .distance = if (!w.offset) 0 else if (w.other_side and !w.both) -w.distance else w.distance,
        .copies = sketch_tools.options.parallels,
        .both = w.both,
    };
}

/// The curves chosen, and the points of their own, each once (for this
/// frame).
fn chosen() struct { curves: []const skl.GeomId, points: []const skl.GeomId } {
    const a = dvui.currentWindow().arena();
    var curves: std.ArrayList(skl.GeomId) = .empty;
    var points: std.ArrayList(skl.GeomId) = .empty;
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId, const list = switch (p) {
            .curve => |c| .{ c, &curves },
            .piece => |f| .{ f.geom, &curves },
            .point => |r| if (r.role == .point) .{ r.geom, &points } else continue,
            else => continue,
        };
        if (std.mem.indexOfScalar(skl.GeomId, list.items, g) == null) list.append(a, g) catch break;
    }
    return .{ .curves = curves.items, .points = points.items };
}

/// How far a press may stray and still be a click, mm.
fn slack() f64 {
    return 3 / doc.state.view.ppm;
}

fn landed(pick: ?sketch_pick.SkPick) tools.On {
    return switch (pick orelse return .nothing) {
        .point => |r| .{ .point = r },
        .curve => |g| .{ .curve = g },
        .crossing => |x| .{ .crossing = x },
        .constraint => |c| .{ .constraint = c },
        else => .nothing,
    };
}

/// What the editor chooses, of what a tool does.
fn picked(on: tools.On) ?sketch_pick.SkPick {
    return switch (on) {
        .nothing => null,
        inline else => |x, tag| @unionInit(sketch_pick.SkPick, @tagName(tag), x),
    };
}

/// Place `p`, on what `l` says, as an answer to a question of kind `k`.
fn answerOf(k: tools.Kind, s: *const skl.Sketch, p: geom.Point, l: sketch_place.SkLanding) tools.Answer {
    const hits = sketch_pick.sk_hits[0..sketch_pick.sk_nhits];
    const under: tools.On = if (hits.len > 0) landed(hits[0].pick) else .nothing;
    var a: tools.Answer = .{ .at = p, .on = landed(l.on), .lie = l.lie, .like = l.like, .over = under, .kept = l.kept, .held = l.held };
    a.kept.meets = sketch_place.sk_auto.join == .apply;
    switch (k) {
        // The piece nearest the pointer itself: points near it are passed
        // over (a piece is often short, its ends in reach too).
        .piece => for (hits) |h| if (h.pick == .curve) {
            a.at = sketch_pick.sk_pointer orelse p;
            a.on = landed(h.pick);
            break;
        },
        .on_curve => for (hits) |h| if (h.pick == .curve) {
            a.on = landed(h.pick);
            a.at = sketch_place.skOnCurve(s, h.pick.curve, p);
            break;
        },
        // What is under the pointer, locked onto or not.
        .curve_end, .touch => if (a.on == .nothing) {
            a.on = under;
        },
        .centre => if (a.on == .nothing and under == .point) {
            a.on = under;
        },
        .line, .axis => for (hits) |h| if (h.pick == .curve and skl.symmetry.canReflect(s, h.pick.curve)) {
            a.on = landed(h.pick);
            break;
        },
        .side => a.free = dvui.currentWindow().modifiers.alt(),
        .place, .turn, .grip, .free => {},
    }
    if (sized() == .made) a.typed = sketch_place.skTypedDistance();
    if (turns()) a.typed_way = sketch_place.skTypedWay();
    return a;
}

/// Where something held is taken: the locked point, else the pointer
/// snapped; or, snapping to nothing, on the grid with Alt held (Mnemopyx
/// 2026-12-21), its step as the view shows it.
pub fn dragTo() ?geom.Point {
    if (pressed_free) {
        const p = sketch_pick.sk_pointer orelse return null;
        const step = canvas_events.nudgeStep(false);
        if (!dvui.currentWindow().modifiers.alt() or !(step > 0) or !std.math.isFinite(step)) return p;
        const it = sketch_session.skItem() orelse return p;
        return .{ .x = @round((p.x + it.at.x) / step) * step - it.at.x, .y = @round((p.y + it.at.y) / step) * step - it.at.y };
    }
    return sketch_place.skClickPoint();
}

/// A press at `p` with a tool chosen, landing on what `l` says: the answer
/// to what is asked, and let go elsewhere, the next as well (`release`).
/// `given`: what is asked was answered there already, by accepting.
pub fn pressTool(p: geom.Point, l: sketch_place.SkLanding, given: bool) void {
    if (!given) click(p, l);
    if (kitTool(sketch_tools.sk_tool) == null) return;
    pressed = true;
    pressed_at = sketch_pick.sk_pointer orelse p;
    pressed_free = false;
    turning = false;
}

/// A click at `p`, landing on what `l` says: the answer to what is asked.
pub fn click(p: geom.Point, l: sketch_place.SkLanding) void {
    if (sketch_tools.sk_tool == .text) return sketch_captions.skAddText(p, l.on);
    const it = sketch_session.skItem() orelse return;
    const s = sync();
    const v = view(it, sketch_events.sk_press_ctrl);
    const q = asking() orelse return;
    if (s.answer(v, answerOf(q.kind, it.sketch, p, l))) |why| {
        if (why.len > 0) sketch_session.tellKept(why);
        return;
    }
    if (s.gathered) |g| {
        s.gathered = null;
        alsoChosen(it.sketch, g);
    }
}

/// Geometry `g`, or the object it is of, chosen with what is.
fn alsoChosen(s: *const skl.Sketch, g: skl.GeomId) void {
    if (skl.composite.objectOf(s, g)) |o| return sketch_select.skSelectObject(s, o, doc.sk_sel.items.len > 0, null);
    const pick: sketch_pick.SkPick = if (s.geometry.items[g].kind == .point) .{ .point = .{ .geom = g, .role = .point } } else .{ .curve = g };
    if (!sketch_select.skSelected(pick)) doc.sk_sel.append(doc.state.gpa, pick) catch {};
}

/// A press at `q` on `pick`: whether it takes hold of something.
pub fn press(q: geom.Point, pick: sketch_pick.SkPick) bool {
    const it = sketch_session.skItem() orelse return false;
    const a: tools.Answer = .{ .at = q, .on = landed(pick) };
    const v = view(it, false);
    if (!tools.admits(.grip, it.sketch, v.conditions.chosen, a)) return false;
    return hold(&tools.drag, v, a);
}

/// A press at `q` with Transform on: a drag of the object chosen, or a click
/// for its pivot.
pub fn pressTransform(q: geom.Point) void {
    const it = sketch_session.skItem() orelse return;
    turning = hold(&tools.transform, view(it, false), .{ .at = q });
}

/// A press at `q` on nothing to take hold of: a click there, or a box.
pub fn pressNothing(q: geom.Point) void {
    const it = sketch_session.skItem() orelse return;
    _ = hold(&tools.box, view(it, false), .{ .at = q });
}

fn hold(t: *const tools.Tool, v: tools.Session.View, a: tools.Answer) bool {
    const s = sync();
    turning = false;
    s.choose(t);
    pressed = s.answer(v, a) == null;
    pressed_at = a.at;
    pressed_free = if (t.question(&.{a}, &v.conditions.options)) |q| q.kind == .free else false;
    return pressed;
}

/// What was held, or the press of the tool chosen, let go, the pointer at
/// `q`.
pub fn release(q: geom.Point) void {
    pressed = false;
    const it = sketch_session.skItem() orelse return;
    const s = session();
    if (s.chosen()) |t| if (!t.held) return releaseTool(it, q);
    // Whether it was a click goes by the pointer, not by where it snaps.
    const moved = (holding() and s.run.moved) or sketch_pick.skDist(pressed_at, q) > slack();
    const a: tools.Answer = if (moved) dropped(it.sketch) orelse .{ .at = q } else .{ .at = q };
    if (s.release(view(it, false), a, if (moved) -1 else std.math.inf(f64))) |c| clicked(c);
}

/// The press of the tool chosen let go at `q`: having moved, the answer to
/// what is asked now (Mnemopyx, 2026-12-30: "Click, drag, release. Click,
/// move, click.").
fn releaseTool(it: sketch_session.SkPlace, q: geom.Point) void {
    if (sketch_pick.skDist(pressed_at, q) <= slack()) return;
    const s = session();
    const k = (asking() orelse return).kind;
    const p = sketch_place.skClickPoint() orelse return;
    _ = s.release(view(it, false), answerOf(k, it.sketch, p, sketch_place.skLanding()), -1);
    if (s.refused) |why| if (why.len > 0) sketch_session.tellKept(why);
    s.refused = null;
}

/// Where what is held would be let go, and what that is on.
fn dropped(s: *const skl.Sketch) ?tools.Answer {
    const p = dragTo() orelse return null;
    return if (pressed_free) .{ .at = p } else answerOf(.place, s, p, sketch_place.skLanding());
}

fn clicked(a: tools.Answer) void {
    if (turning) return canvas_transform.choosePivot();
    if (picked(a.on)) |p| return sketch_select.skClickSelect(p, false);
    sketch_select.skClickAt(sketch_session.skItem() orelse return, a.at);
}

/// Escape, for the tool chosen: whether there was one.
pub fn escape() bool {
    if (made) |*s| if (s.run.tool != null) {
        const was_held = s.run.tool.?.held;
        _ = s.escape(escape_does);
        if (s.run.tool == null and !was_held) sketch_tools.sk_tool = .none;
        return true;
    };
    if (sketch_tools.sk_tool == .none) return false;
    sketch_tools.sk_tool = .none;
    return true;
}

/// Undo asked for while something is held or being made: that is what goes.
pub fn undone() bool {
    const s = if (made) |*x| x else return false;
    if (!s.making and !holding()) return false;
    return s.escape(.cancel);
}

/// Something is held, moved yet or not.
pub fn holding() bool {
    const s = if (made) |*x| x else return false;
    const t = s.run.tool orelse return false;
    return t.held and s.run.n > 0;
}

pub fn dragging() bool {
    return if (made) |*s| s.dragging() else false;
}

/// Something is dragged that snaps where it goes.
pub fn snapping() bool {
    return dragging() and !pressed_free;
}

/// The box being dragged out: its corners.
pub fn boxed() ?[2]geom.Point {
    const h = held() orelse return null;
    if (turning or h.on != .nothing or !dragging()) return null;
    return .{ h.at, dragTo() orelse return null };
}

/// Whether constraint `c`'s mark is being moved.
pub fn holdsMark(c: skl.ConstraintId) bool {
    const h = held() orelse return false;
    return h.on == .constraint and h.on.constraint == c;
}

/// What is held, and where it was pressed.
pub fn held() ?tools.Answer {
    return if (holding()) made.?.run.given[0] else null;
}

/// Work under way, or its result not taken yet.
pub fn busy() bool {
    return if (made) |*s| s.busy() else false;
}

/// Where the tool chosen has been clicked so far.
pub fn clicks() []const geom.Point {
    const s = if (made) |*x| x else return &.{};
    const t = s.run.tool orelse return &.{};
    if (t.held) return &.{};
    const S = struct {
        var at: [tools.most]geom.Point = undefined;
    };
    for (s.run.given[0..s.run.n], S.at[0..s.run.n]) |a, *p| p.* = a.at;
    return S.at[0..s.run.n];
}

/// Whether a click now joins an area to the last tessellation.
pub fn joining() bool {
    return ctrlHeld() and sketch_ink.sk_area_tess != null;
}

/// Where the answer asked for is given closer up than the sketch is seen,
/// if it is.
pub fn fine() @FieldType(tools.Question, "fine") {
    const s = if (made) |*x| x else return null;
    return if (s.making) null else (s.question() orelse return null).fine;
}

/// Whether the tool chosen asks for something to be placed finely.
pub fn finely() bool {
    return (kitTool(sketch_tools.sk_tool) orelse return false).fine;
}

/// Whether what the tool was given is being made.
pub fn making() bool {
    return if (made) |*s| s.making else false;
}

/// Whether which way the distance asked for lies counts too.
pub fn turns() bool {
    const s = if (made) |*x| x else return false;
    return (s.question() orelse return false).turns;
}

/// What kind of thing is asked for now.
pub fn asked() ?tools.Kind {
    const s = if (made) |*x| x else return null;
    return (s.question() orelse return null).kind;
}

/// Whether the size asked for is a radius.
pub fn sizedRadius() bool {
    const s = if (made) |*x| x else return false;
    return !s.making and (s.question() orelse return false).radius;
}

/// What the answer asked for sizes, typed or stepped.
pub fn sized() tools.Size {
    const s = if (made) |*x| x else return .none;
    if (s.making) return .none;
    return (s.question() orelse return .none).size;
}

/// [ and ]: `by` more of what the tool chosen makes several of; false: it
/// does not. (What is being drawn follows: its options are part of a
/// preview's key.)
pub fn count(by: i32) bool {
    const f = (kitTool(sketch_tools.sk_tool) orelse return false).count orelse return false;
    var o = options(false);
    const c = f(&o, by) orelse return false;
    app.array_tool.cols = o.cols;
    app.array_tool.around = o.sectors;
    sketch_tools.options = o;
    app.tellFmt("{s}: {d}. ", .{ i18n.text(c.what), c.n });
    return true;
}

/// How many of what the tool chosen makes several of.
pub fn counted() ?tools.Counted {
    const f = (kitTool(sketch_tools.sk_tool) orelse return null).count orelse return null;
    var o = options(false);
    return f(&o, 0);
}

/// Whether the box being drawn is held square, about a guide's centre.
pub fn squared() bool {
    const s = if (made) |*x| x else return false;
    const t = s.run.tool orelse return false;
    if (s.making or s.run.n == 0) return false;
    const it = sketch_session.skItem() orelse return false;
    const u = tools.guides.of(it.sketch, t, s.run.given[0]) orelse return false;
    return u.centred and !tools.guides.oblongs(&u.frame);
}

/// The question the next click answers: of the run after, when one is being
/// made, its first.
pub fn asking() ?tools.Question {
    const s = if (made) |*x| x else return null;
    if (s.making) return (s.chosen() orelse return null).next(&.{}, &s.options);
    return s.question();
}

/// Whether what `on` says can hold what is being placed there, and is still
/// where it was (a drag may take it along).
pub fn canHold(at: geom.Point, on: sketch_pick.SkPick) bool {
    const it = sketch_session.skItem() orelse return false;
    const s = if (made) |*x| x else return true;
    const t = s.run.tool orelse return true;
    // (Nothing passes through the place it is drawn from.)
    if (s.run.n > 0 and !t.held and tools.dist(s.run.given[s.run.n - 1].at, at) < 1e-6) return false;
    const f = t.holds orelse return true;
    if ((t.held and s.run.n == 0) or !f(it.sketch, s.run.given[0..s.run.n], .{ .at = at, .on = landed(on) })) return false;
    const m = shown() orelse return true;
    // Held, it may give a little.
    if (s.taken.on != .nothing) return true;
    const was = it.sketch;
    switch (on) {
        .point => |r| {
            const p = was.point(r) catch return false;
            const q = m.sketch.point(r) catch return false;
            return tools.dist(p, q) < 1e-3;
        },
        .curve => |g| {
            var vb: [10]skl.VarId = undefined;
            for (was.varsOf(was.geometry.items[g], &vb)) |v| if (@abs(was.vars.items[v] - m.sketch.vars.items[v]) > 1e-3) return false;
            return true;
        },
        else => return true,
    }
}

/// What is accepted of the place being drawn to.
pub fn taken() tools.Taken {
    return if (made) |*s| s.taken else .{};
}

/// The answer before the one being placed.
pub fn last() ?tools.Answer {
    const s = if (made) |*x| x else return null;
    return if (s.making or s.run.n == 0) null else s.run.given[s.run.n - 1];
}

/// Where a click would be an answer now, and what is offered of it.
fn placing() ?struct { q: tools.Question, a: tools.Answer } {
    if (if (holding()) !snapping() else sketch_tools.sk_tool == .none) return null;
    const it = sketch_session.skItem() orelse return null;
    const q = asking() orelse return null;
    const p = sketch_place.skClickPoint() orelse return null;
    return .{ .q = q, .a = answerOf(q.kind, it.sketch, p, sketch_place.skLanding()) };
}

/// A constraint offered where the pointer is, whether it will be made, and
/// what it is to.
pub const Offered = struct { what: tools.Offer, kept: bool, to: ?skl.GeomId = null };

/// By what the place is on; level or upright; parallel or square; tangent;
/// of one size.
pub fn offers() [5]?Offered {
    var out: [5]?Offered = @splat(null);
    const x = placing() orelse return out;
    const t = taken();
    if (tools.offered(x.q.offers, x.a)) |w| out[0] = .{ .what = w, .kept = x.a.kept.on or t.on != .nothing } else if (meeting(x.q).len > 0 and sketch_place.sk_auto.join != .off) out[0] = .{ .what = .join, .kept = x.a.kept.meets or t.meets };
    const near = &sketch_place.sk_auto_near;
    for (near.lies(), out[1..4]) |l, *o| if (l) |y| {
        o.* = .{ .what = tools.offerOf(y), .kept = false, .to = y.to() };
    };
    if (near.like) |g| out[4] = .{ .what = .equal, .kept = false, .to = g };
    // What it is, near or not.
    if (x.a.lie) |y| if (x.a.kept.lie or t.lie != null) {
        out[
            switch (y) {
                .across, .upright => 1,
                .parallel, .square => 2,
                .tangent => 3,
            }
        ] = .{ .what = tools.offerOf(y), .kept = true, .to = y.to() };
    };
    if (x.a.like) |g| if (x.a.kept.like or t.like != null) {
        out[4] = .{ .what = .equal, .kept = true, .to = g };
    };
    return out;
}

/// Where what would be made meets what is there, or itself, if joining all
/// of that is offered (Mnemopyx, 2026-12-31: options for constraining
/// coincident points, pasting and copying alike).
fn meeting(q: tools.Question) []const geom.Point {
    if (!q.offers.meets) return &.{};
    const m = shown() orelse return &.{};
    return if (m.refused == null) m.meets else &.{};
}

/// `meeting`, for the view to mark, and whether they will be joined.
pub fn meets() struct { at: []const geom.Point, kept: bool } {
    const x = placing() orelse return .{ .at = &.{}, .kept = false };
    if (sketch_place.sk_auto.join == .off) return .{ .at = &.{}, .kept = false };
    const on = x.a.kept.on or made.?.taken.on != .nothing;
    return .{ .at = meeting(x.q), .kept = x.a.kept.meets or made.?.taken.meets or (on and x.a.on == .point) };
}

/// Constraint `what` accepted for the place being drawn to (again: not):
/// whether it is to be had there. What leaves nothing of the place open is
/// the answer, as if clicked; something dragged is still let go by hand.
pub fn accept(what: tools.Offer) bool {
    const x = placing() orelse return false;
    const all = what == .join and tools.offered(x.q.offers, x.a) != .join;
    if (all and meeting(x.q).len == 0) return false;
    if (!made.?.taken.accept(x.q.offers, x.a, sketch_place.sk_auto_near, what)) return false;
    // (All that meets: only where it is now, so that is the answer too.)
    if (holding() or !(if (all) made.?.taken.meets else made.?.taken.on != .nothing and (what == .join or what == .lie_on) and tools.settles(x.a.on))) return true;
    sketch_events.sk_press_ctrl = false;
    sketch_events.sk_press_shift = false;
    click(x.a.at, sketch_place.skLanding());
    doc.sk_lock = null;
    settled_at = sketch_pick.sk_pointer;
    // (The button held: let go here, it is of the same answer too.)
    pressed_at = settled_at orelse pressed_at;
    return true;
}

/// Where the pointer was when accepting a constraint placed an answer: a
/// click there, the pointer not moved since, is of that same answer.
var settled_at: ?geom.Point = null;

/// Whether a click now only says again what accepting has placed.
pub fn settledHere() bool {
    const at = settled_at orelse return false;
    settled_at = null;
    return sketch_pick.skDist(at, sketch_pick.sk_pointer orelse return false) <= slack();
}

/// Whether `accept` would have it; and whether it is accepted.
pub fn canAccept(what: tools.Offer) ?bool {
    for (offers()) |o| if (o) |x| if (x.what == what) return x.kept;
    if (what != .across and what != .upright) return null;
    const x = placing() orelse return null;
    return if (x.q.offers.lie != .nothing and x.a.lie == null) false else null;
}

/// The newest preview: what an answer where the pointer is would make.
pub fn shown() ?*const tools.Made {
    const s = if (made) |*x| x else return null;
    return if (s.shown) |*m| m else null;
}

/// The newest preview of a run under way, for what tells of the sketch
/// as it stands (Properties): none before its first answer, nor when it
/// only chooses.
pub fn trial() ?*const tools.Made {
    const s = if (made) |*x| x else return null;
    if (s.run.n == 0) return null;
    const m = shown() orelse return null;
    return if (m.refused == null and !m.tool.only_chooses) m else null;
}

/// Which of a session's previews `trial` is; 0: none.
pub fn trialTurn() u64 {
    return if (trial() != null) made.?.shown_turn else 0;
}

/// Once a frame, before the sketch is drawn: the pointer followed, and
/// what is done given to the document.
pub fn tick() void {
    // (The views that follow the sketch hear of it.)
    defer following.tick();
    const it = sketch_session.skItem() orelse return;
    const s = sync();
    const more = ctrlHeld();
    if (s.tick(view(it, more))) |o| switch (o) {
        .refused => |why| sketch_session.tellKept(why),
        .made => |m| {
            var x = m;
            defer x.drop();
            give(&x);
            s.handedOver(view(sketch_session.skItem() orelse return, more));
            if (x.tool.after == .leave and s.chosen() == null and kitTool(sketch_tools.sk_tool) == x.tool) sketch_tools.sk_tool = .none;
        },
    };
    if (s.clicked) |a| {
        s.clicked = null;
        clicked(a);
    }
    if (s.run.tool) |t| if (!t.held or s.run.n > 0) {
        const now = sketch_session.skItem() orelse return;
        const v = view(now, more);
        const q = s.run.question(&v.conditions.options) orelse return;
        if (t.held) {
            // (Its slack is of the pointer, not of where it snaps.)
            const raw = sketch_pick.sk_pointer orelse return;
            if (!s.run.moved and sketch_pick.skDist(pressed_at, raw) <= slack()) return;
            s.aim(v, dropped(now.sketch) orelse return, -1);
        } else {
            const p = sketch_place.skClickPoint();
            s.aim(v, if (p) |at| answerOf(q.kind, now.sketch, at, sketch_place.skLanding()) else null, 0);
        }
    };
}

/// The document given what was made, as one step, nothing solved again.
fn give(x: *const tools.Made) void {
    if (x.tool.only_chooses) {
        if (!x.adds) doc.sk_sel.clearRetainingCapacity();
        for (x.chooses orelse &.{}) |on| if (picked(on)) |p| {
            if (!sketch_select.skSelected(p)) doc.sk_sel.append(doc.state.gpa, p) catch return;
        };
        return;
    }
    const r = doc.sketch_edit orelse return;
    {
        layout.model.sketch_made = x.handOver();
        defer layout.model.sketch_made = null;
        // Dimensions kept find their places in the same undo step.
        const step = app.mergeKey(.{ "sketch run", platform.monotonicNs() });
        _ = (if (x.kept > 0) app.actM(step, .editSketchRun, .{ r.sketch, x.edits }) else app.act(.editSketchRun, .{ r.sketch, x.edits })) catch return sketch_session.tellKept("That change could not be made. ");
        if (x.kept > 0) {
            const was = sketch_session.sk_edit_merge;
            sketch_session.sk_edit_merge = step;
            defer sketch_session.sk_edit_merge = was;
            layout.model.sketch_made = null;
            const it = sketch_session.skItem() orelse return;
            const n = it.sketch.constraints.items.len;
            for (n - @min(n, x.kept)..n) |c| sketch_constrain.skPlaceNew(@intCast(c));
        }
    }
    if (x.tool.unchoose) doc.sk_sel.clearRetainingCapacity();
    sketch_session.skSayWhatGave();
    if (x.picks.len > 0) if (sketch_session.skItem()) |it| clipboard.choose(it.sketch, x.picks);
    if (x.choose) |g| if (sketch_session.skItem()) |it| if (g < it.sketch.geometry.items.len) {
        if (skl.composite.objectOf(it.sketch, g)) |o| sketch_select.skSelectObject(it.sketch, o, false, null) else if (skl.guide.ofLine(it.sketch, g) != null) {
            doc.sk_sel.clearRetainingCapacity();
            doc.sk_sel.append(doc.state.gpa, .{ .curve = g }) catch {};
        }
        // The next area clicked with Ctrl joins it.
        if (it.sketch.geometry.items[g].kind == .tessellation) sketch_ink.sk_area_tess = g;
    };
    if (x.note.len > 0) {
        // (What was made goes; what is said of it stays up.)
        const S = struct {
            var said: [256]u8 = undefined;
        };
        const n = @min(x.note.len, S.said.len);
        @memcpy(S.said[0..n], x.note[0..n]);
        sketch_session.tellKept(S.said[0..n]);
    }
}
