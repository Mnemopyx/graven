const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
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
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const canvas_events = @import("../canvas/events.zig");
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
const SkTool = @import("tools.zig").SkTool;
const sketch_session = @import("session.zig");
const sketch_draw = @import("draw.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_place = @import("place.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const sketch_run = @import("run.zig");
const sketch_ink = @import("ink.zig");
const sketch_paths = @import("paths.zig");
const sketch_captions = @import("captions.zig");
const cdim = @import("graven_layout").model.sketch_.constraint.dimension;
const canvas_transform = @import("../canvas/transform.zig");
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// A Ctrl-drag in the sketch pans: where in the sketch it was pressed, and
/// on the screen, and where the pointer was last.
pub var sk_pan: ?struct { start: geom.Point, from: dvui.Point.Physical, px: dvui.Point.Physical } = null;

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
            return;
        }
        return onKey(e, box, area, it);
    }
    if (e.evt == .text) {
        if (flow_view.cursorKeysReach() and e.evt.text.action == .value and sketch_place.skTypingText(e.evt.text.action.value.txt)) e.handle(@src(), box.data());
        return;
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
        .position => onPosition(it, me, at_space, q),
        .press => if (area.contains(me.p)) onPress(e, box, it, me, q),
        .motion => if (dvui.captured(box.data().id)) onMotion(e, box, me),
        .release => if (dvui.captured(box.data().id)) onRelease(e, box, it, me, q),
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
    return;
}

/// Whether key event `e` is the sketch's now. (+ and -, [ and ], < and >
/// only while there is something being drawn for them; else the view's.)
pub fn wants(e: *const dvui.Event) bool {
    return adjusts(e) != null or keymap.match1(e, kmode("sketch")) != null;
}

/// The key of what is being drawn that `e` is, if there is something for it.
fn adjusts(e: *const dvui.Event) ?keymap.Invocation {
    const inv = keymap.match1(e, kmode("drawing")) orelse return null;
    const drawing = sketch_run.clicks().len > 0 or (inv.action == kact("drawing.adjust.turn") and sketch_run.turns()) or (inv.action == kact("drawing.adjust.count") and sketch_run.counted() != null);
    return if (drawing) inv else null;
}

/// A key of the sketch's: its action.
fn onKey(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, it: SkIt) void {
    // Ctrl or Cmd with a letter is the app's (undo, copy), not a
    // constraint: the sketch's letters are bound unchorded.
    const inv = adjusts(e) orelse keymap.match1(e, kmode("sketch")) orelse return;
    var used = true;
    switch (inv.action) {
        kact("sketch.tab") => if (sketch_ink.skAreaTool() or sketch_select.skRegionPicking()) sketch_ink.skAreaStep(inv.arg == 1) else skTab(area, inv.arg == 1),
        kact("sketch.cancel") => skCancel(it),
        kact("sketch.finish") => {
            sketch_run.chose(sketch_tools.sk_tool);
            sketch_draw.sk_summary = true;
        },
        kact("sketch.select-all") => sketch_select.skSelectAll(),
        kact("edit.cut"), kact("edit.copy"), kact("edit.paste"), kact("edit.duplicate"), kact("edit.group"), kact("edit.explode") => used = app.runAction(inv),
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
        kact("sketch.tool.variant") => sketch_tools.skVariant(@intCast(inv.arg)),
        kact("drawing.adjust.size") => used = sketch_place.skAdjust(.size, inv.arg > 0, @abs(inv.arg) > 1),
        kact("drawing.adjust.turn") => used = sketch_place.skAdjust(.turn, inv.arg > 0, @abs(inv.arg) > 1),
        kact("drawing.adjust.count") => used = sketch_run.count(inv.arg) or sketch_run.clicks().len > 0,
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
    }
}

/// Escape: lets go of one thing at a time (an area level, a lock, a tool as
/// the escape setting says, the Transform tool, an ink tool, the object worked
/// inside), else clears the selection.
fn skCancel(it: SkIt) void {
    if ((sketch_ink.skAreaTool() or sketch_select.skRegionPicking()) and sketch_ink.sk_area_level > 0) {
        sketch_ink.sk_area_level = 0;
        app.tell("Back to the face under the pointer. ");
    } else if (doc.sk_lock != null) {
        doc.sk_lock = null;
    } else if (sketch_run.escape()) {
        // Out of the tool, as far as the setting says.
    } else if (sketch_tools.sk_xf) {
        sketch_tools.sk_xf = false;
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
fn onPosition(it: SkIt, me: dvui.Event.Mouse, at_space: geom.Point, q: geom.Point) void {
    // A position event comes every frame: redrawn only when the
    // pointer has moved.
    const moved = me.p.x != sketch_pick.sk_last_px.x or me.p.y != sketch_pick.sk_last_px.y;
    sketch_pick.sk_last_px = me.p;
    if (me.mod.shift() != sk_shift) {
        sk_shift = me.mod.shift();
        redraw.ask();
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
    if (moved) redraw.ask();
}

/// A press: a tool's click, a Transform drag, or what the press starts
/// (a chain, a drag of the kit's, a pan).
fn onPress(e: *dvui.Event, box: *dvui.BoxWidget, before: SkIt, me: dvui.Event.Mouse, q: geom.Point) void {
    canvas_tracks.press_px = me.p;
    e.handle(@src(), box.data());
    dvui.captureMouse(box.data(), e.num);
    if (me.button == .middle) {
        dvui.dragPreStart(me.button, me.p, .{});
        return;
    }
    if (!me.button.pointer() or sketch_draw.sk_summary) return;
    // (What was typed is taken: the sketch as it is then.)
    const it = if (sketch_place.skBoxLeave()) sketch_session.skItem() orelse return else before;
    sk_press_ctrl = canvas_select.primaryMod(me.mod);
    sk_press_shift = me.mod.shift();
    if (sketch_tools.sk_tool != .none) {
        const given = sketch_run.settledHere();
        if (sketch_place.skClickPoint()) |p| sketch_run.pressTool(p, sketch_place.skLanding(), given);
        doc.sk_lock = null;
        return;
    }
    if (sketch_tools.sk_xf and !sk_press_shift and !sk_press_ctrl) if (canvas_transform.xfTarget() != null) return sketch_run.pressTransform(q);
    const target = sketch_pick.skTarget();
    // A second press on a dimension soon after the first: its value opened.
    if (sketch_ink.sk_ink_tool == .none and sketch_select.skDimOnSecondPress(it.sketch, if (target != null and !sk_press_shift and !sk_press_ctrl) target.?.pick else null, sketch_paths.sk_last_area)) return;
    // A second press on a curve soon after the first: its chain.
    if (!sk_press_shift and sketch_ink.sk_ink_tool == .none) if (target) |t| if (sketch_select.skChainOnSecondPress(it.sketch, t.pick, sk_press_ctrl)) return;
    // Something to move: the kit's drag. Else a click picks (or fills or
    // strokes, with those tools on; Shift, a piece) and a drag chooses what
    // is in its box (Mnemopyx, 2026-12-23: in sketches again; the canvas
    // pans); with Ctrl held it pans the plane.
    const plain = sketch_ink.sk_ink_tool == .none and !sk_press_shift;
    if (plain and sk_press_ctrl) {
        sk_pan = .{ .start = q, .from = me.p, .px = me.p };
    } else if (!plain or target == null or !sketch_run.press(q, target.?.pick)) sketch_run.pressNothing(q);
}

/// A drag under way.
fn onMotion(e: *dvui.Event, box: *dvui.BoxWidget, me: dvui.Event.Mouse) void {
    canvas_tracks.noteDrag(me.p);
    e.handle(@src(), box.data());
    if (sketch_run.pressed) {
        // Followed once a frame (`sketch_run.tick`).
    } else if (sk_pan) |*b| {
        doc.state.view.fit = null;
        doc.state.view.cx -= (me.p.x - b.px.x) / doc.state.view.ppm;
        doc.state.view.cy += (me.p.y - b.px.y) / doc.state.view.ppm;
        b.px = me.p;
    } else if (dvui.dragging(me, null)) |d| {
        doc.state.view.fit = null;
        doc.state.view.cx -= d.x / doc.state.view.ppm;
        doc.state.view.cy += d.y / doc.state.view.ppm;
    }
}

/// Let go: what was held or pressed (the kit's), or a pan.
fn onRelease(e: *dvui.Event, box: *dvui.BoxWidget, it: SkIt, me: dvui.Event.Mouse, q: geom.Point) void {
    canvas_tracks.pointer_dragged = false;
    e.handle(@src(), box.data());
    if (sketch_run.pressed) {
        sketch_run.release(q);
    } else if (sk_pan) |b| {
        sk_pan = null;
        if (@abs(b.px.x - b.from.x) + @abs(b.px.y - b.from.y) <= 4 * dvui.windowNaturalScale()) sketch_select.skClickAt(it, b.start);
    }
    doc.sk_lock = null;
    dvui.captureMouse(null, e.num);
    dvui.dragEnd(me.button);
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
