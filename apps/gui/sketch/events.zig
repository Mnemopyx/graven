const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const construction_style = @import("../canvas/construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const canvas_events = @import("../canvas/events.zig");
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
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_place = @import("place.zig");
const sketch_make = @import("make.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const sketch_drag = @import("drag.zig");
const sketch_ink = @import("ink.zig");
const sketch_paths = @import("paths.zig");
const sketch_captions = @import("captions.zig");
const cdim = @import("graven_layout").model.sketch_.constraint.dimension;
const canvas_transform = @import("../canvas/transform.zig");
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// A Ctrl-drag in the sketch pans: the pointer where it was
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

/// A press with Select on, nothing of the sketch under the pointer, and a
/// track there: the sketch editor lets it go to the canvas.
pub fn sketchLetsGo(e: *const dvui.Event, area: dvui.Rect.Physical) bool {
    if (e.handled or e.evt != .mouse) return false;
    const me = e.evt.mouse;
    if (me.action != .press or !me.button.pointer() or !area.contains(me.p)) return false;
    if (sketch_tools.sk_tool != .none or sketch_draw.sk_summary or doc.sk_dim != null or sketch_pick.skTarget() != null) return false;
    // The stroke tool inks a text rather than going into it.
    if (sketch_ink.sk_ink_tool != .none) return false;
    return canvas_select.trackUnder(doc.state.view.toMm(area, me.p)) != null;
}

/// Takes every canvas event while sketch mode is on.
pub fn sketchEvent(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical) void {
    sketch_paths.sk_last_area = area;
    const it = sketch_session.skItem() orelse {
        sketch_session.leaveSketch();
        return;
    };
    if (e.handled) return;
    if (e.evt == .key) {
        // Keys reach the sketch only while the canvas has the keyboard (a
        // dimension's entry takes its own).
        if (!flow_view.cursorKeysReach()) return;
        if (sketch_draw.sk_summary) return onSummaryKey(e, box);
        // Values typed beside the pointer come before the sketch's keys.
        if (sketch_place.skTypingKey(e.evt.key)) {
            e.handle(@src(), box.data());
            dvui.refresh(null, @src(), box.data().id);
            return;
        }
        return onKey(e, box, area, it);
    }
    if (e.evt != .mouse) return;
    // Only the canvas's own: a click in a pane is the pane's.
    if (!dvui.eventMatchSimple(e, box.data())) return;
    const me = e.evt.mouse;
    const at_space = doc.state.view.toMm(area, me.p);
    const q = sketch_session.skLocal(it, at_space);
    switch (me.action) {
        .focus => {
            e.handle(@src(), box.data());
            dvui.focusWidget(box.data().id, null, e.num);
        },
        .position => onPosition(box, it, me, at_space, q),
        .press => if (area.contains(me.p)) onPress(e, box, it, me, at_space, q),
        .motion => if (dvui.captured(box.data().id)) onMotion(e, box, area, it, me, at_space, q),
        .release => if (dvui.captured(box.data().id)) onRelease(e, box, it, me, at_space, q),
        else => {},
    }
}

/// A key while the summary shows: leave, or back to the sketch.
fn onSummaryKey(e: *dvui.Event, box: *dvui.BoxWidget) void {
    // Keys reach the sketch only while the canvas has the keyboard (a
    // dimension's entry takes its own).
    if (!flow_view.cursorKeysReach()) return;
    const inv = keymap.match1(e, kmode("sketch.summary")) orelse return;
    switch (inv.action) {
        kact("sketch.summary.leave") => sketch_session.finishSketch(),
        kact("sketch.summary.back") => sketch_draw.sk_summary = false,
        else => return,
    }
    e.handle(@src(), box.data());
    dvui.refresh(null, @src(), box.data().id);
    return;
}

/// A key of the sketch's: its action.
fn onKey(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, it: SkIt) void {
    // Ctrl or Cmd with a letter is the app's (undo, copy), not a
    // constraint: the sketch's letters are bound unchorded.
    const inv = keymap.match1(e, kmode("sketch")) orelse return;
    var used = true;
    switch (inv.action) {
        kact("sketch.tab") => if (sketch_ink.skAreaTool() or sketch_select.skRegionPicking()) sketch_ink.skAreaStep(inv.arg == 1) else skTab(area, inv.arg == 1),
        kact("sketch.cancel") => skCancel(it),
        kact("sketch.finish") => {
            doc.sk_nclicks = 0;
            sketch_draw.sk_summary = true;
        },
        kact("sketch.select-all") => sketch_select.skSelectAll(),
        kact("sketch.delete") => sketch_select.skDeleteSelection(),
        kact("sketch.constraint.coincident") => sketch_constrain.skConstrain(.coincident, area),
        kact("sketch.constraint.horizontal") => sketch_constrain.skConstrain(.horizontal, area),
        kact("sketch.constraint.vertical") => sketch_constrain.skConstrain(.vertical, area),
        kact("sketch.constraint.point-on") => sketch_constrain.skConstrain(.point_on, area),
        kact("sketch.constraint.tangent") => sketch_constrain.skConstrain(.tangent, area),
        kact("sketch.constraint.perpendicular") => sketch_constrain.skConstrain(.perpendicular, area),
        kact("sketch.constraint.equal") => sketch_constrain.skConstrain(.equal, area),
        kact("sketch.constraint.distance") => sketch_constrain.skDistanceOrPathLength(area),
        kact("sketch.constraint.radius") => sketch_constrain.skConstrain(.radius, area),
        kact("sketch.constraint.angle") => sketch_constrain.skConstrain(.angle, area),
        kact("sketch.constraint.lock") => sketch_constrain.skConstrain(.fixed, area),
        kact("sketch.constraint.parallel") => sketch_constrain.skConstrain(.parallel, area),
        kact("sketch.constraint.symmetric") => sketch_constrain.skConstrain(.symmetric, area),
        kact("sketch.constraint.horizontal-vertical") => sketch_constrain.skConstrain(sketch_constrain.skHorizontalOrVertical(), area),
        kact("sketch.constraint.distance-x") => sketch_constrain.skConstrain(.distance_x, area),
        kact("sketch.constraint.distance-y") => sketch_constrain.skConstrain(.distance_y, area),
        kact("sketch.constraint.diameter") => sketch_constrain.skConstrain(.diameter, area),
        kact("sketch.constraint.radius-diameter") => sketch_constrain.skConstrain(sketch_constrain.skRadiusOrDiameter(), area),
        kact("sketch.tool.next") => if (sketch_tools.sk_xf) {
            canvas_transform.xf_mode = switch (canvas_transform.xf_mode) {
                .rotate => .skew,
                .skew => .scale,
                .scale => .rotate,
            };
        } else sketch_tools.skCycleTool(),
        kact("sketch.transform") => sketch_tools.skToggleTransform(),
        kact("sketch.ink") => sketch_ink.skInk(),
        kact("sketch.stroke-tool") => sketch_ink.skStroke(),
        kact("sketch.fill-tool") => sketch_ink.skToggleInkTool(.fill),
        kact("sketch.fill") => sketch_ink.skFill(),
        kact("sketch.caption") => sketch_captions.skAddCaption(),
        kact("sketch.connect") => app.skConnect(),
        kact("sketch.divide") => sketch_paths.skDividePath(),
        kact("sketch.end.update") => if (doc.sketch_edit) |r| sketch_session.skAccept(r.sketch),
        kact("sketch.end.discard") => sketch_session.skDiscard(),
        kact("sketch.show.ink-only") => sketch_session.skToggleInkOnly(),
        // A button's action on a key of the sketch's (the palette's
        // tools): its handler, as a click on the button runs it.
        else => used = app.runButtonAction(inv),
    }
    if (used) {
        e.handle(@src(), box.data());
        dvui.refresh(null, @src(), box.data().id);
    }
}

/// Escape: lets go of one thing at a time (an area level, a lock, clicks
/// placed, the Transform tool, a tool, an ink tool, the object worked
/// inside), else clears the selection.
fn skCancel(it: SkIt) void {
    if ((sketch_ink.skAreaTool() or sketch_select.skRegionPicking()) and sketch_ink.sk_area_level > 0) {
        sketch_ink.sk_area_level = 0;
        app.tell("Back to the face under the pointer. ");
    } else if (doc.sk_lock != null) {
        doc.sk_lock = null;
    } else if (doc.sk_nclicks > 0) {
        doc.sk_nclicks = 0;
    } else if (sketch_tools.sk_xf) {
        sketch_tools.sk_xf = false;
        canvas_transform.xf_drag = null;
    } else if (sketch_tools.sk_tool != .none) {
        sketch_tools.sk_tool = .none;
    } else if (sketch_ink.sk_ink_tool != .none) {
        sketch_ink.sk_ink_tool = .none;
    } else if (sketch_select.skInside(it.sketch)) |in| {
        // Back out of the object worked in: it chosen whole
        // again, its own constraint marks tucked away.
        const piece: ?sketch_pick.SkPick = if (doc.sk_sel.items.len > 0) doc.sk_sel.items[0] else null;
        doc.sk_sel.clearRetainingCapacity();
        sketch_select.skSelectObject(it.sketch, in, false, piece);
    } else doc.sk_sel.clearRetainingCapacity();
}

/// The pointer moved: what is under it found again, a lock let go far off.
fn onPosition(box: *dvui.BoxWidget, it: SkIt, me: dvui.Event.Mouse, at_space: geom.Point, q: geom.Point) void {
    // A position event comes every frame: redrawn only when the
    // pointer has moved.
    const moved = me.p.x != sketch_pick.sk_last_px.x or me.p.y != sketch_pick.sk_last_px.y;
    sketch_pick.sk_last_px = me.p;
    if (me.mod.shift() != sk_shift) {
        sk_shift = me.mod.shift();
        dvui.refresh(null, @src(), box.data().id);
    }
    doc.state.mouse = at_space;
    sketch_pick.sk_pointer = q;
    const radius = canvas_pointer.pick_radius * dvui.windowNaturalScale() / doc.state.view.ppm;
    sketch_pick.skFindHits(it.sketch, q, radius, it.hidden);
    // A lock lets go when the pointer goes well away.
    if (doc.sk_lock != null) {
        const dx = me.p.x - sketch_pick.sk_lock_px.x;
        const dy = me.p.y - sketch_pick.sk_lock_px.y;
        if (dx * dx + dy * dy > 60 * 60 * dvui.windowNaturalScale() * dvui.windowNaturalScale()) doc.sk_lock = null;
    }
    dvui.cursorSet(.hidden);
    if (moved) dvui.refresh(null, @src(), box.data().id);
}

/// A press: a tool's click, a Transform drag, or what the press starts
/// (a chain, a point, path or curve drag, a dimension placed, a box, a pan).
fn onPress(e: *dvui.Event, box: *dvui.BoxWidget, it: SkIt, me: dvui.Event.Mouse, at_space: geom.Point, q: geom.Point) void {
    canvas_tracks.press_px = me.p;
    e.handle(@src(), box.data());
    dvui.captureMouse(box.data(), e.num);
    if (me.button == .middle) {
        dvui.dragPreStart(me.button, me.p, .{});
        return;
    }
    if (!me.button.pointer() or sketch_draw.sk_summary) return;
    sk_press_ctrl = canvas_select.primaryMod(me.mod);
    sk_press_shift = me.mod.shift();
    if (sketch_tools.sk_tool != .none) {
        if (sketch_place.skClickPoint()) |p| sketch_make.skToolClick(p, sketch_place.skGivenNow(true));
        doc.sk_lock = null;
        return;
    }
    if (sketch_tools.sk_xf and !sk_press_shift and !sk_press_ctrl) if (canvas_transform.xfTarget()) |t| {
        canvas_transform.xf_drag = .{ .start = at_space, .xf = t.xf, .pivot = t.pivot, .local = t.local, .start_px = me.p };
        return;
    };
    const target = sketch_pick.skTarget();
    // A second press on a dimension soon after the first: its value opened.
    if (sketch_ink.sk_ink_tool == .none and sketch_select.skDimOnSecondPress(it.sketch, if (target != null and !sk_press_shift and !sk_press_ctrl) target.?.pick else null, sketch_paths.sk_last_area)) return;
    // A second press on a curve soon after the first: its chain.
    if (!sk_press_shift and sketch_ink.sk_ink_tool == .none) if (target) |t| if (sketch_select.skChainOnSecondPress(it.sketch, t.pick, sk_press_ctrl)) return;
    // The fill and stroke tools: a click fills or strokes (no drag
    // of what is under it).
    if (sketch_ink.sk_ink_tool != .none and sketch_tools.sk_tool == .none and !sk_press_shift) {
        doc.sk_box = .{ .start = q, .at = q };
    } else if (sk_press_shift) {
        doc.sk_box = .{ .start = q, .at = q };
    } else if (target != null and target.?.pick == .point and !sk_press_ctrl) {
        doc.sk_drag = .{ .p = target.?.pick.point, .moved = false, .start = q };
        sketch_drag.sk_drag_seq += 1;
    } else if (!sk_press_ctrl and sketch_drag.skPathDragStart(target, q)) {
        // A selected path: dragged whole.
    } else if (if (sk_press_ctrl) null else sketch_drag.skPullTarget(it.sketch, target, q)) |pl| {
        // A Bézier curve pressed between its points: pulled there.
        sketch_drag.sk_drag_seq += 1;
        sketch_drag.sk_pull = .{ .g = pl.g, .t = pl.t, .at = pl.at, .start = q, .moved = false, .seq = sketch_drag.sk_drag_seq };
    } else if (if (sk_press_ctrl) null else sketch_drag.skSegDragTarget(it.sketch, target)) |sd| {
        sketch_drag.sk_drag_seq += 1;
        sketch_drag.sk_seg_drag = .{ .g = sd.g, .start = q, .normal = sd.normal, .moved = false, .seq = sketch_drag.sk_drag_seq };
    } else if (target != null and target.?.pick == .constraint and !sk_press_ctrl and target.?.pick.constraint < it.sketch.constraints.items.len and sketch_annotate.skDimPlaceable(it.sketch, it.sketch.constraints.items[target.?.pick.constraint])) {
        sketch_drag.sk_drag_seq += 1;
        doc.sk_dim_drag = .{ .c = target.?.pick.constraint, .moved = false, .start = q, .seq = sketch_drag.sk_drag_seq };
    } else {
        // A press on nothing to drag: a click picks, a drag chooses what
        // is in its box (Mnemopyx, 2026-12-23: in sketches again; the
        // canvas pans), and with Ctrl held it pans the plane.
        doc.sk_box = .{ .start = q, .at = q, .pan = sk_press_ctrl };
        sk_pan_px = me.p;
        sk_pan_from = me.p;
    }
}

/// A drag under way.
fn onMotion(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, it: SkIt, me: dvui.Event.Mouse, at_space: geom.Point, q: geom.Point) void {
    canvas_tracks.noteDrag(me.p);
    e.handle(@src(), box.data());
    if (canvas_transform.xf_drag != null) {
        canvas_transform.xfDragTo(at_space, me.mod.shift(), me.p);
    } else if (sketch_drag.skDragMoving()) |d| {
        // A drag is made in a sandbox while it goes (drawn at the
        // pointer, where a snap puts it beside): the document
        // changes once, when it is let go (`skDragEdit`).
        if (!d.moved.* and sketch_pick.skDist(d.start, q) * doc.state.view.ppm > 3) d.moved.* = true;
    } else if (doc.sk_dim_drag) |*d| {
        const moved_px = sketch_pick.skDist(d.start, q) * doc.state.view.ppm;
        if (d.moved or moved_px > 3) {
            d.moved = true;
            const c = it.sketch.constraints.items[d.c];
            // Alt held: the line and value land on the grid (Mnemopyx
            // 2026-12-21), the grid's step as the view shows it.
            const qg: geom.Point = if (me.mod.alt()) blk: {
                const st = canvas_events.nudgeStep(false);
                if (!(st > 0) or !std.math.isFinite(st)) break :blk q;
                break :blk .{ .x = @round((q.x + it.at.x) / st) * st - it.at.x, .y = @round((q.y + it.at.y) / st) * st - it.at.y };
            } else q;
            const place: ?cdim.Placement = if (sketch_annotate.skDimMeasure(it.sketch, c)) |ms| blk: {
                const raw = cdim.textAt(ms, sketch_annotate.skPlaceOf(c), qg);
                break :blk sketch_annotate.skDimClamp(ms, raw, cdim.withinReach(ms, raw, canvas_dims.dimReach()));
            }
            else if (sketch_annotate.skRound(it.sketch, c)) |m|
                cdim.radialWithinReach(m, cdim.radialTextAt(m, c.place, qg), canvas_dims.dimReach())
            else if (sketch_annotate.skIsSigil(c)) blk: {
                // A sigil: its centre where the pointer is, kept as its
                // offset from its point of contact (Mnemopyx 2026-12-22).
                const contact = sketch_annotate.skAnchor(it.sketch, c) orelse break :blk null;
                var pl = c.place;
                pl.sigil = .{ .x = qg.x - contact.x, .y = qg.y - contact.y };
                break :blk pl;
            } else null;
            if (place) |pl| {
                const r = doc.sketch_edit.?;
                _ = app.actM(app.mergeKey(.{ "skdim", d.seq }), .editSketchDraft, .{ r.sketch, .{ .place = .{ .c = d.c, .place = pl } } }) catch {};
            }
        }
    } else if (doc.sk_box) |*b| {
        if (b.pan) {
            // Panned by the pointer's travel; `at` stays in the
            // sketch's frame as it moves under the pointer.
            doc.state.view.fit = null;
            doc.state.view.cx -= (me.p.x - sk_pan_px.x) / doc.state.view.ppm;
            doc.state.view.cy += (me.p.y - sk_pan_px.y) / doc.state.view.ppm;
            sk_pan_px = me.p;
            b.at = sketch_session.skLocal(it, doc.state.view.toMm(area, me.p));
        } else b.at = q;
    } else if (dvui.dragging(me, null)) |d| {
        doc.state.view.fit = null;
        doc.state.view.cx -= d.x / doc.state.view.ppm;
        doc.state.view.cy += d.y / doc.state.view.ppm;
    }
    dvui.refresh(null, @src(), box.data().id);
}

/// Let go: a drag made (one edit), a click picked or filled, a box chosen.
fn onRelease(e: *dvui.Event, box: *dvui.BoxWidget, it: SkIt, me: dvui.Event.Mouse, at_space: geom.Point, q: geom.Point) void {
    canvas_tracks.pointer_dragged = false;
    e.handle(@src(), box.data());
    if (canvas_transform.xf_drag != null) {
        const clicked = !canvas_transform.xf_drag.?.moved;
        canvas_transform.xf_drag = null;
        if (clicked) canvas_transform.xfChoosePivot(at_space);
        app.refreshProblems();
    } else if (sketch_drag.skDragMoving()) |d| {
        if (d.moved.*) {
            if (sketch_drag.skDragEdit(it.sketch, sketch_drag.skDragTo() orelse sketch_place.skSnap(q))) |ed| _ = sketch_session.skEdit(ed);
        } else sketch_select.skClickSelect(d.pick, false);
        doc.sk_drag = null;
        sketch_drag.sk_seg_drag = null;
        sketch_drag.sk_pull = null;
        sketch_drag.sk_path_drag = null;
        sketch_drag.sk_path_drag = null;
    } else if (doc.sk_dim_drag) |d| {
        if (!d.moved) sketch_select.skClickSelect(.{ .constraint = d.c }, false);
        doc.sk_dim_drag = null;
    } else if (doc.sk_box) |b| {
        doc.sk_box = null;
        if (b.pan and @abs(sk_pan_px.x - sk_pan_from.x) + @abs(sk_pan_px.y - sk_pan_from.y) > 4 * dvui.windowNaturalScale()) {
            // Panned: nothing picked.
        } else if (b.pan or sketch_pick.skDist(b.start, b.at) * doc.state.view.ppm < 4) {
            if (sketch_ink.sk_ink_tool == .fill and sketch_tools.sk_tool == .none and !sk_press_shift) {
                sketch_ink.skFillAt(it.sketch, b.start, sk_press_ctrl);
            } else if (sketch_ink.sk_ink_tool == .stroke and sketch_tools.sk_tool == .none and !sk_press_shift) {
                // Text lying over an axis is what is meant: an axis takes
                // no ink.
                const on_curve = if (sketch_pick.skTarget()) |t| t.pick != .curve or t.pick.curve >= 3 else false;
                if (on_curve or !sketch_captions.skInkTextAt(at_space)) sketch_ink.skStrokeAt(it.sketch);
            } else if (sk_press_shift) {
                sketch_select.skPieceSelect(it.sketch, b.start);
            } else if (sketch_pick.skTarget()) |t| {
                sketch_select.skClickSelect(t.pick, sk_press_ctrl);
            } else if (sketch_ink.skAreaAt(it.sketch, b.start)) |region| {
                sketch_select.skRegionSelect(region, sk_press_ctrl);
            } else if (!sk_press_ctrl) doc.sk_sel.clearRetainingCapacity();
        } else sketch_select.skBoxSelect(it.sketch, b.start, b.at, sk_press_shift);
    }
    doc.sk_lock = null;
    dvui.captureMouse(null, e.num);
    dvui.dragEnd(me.button);
    dvui.refresh(null, @src(), box.data().id);
}

const SkIt = sketch_session.SkPlace;

/// Tab: locks the pointer onto the nearest point of interest, then the
/// next-closest (Shift+Tab back), round.
fn skTab(area: dvui.Rect.Physical, back: bool) void {
    const it = sketch_session.skItem() orelse return;
    if (sketch_pick.sk_nhits == 0) return;
    if (doc.sk_lock == null) {
        sketch_pick.sk_lock_index = 0;
    } else if (back) {
        sketch_pick.sk_lock_index = if (sketch_pick.sk_lock_index == 0) sketch_pick.sk_nhits - 1 else sketch_pick.sk_lock_index - 1;
    } else sketch_pick.sk_lock_index = (sketch_pick.sk_lock_index + 1) % sketch_pick.sk_nhits;
    doc.sk_lock = sketch_pick.sk_hits[sketch_pick.sk_lock_index];
    sketch_pick.sk_lock_px = sketch_session.skPx(area, it, doc.sk_lock.?.at);
}
