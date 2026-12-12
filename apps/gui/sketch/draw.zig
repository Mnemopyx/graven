const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const construction_style = @import("../construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const sketch_mode = @import("mode.zig");
const sketch_ops = @import("ops.zig");
const sketch_palette = @import("palette.zig");
const tracks_edit = @import("../tracks_edit.zig");
const canvas_select = @import("../canvas_select.zig");
const canvas_pointer = @import("../canvas_pointer.zig");
const canvas_grids = @import("../canvas_grids.zig");
const canvas_dims = @import("../canvas_dims.zig");
const flow_view = @import("../flow/root.zig");

/// A press with Select on, nothing of the sketch under the pointer, and a
/// track there: the sketch editor lets it go to the canvas.
pub fn sketchLetsGo(e: *const dvui.Event, area: dvui.Rect.Physical) bool {
    if (e.handled or e.evt != .mouse) return false;
    const me = e.evt.mouse;
    if (me.action != .press or !me.button.pointer() or !area.contains(me.p)) return false;
    if (sketch_mode.sk_tool != .none or sketch_mode.sk_summary or doc.sk_dim != null or sketch_mode.skTarget() != null) return false;
    return canvas_select.trackUnder(doc.state.view.toMm(area, me.p)) != null;
}

/// Takes every canvas event while sketch mode is on.
pub fn sketchEvent(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical) void {
    sk_last_area = area;
    const it = sketch_mode.skItem() orelse {
        sketch_mode.leaveSketch();
        return;
    };
    if (e.handled) return;
    if (e.evt == .key) {
        // Keys reach the sketch only while the canvas has the keyboard (a
        // dimension's entry takes its own).
        if (!flow_view.cursorKeysReach()) return;
        if (sketch_mode.sk_summary) {
            const inv = keymap.match1(e, kmode("sketch.summary")) orelse return;
            switch (inv.action) {
                kact("sketch.summary.leave") => sketch_mode.finishSketch(),
                kact("sketch.summary.back") => sketch_mode.sk_summary = false,
                else => return,
            }
            e.handle(@src(), box.data());
            dvui.refresh(null, @src(), box.data().id);
            return;
        }
        // Ctrl or Cmd with a letter is the app's (undo, copy), not a
        // constraint: the sketch's letters are bound unchorded.
        const inv = keymap.match1(e, kmode("sketch")) orelse return;
        var used = true;
        switch (inv.action) {
            kact("sketch.tab") => if (sketch_mode.skAreaTool() or skRegionPicking()) sketch_mode.skAreaStep(inv.arg == 1) else skTab(area, inv.arg == 1),
            kact("sketch.cancel") => {
                if ((sketch_mode.skAreaTool() or skRegionPicking()) and sketch_mode.sk_area_level > 0) {
                    sketch_mode.sk_area_level = 0;
                    app.tell("Back to the face under the pointer. ");
                } else if (doc.sk_lock != null) {
                    doc.sk_lock = null;
                } else if (doc.sk_nclicks > 0) {
                    doc.sk_nclicks = 0;
                } else if (sketch_mode.sk_xf) {
                    sketch_mode.sk_xf = false;
                    app.xf_drag = null;
                } else if (sketch_mode.sk_tool != .none) {
                    sketch_mode.sk_tool = .none;
                } else if (sketch_mode.sk_ink_tool != .none) {
                    sketch_mode.sk_ink_tool = .none;
                } else if (skInside(it.sketch)) |in| {
                    // Back out of the object worked in: it chosen whole
                    // again, its own constraint marks tucked away.
                    const piece: ?sketch_mode.SkPick = if (doc.sk_sel.items.len > 0) doc.sk_sel.items[0] else null;
                    doc.sk_sel.clearRetainingCapacity();
                    skSelectObject(it.sketch, in, false, piece);
                } else doc.sk_sel.clearRetainingCapacity();
            },
            kact("sketch.finish") => {
                doc.sk_nclicks = 0;
                sketch_mode.sk_summary = true;
            },
            kact("sketch.delete") => skDeleteSelection(),
            kact("sketch.constraint.coincident") => sketch_ops.skConstrain(.coincident, area),
            kact("sketch.constraint.horizontal") => sketch_ops.skConstrain(.horizontal, area),
            kact("sketch.constraint.vertical") => sketch_ops.skConstrain(.vertical, area),
            kact("sketch.constraint.point-on") => sketch_ops.skConstrain(.point_on, area),
            kact("sketch.constraint.tangent") => sketch_ops.skConstrain(.tangent, area),
            kact("sketch.constraint.perpendicular") => sketch_ops.skConstrain(.perpendicular, area),
            kact("sketch.constraint.equal") => sketch_ops.skConstrain(.equal, area),
            kact("sketch.constraint.distance") => sketch_ops.skDistanceOrPathLength(area),
            kact("sketch.constraint.radius") => sketch_ops.skConstrain(.radius, area),
            kact("sketch.constraint.angle") => sketch_ops.skConstrain(.angle, area),
            kact("sketch.constraint.lock") => sketch_ops.skConstrain(.fixed, area),
            kact("sketch.constraint.parallel") => sketch_ops.skConstrain(.parallel, area),
            kact("sketch.constraint.symmetric") => sketch_ops.skConstrain(.symmetric, area),
            kact("sketch.constraint.horizontal-vertical") => sketch_ops.skConstrain(sketch_ops.skHorizontalOrVertical(), area),
            kact("sketch.constraint.distance-x") => sketch_ops.skConstrain(.distance_x, area),
            kact("sketch.constraint.distance-y") => sketch_ops.skConstrain(.distance_y, area),
            kact("sketch.constraint.diameter") => sketch_ops.skConstrain(.diameter, area),
            kact("sketch.constraint.radius-diameter") => sketch_ops.skConstrain(sketch_ops.skRadiusOrDiameter(), area),
            kact("sketch.tool.next") => if (sketch_mode.sk_xf) {
                app.xf_mode = switch (app.xf_mode) {
                    .rotate => .skew,
                    .skew => .scale,
                    .scale => .rotate,
                };
            } else sketch_mode.skCycleTool(),
            kact("sketch.transform") => sketch_mode.skToggleTransform(),
            kact("sketch.ink") => sketch_mode.skInk(),
            kact("sketch.stroke-tool") => sketch_mode.skStroke(),
            kact("sketch.fill-tool") => sketch_mode.skToggleInkTool(.fill),
            kact("sketch.fill") => sketch_mode.skFill(),
            kact("sketch.caption") => sketch_mode.skAddCaption(),
            kact("sketch.connect") => app.skConnect(),
            kact("sketch.divide") => skDividePath(),
            kact("sketch.end.update") => if (doc.sketch_edit) |r| sketch_mode.skAccept(r.sketch),
            kact("sketch.end.discard") => sketch_mode.skDiscard(),
            kact("sketch.show.ink-only") => sketch_mode.skToggleInkOnly(),
            // A button's action on a key of the sketch's (the palette's
            // tools): its handler, as a click on the button runs it.
            else => used = app.runButtonAction(inv),
        }
        if (used) {
            e.handle(@src(), box.data());
            dvui.refresh(null, @src(), box.data().id);
        }
        return;
    }
    if (e.evt != .mouse) return;
    // Only the canvas's own: a click in a pane is the pane's.
    if (!dvui.eventMatchSimple(e, box.data())) return;
    const me = e.evt.mouse;
    const at_space = doc.state.view.toMm(area, me.p);
    const q = sketch_mode.skLocal(it, at_space);
    switch (me.action) {
        .focus => {
            e.handle(@src(), box.data());
            dvui.focusWidget(box.data().id, null, e.num);
        },
        .position => {
            // A position event comes every frame: redrawn only when the
            // pointer has moved.
            const moved = me.p.x != sketch_mode.sk_last_px.x or me.p.y != sketch_mode.sk_last_px.y;
            sketch_mode.sk_last_px = me.p;
            if (me.mod.shift() != sketch_mode.sk_shift) {
                sketch_mode.sk_shift = me.mod.shift();
                dvui.refresh(null, @src(), box.data().id);
            }
            doc.state.mouse = at_space;
            sketch_mode.sk_pointer = q;
            const radius = canvas_pointer.pick_radius * dvui.windowNaturalScale() / doc.state.view.ppm;
            sketch_mode.skFindHits(it.sketch, q, radius, it.hidden);
            // A lock lets go when the pointer goes well away.
            if (doc.sk_lock != null) {
                const dx = me.p.x - sketch_mode.sk_lock_px.x;
                const dy = me.p.y - sketch_mode.sk_lock_px.y;
                if (dx * dx + dy * dy > 60 * 60 * dvui.windowNaturalScale() * dvui.windowNaturalScale()) doc.sk_lock = null;
            }
            dvui.cursorSet(.hidden);
            if (moved) dvui.refresh(null, @src(), box.data().id);
        },
        .press => if (area.contains(me.p)) {
            tracks_edit.press_px = me.p;
            e.handle(@src(), box.data());
            dvui.captureMouse(box.data(), e.num);
            if (me.button == .middle) {
                dvui.dragPreStart(me.button, me.p, .{});
                return;
            }
            if (!me.button.pointer() or sketch_mode.sk_summary) return;
            sketch_mode.sk_press_ctrl = canvas_select.primaryMod(me.mod);
            sketch_mode.sk_press_shift = me.mod.shift();
            if (sketch_mode.sk_tool != .none) {
                if (sketch_mode.skClickPoint()) |p| sketch_ops.skToolClick(p, sketch_palette.skGivenNow(true));
                doc.sk_lock = null;
                return;
            }
            if (sketch_mode.sk_xf and !sketch_mode.sk_press_shift and !sketch_mode.sk_press_ctrl) if (app.xfTarget()) |t| {
                app.xf_drag = .{ .start = at_space, .xf = t.xf, .pivot = t.pivot, .local = t.local, .start_px = me.p };
                return;
            };
            const target = sketch_mode.skTarget();
            // A second press on a curve soon after the first: its chain.
            if (!sketch_mode.sk_press_shift and sketch_mode.sk_ink_tool == .none) if (target) |t| if (skChainOnSecondPress(it.sketch, t.pick, sketch_mode.sk_press_ctrl)) return;
            // The fill and stroke tools: a click fills or strokes (no drag
            // of what is under it).
            if (sketch_mode.sk_ink_tool != .none and sketch_mode.sk_tool == .none and !sketch_mode.sk_press_shift) {
                doc.sk_box = .{ .start = q, .at = q };
            } else if (sketch_mode.sk_press_shift) {
                doc.sk_box = .{ .start = q, .at = q };
            } else if (target != null and target.?.pick == .point and !sketch_mode.sk_press_ctrl) {
                doc.sk_drag = .{ .p = target.?.pick.point, .moved = false, .start = q };
                sketch_mode.sk_drag_seq += 1;
            } else if (!sketch_mode.sk_press_ctrl and sketch_mode.skPathDragStart(target, q)) {
                // A selected path: dragged whole.
            } else if (if (sketch_mode.sk_press_ctrl) null else sketch_mode.skPullTarget(it.sketch, target, q)) |pl| {
                // A Bézier curve pressed between its points: pulled there.
                sketch_mode.sk_drag_seq += 1;
                sketch_mode.sk_pull = .{ .g = pl.g, .t = pl.t, .at = pl.at, .start = q, .moved = false, .seq = sketch_mode.sk_drag_seq };
            } else if (if (sketch_mode.sk_press_ctrl) null else sketch_mode.skSegDragTarget(it.sketch, target)) |sd| {
                sketch_mode.sk_drag_seq += 1;
                sketch_mode.sk_seg_drag = .{ .g = sd.g, .start = q, .normal = sd.normal, .moved = false, .seq = sketch_mode.sk_drag_seq };
            } else if (target != null and target.?.pick == .constraint and !sketch_mode.sk_press_ctrl and target.?.pick.constraint < it.sketch.constraints.items.len and sketch_ops.skDimPlaceable(it.sketch, it.sketch.constraints.items[target.?.pick.constraint])) {
                sketch_mode.sk_drag_seq += 1;
                doc.sk_dim_drag = .{ .c = target.?.pick.constraint, .moved = false, .start = q, .seq = sketch_mode.sk_drag_seq };
            } else if (sketch_mode.sk_press_ctrl) {
                // Ctrl+drag: an area to select.
                doc.sk_box = .{ .start = q, .at = q };
            } else {
                // A plain press on nothing to drag: a click picks, a drag
                // pans the plane (the owner, 2026-12-05).
                doc.sk_box = .{ .start = q, .at = q, .pan = true };
                sketch_mode.sk_pan_px = me.p;
                sketch_mode.sk_pan_from = me.p;
            }
        },
        .motion => if (dvui.captured(box.data().id)) {
            tracks_edit.noteDrag(me.p);
            e.handle(@src(), box.data());
            if (app.xf_drag != null) {
                app.xfDragTo(at_space, me.mod.shift(), me.p);
            } else if (sketch_mode.skDragMoving()) |d| {
                // A drag is made in a sandbox while it goes (drawn at the
                // pointer, where a snap puts it beside): the document
                // changes once, when it is let go (`skDragEdit`).
                if (!d.moved.* and sketch_mode.skDist(d.start, q) * doc.state.view.ppm > 3) d.moved.* = true;
            } else if (doc.sk_dim_drag) |*d| {
                const moved_px = sketch_mode.skDist(d.start, q) * doc.state.view.ppm;
                if (d.moved or moved_px > 3) {
                    d.moved = true;
                    const c = it.sketch.constraints.items[d.c];
                    const place: ?sketch_ops.cdim.Placement = if (sketch_ops.skDimMeasure(it.sketch, c)) |ms|
                        sketch_ops.cdim.withinReach(ms, sketch_ops.cdim.textAt(ms, c.place, q), canvas_dims.dimReach())
                    else if (sketch_ops.skRound(it.sketch, c)) |m|
                        sketch_ops.cdim.radialWithinReach(m, sketch_ops.cdim.radialTextAt(m, c.place, q), canvas_dims.dimReach())
                    else
                        null;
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
                    doc.state.view.cx -= (me.p.x - sketch_mode.sk_pan_px.x) / doc.state.view.ppm;
                    doc.state.view.cy += (me.p.y - sketch_mode.sk_pan_px.y) / doc.state.view.ppm;
                    sketch_mode.sk_pan_px = me.p;
                    b.at = sketch_mode.skLocal(it, doc.state.view.toMm(area, me.p));
                } else b.at = q;
            } else if (dvui.dragging(me, null)) |d| {
                doc.state.view.fit = null;
                doc.state.view.cx -= d.x / doc.state.view.ppm;
                doc.state.view.cy += d.y / doc.state.view.ppm;
            }
            dvui.refresh(null, @src(), box.data().id);
        },
        .release => if (dvui.captured(box.data().id)) {
            tracks_edit.pointer_dragged = false;
            e.handle(@src(), box.data());
            if (app.xf_drag != null) {
                const clicked = !app.xf_drag.?.moved;
                app.xf_drag = null;
                if (clicked) app.xfChoosePivot(at_space);
                app.refreshProblems();
            } else if (sketch_mode.skDragMoving()) |d| {
                if (d.moved.*) {
                    if (sketch_mode.skDragEdit(it.sketch, sketch_mode.skDragTo() orelse sketch_mode.skSnap(q))) |ed| _ = sketch_mode.skEdit(ed);
                } else skClickSelect(d.pick, false);
                doc.sk_drag = null;
                sketch_mode.sk_seg_drag = null;
                sketch_mode.sk_pull = null;
                sketch_mode.sk_path_drag = null;
                sketch_mode.sk_path_drag = null;
            } else if (doc.sk_dim_drag) |d| {
                if (!d.moved) skClickSelect(.{ .constraint = d.c }, false);
                doc.sk_dim_drag = null;
            } else if (doc.sk_box) |b| {
                doc.sk_box = null;
                if (b.pan and @abs(sketch_mode.sk_pan_px.x - sketch_mode.sk_pan_from.x) + @abs(sketch_mode.sk_pan_px.y - sketch_mode.sk_pan_from.y) > 4 * dvui.windowNaturalScale()) {
                    // Panned: nothing picked.
                } else if (b.pan or sketch_mode.skDist(b.start, b.at) * doc.state.view.ppm < 4) {
                    if (sketch_mode.sk_ink_tool == .fill and sketch_mode.sk_tool == .none and !sketch_mode.sk_press_shift) {
                        sketch_mode.skFillAt(it.sketch, b.start, sketch_mode.sk_press_ctrl);
                    } else if (sketch_mode.sk_ink_tool == .stroke and sketch_mode.sk_tool == .none and !sketch_mode.sk_press_shift) {
                        sketch_mode.skStrokeAt(it.sketch);
                    } else if (sketch_mode.sk_press_shift) {
                        skPieceSelect(it.sketch, b.start);
                    } else if (sketch_mode.skTarget()) |t| {
                        skClickSelect(t.pick, sketch_mode.sk_press_ctrl);
                    } else if (sketch_mode.skAreaAt(it.sketch, b.start)) |region| {
                        skRegionSelect(region, sketch_mode.sk_press_ctrl);
                    } else if (!sketch_mode.sk_press_ctrl) doc.sk_sel.clearRetainingCapacity();
                } else skBoxSelect(it.sketch, b.start, b.at, sketch_mode.sk_press_ctrl);
            }
            doc.sk_lock = null;
            dvui.captureMouse(null, e.num);
            dvui.dragEnd(me.button);
            dvui.refresh(null, @src(), box.data().id);
        },
        else => {},
    }
}

/// Tab: locks the pointer onto the nearest point of interest, then the
/// next-closest (Shift+Tab back), round.
fn skTab(area: dvui.Rect.Physical, back: bool) void {
    const it = sketch_mode.skItem() orelse return;
    if (sketch_mode.sk_nhits == 0) return;
    if (doc.sk_lock == null) {
        sketch_mode.sk_lock_index = 0;
    } else if (back) {
        sketch_mode.sk_lock_index = if (sketch_mode.sk_lock_index == 0) sketch_mode.sk_nhits - 1 else sketch_mode.sk_lock_index - 1;
    } else sketch_mode.sk_lock_index = (sketch_mode.sk_lock_index + 1) % sketch_mode.sk_nhits;
    doc.sk_lock = sketch_mode.sk_hits[sketch_mode.sk_lock_index];
    sketch_mode.sk_lock_px = sketch_mode.skPx(area, it, doc.sk_lock.?.at);
}

/// The object the sketch editor is working inside (entered by a second
/// click on one already chosen): its pieces are picked one by one, to
/// constrain them to what is outside it. Elsewhere a click on a piece of
/// an object picks the object whole (sealing, the owner, 2026-11-26).
/// Read from the selection, never kept (the owner, 2026-11-29: no state
/// to fall out of step): what is selected of objects is all one object's,
/// but not the whole of it (plain geometry selected beside it, to be
/// constrained to it, leaves it so). Clearing the selection steps out.
pub fn skInside(s: *const skl.Sketch) ?skl.GroupId {
    if (doc.sk_sel.items.len == 0) return null;
    var obj: ?skl.GroupId = null;
    for (doc.sk_sel.items) |p| {
        const o = switch (p) {
            .curve => |c| skl.composite.objectOf(s, c),
            .point => |r| skl.composite.objectOf(s, r.geom),
            .piece => |f| skl.composite.objectOf(s, f.geom),
            .constraint => |ci| if (ci < s.constraints.items.len) blk: {
                const g = s.groups.objectOf(s.constraints.items[ci].group);
                break :blk if (g == skl.group.none) null else g;
            } else null,
            .crossing, .wire => null,
        } orelse continue;
        if (obj) |x| if (x != o) return null;
        obj = o;
    }
    const o = obj orelse return null;
    // Chosen whole: not inside (every piece of it selected).
    var picks: std.ArrayList(sketch_mode.SkPick) = .empty;
    defer picks.deinit(doc.state.gpa);
    skObjectPicks(s, o, &picks);
    for (picks.items) |q| if (!skSelected(q)) return o;
    return null;
}

/// The piece clicked to choose each object chosen whole: it stands for
/// the object where one piece is wanted (a constraint to geometry outside
/// it, a caption, a connection), so a vertex or centre can be held from
/// outside without first going inside.
pub const SkClicked = struct { obj: skl.GroupId, pick: sketch_mode.SkPick };

/// The selection with each object chosen whole standing as the piece
/// clicked to choose it (at the place of its first member). An object
/// chosen with no piece known stays whole.
pub fn skEffective(a: std.mem.Allocator) []const sketch_mode.SkPick {
    const it = sketch_mode.skItem() orelse return doc.sk_sel.items;
    var out: std.ArrayList(sketch_mode.SkPick) = .empty;
    var done: std.ArrayList(skl.GroupId) = .empty;
    for (doc.sk_sel.items) |p| {
        const o = skPickObject(it.sketch, p) orelse {
            out.append(a, p) catch return doc.sk_sel.items;
            continue;
        };
        const piece = for (doc.sk_clicked.items) |x| {
            if (x.obj == o) break x.pick;
        } else null;
        if (piece == null) {
            out.append(a, p) catch return doc.sk_sel.items;
            continue;
        }
        if (std.mem.indexOfScalar(skl.GroupId, done.items, o) != null) continue;
        done.append(a, o) catch return doc.sk_sel.items;
        out.append(a, piece.?) catch return doc.sk_sel.items;
    }
    return out.items;
}

/// Whether crossing `x` is between two curves of one object the editor
/// is not inside: not offered as a pick (its curve is).
pub fn skCrossingSealed(s: *const skl.Sketch, x: skl.pieces.Crossing) bool {
    const o = skl.composite.objectOf(s, x.a) orelse return false;
    if (skl.composite.objectOf(s, x.b) != o) return false;
    if (skInside(s)) |in| if (in == o) return false;
    return true;
}

/// The object a click on `p` picks whole: the object round its geometry,
/// unless the editor is inside that object.
fn skPickObject(s: *const skl.Sketch, p: sketch_mode.SkPick) ?skl.GroupId {
    const g: skl.GeomId = switch (p) {
        .curve => |c| c,
        .point => |r| r.geom,
        .constraint => return null,
        .crossing, .wire => return null,
        // A piece is always the geometry's own (ink inside an object).
        .piece => return null,
    };
    const o = skl.composite.objectOf(s, g) orelse return null;
    if (skInside(s)) |in| if (in == o) return null;
    return o;
}

/// Object `o`'s pieces as picks: its curves, and its lone points.
fn skObjectPicks(s: *const skl.Sketch, o: skl.GroupId, out: *std.ArrayList(sketch_mode.SkPick)) void {
    var geoms: std.ArrayList(skl.GeomId) = .empty;
    defer geoms.deinit(doc.state.gpa);
    s.groups.internalGeometry(doc.state.gpa, o, &geoms) catch return;
    for (geoms.items) |g| {
        if (g >= s.geometry.items.len or s.geometry.items[g].removed) continue;
        const q: sketch_mode.SkPick = if (s.geometry.items[g].kind == .point) .{ .point = .{ .geom = g, .role = .point } } else .{ .curve = g };
        out.append(doc.state.gpa, q) catch {};
    }
}

/// Object `o` chosen whole (or with `toggle`, put in or taken out whole),
/// `piece` (when known) the piece clicked to choose it.
pub fn skSelectObject(s: *const skl.Sketch, o: skl.GroupId, toggle: bool, piece: ?sketch_mode.SkPick) void {
    var picks: std.ArrayList(sketch_mode.SkPick) = .empty;
    defer picks.deinit(doc.state.gpa);
    skObjectPicks(s, o, &picks);
    if (picks.items.len == 0) return;
    const all_in = for (picks.items) |q| {
        if (!skSelected(q)) break false;
    } else true;
    for (doc.sk_clicked.items, 0..) |x, i| if (x.obj == o) {
        _ = doc.sk_clicked.orderedRemove(i);
        break;
    };
    if (toggle and all_in) {
        for (picks.items) |q| for (doc.sk_sel.items, 0..) |x, i| if (std.meta.eql(x, q)) {
            _ = doc.sk_sel.orderedRemove(i);
            break;
        };
        return;
    }
    if (!toggle) {
        doc.sk_sel.clearRetainingCapacity();
        doc.sk_clicked.clearRetainingCapacity();
    }
    for (picks.items) |q| if (!skSelected(q)) doc.sk_sel.append(doc.state.gpa, q) catch {};
    if (piece) |pc| doc.sk_clicked.append(doc.state.gpa, .{ .obj = o, .pick = pc }) catch {};
}

/// Whether object `o` is chosen whole, and nothing else.
fn skObjectChosen(s: *const skl.Sketch, o: skl.GroupId) bool {
    var picks: std.ArrayList(sketch_mode.SkPick) = .empty;
    defer picks.deinit(doc.state.gpa);
    skObjectPicks(s, o, &picks);
    if (picks.items.len == 0 or picks.items.len != doc.sk_sel.items.len) return false;
    for (picks.items) |q| if (!skSelected(q)) return false;
    return true;
}

/// A click on `p`: it alone is selected, or with Ctrl it goes in or out.
/// A piece of a composite object picks the object; a second click on an
/// object already chosen goes inside it, picking the piece.
pub fn skClickSelect(p: sketch_mode.SkPick, toggle: bool) void {
    if (sketch_mode.skItem()) |it| {
        const s = it.sketch;
        if (skPickObject(s, p)) |o| {
            // Chosen whole already by a click on it: in, the piece alone
            // selected (`skInside` reads that). One chosen by its tool
            // as it was made is not yet clicked: this click chooses it.
            const clicked = for (doc.sk_clicked.items) |x| {
                if (x.obj == o) break true;
            } else false;
            if (!toggle and clicked and skObjectChosen(s, o)) {
                doc.sk_sel.clearRetainingCapacity();
                doc.sk_sel.append(doc.state.gpa, p) catch {};
            } else skSelectObject(s, o, toggle, p);
            return;
        }
    }
    for (doc.sk_sel.items, 0..) |x, i| if (std.meta.eql(x, p)) {
        if (toggle) _ = doc.sk_sel.orderedRemove(i);
        return;
    };
    if (!toggle) doc.sk_sel.clearRetainingCapacity();
    doc.sk_sel.append(doc.state.gpa, p) catch {};
}

/// The curve nearest the pointer, among the hits (within reach), and
/// where on it.
pub fn skCurveHit() ?struct { g: skl.GeomId, at: geom.Point } {
    if (doc.sk_lock) |l| if (l.pick == .curve) return .{ .g = l.pick.curve, .at = l.at };
    for (sketch_mode.sk_hits[0..sketch_mode.sk_nhits]) |h| switch (h.pick) {
        .curve => |g| return .{ .g = g, .at = h.at },
        else => {},
    };
    return null;
}

/// The piece under the pointer (Shift held): of the nearest curve,
/// between its cuts either side.
fn skHoverPiece(s: *const skl.Sketch) ?skl.pieces.Found {
    const h = skCurveHit() orelse return null;
    return skl.pieces.pieceAt(s, dvui.currentWindow().arena(), h.g, h.at) catch null;
}

/// Shift+click at `q`: on a curve, the piece of it between its cuts
/// (its ends, points on it, where other curves cross it) goes in or out
/// of the selection; off every curve, the pieces of the smallest closed
/// path round `q` (a fill's boundary) go in, or out when all are in.
fn skPieceSelect(s: *const skl.Sketch, q: geom.Point) void {
    const ar = dvui.currentWindow().arena();
    if (skCurveHit()) |h| {
        const f = skl.pieces.pieceAt(s, ar, h.g, h.at) catch |err| {
            app.tell(if (err == error.Unbounded) "That part of the line has no end: it needs a crossing or a point on it each side. " else "Not a piece of a curve. ");
            return;
        };
        skTogglePick(skFoundPick(f));
        return;
    }
    const loop = (skl.pieces.loopAround(s, ar, q) catch null) orelse {
        app.tell("No closed path round that place. ");
        return;
    };
    var all = true;
    for (loop) |f| if (!skSelected(skFoundPick(f))) {
        all = false;
    };
    for (loop) |f| {
        const p = skFoundPick(f);
        if (all) {
            for (doc.sk_sel.items, 0..) |x, i| if (std.meta.eql(x, p)) {
                _ = doc.sk_sel.orderedRemove(i);
                break;
            };
        } else if (!skSelected(p)) doc.sk_sel.append(doc.state.gpa, p) catch {};
    }
    app.tell(if (all) "Path taken out of the selection. " else "Path round the area selected: F fills it, I inks it. ");
}

/// Region picking (the owner, 2026-12-01, after Fusion's profiles): with
/// no tool on and nothing under the pointer, the region it is in is shown
/// (the smallest bounded by drawn geometry, construction ignored; Tab and
/// Shift+Tab step out and in), and a click selects its boundary.
fn skRegionPicking() bool {
    return sketch_mode.sk_tool == .none and (sketch_mode.sk_ink_tool == .none or sketch_mode.sk_ink_tool == .stroke) and !sketch_mode.sk_shift and !sketch_mode.sk_xf and
        doc.sk_box == null and doc.sk_drag == null and sketch_mode.sk_pointer != null and sketch_mode.skTarget() == null;
}

/// A click in region `r`: its boundary selected (Ctrl, `add`: in, or out
/// when all of it is in already).
fn skRegionSelect(r: skl.pieces.Area, add: bool) void {
    var all = add;
    if (add) for (r.found) |f| if (!skSelected(skFoundPick(f))) {
        all = false;
    };
    if (!add) doc.sk_sel.clearRetainingCapacity();
    for (r.found) |f| {
        const p = skFoundPick(f);
        if (all) {
            for (doc.sk_sel.items, 0..) |x, i| if (std.meta.eql(x, p)) {
                _ = doc.sk_sel.orderedRemove(i);
                break;
            };
        } else if (!skSelected(p)) doc.sk_sel.append(doc.state.gpa, p) catch {};
    }
    app.tell(if (all) "Region's boundary taken out of the selection. " else "Region's boundary selected: F fills it, I inks it; Tab over it picks a larger one. ");
}

/// The last click on a curve, for a second click on it soon after (a
/// double-click): its chain.
var sk_chain_click: ?struct { ns: i128, g: skl.GeomId } = null;

const sk_double_ns: i128 = 450 * std.time.ns_per_ms;

/// A press on `p`: a second press on the same curve soon after the first
/// (a double-click) selects its chain (`pieces.chainFrom`: joined end to
/// end, stopping at a branch), added to the selection with Ctrl; in an
/// object too (its first click chose the object). Whether it did.
fn skChainOnSecondPress(s: *const skl.Sketch, p: sketch_mode.SkPick, add: bool) bool {
    const g = switch (p) {
        .curve => |g| g,
        else => {
            sk_chain_click = null;
            return false;
        },
    };
    const now = platform.monotonicNs();
    if (sk_chain_click) |c| if (c.g == g and now - c.ns < sk_double_ns) {
        sk_chain_click = null;
        const chain = skl.pieces.chainFrom(s, dvui.currentWindow().arena(), g) catch return false;
        if (chain.len == 0) return false;
        if (!add) doc.sk_sel.clearRetainingCapacity();
        for (chain) |f| {
            const q = skFoundPick(f);
            if (!skSelected(q)) doc.sk_sel.append(doc.state.gpa, q) catch {};
        }
        app.tell(if (chain.len == 1) "Chain: that curve alone (nothing joined to its ends, or a branch there). " else "Chain selected: the curves joined end to end, up to any branch. ");
        return true;
    };
    sk_chain_click = .{ .ns = now, .g = g };
    return false;
}

/// `p` in or out of the selection as it is (never widened to an object:
/// pieces and paths are the geometry's own).
fn skTogglePick(p: sketch_mode.SkPick) void {
    for (doc.sk_sel.items, 0..) |x, i| if (std.meta.eql(x, p)) {
        _ = doc.sk_sel.orderedRemove(i);
        return;
    };
    doc.sk_sel.append(doc.state.gpa, p) catch {};
}

/// A chosen piece as a pick: a whole curve as the curve itself.
fn skFoundPick(f: skl.pieces.Found) sketch_mode.SkPick {
    // A macro's whole ring or border stays a piece: the geometry is the
    // whole macro.
    return if (f.whole() and f.part.isWhole()) .{ .curve = f.geom } else .{ .piece = f };
}

/// Selects every point and whole curve inside the box.
fn skBoxSelect(s: *const skl.Sketch, a: geom.Point, b: geom.Point, add: bool) void {
    if (!add) doc.sk_sel.clearRetainingCapacity();
    const x0 = @min(a.x, b.x);
    const x1 = @max(a.x, b.x);
    const y0 = @min(a.y, b.y);
    const y1 = @max(a.y, b.y);
    const inside = struct {
        fn f(p: geom.Point, bx: [4]f64) bool {
            return p.x >= bx[0] and p.x <= bx[1] and p.y >= bx[2] and p.y <= bx[3];
        }
    }.f;
    const bx = [4]f64{ x0, x1, y0, y1 };
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference) continue;
        var buf: [sketch_mode.sk_points_max]skl.PointRef = undefined;
        const pts = sketch_mode.skPointsOf(s, g, &buf, @intCast(gi));
        var all = pts.len > 0 and g.kind != .ray;
        for (pts) |r| {
            const p = s.point(r) catch continue;
            if (inside(p, bx)) doc.sk_sel.append(doc.state.gpa, .{ .point = r }) catch {} else all = false;
        }
        if (g.kind == .circle) {
            const c = sketch_mode.skVal(s, g.kind.circle.c);
            const r = s.vars.items[g.kind.circle.r];
            all = inside(.{ .x = c.x - r, .y = c.y - r }, bx) and inside(.{ .x = c.x + r, .y = c.y + r }, bx);
        }
        if (all and g.kind != .point) doc.sk_sel.append(doc.state.gpa, .{ .curve = @intCast(gi) }) catch {};
    }
}

/// Removes the selected constraints, then the selected geometry (with
/// its constraints).
fn skDeleteSelection() void {
    const it = sketch_mode.skItem() orelse return;
    var cons: std.ArrayList(skl.ConstraintId) = .empty;
    defer cons.deinit(doc.state.gpa);
    var geos: std.ArrayList(skl.GeomId) = .empty;
    defer geos.deinit(doc.state.gpa);
    // Objects chosen (not worked inside) go whole: a caption, an array,
    // a polygon is removed with everything of it.
    var objs: std.ArrayList(skl.GroupId) = .empty;
    defer objs.deinit(doc.state.gpa);
    for (doc.sk_sel.items) |p| {
        if (skPickObject(it.sketch, p)) |o| {
            if (std.mem.indexOfScalar(skl.GroupId, objs.items, o) == null) objs.append(doc.state.gpa, o) catch {};
            continue;
        }
        switch (p) {
            .constraint => |c| cons.append(doc.state.gpa, c) catch {},
            .curve => |g| geos.append(doc.state.gpa, g) catch {},
            .point => |r| if (r.role == .point) geos.append(doc.state.gpa, r.geom) catch {},
            .piece => {},
            .crossing => {},
            .wire => |w| _ = sketch_mode.skEdit(.{ .unwire = w }),
        }
    }
    // Constraints last first, so the indices hold.
    std.mem.sort(skl.ConstraintId, cons.items, {}, std.sort.desc(skl.ConstraintId));
    for (cons.items) |c| _ = sketch_mode.skEdit(.{ .unconstrain = c });
    for (geos.items) |g| {
        if (g < it.sketch.geometry.items.len and !it.sketch.geometry.items[g].reference and !it.sketch.geometry.items[g].removed) _ = sketch_mode.skEdit(.{ .remove = g });
    }
    for (objs.items) |o| _ = sketch_mode.skEdit(.{ .remove_object = o });
    doc.sk_sel.clearRetainingCapacity();
}

pub fn skSelected(p: sketch_mode.SkPick) bool {
    for (doc.sk_sel.items) |x| if (std.meta.eql(x, p)) return true;
    return false;
}

// Drawing ------------------------------------------------------------------------------

/// The shown space's sketches, other than the one being edited: what is
/// output, and their construction faintly within their boxes.
pub fn drawSketches(area: dvui.Rect.Physical) void {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return;
    const px = dvui.windowNaturalScale();
    for (doc.state.model.spaces.items[doc.shown_space].sketch_views.items, 0..) |v, i| {
        const ref: sketch_mode.SketchRef = .{ .space = doc.shown_space, .index = i };
        const it = sketch_mode.viewPlace(doc.shown_space, i) orelse continue;
        // The one being edited draws in sketch mode.
        if (doc.sketch_edit) |e| if (e.space == doc.shown_space and doc.state.model.sketchIndex(v.sketch) == e.sketch and e.at.x == v.at.x and e.at.y == v.at.y) continue;
        const b = sketch_mode.sketchBox(it) orelse continue;
        drawSketchPictures(area, it, 1);
        // Construction, clipped to the box (display only).
        {
            const r = doc.state.view.rect(area, b);
            const clip = dvui.clip(r);
            defer dvui.clipSet(clip);
            for (it.sketch.geometry.items) |g| {
                if (g.removed or g.reference or !g.construction or !it.hidden.shows(layout.tags.ofGeometry(g))) continue;
                skDrawGeometry(area, it, g, app.colors.construction.opacity(0.5), px, true);
            }
        }
        for (it.sketch.geometry.items) |g| {
            if (g.removed or g.reference or g.construction or !it.hidden.shows(layout.tags.ofGeometry(g))) continue;
            skDrawGeometry(area, it, g, app.colors.ink, 1.5 * px, false);
        }
        if (it.shows(.ink)) drawSketchFigure(area, it, 1);
        const picked = switch (doc.state.context) {
            .sketch => |sc| sc.space == ref.space and sc.index == ref.index,
            else => false,
        };
        // Chosen: its curves haloed (a sketch has no box round it).
        if (picked) if (sketch_mode.sketchBoundary(dvui.currentWindow().arena(), it)) |bd| tracks_edit.haloPath(area, bd, app.colors.select);
    }
}

/// A sketch's pictures: each its image through its frame, clipped to its
/// window and frame (the image it shows when no sheet row names another).
fn drawSketchPictures(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, alpha: f32) void {
    const s = it.sketch;
    if (s.picture_links.items.len == 0) return;
    const a = dvui.currentWindow().arena();
    const lib = skl.library;
    const pics = lib.pictures(s, a) catch return;
    for (pics) |g| {
        const link = s.pictureLink(g) orelse continue;
        if (link.image == 0) continue;
        const tex = app.imageFileTexture(@fromBackingInt(@intCast(@as(u32, @intCast(link.image))))) orelse continue;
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
                const pos = sketch_mode.skPx(area, it, q);
                v.append(a, pos) catch break;
                tb.appendVertex(.{ .pos = pos, .col = pma, .uv = app.uvOf(uv, q) });
            }
            if (v.items.len != n) continue;
            for (1..n - 1) |k| tb.appendTriangles(&app.ccw(v.items[0], v.items[k], v.items[k + 1], 0, @intCast(k), @intCast(k + 1)));
            dvui.renderTriangles(tb.build_unowned(), tex) catch {};
        }
    }
}

/// The figure drawn over a sketch, if it has one: its ink where the
/// sketch is.
fn drawSketchFigure(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, alpha: f32) void {
    const fi = doc.state.model.sketchFigure(it.item.id) orelse return;
    // The editor shows the draft's ink; views, the accepted ink.
    const draft = it.sketch == &it.item.sketch and it.item.accepted != null;
    const ft = (if (draft) canvas_grids.figureDraftTris(fi) else canvas_grids.figureTris(fi)) orelse return;
    const fb = ft.bounds;
    if (fb.isEmpty()) return;
    canvas_grids.drawFigureTris(area, ft, .{ .x0 = fb.x0 + it.at.x, .x1 = fb.x1 + it.at.x, .y0 = fb.y0 + it.at.y, .y1 = fb.y1 + it.at.y }, alpha);
}

/// One geometry, stroked: infinite lines and rays across the view.
fn skDrawGeometry(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, g: skl.Geometry, colour: dvui.Color, thick: f32, dashed: bool) void {
    const s = it.sketch;
    const a = dvui.currentWindow().arena();
    switch (g.kind) {
        .point => |p| if (dashed)
            construction_style.point(sketch_mode.skPx(area, it, sketch_mode.skVal(s, p)), colour, 4)
        else
            skDot(sketch_mode.skPx(area, it, sketch_mode.skVal(s, p)), 2.5 * dvui.windowNaturalScale(), colour),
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
                for (pts.items, phys) |p, *o| o.* = sketch_mode.skPx(area, it, p);
                if (dashed) {
                    skDashed(phys, colour, thick);
                } else dvui.Path.stroke(.{ .points = phys }, .{ .thickness = thick, .color = .{ .color = colour } });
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
            for (pts.items, phys) |p, *o| o.* = sketch_mode.skPx(area, it, p);
            if (dashed) {
                skDashed(phys, colour, thick);
            } else dvui.Path.stroke(.{ .points = phys }, .{ .thickness = thick, .color = .{ .color = colour } });
        },
        .line, .ray => {
            const l = sketch_mode.skLineOf(s, g) orelse return;
            // Far enough to cross the whole view.
            const far = (area.w + area.h) / doc.state.view.ppm * 2 + sketch_mode.skDist(.{ .x = doc.state.view.cx - it.at.x, .y = doc.state.view.cy - it.at.y }, l.p);
            const t0: f64 = if (g.kind == .ray) 0 else -far;
            const p0: geom.Point = .{ .x = l.p.x + t0 * l.d.x, .y = l.p.y + t0 * l.d.y };
            const p1: geom.Point = .{ .x = l.p.x + far * l.d.x, .y = l.p.y + far * l.d.y };
            if (dashed) {
                skDashed(&.{ sketch_mode.skPx(area, it, p0), sketch_mode.skPx(area, it, p1) }, colour, thick);
            } else dvui.Path.stroke(.{ .points = &.{ sketch_mode.skPx(area, it, p0), sketch_mode.skPx(area, it, p1) } }, .{ .thickness = thick, .color = .{ .color = colour } });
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
fn skDashed(pts: []const dvui.Point.Physical, colour: dvui.Color, thick: f32) void {
    construction_style.line(pts, colour, thick);
}

/// The selected pieces of curves, and with Shift held (no tool), what a
/// click would choose: the piece under the pointer, or the path round
/// the area it is in.
fn skDrawPieces(area: dvui.Rect.Physical, it: sketch_mode.SkPlace) void {
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    for (doc.sk_sel.items) |p| switch (p) {
        .piece => |f| skDrawFound(area, it, f, app.colors.select, 3 * px),
        .crossing => |x| {
            const q = sketch_mode.skPx(area, it, x.at);
            skRing(q, 6 * px, app.colors.select, 2 * px);
            skDot(q, 3 * px, app.colors.select);
        },
        else => {},
    };
    // Tessellate shows the area a click takes.
    if (sketch_mode.sk_tool == .tessellate and doc.sk_box == null) {
        skDrawAreaPreview(area, it);
        return;
    }
    // Selecting, the pointer over no geometry: the region it is in (the
    // smallest bounded by drawn geometry, or larger by Tab), which a click
    // selects the boundary of.
    if (skRegionPicking()) {
        skDrawAreaPreview(area, it);
        return;
    }
    if (!(sketch_mode.sk_shift or sketch_mode.sk_ink_tool != .none) or sketch_mode.sk_tool != .none or doc.sk_box != null) return;
    // The fill tool shows the area a click takes (at the level chosen).
    if (sketch_mode.sk_ink_tool == .fill and !sketch_mode.sk_shift) {
        skDrawAreaPreview(area, it);
        return;
    }
    if (skHoverPiece(s)) |f| {
        skDrawFound(area, it, f, app.colors.select.opacity(0.3), 9 * px);
        skDrawFound(area, it, f, app.colors.select.opacity(0.8), 2 * px);
        for ([_]?skl.pieces.Cut{ f.from, f.to }) |c| {
            const cut = c orelse continue;
            const q = skl.pieces.cutPoint(s, cut) orelse continue;
            skRing(sketch_mode.skPx(area, it, q), 5 * px, app.colors.select, 1.5 * px);
        }
    } else if (skCurveHit() == null) {
        const q = sketch_mode.sk_pointer orelse return;
        const loop = (skl.pieces.loopAround(s, ar, q) catch null) orelse return;
        for (loop) |f| skDrawFound(area, it, f, app.colors.select.opacity(0.5), 4 * px);
    }
}

// Divided paths (the owner, 2026-11-30: a path's length, and equal parts
// marked along it as a grid, not as points) ------------------------------

/// Divide path (Y): the selected curves and pieces of curves, one path
/// end to end, marked in equal parts (`skl.wires`); the marks are then
/// chosen.
pub fn skDividePath() void {
    const it = sketch_mode.skItem() orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = sketch_mode.skFound(&buf);
    if (fs.len == 0) return app.tell("Divide path: select a curve, or pieces of curves end to end (Shift+click), first. ");
    if (!skFoundOnePath(it.sketch, fs)) return app.tell("Divide path: the selection is not one path end to end. ");
    if (sketch_mode.skEdit(.{ .wire = .{ .found = fs, .count = sk_wire_parts } })) |w| {
        doc.sk_sel.clearRetainingCapacity();
        doc.sk_sel.append(doc.state.gpa, .{ .wire = w }) catch {};
        app.tell("The path is marked in equal parts; set how many in Properties. ");
    }
}

/// The sketch editor's area at its last event (where a value typed for a
/// constraint made from Properties opens).
pub var sk_last_area: dvui.Rect.Physical = .{};

/// Parts a newly divided path is marked in (the last chosen).
var sk_wire_parts: u32 = 10;

/// Whether pieces `fs` make one path, end to end (open or closed).
fn skFoundOnePath(s: *const skl.Sketch, fs: []const skl.pieces.Found) bool {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (fs) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return false;
    const rs = skl.Sketch.runs(a, segs.items) catch return false;
    return rs.len == 1;
}

/// The length of the selected curves and pieces, mm (null: none).
fn skSelectionLength(s: *const skl.Sketch) ?f64 {
    var buf: [256]skl.pieces.Found = undefined;
    const fs = sketch_mode.skFound(&buf);
    if (fs.len == 0) return null;
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (fs) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return null;
    if (segs.items.len == 0) return null;
    var m = geom.arclength.Measure.init(a, segs.items) catch return null;
    return m.length();
}

/// The divided path chosen (its marks), if one is.
pub fn skSelectedWire(s: *const skl.Sketch) ?u32 {
    for (doc.sk_sel.items) |p| switch (p) {
        .wire => |w| if (skl.wires.get(s, w) != null) return w,
        else => {},
    };
    return null;
}

/// Whether constraint `c` names geometry `g`, a path's length its path's
/// curves among them.
fn skTouches(s: *const skl.Sketch, c: skl.Constraint, g: skl.GeomId) bool {
    if (skl.refersTo(c, g)) return true;
    const pl = switch (c.kind) {
        .path_length => |pl| pl,
        else => return false,
    };
    const w = skl.wires.get(s, pl.wire) orelse return false;
    for (w.pieces.items) |p| if (p.geom == g) return true;
    return false;
}

/// Halfway along wire `w`'s path, where its length is noted.
pub fn skWireMiddle(s: *const skl.Sketch, w: u32) ?geom.Point {
    const wire = skl.wires.get(s, w) orelse return null;
    const r = skl.wires.measure(s, dvui.currentWindow().arena(), wire.pieces.items) catch return null;
    const p = r.m.at(r.m.length() / 2) orelse return null;
    return p.at;
}

/// The length constraint on wire `w`, if it has one.
fn skWireLength(s: *const skl.Sketch, w: u32) ?skl.ConstraintId {
    for (s.constraints.items, 0..) |c, ci| switch (c.kind) {
        .path_length => |pl| if (pl.wire == w) return @intCast(ci),
        else => {},
    };
    return null;
}

/// Holds wire `w`'s path to its length now: the whole (`per_part`
/// off) or a part's times its count of parts; replaces a length held
/// already. The value then opens for typing, as a dimension's does.
pub fn skHoldWireLength(w: u32, per_part: bool) void {
    const it = sketch_mode.skItem() orelse return;
    const wire = skl.wires.get(it.sketch, w) orelse return;
    if (per_part and wire.count == 0) return app.tell("Hold part length: the path has no parts; set Parts first. ");
    const ar = dvui.currentWindow().arena();
    const len = skl.wires.length(it.sketch, ar, wire.pieces.items) catch return;
    const v = if (per_part) len / @as(f64, @floatFromInt(wire.count)) else len;
    if (skWireLength(it.sketch, w)) |old| _ = sketch_mode.skEdit(.{ .unconstrain = old });
    if (sketch_mode.skEdit(.{ .constrain = .{ .kind = .{ .path_length = .{ .wire = w, .value = v, .per_part = per_part } } } })) |id| {
        doc.sk_sel.clearRetainingCapacity();
        doc.sk_sel.append(doc.state.gpa, .{ .wire = w }) catch {};
        doc.sk_dim = .{ .c = id, .at = sketch_ops.skDimAnchor(sk_last_area, id) orelse .{ .x = sk_last_area.x + sk_last_area.w / 2, .y = sk_last_area.y + sk_last_area.h / 2 } };
        app.tell(if (per_part) "The path's part length is held; type a new one. " else "The path's length is held; type a new one. ");
    }
}

/// The selected curves and pieces as a path to hold the length of: a
/// divided path chosen, else the selection made a path with no marks
/// (null when it is not one path).
pub fn skPathToHold() ?u32 {
    const it = sketch_mode.skItem() orelse return null;
    if (skSelectedWire(it.sketch)) |w| return w;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = sketch_mode.skFound(&buf);
    if (fs.len == 0 or !skFoundOnePath(it.sketch, fs)) return null;
    return sketch_mode.skEdit(.{ .wire = .{ .found = fs, .count = 0 } });
}

/// Each divided path's marks: ticks across it (a major one longer), the
/// chosen path's in the selection's colour, its path under them.
fn skDrawWires(area: dvui.Rect.Physical, it: sketch_mode.SkPlace) void {
    const s = it.sketch;
    if (!it.shows(.constraints)) return;
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    const per_px = px / doc.state.view.ppm;
    for (s.wires.items, 0..) |w, wi| {
        if (w.removed) continue;
        const chosen = skSelected(.{ .wire = @intCast(wi) });
        const colour = if (chosen) app.colors.select else app.colors.guide;
        if (chosen) for (w.pieces.items) |p| {
            var segs: std.ArrayList(geom.Segment) = .empty;
            skl.pieces.appendSegments(s, ar, p, &segs) catch continue;
            for (segs.items) |sg| {
                var pts: std.ArrayList(geom.Point) = .empty;
                pts.append(ar, sg.start()) catch continue;
                app.flatten(ar, &pts, sg, 0.5 / doc.state.view.ppm) catch continue;
                const phys = ar.alloc(dvui.Point.Physical, pts.items.len) catch continue;
                for (pts.items, phys) |q, *o| o.* = sketch_mode.skPx(area, it, q);
                dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 5 * px, .color = .{ .color = app.colors.select.opacity(0.25) } });
            }
        };
        const ms = skl.wires.marks(s, ar, w) catch continue;
        // Marks closer than 3 px drawn every so often only.
        const part = (skl.wires.partLength(s, ar, w) catch 0) / per_px;
        const step: usize = if (part >= 3) 1 else @intFromFloat(@ceil(3 / @max(part, 1e-3)));
        for (ms) |mk| {
            if (!mk.major and mk.index % step != 0) continue;
            const half: f64 = @as(f64, if (mk.major) 8 else 5) * per_px;
            const n: geom.Point = .{ .x = -mk.dir.y * half, .y = mk.dir.x * half };
            const a = sketch_mode.skPx(area, it, .{ .x = mk.at.x - n.x, .y = mk.at.y - n.y });
            const b = sketch_mode.skPx(area, it, .{ .x = mk.at.x + n.x, .y = mk.at.y + n.y });
            dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = @as(f32, if (mk.major or chosen) 1.6 else 1.2) * px, .color = .{ .color = colour } });
        }
    }
}

/// Properties of what is chosen along paths: the selected curves'
/// length, and a divided path's (its length, parts, part length, every
/// how many a longer mark; Remove marks).
pub fn skPathProperties(it: sketch_mode.SkPlace) void {
    const s = it.sketch;
    const u = app.docUnits();
    if (skSelectedWire(s)) |wi| {
        const saved_group = app.pushGroup("wire");
        defer app.popGroup(saved_group);
        const ar = dvui.currentWindow().arena();
        const w = s.wires.items[wi];
        app.heading("{s}", .{"Divided path"}, 8401);
        const len = skl.wires.length(s, ar, w.pieces.items) catch 0;
        app.propText("Length", "{d:.3} {s}", .{ len * u.perMm(), u.symbol() }, 8402);
        if (canvas_grids.numberProp("Parts", @floatFromInt(w.count), 1, @floatFromInt(skl.wires.max_count), 8403)) |v| {
            const n: u32 = @intFromFloat(@round(v));
            sk_wire_parts = n;
            _ = sketch_mode.skEdit(.{ .wire_count = .{ .w = wi, .count = n, .major = w.major, .offset = w.offset } });
        }
        if (len > 0) if (canvas_grids.numberProp("Part length, mm", len / @as(f64, @floatFromInt(@max(w.count, 1))), 1e-3, len, 8404)) |v| {
            // As near that part length as whole parts come.
            const n: u32 = @intFromFloat(std.math.clamp(@round(len / v), 1, @as(f64, @floatFromInt(skl.wires.max_count))));
            sk_wire_parts = n;
            _ = sketch_mode.skEdit(.{ .wire_count = .{ .w = wi, .count = n, .major = w.major, .offset = w.offset } });
        };
        if (canvas_grids.numberProp("Longer every", @floatFromInt(w.major), 0, @floatFromInt(skl.wires.max_count), 8405)) |v| {
            _ = sketch_mode.skEdit(.{ .wire_count = .{ .w = wi, .count = w.count, .major = @intFromFloat(@round(v)), .offset = w.offset } });
        }
        if (canvas_grids.numberProp("Offset, mm", w.offset, -len, len, 8407)) |v| {
            _ = sketch_mode.skEdit(.{ .wire_count = .{ .w = wi, .count = w.count, .major = w.major, .offset = v } });
        }
        if (skWireLength(s, wi)) |ci| {
            var tb: [96]u8 = undefined;
            app.propText("Held", "{s}", .{sketch_ops.skConstraintText(&tb, s.constraints.items[ci])}, 8408);
        }
        app.keyButton(@src(), "hold-length", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        if (w.count > 0) app.keyButton(@src(), "hold-part-length", 0, .{ .expand = .horizontal });
        app.keyButton(@src(), "remove-marks", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        return;
    }
    const len = skSelectionLength(s) orelse return;
    const saved_group = app.pushGroup("path");
    defer app.popGroup(saved_group);
    app.propText("Path length", "{d:.3} {s}", .{ len * u.perMm(), u.symbol() }, 8406);
    app.keyButton(@src(), "hold-length", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
}

/// The area a click of the fill or tessellate tool takes, at the pointer:
/// its path, and its level beside the pointer (Face, or Path n of m).
fn skDrawAreaPreview(area: dvui.Rect.Physical, it: sketch_mode.SkPlace) void {
    const q = sketch_mode.sk_pointer orelse return;
    const px = dvui.windowNaturalScale();
    // A tessellation's cell, at the face level (the fill tool's).
    if (sketch_mode.sk_ink_tool == .fill and sketch_mode.sk_area_level == 0) if (sketch_mode.skCellAt(it.sketch, q)) |c| {
        const t = it.sketch.geometry.items[c.geom].kind.tessellation;
        const ar = dvui.currentWindow().arena();
        if (skl.tessellation.cell(it.sketch, ar, t, c.i, c.j, c.k) catch null) |o| for (o.wires) |ct| {
            if (ct.segments.len == 0) continue;
            const phys = ar.alloc(dvui.Point.Physical, ct.segments.len + 1) catch return;
            for (ct.segments, 0..) |sg, i| phys[i] = sketch_mode.skPx(area, it, sg.start());
            phys[ct.segments.len] = phys[0];
            dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 9 * px, .color = .{ .color = app.colors.select.opacity(0.3) } });
            dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 2 * px, .color = .{ .color = app.colors.select.opacity(0.9) } });
        };
        skAreaLabel(area, it, q, "Tile cell  ·  Tab: larger");
        return;
    };
    const all = sketch_mode.skAreas(it.sketch, q);
    if (all.len == 0) return;
    const k = @min(sketch_mode.sk_area_level, @as(u32, @intCast(all.len - 1)));
    for (all[k].found) |f| {
        skDrawFound(area, it, f, app.colors.select.opacity(0.3), 9 * px);
        skDrawFound(area, it, f, app.colors.select.opacity(0.9), 2 * px);
    }
    var lb: [48]u8 = undefined;
    const text = if (all[k].kind == .face) std.fmt.bufPrint(&lb, "Face  ·  Tab: larger", .{}) catch "" else std.fmt.bufPrint(&lb, "Path {d} of {d}  ·  Tab", .{ k + 1, all.len }) catch "";
    skAreaLabel(area, it, q, text);
}

/// The area tools' note beside the pointer.
fn skAreaLabel(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, q: geom.Point, text: []const u8) void {
    const px = dvui.windowNaturalScale();
    const at = sketch_mode.skPx(area, it, q);
    const font = dvui.Font.theme(.body).larger(-2);
    const sz = font.textSize(text);
    const r: dvui.Rect.Physical = .{ .x = at.x + 14 * px, .y = at.y + 14 * px, .w = (sz.w + 8) * px, .h = (sz.h + 4) * px };
    r.fill(.all(3 * px), .{ .color = .{ .color = app.colors.titlebar.opacity(0.95) } });
    dvui.renderText(.{ .font = font, .text = text, .rs = .{ .r = r, .s = px }, .p = .{ .x = r.x + 4 * px, .y = r.y + 2 * px }, .color = app.colors.select }) catch {};
}

/// A chosen piece of a curve, stroked on the screen.
fn skDrawFound(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, f: skl.pieces.Found, colour: dvui.Color, thick: f32) void {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    skl.pieces.foundSegments(it.sketch, a, f, &segs) catch return;
    if (segs.items.len == 0) return;
    var pts: std.ArrayList(geom.Point) = .empty;
    pts.append(a, segs.items[0].start()) catch return;
    for (segs.items) |seg| app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
    for (pts.items, phys) |p, *o| o.* = sketch_mode.skPx(area, it, p);
    dvui.Path.stroke(.{ .points = phys }, .{ .thickness = thick, .color = .{ .color = colour } });
}

/// The primitive picked in Properties' constraint list: haloed.
fn skDrawFlash(area: dvui.Rect.Physical, it: sketch_mode.SkPlace) void {
    const r = doc.sk_flash orelse return;
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const hi = sketch_palette.flash_colour;
    switch (r) {
        .geom => |g| {
            if (g >= s.geometry.items.len or s.geometry.items[g].removed) return;
            const geo = s.geometry.items[g];
            skDrawGeometry(area, it, geo, hi.opacity(0.35), 9 * px, false);
            skDrawGeometry(area, it, geo, hi, 3 * px, false);
        },
        .point => |pr| {
            const p = s.point(pr) catch return;
            const q = sketch_mode.skPx(area, it, p);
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

/// A constraint's tag: a dimension's (its value shown) or a mark's.
pub fn skConstraintTag(c: skl.Constraint) layout.tags.Tag {
    return switch (c.kind) {
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length => .dimensions,
        else => .constraints,
    };
}

/// The sketch being edited, over the dimmed canvas.
pub fn drawSketchMode(area: dvui.Rect.Physical) void {
    const it_doc = sketch_mode.skItem() orelse return;
    // A drag under way is drawn from a sandbox, made where letting go
    // would put it; the document changes when it is let go.
    var it = it_doc;
    if (sketch_mode.skDragTo()) |to| if (sketch_mode.skDragSandbox(it_doc.sketch, to)) |sb| {
        it.sketch = sb;
    };
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    area.fill(.square, .{ .color = .{ .color = app.colors.paper.opacity(0.72) } });
    // The ink alone (Ink only), at full strength: as it will be output.
    const ink_alone = it.hidden.eql(layout.tags.Preset.ink_only.hidden());
    drawSketchPictures(area, it, if (ink_alone) 1 else 0.85);
    if (it.shows(.ink)) drawSketchFigure(area, it, if (ink_alone) 1 else 0.85);
    const an = sketch_mode.skAnalysis();
    // Geometry the conflicting constraints touch.
    const conflicted = struct {
        fn f(anl: ?skl.solver.Analysis, sk_: *const skl.Sketch, g: skl.GeomId) bool {
            const x = anl orelse return false;
            for (x.conflicting) |ci| if (ci < sk_.constraints.items.len and skTouches(sk_, sk_.constraints.items[ci], g)) return true;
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
        for (s.geometry.items[0..3]) |g| skDrawGeometry(area, it, g, app.colors.guide.opacity(0.4), px, true);
        // The box only on a canvas or frame, where it is the sketch's
        // container; in its own space a sketch needs none.

    }
    // Curves bounding an area for certain (their joins held).
    const enclosing = skl.enclosed.curves(s, dvui.currentWindow().arena()) catch &.{};
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference) continue;
        // Each kind of thing drawn as its layer says (`layout.tags`).
        const tags = layout.tags.ofGeometry(g);
        if (!it.hidden.shows(tags)) continue;
        const id: skl.GeomId = @intCast(gi);
        // Free or held fully; on a held closed path or not.
        const encl = gi < enclosing.len and enclosing[gi];
        var colour = if (isFree(an, id))
            (if (encl) app.colors.enclosed else app.colors.ink)
        else if (encl) app.colors.enclosed_fixed else app.colors.fixed;
        // Construction in the construction style: its colour (deeper
        // when held fully), its pattern; a conflict or the selection
        // still shows over it.
        if (g.construction) colour = if (isFree(an, id)) app.colors.construction else ribbon_pane.mix(app.colors.construction, app.colors.ink, 0.35);
        if (conflicted(an, s, id)) colour = app.colors.overflow;
        if (skSelected(.{ .curve = id })) colour = app.colors.select;
        skDrawGeometry(area, it, g, colour, if (g.construction) px else 2 * px, g.construction);
        if (!it.shows(.points)) continue;
        // A Bézier curve's handles: construction lines from its ends to
        // their control points (dragged to shape it), never output.
        if (g.kind == .bezier) skBezierHandles(area, it, s, g.kind.bezier, px);
        var buf: [sketch_mode.sk_points_max]skl.PointRef = undefined;
        const ext = skExternalObject(s, id);
        for (sketch_mode.skPointsOf(s, g, &buf, id)) |r| {
            const p = s.point(r) catch continue;
            const sel = skSelected(.{ .point = r });
            // External geometry's curves come as many short pieces: only
            // their corners and loose ends are drawn as points.
            if (ext) |obj| if (!sel and !skExternalCorner(s, obj, id, p)) continue;
            // Construction geometry's points and a curve's handles are
            // construction points.
            if (!sel and (g.construction or r.role == .control1 or r.role == .control2)) {
                construction_style.point(sketch_mode.skPx(area, it, p), if (g.construction) colour else app.colors.construction, 4);
                continue;
            }
            const rad: f32 = if (sel) 4 else 2.5;
            skDot(sketch_mode.skPx(area, it, p), rad * px, if (sel) app.colors.select else colour);
        }
    }
    skDrawPieces(area, it);
    skDrawWires(area, it);
    skDrawFlash(area, it);
    // Equal sizes and angles in named sets: each member marked with its
    // set's name, the set's value noted once.
    var eq_sets: sketch_ops.EqualSets = .{};
    eq_sets.build(dvui.currentWindow().arena(), s);
    if (it.shows(.constraints)) sketch_ops.skDrawEqualSets(area, it, &eq_sets);
    // Constraint glyphs and values: marks and dimensions, each as the
    // layer says.
    for (s.constraints.items, 0..) |c, ci| {
        if (!it.shows(skConstraintTag(c))) continue;
        if (sketch_ops.skConstraintTucked(s, @intCast(ci))) continue;
        const anchor = sketch_ops.skAnchor(s, c) orelse continue;
        const q = sketch_mode.skPx(area, it, anchor);
        var colour = app.colors.guide;
        if (an) |x| {
            for (x.conflicting) |k| if (k == ci) {
                colour = app.colors.overflow;
            };
            for (x.redundant) |k| if (k == ci) {
                colour = app.colors.overflow.opacity(0.6);
            };
        }
        // Implied (not solved: it follows from the rest), fainter.
        if (!c.driving and !c.isDimension()) colour = colour.opacity(0.55);
        // Under the pointer (what a click picks): lit; chosen: the
        // selection's colour.
        const hover = if (doc.sk_lock == null and !tracks_edit.actionRunning()) if (sketch_mode.skTarget()) |t| t.pick == .constraint and t.pick.constraint == ci else false else false;
        if (hover) colour = app.colors.select.opacity(0.7);
        if (skSelected(.{ .constraint = @intCast(ci) })) colour = app.colors.select;
        var tb: [64]u8 = undefined;
        const text: []const u8 = switch (c.kind) {
            .coincident => {
                skRing(q, 5 * px, colour, if (hover) 2.5 * px else 1.5 * px);
                continue;
            },
            // Equal sizes and angles: their sets are named and noted once
            // (`skDrawEqualSets`); a chosen or pointed one shows its mark.
            .equal, .equal_angle => blk: {
                if (!skSelected(.{ .constraint = @intCast(ci) }) and !hover) continue;
                break :blk sketch_mode.skMarkText(&tb, c);
            },
            .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length, .joint_angle => blk: {
                // A reference dimension in parentheses, fainter.
                if (!c.driving and !hover) colour = colour.opacity(0.55);
                break :blk sketch_mode.skMarkText(&tb, c);
            },
            else => sketch_mode.skMarkText(&tb, c),
        };
        // A distance draws its line, its value along it; a radius a leader
        // from the centre through the curve, its value turned along it;
        // the rest their mark beside their anchor.
        switch (c.kind) {
            .distance, .distance_x, .distance_y => if (sketch_ops.skDimMeasure(s, c)) |ms| {
                if (c.place.hidden) continue;
                sketch_ops.drawDimension(area, it.at, ms, c.place, text, colour, doc.sk_dim_drag != null and doc.sk_dim_drag.?.c == ci);
                continue;
            },
            .radius, .diameter => if (sketch_ops.skRound(s, c)) |m| {
                if (c.place.hidden) continue;
                sketch_ops.drawRound(area, it.at, m, c.place, text, colour, doc.sk_dim_drag != null and doc.sk_dim_drag.?.c == ci);
                continue;
            },
            else => {},
        }
        canvas_dims.strokeText(text, .{ .at = .{ .x = q.x + 6 * px, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_y = 1 }, colour);
    }
    // The pointer's point of interest: a ring; locked, a ring and a cross.
    // None while an action runs (a drag, a pan, a box).
    if (if (tracks_edit.actionRunning()) null else sketch_mode.skTarget()) |t| {
        const q = sketch_mode.skPx(area, it, t.at);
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
            if (t.pick == .curve and t.pick.curve < s.geometry.items.len) skDrawGeometry(area, it, s.geometry.items[t.pick.curve], app.colors.select.opacity(0.55), 4 * px, false);
            // A constraint is lit where it is drawn.
            if (!ring) skRing(q, 4 * px, app.colors.select, 1.5 * px) else if (t.pick != .curve and t.pick != .constraint) skDot(q, 3.5 * px, app.colors.select);
        }
    }
    // What is being drawn or dragged is drawn where a click (or letting
    // go) puts it: snapped when snapping is on, else at the pointer (the
    // owner, 2026-11-30). The pointer is a ring (`drawPointer`), showing
    // how far that is against the pick radius; the snapped place gets a ring.
    const to: ?geom.Point = if (sketch_mode.skDragMoving() != null) sketch_mode.skDragTo() else if (sketch_mode.sk_tool != .none) sketch_mode.skClickPoint() else null;
    if (sketch_mode.sk_tool != .none and doc.sk_nclicks > 0) if (to) |p| {
        skToolPreview(area, it, p, px);
        for (doc.sk_clicks[0..doc.sk_nclicks]) |c| construction_style.point(sketch_mode.skPx(area, it, c), app.colors.construction, 5);
    };
    if (to) |p| if (sketch_mode.sk_pointer) |raw| if (doc.sk_lock == null and sketch_mode.skDist(raw, p) * doc.state.view.ppm > 0.5)
        construction_style.point(sketch_mode.skPx(area, it, p), app.colors.construction, 5);
    if (doc.sk_box) |b| if (!b.pan) {
        const r = doc.state.view.rect(area, .{ .x0 = @min(b.start.x, b.at.x) + it.at.x, .y0 = @min(b.start.y, b.at.y) + it.at.y, .x1 = @max(b.start.x, b.at.x) + it.at.x, .y1 = @max(b.start.y, b.at.y) + it.at.y });
        r.fill(.square, .{ .color = .{ .color = app.colors.select.opacity(0.1) } });
        r.stroke(.square, .{ .thickness = px, .color = .{ .color = app.colors.select } });
    };
    // The readout.
    if (an) |x| {
        doc.state.status = if (!x.solved)
            std.fmt.bufPrint(&sketch_mode.sk_status_buf, "{s}: {d} conflicting constraint{s} · Enter for the summary ", .{ it.name, x.conflicting.len, if (x.conflicting.len == 1) "" else "s" }) catch ""
        else if (x.fully_constrained)
            std.fmt.bufPrint(&sketch_mode.sk_status_buf, "{s}: fully constrained · Enter for the summary ", .{it.name}) catch ""
        else
            std.fmt.bufPrint(&sketch_mode.sk_status_buf, "{s}: {d} degree{s} of freedom left · Enter for the summary ", .{ it.name, x.dof, if (x.dof == 1) "" else "s" }) catch "";
        if (sketch_mode.sk_note.len > 0 and platform.monotonicNs() < sketch_mode.sk_note_until) {
            const readout = dvui.currentWindow().arena().dupe(u8, doc.state.status) catch "";
            // Shown, not logged again: the note went into the log when
            // it was said, and the readout is redrawn every frame.
            doc.state.status = std.fmt.bufPrint(&sketch_mode.sk_status_buf, "{s}· {s}", .{ sketch_mode.sk_note, readout }) catch doc.state.status;
            app.logged_status = app.statusKey(doc.state.status);
        }
    }
    skDimEntry(area);
    if (sketch_mode.sk_summary) skSummary(area);
}

/// While a tool places: what a click at `p` would make, made by the tool
/// itself (`skToolMake`) in a copy of the sketch and drawn, the copy then
/// dropped (the owner, 2026-11-29: one path for what tools make and what
/// they show, not a drawing per tool). A guide from the last click to
/// where a click puts the next.
fn skToolPreview(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, p: geom.Point, px: f32) void {
    const ar = dvui.currentWindow().arena();
    // A Bézier curve's handles are guides of their own (drawn with the
    // curve below, each from the end it belongs to): no guide from the
    // last click, which is the other end or the other handle.
    if (!(sketch_mode.sk_tool == .bezier and doc.sk_nclicks >= 2)) {
        const last = doc.sk_clicks[doc.sk_nclicks - 1];
        skDashed(&.{ sketch_mode.skPx(area, it, last), sketch_mode.skPx(area, it, p) }, app.colors.construction, px);
    }
    // Tessellating finds the area round each click: not done each frame.
    if (sketch_mode.sk_tool == .tessellate) return;
    var sb = it.sketch.clone(ar) catch return;
    const n0 = sb.geometry.items.len;
    const mk: sketch_ops.SkMake = .{ .sandbox = &sb };
    _ = sketch_ops.skToolMake(&mk, skStageClicks(p), sketch_mode.sk_construction);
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
        sb.appendSegments(ar, sb.geometry.items[gi], &segs) catch continue;
        for (segs.items) |sg| skPreview(area, it, &.{sg});
    }
    // What it makes as construction (a polygon's circle, construction
    // mode's lines) in the construction style; the rest as the selection.
    for (sb.geometry.items[@min(n0, sb.geometry.items.len)..]) |g| {
        if (g.removed) continue;
        if (g.construction) {
            // Drawn from the copy (its unknowns are the copy's).
            var in_copy = it;
            in_copy.sketch = &sb;
            skDrawGeometry(area, in_copy, g, app.colors.construction, px, true);
            continue;
        }
        if (g.kind == .bezier) skBezierHandles(area, it, &sb, g.kind.bezier, px);
        var segs: std.ArrayList(geom.Segment) = .empty;
        switch (g.kind) {
            .point => |q| skDot(sketch_mode.skPx(area, it, .{ .x = sb.vars.items[q.x], .y = sb.vars.items[q.y] }), 2.5 * px, app.colors.select),
            else => sb.appendSegments(ar, g, &segs) catch {},
        }
        for (segs.items) |sg| skPreview(area, it, &.{sg});
    }
}

/// A Bézier curve's handles: construction lines from its ends to their
/// control points, never output.
fn skBezierHandles(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, s: anytype, bz: anytype, px: f32) void {
    const q = s.bezierPoints(bz);
    skDashed(&.{ sketch_mode.skPx(area, it, q[0]), sketch_mode.skPx(area, it, q[1]) }, app.colors.construction, px);
    skDashed(&.{ sketch_mode.skPx(area, it, q[3]), sketch_mode.skPx(area, it, q[2]) }, app.colors.construction, px);
}

/// The clicks a tool's preview is made from: those made, the pointer `p`
/// as the next, and any after it standing in for stages not reached (a
/// full turn for a sweep not yet given, a round-rect's starting radius,
/// an ellipse half as wide as long, a Bézier curve's handles on its ends).
fn skStageClicks(p: geom.Point) [4]geom.Point {
    var c = doc.sk_clicks;
    const n = doc.sk_nclicks;
    const need = sketch_ops.skToolClicks(sketch_mode.sk_tool);
    for (n..@max(need, n + 1)) |i| if (i < c.len) {
        c[i] = p;
    };
    const turned = struct {
        fn f(about: geom.Point, q: geom.Point, by: f64) geom.Point {
            const dx = q.x - about.x;
            const dy = q.y - about.y;
            return .{ .x = about.x + dx * @cos(by) - dy * @sin(by), .y = about.y + dx * @sin(by) + dy * @cos(by) };
        }
    }.f;
    switch (sketch_mode.sk_tool) {
        .arc_centre => if (n == 1) {
            c[2] = turned(c[0], p, -1e-3);
        },
        .ellipse_centre, .ellipse_axis, .ellipse_arc => if (n == 1) {
            const centre = if (sketch_mode.sk_tool == .ellipse_axis) sketch_ops.skMid(c[0], p) else c[0];
            c[2] = .{ .x = centre.x - (p.y - centre.y) / 2, .y = centre.y + (p.x - centre.x) / 2 };
            c[3] = turned(centre, c[2], -1e-3);
        } else if (n == 2 and sketch_mode.sk_tool == .ellipse_arc) {
            c[3] = turned(c[0], p, -1e-3);
        },
        .round_rect_centre, .round_rect_corners => if (n == 1) {
            const b = skl.library.roundRectBox(if (sketch_mode.sk_tool == .round_rect_centre) .centre else .corners, c[0], p);
            const r = skl.library.startRadius(b);
            c[2] = .{ .x = b.x1 - r, .y = b.y1 - r };
        },
        // A slot: its radius a quarter of its length to start with.
        .slot => if (n == 1) {
            const dx = p.x - c[0].x;
            const dy = p.y - c[0].y;
            c[2] = .{ .x = p.x - dy / 4, .y = p.y + dx / 4 };
        },
        // An arc slot: a quarter turn and a fifth of its radius wide to
        // start with.
        .arc_slot, .arc_slot_flat => if (n == 1) {
            c[2] = turned(c[0], p, std.math.pi / 2.0);
            c[3] = .{ .x = c[0].x + (p.x - c[0].x) * 1.1, .y = c[0].y + (p.y - c[0].y) * 1.1 };
        } else if (n == 2) {
            c[3] = .{ .x = c[0].x + (c[1].x - c[0].x) * 1.1, .y = c[0].y + (c[1].y - c[0].y) * 1.1 };
        },
        .bezier => if (n == 1) {
            c[2] = c[0];
            c[3] = p;
        } else if (n == 2) {
            c[3] = c[1];
        },
        else => {},
    }
    return c;
}

/// Geometry being drawn or dragged, in the selection's colour.
fn skPreview(area: dvui.Rect.Physical, it: sketch_mode.SkPlace, segs: []const geom.Segment) void {
    const a = dvui.currentWindow().arena();
    var pts: std.ArrayList(geom.Point) = .empty;
    pts.append(a, segs[0].start()) catch return;
    for (segs) |seg| app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
    for (pts.items, phys) |p, *o| o.* = sketch_mode.skPx(area, it, p);
    dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 1.5 * dvui.windowNaturalScale(), .color = .{ .color = app.colors.select } });
}

/// A dimension's value being entered, by the dimension: Enter sets it,
/// Esc leaves it as it is.
fn skDimEntry(area: dvui.Rect.Physical) void {
    const d = &(doc.sk_dim orelse return);
    const it = sketch_mode.skItem() orelse return;
    if (d.c >= it.sketch.constraints.items.len) {
        doc.sk_dim = null;
        return;
    }
    const c = it.sketch.constraints.items[d.c];
    const ns = dvui.windowNaturalScale();
    // A plain widget in the canvas, by the dimension: in the main window,
    // so it takes the keyboard as the expression line does.
    var holder = dvui.box(@src(), .{}, .{ .rect = .{ .x = (d.at.x - area.x) / ns + 8, .y = (d.at.y - area.y) / ns - 42, .w = 150, .h = 40 }, .background = true, .border = .all(1), .corners = .all(4), .padding = .all(2), .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } });
    defer holder.deinit();
    // Enter and Esc, taken before the entry sees them (it would keep
    // Enter for itself).
    var enter = false;
    var close = false;
    if (sketch_mode.sk_dim_id) |id| if (id == dvui.focusedWidgetId()) for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => enter = true,
            kact("dialog.cancel") => close = true,
            else => continue,
        }
        e.handle(@src(), holder.data());
    };
    var te = dvui.textEntry(@src(), .{}, .{ .expand = .horizontal, .font = .theme(.mono) });
    sketch_mode.sk_dim_id = te.data().id;
    if (d.fresh) {
        var buf: [32]u8 = undefined;
        const v = sketch_ops.skShownValue(c) orelse 0;
        const shown = if (c.expr.len > 0) c.expr else std.fmt.bufPrint(&buf, "{d:.3}", .{if (sketch_ops.skIsAngle(c)) v else @abs(v)}) catch "";
        te.textSet(shown, true);
        d.fresh = false;
    }
    // Asked for over a few frames: a new entry takes focus once it exists.
    if (d.focus_tries > 0) {
        if (te.data().id == dvui.focusedWidgetId()) {
            d.focus_tries = 0;
        } else {
            d.focus_tries -= 1;
            dvui.focusSubwindow(null, null);
            dvui.focusWidget(te.data().id, null, null);
            dvui.refresh(null, @src(), null);
        }
    }
    if (enter) {
        const text = std.mem.trim(u8, te.textGet(), " ");
        // An expression of the parameters (mm, or degrees), kept with the
        // dimension; a plain number, in the document's units, is a value.
        if (!skl.expr.isNumber(text) and text.len > 0) {
            _ = sketch_mode.skEdit(.{ .expr = .{ .c = d.c, .text = text } });
            if (sketch_mode.skItem()) |it2| if (it2.sketch.exprError(d.c)) |err| {
                doc.state.status = switch (err) {
                    error.UnknownName => "That expression names a parameter the sketch does not have. ",
                    error.Syntax => "That expression cannot be read. ",
                    error.Cycle => "Those parameters refer to each other in a circle. ",
                    error.Domain => "That expression has no value (a division by zero, say). ",
                };
            };
        } else if (std.fmt.parseFloat(f64, text)) |v| {
            // No distance is negative (the owner, 2026-11-24); its side is
            // the constraint's own.
            if (v < 0 and !sketch_ops.skIsAngle(c)) {
                app.tell("A distance is never negative: the side is kept as drawn. ");
            } else {
                if (c.expr.len > 0) _ = sketch_mode.skEdit(.{ .expr = .{ .c = d.c, .text = "" } });
                _ = sketch_mode.skEdit(.{ .value = .{ .c = d.c, .value = sketch_ops.skFromShown(c, v) } });
            }
        } else |_| app.tell("Not a number. ");
        close = true;
    }
    te.deinit();
    if (close) {
        doc.sk_dim = null;
        if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    }
}

/// The summary: what holds the sketch, before leaving it.
fn skSummary(area: dvui.Rect.Physical) void {
    const saved_group = app.pushGroup("sketch.summary");
    defer app.popGroup(saved_group);
    const it = sketch_mode.skItem() orelse return;
    const an = sketch_mode.skAnalysis();
    const ns = dvui.windowNaturalScale();
    const w: f32 = 380;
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
            dvui.labelNoFmt(@src(), "Fully constrained.", .{}, .{})
        else
            dvui.label(@src(), "Not fully constrained: {d} degree{s} of freedom left.", .{ x.dof, if (x.dof == 1) "" else "s" }, .{ .color_text = .{ .color = app.colors.overflow } });
        if (x.conflicting.len > 0) dvui.label(@src(), "Conflicting: {d} constraint{s}, marked in the list.", .{ x.conflicting.len, if (x.conflicting.len == 1) "" else "s" }, .{ .color_text = .{ .color = app.colors.overflow } });
        if (x.redundant.len > 0) dvui.label(@src(), "Redundant: {d} constraint{s}, marked in the list.", .{ x.redundant.len, if (x.redundant.len == 1) "" else "s" }, .{ .color_text = .{ .color = app.colors.overflow } });
    }
    dvui.label(@src(), "{d} geometr{s}, {d} constraint{s}.", .{ n_geo, if (n_geo == 1) "y" else "ies", it.sketch.constraints.items.len, if (it.sketch.constraints.items.len == 1) "" else "s" }, .{});
    if (sketch_mode.skOnWorkspace()) if (sketch_mode.sketchExtent(it)) |b| dvui.label(@src(), "Extent {d:.2} × {d:.2} {s}.", .{ b.width() * app.docUnits().perMm(), b.height() * app.docUnits().perMm(), app.docUnits().symbol() }, .{});
    dvui.labelNoFmt(@src(), "Enter accepts and leaves · Esc goes back to sketching", .{}, .{ .margin = .{ .y = 8 }, .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.65) } });
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.keyButton(@src(), "accept-and-leave", 0, .{});
    app.keyButton(@src(), "back-to-sketching", 0, .{});
}

// Palette and properties ----------------------------------------------------------
