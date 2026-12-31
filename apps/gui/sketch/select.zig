const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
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
const flow_view = @import("../flow/root.zig");
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_run = @import("run.zig");
const sketch_captions = @import("captions.zig");
const sketch_ink = @import("ink.zig");
const sketch_events = @import("events.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_constrain = @import("constrain.zig");
const cdim = skl.constraint.dimension;

/// The sketch selection keeps only what the sketch still has: an undo, or
/// an object made again, can take pieces away under it.
pub fn skPruneSelection() void {
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    var i: usize = doc.sk_sel.items.len;
    while (i > 0) {
        i -= 1;
        const keep = switch (doc.sk_sel.items[i]) {
            .curve => |g| g < s.geometry.items.len and !s.geometry.items[g].removed,
            .point => |r| r.geom < s.geometry.items.len and !s.geometry.items[r.geom].removed,
            .constraint => |c| c < s.constraints.items.len,
            .piece => |f| f.geom < s.geometry.items.len and !s.geometry.items[f.geom].removed,
            .crossing => |x| x.a < s.geometry.items.len and !s.geometry.items[x.a].removed and x.b < s.geometry.items.len and !s.geometry.items[x.b].removed,
            .wire => |w| skl.wires.get(s, w) != null,
        };
        if (!keep) _ = doc.sk_sel.orderedRemove(i);
    }
    if (doc.sk_sel.items.len == 0) doc.sk_clicked.clearRetainingCapacity();
    var k: usize = doc.sk_clicked.items.len;
    while (k > 0) {
        k -= 1;
        const g = switch (doc.sk_clicked.items[k].pick) {
            .curve => |c| c,
            .point => |r| r.geom,
            .constraint, .crossing, .piece, .wire => continue,
        };
        if (g >= s.geometry.items.len or s.geometry.items[g].removed) _ = doc.sk_clicked.orderedRemove(k);
    }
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
    var picks: std.ArrayList(sketch_pick.SkPick) = .empty;
    defer picks.deinit(doc.state.gpa);
    skObjectPicks(s, o, &picks);
    for (picks.items) |q| if (!skSelected(q)) return o;
    return null;
}

/// The piece clicked to choose each object chosen whole: it stands for
/// the object where one piece is wanted (a constraint to geometry outside
/// it, a caption, a connection), so a vertex or centre can be held from
/// outside without first going inside.
pub const SkClicked = struct { obj: skl.GroupId, pick: sketch_pick.SkPick };

/// The selection with each object chosen whole standing as the piece
/// clicked to choose it (at the place of its first member). An object
/// chosen with no piece known stays whole.
pub fn skEffective(a: std.mem.Allocator) []const sketch_pick.SkPick {
    const it = sketch_session.skItem() orelse return doc.sk_sel.items;
    var out: std.ArrayList(sketch_pick.SkPick) = .empty;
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
            // Boxed or all chosen, no piece clicked: a circle or an arc
            // made as an object is its one curve.
            const only = skOnlyCurve(it.sketch, o) orelse {
                out.append(a, p) catch return doc.sk_sel.items;
                continue;
            };
            if (p == .curve and p.curve == only) out.append(a, p) catch return doc.sk_sel.items;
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

/// The one drawn curve object `o` has, if it has just one (a circle, an
/// arc); null for one of several (a rectangle).
pub fn skOnlyCurve(s: *const skl.Sketch, o: skl.GroupId) ?skl.GeomId {
    var geoms: std.ArrayList(skl.GeomId) = .empty;
    defer geoms.deinit(doc.state.gpa);
    s.groups.internalGeometry(doc.state.gpa, o, &geoms) catch return null;
    var only: ?skl.GeomId = null;
    for (geoms.items) |g| {
        if (g >= s.geometry.items.len or s.geometry.items[g].removed or s.geometry.items[g].kind == .point) continue;
        if (only != null) return null;
        only = g;
    }
    return only;
}

/// The object a click on `p` picks whole: the object round its geometry,
/// unless the editor is inside that object.
pub fn skPickObject(s: *const skl.Sketch, p: sketch_pick.SkPick) ?skl.GroupId {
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
fn skObjectPicks(s: *const skl.Sketch, o: skl.GroupId, out: *std.ArrayList(sketch_pick.SkPick)) void {
    var geoms: std.ArrayList(skl.GeomId) = .empty;
    defer geoms.deinit(doc.state.gpa);
    s.groups.internalGeometry(doc.state.gpa, o, &geoms) catch return;
    for (geoms.items) |g| {
        if (g >= s.geometry.items.len or s.geometry.items[g].removed) continue;
        const q: sketch_pick.SkPick = if (s.geometry.items[g].kind == .point) .{ .point = .{ .geom = g, .role = .point } } else .{ .curve = g };
        out.append(doc.state.gpa, q) catch {};
    }
}

/// Object `o` chosen whole (or with `toggle`, put in or taken out whole),
/// `piece` (when known) the piece clicked to choose it.
pub fn skSelectObject(s: *const skl.Sketch, o: skl.GroupId, toggle: bool, piece: ?sketch_pick.SkPick) void {
    var picks: std.ArrayList(sketch_pick.SkPick) = .empty;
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
    var picks: std.ArrayList(sketch_pick.SkPick) = .empty;
    defer picks.deinit(doc.state.gpa);
    skObjectPicks(s, o, &picks);
    if (picks.items.len == 0 or picks.items.len != doc.sk_sel.items.len) return false;
    for (picks.items) |q| if (!skSelected(q)) return false;
    return true;
}

/// A click on `p`: it alone is selected, or with Ctrl it goes in or out.
/// A piece of a composite object picks the object; a second click on an
/// object already chosen goes inside it, picking the piece.
pub fn skClickSelect(p: sketch_pick.SkPick, toggle: bool) void {
    if (sketch_session.skItem()) |it| {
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
    for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
        .curve => |g| return .{ .g = g, .at = h.at },
        else => {},
    };
    return null;
}

/// The piece under the pointer (Shift held): of the nearest curve,
/// between its cuts either side.
pub fn skHoverPiece(s: *const skl.Sketch) ?skl.pieces.Found {
    const h = skCurveHit() orelse return null;
    return skl.pieces.pieceAt(s, dvui.currentWindow().arena(), h.g, h.at) catch null;
}

/// Shift+click at `q`: on a curve, the piece of it between its cuts
/// (its ends, points on it, where other curves cross it) goes in or out
/// of the selection; off every curve, the pieces of the smallest closed
/// path round `q` (a fill's boundary) go in, or out when all are in.
pub fn skPieceSelect(s: *const skl.Sketch, q: geom.Point) void {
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
pub fn skRegionPicking() bool {
    return sketch_tools.sk_tool == .none and (sketch_ink.sk_ink_tool == .none or sketch_ink.sk_ink_tool == .stroke) and !sketch_events.sk_shift and !sketch_tools.sk_xf and
        sketch_events.sk_pan == null and !sketch_run.holding() and sketch_pick.sk_pointer != null and sketch_pick.skTarget() == null;
}

/// A click in region `r`: its boundary selected (Ctrl, `add`: in, or out
/// when all of it is in already).
pub fn skRegionSelect(r: skl.pieces.Area, add: bool) void {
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
pub fn skChainOnSecondPress(s: *const skl.Sketch, p: sketch_pick.SkPick, add: bool) bool {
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

/// The last press on a dimension, for a second soon after it.
var sk_dim_click: ?struct { ns: i128, c: skl.ConstraintId } = null;

/// A press on `p`: a second press on the same dimension soon after the
/// first (a double-click) opens its value where it is drawn (Mnemopyx
/// 2026-12-22). Whether it did.
pub fn skDimOnSecondPress(s: *const skl.Sketch, p: ?sketch_pick.SkPick, area: dvui.Rect.Physical) bool {
    const last = sk_dim_click;
    sk_dim_click = null;
    const c = if (p) |x| switch (x) {
        .constraint => |c| c,
        else => return false,
    } else return false;
    if (c >= s.constraints.items.len or sketch_annotate.skShownValue(s.constraints.items[c]) == null) return false;
    const now = platform.monotonicNs();
    if (last) |l| if (l.c == c and now - l.ns < sk_double_ns) {
        sketch_constrain.skOpenDim(c, area);
        return true;
    };
    sk_dim_click = .{ .ns = now, .c = c };
    return false;
}

/// `p` in or out of the selection as it is (never widened to an object:
/// pieces and paths are the geometry's own).
fn skTogglePick(p: sketch_pick.SkPick) void {
    for (doc.sk_sel.items, 0..) |x, i| if (std.meta.eql(x, p)) {
        _ = doc.sk_sel.orderedRemove(i);
        return;
    };
    doc.sk_sel.append(doc.state.gpa, p) catch {};
}

/// A chosen piece as a pick: a whole curve as the curve itself.
fn skFoundPick(f: skl.pieces.Found) sketch_pick.SkPick {
    // A macro's whole ring or border stays a piece: the geometry is the
    // whole macro.
    return if (f.whole() and f.part.isWhole()) .{ .curve = f.geom } else .{ .piece = f };
}

/// A click at `at`, not on something that can be dragged: a fill or a stroke
/// with those tools on; with Shift the piece there; else what is there is
/// chosen, or the region round it, or nothing.
pub fn skClickAt(it: sketch_session.SkPlace, at: geom.Point) void {
    const s = it.sketch;
    const ctrl = sketch_events.sk_press_ctrl;
    if (sketch_events.sk_press_shift) return skPieceSelect(s, at);
    switch (sketch_ink.sk_ink_tool) {
        .fill => return sketch_ink.skFillAt(s, at, ctrl),
        .stroke => {
            // Text lying over an axis is what is meant: an axis takes no ink.
            const on_curve = if (sketch_pick.skTarget()) |t| t.pick != .curve or t.pick.curve >= 3 else false;
            if (on_curve or !sketch_captions.skInkTextAt(.{ .x = at.x + it.at.x, .y = at.y + it.at.y })) sketch_ink.skStrokeAt(s);
        },
        .none => if (sketch_pick.skTarget()) |t| {
            skClickSelect(t.pick, ctrl);
        } else if (sketch_ink.skAreaAt(s, at)) |region| {
            skRegionSelect(region, ctrl);
        } else if (!ctrl) doc.sk_sel.clearRetainingCapacity(),
    }
}

/// Ctrl+A: everything drawn in the sketch chosen, curves and lone points
/// (its objects whole), never the origin and axes.
pub fn skSelectAll() void {
    const it = sketch_session.skItem() orelse return;
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_clicked.clearRetainingCapacity();
    for (it.sketch.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference or !it.hidden.shows(layout.tags.ofGeometry(g))) continue;
        const id: skl.GeomId = @intCast(gi);
        doc.sk_sel.append(doc.state.gpa, if (g.kind == .point) .{ .point = .{ .geom = id, .role = .point } } else .{ .curve = id }) catch {};
    }
}

/// Removes the selected constraints, then the selected geometry (with
/// its constraints).
pub fn skDeleteSelection() void {
    @import("../clipboard.zig").oneStep(deleteSelection);
}

fn deleteSelection() void {
    const it = sketch_session.skItem() orelse return;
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
            // (A guide by either end of its line.)
            .point => |r| if (r.role == .point or skl.guide.ofLine(it.sketch, r.geom) != null) geos.append(doc.state.gpa, r.geom) catch {},
            .piece => {},
            .crossing => {},
            .wire => |w| _ = sketch_session.skEdit(.{ .unwire = w }),
        }
    }
    if (cons.items.len > 0) _ = sketch_session.skEdit(.{ .unconstrain_all = cons.items });
    for (geos.items) |g| {
        if (g < it.sketch.geometry.items.len and !it.sketch.geometry.items[g].reference and !it.sketch.geometry.items[g].removed) _ = sketch_session.skEdit(.{ .remove = g });
    }
    for (objs.items) |o| _ = sketch_session.skEdit(.{ .remove_object = o });
    doc.sk_sel.clearRetainingCapacity();
}

pub fn skSelected(p: sketch_pick.SkPick) bool {
    for (doc.sk_sel.items) |x| if (std.meta.eql(x, p)) return true;
    return false;
}

// Drawing ------------------------------------------------------------------------------
