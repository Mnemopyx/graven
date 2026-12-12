const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const sheet_view = @import("../sheet/root.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Parent = layout.model.Parent;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;
const strokefont = geom.strokefont;
const canvas_dims = @import("dims.zig");
const canvas_grids = @import("grids.zig");
const canvas_pointer = @import("pointer.zig");
const app = @import("../main.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_draw = @import("../sketch/draw.zig");
const canvas_loupe = @import("loupe.zig");
const canvas_groups = @import("groups.zig");
const canvas_snap = @import("snap.zig");
const canvas_events = @import("events.zig");
const canvas_pick = @import("pick.zig");

/// A feature under the pointer: the end a constraint would take, the
/// parent it is measured in, and its line, space mm.
pub const FeatureHit = struct {
    end: ConstraintEnd,
    parent: constrain.Parent,
    p0: geom.Point,
    p1: geom.Point,
};

/// The flagged constraints, checked again when the model has changed.
pub fn constraintIssues() []const constrain.Issue {
    if (doc.constraint_issues_rev != doc.state.model.revision) {
        doc.state.gpa.free(doc.constraint_issues);
        doc.constraint_issues = constrain.check(&doc.state.model, doc.state.gpa) catch &.{};
        doc.constraint_issues_rev = doc.state.model.revision;
    }
    return doc.constraint_issues;
}

pub fn constraintIssue(id: layout.model.ObjectId) ?constrain.Issue {
    for (constraintIssues()) |i| if (i.constraint == id) return i;
    return null;
}

/// The positioning object the context is, if it is one.
pub fn contextObject() ?layout.model.ObjectId {
    const m = &doc.state.model;
    return switch (doc.state.context) {
        .panel => |pi| m.panels.items[pi].id,
        .region => |r| m.regionsIn(r.parent)[r.region].id,
        .art => |l| m.panels.items[l.panel].art.items[l.index].id,
        .image => |im| if (canvas_grids.imageAt(im.space, im.index)) |image| image.id else null,
        .figure_place => |c| if (canvas_grids.figurePlaceAt(c.space, c.index)) |fp| fp.id else null,
        else => null,
    };
}

/// The objects constraints may be put on in the shown space.
pub fn constrainables(a: std.mem.Allocator) []layout.model.ObjectId {
    var list: std.ArrayList(layout.model.ObjectId) = .empty;
    const m = &doc.state.model;
    if (doc.shown_space < m.spaces.items.len) for (m.spaces.items[doc.shown_space].regions.items) |r| {
        list.append(a, r.id) catch {};
        for (r.path.items) |cp| list.append(a, cp.id) catch {};
    };
    for (m.panels.items) |p| {
        if (p.space != app.spaceId(doc.shown_space)) continue;
        list.append(a, p.id) catch {};
        for (p.regions.items) |r| {
            list.append(a, r.id) catch {};
            for (r.path.items) |cp| list.append(a, cp.id) catch {};
        }
        for (p.art.items) |x| list.append(a, x.id) catch {};
    }
    if (doc.shown_space < m.spaces.items.len) for (m.spaces.items[doc.shown_space].images.items) |im| list.append(a, im.id) catch {};
    if (doc.shown_space < m.spaces.items.len) for (m.spaces.items[doc.shown_space].figure_places.items) |fp| list.append(a, fp.id) catch {};
    return list.items;
}

pub fn offsetBox(b: geom.Box, o: geom.Point) geom.Box {
    return .{ .x0 = b.x0 + o.x, .x1 = b.x1 + o.x, .y0 = b.y0 + o.y, .y1 = b.y1 + o.y };
}

const all_features = [_]Feature{ .left, .centre_x, .right, .origin_x, .bottom, .centre_y, .top, .origin_y, .baseline };

/// Feature `f`'s line on box `b` (space mm), at `pos` on its axis; a point
/// object's line is a short one through it.
pub fn featureLine(f: Feature, pos: f64, b: geom.Box) [2]geom.Point {
    const reach = 10 / doc.state.view.ppm;
    if (f.vertical()) {
        const x0 = if (b.width() > 0) b.x0 else b.x0 - reach;
        const x1 = if (b.width() > 0) b.x1 else b.x1 + reach;
        return .{ .{ .x = x0, .y = pos }, .{ .x = x1, .y = pos } };
    }
    const y0 = if (b.height() > 0) b.y0 else b.y0 - reach;
    const y1 = if (b.height() > 0) b.y1 else b.y1 + reach;
    return .{ .{ .x = pos, .y = y0 }, .{ .x = pos, .y = y1 } };
}

/// The feature nearest `at` (space mm) within a few pixels: any, or once a
/// first is picked, one on its axis of the same object, a peer or the
/// parent.
pub fn featureHit(at: geom.Point) ?FeatureHit {
    const m = &doc.state.model;
    const a = dvui.currentWindow().arena();
    const tol = 7 / doc.state.view.ppm;
    var best: ?FeatureHit = null;
    var best_d: f64 = std.math.inf(f64);
    const consider = struct {
        fn f(hit: FeatureHit, p: geom.Point, t: f64, rank: f64, bh: *?FeatureHit, bd: *f64) void {
            const vertical = hit.end.feature.vertical();
            const along_lo = if (vertical) @min(hit.p0.x, hit.p1.x) else @min(hit.p0.y, hit.p1.y);
            const along_hi = if (vertical) @max(hit.p0.x, hit.p1.x) else @max(hit.p0.y, hit.p1.y);
            const along = if (vertical) p.x else p.y;
            if (along < along_lo - t or along > along_hi + t) return;
            const d = @abs(if (vertical) p.y - hit.p0.y else p.x - hit.p0.x);
            if (d > t) return;
            const score = d + rank * t * 0.2;
            if (score < bd.*) {
                bd.* = score;
                bh.* = hit;
            }
        }
    }.f;
    const rank = struct {
        pub fn of(f: Feature) f64 {
            return switch (f) {
                .left, .right, .bottom, .top => 0,
                .origin_x, .origin_y => 1,
                .baseline => 0.5,
                .centre_x, .centre_y => 2,
            };
        }
    }.of;
    const first = doc.constrain_first;
    const first_parent: ?constrain.Parent = if (first) |f| f.parent else null;
    // The parent panel, if the first pick's parent is one: its features
    // are offered as the parent's, not as a peer's.
    const parent_panel_id: ?layout.model.ObjectId = if (first_parent) |fp| switch (fp) {
        .panel => |pi| m.panels.items[pi].id,
        .space => null,
    } else null;
    for (constrainables(a)) |id| {
        if (parent_panel_id != null and id == parent_panel_id.?) continue;
        const parent = constrain.parentOf(m, id) orelse continue;
        // Any frame of the first pick's workspace (a column in a panel
        // against a line on the canvas): positions are in one space.
        if (first_parent) |fp| if (constrain.spaceOf(m, fp) != constrain.spaceOf(m, parent)) continue;
        const off = constrain.frameOffset(m, parent);
        const box = offsetBox(constrain.boxOf(m, id) orelse continue, off);
        const point = canvas_pointer.isControlPoint(id);
        for (all_features) |f| {
            if (first) |fh| if (f.vertical() != fh.end.feature.vertical()) continue;
            // A path's point has only its place: its origin.
            if (point and f != .origin_x and f != .origin_y) continue;
            const end: ConstraintEnd = .{ .object = id, .feature = f };
            if (first) |fh| if (std.meta.eql(fh.end, end)) continue;
            const pos = (constrain.featureAt(m, parent, end) orelse continue) + if (f.vertical()) off.y else off.x;
            const line = featureLine(f, pos, box);
            consider(.{ .end = end, .parent = parent, .p0 = line[0], .p1 = line[1] }, at, tol, rank(f), &best, &best_d);
        }
    }
    // Construction lines in the shown space: a horizontal one's height, a
    // vertical one's place across (`origin_y`, `origin_x`: its point), each
    // offered along the line itself. A line at another angle has no single
    // place on either axis, so is not offered.
    if (doc.shown_space < m.spaces.items.len) {
        const parent: constrain.Parent = .{ .space = doc.shown_space };
        if (first_parent == null or constrain.spaceOf(m, first_parent.?) == doc.shown_space) {
            const far = 1e5;
            const clip: geom.Box = if (doc.canvas_free) |cf| canvas_tracks.guideClipBox(cf.area, doc.shown_space) else .{ .x0 = -far, .x1 = far, .y0 = -far, .y1 = far };
            for (m.spaces.items[doc.shown_space].guides.items) |g| {
                const r = g.angle * std.math.pi / 180;
                const horizontal = @abs(@sin(r)) < 1e-9;
                const vertical_line = @abs(@cos(r)) < 1e-9;
                if (!horizontal and !vertical_line) continue;
                const f: Feature = if (horizontal) .origin_y else .origin_x;
                if (first) |fh| if (f.vertical() != fh.end.feature.vertical()) continue;
                const end: ConstraintEnd = .{ .object = g.id, .feature = f };
                if (first) |fh| if (std.meta.eql(fh.end, end)) continue;
                const seg = g.clip(clip) orelse continue;
                consider(.{ .end = end, .parent = parent, .p0 = seg[0], .p1 = seg[1] }, at, tol, 0, &best, &best_d);
            }
        }
    }
    // The parent's own features, once a first is picked.
    if (first) |fh| {
        const parent = fh.parent;
        const off = constrain.frameOffset(m, parent);
        const far = 1e5;
        var pbox: geom.Box = .{ .x0 = -far, .x1 = far, .y0 = -far, .y1 = far };
        if (parent == .panel) pbox = m.panels.items[parent.panel].box();
        for (all_features) |f| {
            if (f.vertical() != fh.end.feature.vertical()) continue;
            const end: ConstraintEnd = .{ .feature = f };
            const pos = (constrain.featureAt(m, parent, end) orelse continue) + if (f.vertical()) off.y else off.x;
            const line = featureLine(f, pos, pbox);
            consider(.{ .end = end, .parent = parent, .p0 = line[0], .p1 = line[1] }, at, tol, rank(f) + 0.5, &best, &best_d);
        }
    }
    return best;
}

/// A track's name, with its panel's when that is not panel `here`.
pub fn trackLabel(buf: []u8, t: layout.model.TrackRef, here: Parent) []const u8 {
    const name = doc.state.model.regionsIn(t.parent)[t.region].name;
    if (t.parent.eql(here)) return name;
    return std.fmt.bufPrint(buf, "{s} (on {s})", .{ name, doc.state.model.parentName(t.parent) }) catch name;
}

/// The track under `at` (sheet mm) in the shown space: the one a placed
/// segment there lies in, or whose boundary holds it.
pub fn trackUnder(at: geom.Point) ?struct { parent: Parent, region: usize } {
    for (0..doc.state.model.parentCount()) |pk| {
        const pi = doc.state.model.parentAt(pk);
        if (!app.shownIn(pi)) continue;
        const pl = app.placedOf(pi) orelse continue;
        for (pl.tracks) |t| {
            const loc = flow_view.trackLocal(pi, t, at);
            if (canvas_pick.contains(loc.b, loc.at)) return .{ .parent = pi, .region = t.member };
        }
        for (doc.state.model.regionsIn(pi), 0..) |r, k| if (canvas_pick.contains(sheet_view.onSheet(pi, r.bounds()), at)) return .{ .parent = pi, .region = k };
    }
    return null;
}

/// A click with the Join tool: the track clicked goes on after the one
/// joining.
pub fn joinClick(at: geom.Point) void {
    const from = doc.join_from orelse return;
    doc.state.tool = .select;
    doc.join_from = null;
    const to = trackUnder(at) orelse {
        app.tell("No track there: nothing joined. ");
        return;
    };
    app.act(.threadTracks, .{ from.parent, from.region, to.parent, to.region }) catch {
        app.tell("Not joined: a flow joins tracks running the same way, and the track joined must start its own flow. ");
        return;
    };
    app.tell("Joined: the flow goes on into it. ");
}

/// Direction `angle` as map `mx` turns it.
fn mappedAngle(mx: ?geom.Affine, angle: f64) f64 {
    const m = mx orelse return angle;
    const d = m.apply(.{ .x = @cos(angle), .y = @sin(angle) });
    const o = m.apply(.{ .x = 0, .y = 0 });
    return std.math.atan2(d.y - o.y, d.x - o.x);
}

/// Each thread's links, faintly: from where its flow leaves one track (its
/// last segment there) to where it enters the next, by the shortest route
/// that leaves and arrives along the tracks with a bounded bend
/// (`geom.dubins`; the owner, 2026-11-22).
pub fn drawThreads(area: dvui.Rect.Physical, pi: Parent, placed: *const layout.place.Placed) void {
    const m = &doc.state.model;
    const px = dvui.windowNaturalScale();
    const ink: dvui.ColorOrGradient = .{ .color = app.colors.guide.opacity(0.7) };
    for (m.regionsIn(pi), 0..) |r, ri| {
        const nt = m.threadAfter(pi, ri) orelse continue;
        // On another panel: drawn when both are in the shown space.
        if (m.spaceOfParent(nt.parent) != m.spaceOfParent(pi)) continue;
        // Leaving: its last segment the flow reached, else its first.
        var from_box: geom.Box = r.boxAt(.{ .along = r.pathAt(0), .across = 0 });
        var from_map: ?geom.Affine = r.matrix();
        for (placed.tracks) |t| if (t.member == ri) {
            from_box = t.unmapped();
            from_map = t.map;
        };
        const nr = m.regionsIn(nt.parent)[nt.region];
        var to_box: geom.Box = nr.boxAt(.{ .along = nr.pathAt(0), .across = 0 });
        var to_map: ?geom.Affine = nr.matrix();
        if (app.placedOf(nt.parent)) |npl| for (npl.tracks) |t| if (t.member == nt.region and t.local == 0) {
            to_box = t.unmapped();
            to_map = t.map;
        };
        const rows = r.major() == .row;
        const q0: geom.Point = if (rows) .{ .x = from_box.x1, .y = (from_box.y0 + from_box.y1) / 2 } else .{ .x = (from_box.x0 + from_box.x1) / 2, .y = from_box.y0 };
        const q1: geom.Point = if (rows) .{ .x = to_box.x0, .y = (to_box.y0 + to_box.y1) / 2 } else .{ .x = (to_box.x0 + to_box.x1) / 2, .y = to_box.y1 };
        // A turned track's ends, and its direction there, as mapped.
        const p0 = if (from_map) |mx| mx.apply(q0) else q0;
        const p1 = if (to_map) |mx| mx.apply(q1) else q1;
        // Rows run to the right, columns down: the route leaves the one
        // track's end that way and comes into the next track's start
        // that way, bending no more sharply than `thread_bend` of the
        // track's thickness allows.
        const angle: f64 = if (rows) 0 else -std.math.pi / 2.0;
        const angle0 = mappedAngle(from_map, angle);
        const angle1 = mappedAngle(to_map, angle);
        const thick = if (rows) from_box.height() else from_box.width();
        const radius = std.math.clamp(thread_bend * thick, 1.0, 8.0);
        const lead = thread_lead * radius;
        const rt = geom.dubins.route(
            .{ .at = onSheetPoint(pi, p0), .angle = angle0, .lead = lead },
            .{ .at = onSheetPoint(nt.parent, p1), .angle = angle1, .lead = lead },
            radius,
        );
        var mm_buf: [256]geom.Point = undefined;
        const tol = 0.3 / @max(doc.state.view.ppm, 1e-6);
        const mm_pts = rt.flatten(tol, &mm_buf);
        if (mm_pts.len < 2) continue;
        var px_buf: [256]dvui.Point.Physical = undefined;
        for (mm_pts, 0..) |q, k| px_buf[k] = doc.state.view.toPx(area, q);
        const b = px_buf[mm_pts.len - 1];
        dvui.Path.stroke(.{ .points = px_buf[0..mm_pts.len] }, .{ .thickness = 1.25 * px, .color = ink });
        // An arrowhead where it enters, along the track (y down on screen).
        const ux: f32 = @floatCast(@cos(rt.end_angle));
        const uy: f32 = @floatCast(-@sin(rt.end_angle));
        const s: f32 = 6 * px;
        dvui.Path.stroke(.{ .points = &.{ .{ .x = b.x - s * ux + s * 0.5 * uy, .y = b.y - s * uy - s * 0.5 * ux }, b, .{ .x = b.x - s * ux - s * 0.5 * uy, .y = b.y - s * uy + s * 0.5 * ux } } }, .{ .thickness = 1.25 * px, .color = ink });
    }
}

/// The line from one track to the next in a flow: its tightest bend, as a
/// share of the track's thickness (a radius, clamped to 1..8 mm), and the
/// straight run at each end, as a share of that radius.
const thread_bend = 0.3;

const thread_lead = 0.6;

pub fn onSheetPoint(pi: Parent, p: geom.Point) geom.Point {
    const o = app.parentOrigin(pi);
    return .{ .x = o.x + p.x, .y = o.y + p.y };
}

// Selecting, moving and resizing ------------------------------------------------
//
// Ctrl-click (Cmd on macOS) near a container's edge puts the nearest
// container in the selection, or takes it out; Tab hunts on to the
// next-nearest from the same click. A selection holds containers of one
// parent. Each selected container shows a translucent box: a drag on it
// moves the selection, and a lone selected container has handles on the
// edges it may be resized by. Moves and resizes go only where constraints
// leave freedom: the constraints are solved as the drag goes, so what
// they bind stays and what keeps to the moved follows.

/// A drag on a resize handle of the lone selected container.
pub const Edges = struct { left: bool = false, right: bool = false, bottom: bool = false, top: bool = false };

pub const Handle = struct { at: geom.Point, edges: Edges };

pub var drag_count: u64 = 0;

/// Whether Ctrl (or Cmd) is held for a click: as the event says, or as
/// the keyboard is now. The event's modifiers are those of the last key
/// event the window had, which a Ctrl pressed before the window had the
/// keyboard (or reported only as a modifier change, as Wayland may) never
/// was; SDL keeps the live state.
pub fn primaryMod(mod: dvui.enums.Mod) bool {
    if (mod.control() or mod.command()) return true;
    if (dvui.backend.kind != .sdl3) return false;
    const c = dvui.backend.c;
    const live = c.SDL_GetModState();
    return (live & (c.SDL_KMOD_CTRL | c.SDL_KMOD_GUI)) != 0;
}

pub fn hunt_clear() void {
    if (doc.hunt) |h| doc.state.gpa.free(h.ids);
    doc.hunt = null;
}

/// A container's box on the canvas (its space's frame), mm.
pub fn containerBox(id: layout.model.ObjectId) ?geom.Box {
    if (doc.state.model.group(id) != null) {
        const b = canvas_groups.idBox(id);
        return if (b.isEmpty()) null else b;
    }
    const parent = constrain.parentOf(&doc.state.model, id) orelse return null;
    const b = constrain.boxOf(&doc.state.model, id) orelse return null;
    return offsetBox(b, constrain.frameOffset(&doc.state.model, parent));
}

/// How far `p` is from box `b`'s edges, mm.
fn edgeDistance(b: geom.Box, p: geom.Point) f64 {
    const inside = p.x >= b.x0 and p.x <= b.x1 and p.y >= b.y0 and p.y <= b.y1;
    if (inside) return @min(@min(p.x - b.x0, b.x1 - p.x), @min(p.y - b.y0, b.y1 - p.y));
    const dx = @max(@max(b.x0 - p.x, 0), p.x - b.x1);
    const dy = @max(@max(b.y0 - p.y, 0), p.y - b.y1);
    return @sqrt(dx * dx + dy * dy);
}

/// The containers in the shown space whose edges lie within a few pixels
/// of `at`, nearest first.
fn containersNear(at: geom.Point) []layout.model.ObjectId {
    const a = dvui.currentWindow().arena();
    const tol = 8 / doc.state.view.ppm;
    const Near = struct { id: layout.model.ObjectId, d: f64 };
    var list: std.ArrayList(Near) = .empty;
    for (constrainables(a)) |id| {
        if (canvas_pointer.isControlPoint(id)) continue;
        const b = containerBox(id) orelse continue;
        const d = edgeDistance(b, at);
        if (d <= tol) list.append(a, .{ .id = id, .d = d }) catch {};
    }
    std.mem.sort(Near, list.items, {}, struct {
        fn lt(_: void, x: Near, y: Near) bool {
            return x.d < y.d;
        }
    }.lt);
    var ids = a.alloc(layout.model.ObjectId, list.items.len) catch return &.{};
    for (list.items, 0..) |n, k| ids[k] = n.id;
    return ids;
}

pub fn selectedAt(id: layout.model.ObjectId) ?usize {
    return std.mem.indexOfScalar(layout.model.ObjectId, doc.selection.items, id);
}

/// Puts `id` in the selection, or takes it out. A container of another
/// parent starts a new selection.
pub fn toggleSelected(id: layout.model.ObjectId) void {
    if (selectedAt(id)) |k| {
        _ = doc.selection.orderedRemove(k);
        return;
    }
    if (doc.selection.items.len > 0) {
        const a = constrain.parentOf(&doc.state.model, doc.selection.items[0]);
        const b = constrain.parentOf(&doc.state.model, id);
        if (!std.meta.eql(a, b)) {
            doc.selection.clearRetainingCapacity();
            app.tell("A selection holds containers of one parent: a new one starts. ");
        }
    }
    doc.selection.append(doc.state.gpa, id) catch {};
}

fn ctrlPick(at: geom.Point) void {
    hunt_clear();
    const near = containersNear(at);
    if (near.len == 0) {
        app.tell("No container's edge there. ");
        return;
    }
    doc.hunt = .{ .at = at, .ids = doc.state.gpa.dupe(layout.model.ObjectId, near) catch return, .k = 0 };
    toggleSelected(near[0]);
    doc.state.context = .selection;
    if (near.len > 1) app.tell("Tab takes the next-nearest container instead. ");
}

/// Swaps the container the last Ctrl-click took for the next-nearest (or,
/// back, the one before).
fn huntNext(back: bool) bool {
    if (doc.hunt == null) return false;
    const h = &doc.hunt.?;
    if (h.ids.len < 2) return false;
    if (selectedAt(h.ids[h.k])) |k| _ = doc.selection.orderedRemove(k);
    h.k = if (back) (h.k + h.ids.len - 1) % h.ids.len else (h.k + 1) % h.ids.len;
    if (selectedAt(h.ids[h.k]) == null) toggleSelected(h.ids[h.k]);
    doc.state.context = .selection;
    app.tell(std.fmt.bufPrint(&status_hunt_buf, "Selected {s}. ", .{canvas_pointer.objectName(h.ids[h.k])}) catch "");
    return true;
}

pub var status_hunt_buf: [128]u8 = undefined;

/// An action of mode `canvas.selection`: Tab hunts on to the next-nearest
/// container of the last Ctrl-click (Shift+Tab back), Esc empties the
/// selection, the arrows move it. Whether it was done.
pub fn selectionAction(inv: keymap.Invocation) bool {
    switch (inv.action) {
        kact("canvas.selection.hunt") => {
            // Taken even with nothing to hunt to: left to the toolkit, Tab
            // would take the keyboard from the canvas to the next widget.
            if (!huntNext(inv.arg == 1)) app.tell("Nothing else is near the last Ctrl-click for Tab to take. ");
            return true;
        },
        kact("canvas.selection.clear") => {
            doc.selection.clearRetainingCapacity();
            hunt_clear();
            if (doc.state.context == .selection) doc.state.context = .worksheet;
            return true;
        },
        kact("canvas.selection.nudge"), kact("canvas.selection.nudge-far") => {
            const step = selectionStep(inv.action == kact("canvas.selection.nudge-far"));
            const d: geom.Point = switch (inv.dir()) {
                .left => .{ .x = -step, .y = 0 },
                .right => .{ .x = step, .y = 0 },
                .up => .{ .x = 0, .y = step },
                .down => .{ .x = 0, .y = -step },
            };
            moveSelectionBy(d, app.mergeKey(.{ "nudge", doc.selection.items.len, doc.selection.items[0] }));
            var lb: [32]u8 = undefined;
            app.tell(std.fmt.bufPrint(&nudge_status, "Moved {s}. ", .{canvas_events.lengthText(&lb, step)}) catch "");
            return true;
        },
        else => return false,
    }
}

var nudge_status: [64]u8 = undefined;

/// The selection's nudge step, mm: a lone track's own step (its pitch
/// times its tiles' step; major: its pitch, a whole unit), else the grid's
/// minor or major unit (`nudgeStep`).
fn selectionStep(major: bool) f64 {
    if (doc.selection.items.len == 1) {
        for (0..doc.state.model.parentCount()) |k| for (doc.state.model.regionsIn(doc.state.model.parentAt(k)), 0..) |r, ri| {
            if (r.id == doc.selection.items[0]) return if (major) r.pitch else canvas_tracks.moveStep(doc.state.model.parentAt(k), ri) * r.pitch;
        };
    }
    return canvas_events.nudgeStep(major);
}

/// Moves the selection by `d` mm from where each is now (a group as a
/// whole).
fn moveSelectionBy(d: geom.Point, key: u64) void {
    const a = dvui.currentWindow().arena();
    var ids: std.ArrayList(layout.model.ObjectId) = .empty;
    var boxes: std.ArrayList(geom.Box) = .empty;
    for (doc.selection.items) |id| if (doc.state.model.group(id) != null) {
        _ = app.actM(key, .moveGroup, .{ id, d.x, d.y }) catch {};
    };
    for (doc.selection.items) |id| {
        if (doc.state.model.group(id) != null) continue;
        const b = constrain.boxOf(&doc.state.model, id) orelse continue;
        ids.append(a, id) catch return;
        boxes.append(a, .{ .x0 = b.x0 + d.x, .x1 = b.x1 + d.x, .y0 = b.y0 + d.y, .y1 = b.y1 + d.y }) catch return;
    }
    if (ids.items.len == 0) return;
    _ = app.actM(key, .placeObjects, .{ ids.items, boxes.items }) catch {
        app.tell("It did not move. ");
    };
}

fn freedomOf(id: layout.model.ObjectId) constrain.Freedom {
    if (doc.free_cache) |c| if (c.id == id and c.rev == doc.state.model.revision) return c.f;
    const f = constrain.freedom(doc.state.gpa, &doc.state.model, id) catch constrain.Freedom{};
    doc.free_cache = .{ .id = id, .rev = doc.state.model.revision, .f = f };
    return f;
}

/// The lone selected container's resize handles: where each is on the
/// canvas, and which edges it moves. Only edges it may be resized by.
pub fn resizeHandles(buf: []Handle) usize {
    if (doc.selection.items.len != 1) return 0;
    const id = doc.selection.items[0];
    if (doc.state.model.group(id) != null) return 0;
    const b = containerBox(id) orelse return 0;
    const f = freedomOf(id);
    const mx = (b.x0 + b.x1) / 2;
    const my = (b.y0 + b.y1) / 2;
    var n: usize = 0;
    const all = [_]struct { at: geom.Point, edges: Edges, ok: bool }{
        .{ .at = .{ .x = b.x0, .y = my }, .edges = .{ .left = true }, .ok = f.left },
        .{ .at = .{ .x = b.x1, .y = my }, .edges = .{ .right = true }, .ok = f.right },
        .{ .at = .{ .x = mx, .y = b.y0 }, .edges = .{ .bottom = true }, .ok = f.bottom },
        .{ .at = .{ .x = mx, .y = b.y1 }, .edges = .{ .top = true }, .ok = f.top },
        // A corner with either edge free: it goes along that one.
        .{ .at = .{ .x = b.x0, .y = b.y0 }, .edges = .{ .left = f.left, .bottom = f.bottom }, .ok = f.left or f.bottom },
        .{ .at = .{ .x = b.x1, .y = b.y0 }, .edges = .{ .right = f.right, .bottom = f.bottom }, .ok = f.right or f.bottom },
        .{ .at = .{ .x = b.x0, .y = b.y1 }, .edges = .{ .left = f.left, .top = f.top }, .ok = f.left or f.top },
        .{ .at = .{ .x = b.x1, .y = b.y1 }, .edges = .{ .right = f.right, .top = f.top }, .ok = f.right or f.top },
    };
    for (all) |h| if (h.ok and n < buf.len) {
        buf[n] = .{ .at = h.at, .edges = h.edges };
        n += 1;
    };
    return n;
}

/// A press with the select tool: on a resize handle, or on a selected
/// container's box. Whether it was.
pub fn selectionPress(at: geom.Point) bool {
    if (doc.selection.items.len == 0) return false;
    drag_count += 1;
    var hb: [8]Handle = undefined;
    const tol = 6 / doc.state.view.ppm;
    for (hb[0..resizeHandles(&hb)]) |h| {
        if (@abs(h.at.x - at.x) > tol or @abs(h.at.y - at.y) > tol) continue;
        const id = doc.selection.items[0];
        doc.resize_drag = .{ .id = id, .edges = h.edges, .start = at, .box = constrain.boxOf(&doc.state.model, id) orelse return false, .key = app.mergeKey(.{ "resize", drag_count }) };
        return true;
    }
    const on = for (doc.selection.items) |id| {
        const b = containerBox(id) orelse continue;
        if (canvas_pick.contains(b, at)) break true;
    } else false;
    if (!on) return false;
    const ids = doc.state.gpa.dupe(layout.model.ObjectId, doc.selection.items) catch return false;
    const boxes = doc.state.gpa.alloc(geom.Box, ids.len) catch {
        doc.state.gpa.free(ids);
        return false;
    };
    for (ids, boxes) |id, *b| b.* = constrain.boxOf(&doc.state.model, id) orelse .empty;
    doc.sel_press = .{ .start = at, .moved = false, .key = app.mergeKey(.{ "selmove", drag_count }), .ids = ids, .boxes = boxes };
    return true;
}

pub fn selectionDrag(at: geom.Point) void {
    if (doc.resize_drag) |r| {
        const dx = at.x - r.start.x;
        const dy = at.y - r.start.y;
        var b = r.box;
        const min = 1.0;
        if (r.edges.left) b.x0 = @min(b.x0 + dx, b.x1 - min);
        if (r.edges.right) b.x1 = @max(b.x1 + dx, b.x0 + min);
        if (r.edges.bottom) b.y0 = @min(b.y0 + dy, b.y1 - min);
        if (r.edges.top) b.y1 = @max(b.y1 + dy, b.y0 + min);
        // The edges it moves on the grid (the canvas's, so in the frame's
        // offset).
        // And onto other objects' edges and centres, lines, the grid.
        canvas_snap.snap_guide = .{};
        if (constrain.parentOf(&doc.state.model, r.id)) |parent| {
            const off = constrain.frameOffset(&doc.state.model, parent);
            const mv = &[_]layout.model.ObjectId{r.id};
            const sx: [2]f64 = .{ b.y0 + off.y, b.y1 + off.y };
            const sy: [2]f64 = .{ b.x0 + off.x, b.x1 + off.x };
            if (r.edges.left) b.x0 = @min(canvas_snap.snapEdge(b.x0 + off.x, false, sx, mv) - off.x, b.x1 - min);
            if (r.edges.right) b.x1 = @max(canvas_snap.snapEdge(b.x1 + off.x, false, sx, mv) - off.x, b.x0 + min);
            if (r.edges.bottom) b.y0 = @min(canvas_snap.snapEdge(b.y0 + off.y, true, sy, mv) - off.y, b.y1 - min);
            if (r.edges.top) b.y1 = @max(canvas_snap.snapEdge(b.y1 + off.y, true, sy, mv) - off.y, b.y0 + min);
        }
        if (canvas_grids.figureProportions(r.id)) |pr| b = canvas_grids.keepFigureProportions(pr, r.box, b, r.edges);
        _ = app.actM(r.key, .placeObjects, .{ &[_]layout.model.ObjectId{r.id}, &[_]geom.Box{b} }) catch {};
        return;
    }
    if (doc.sel_press == null) return;
    const sp = &doc.sel_press.?;
    const dx = at.x - sp.start.x;
    const dy = at.y - sp.start.y;
    // A few pixels before it is a drag, not a click.
    if (!sp.moved and @sqrt(dx * dx + dy * dy) * doc.state.view.ppm < 4) return;
    sp.moved = true;
    // Their box together snapped: its edges or centre onto another
    // object's or a line, else its top-left on the grid; all move alike.
    var mx = dx;
    var my = dy;
    canvas_snap.snap_guide = .{};
    var all = geom.Box.empty;
    for (sp.ids, sp.boxes) |id, b| if (constrain.parentOf(&doc.state.model, id)) |parent| {
        all = all.join(offsetBox(b, constrain.frameOffset(&doc.state.model, parent)));
    };
    if (!all.isEmpty()) {
        const sh = canvas_snap.snapMove(all, dx, dy, 0, 2, sp.ids);
        mx = sh.x;
        my = sh.y;
    }
    const a = dvui.currentWindow().arena();
    const boxes = a.alloc(geom.Box, sp.boxes.len) catch return;
    for (sp.boxes, boxes) |b, *o| o.* = .{ .x0 = b.x0 + mx, .x1 = b.x1 + mx, .y0 = b.y0 + my, .y1 = b.y1 + my };
    _ = app.actM(sp.key, .placeObjects, .{ sp.ids, boxes }) catch {};
}

pub fn selectionDragEnd() void {
    doc.resize_drag = null;
    if (doc.sel_press) |sp| {
        doc.state.gpa.free(sp.ids);
        doc.state.gpa.free(sp.boxes);
    }
    doc.sel_press = null;
}

/// What the pointer shows over the selection: a system cursor (resize
/// arrows), or a mark drawn at it: an open hand where a drag would move
/// the selection, a closed one while it does, a lock where it cannot move.
const PointerMark = union(enum) { cursor: dvui.enums.Cursor, grab, grabbing, locked };

pub var pointer_mark: ?struct { mark: PointerMark, p: dvui.Point.Physical } = null;

pub fn selectionPointer(at: geom.Point) ?PointerMark {
    if (doc.selection.items.len == 0) return null;
    if (doc.resize_drag) |r| return .{ .cursor = edgesCursor(r.edges) };
    if (doc.sel_press) |sp| if (sp.moved) return .grabbing;
    var hb: [8]Handle = undefined;
    const tol = 6 / doc.state.view.ppm;
    for (hb[0..resizeHandles(&hb)]) |h| {
        if (@abs(h.at.x - at.x) <= tol and @abs(h.at.y - at.y) <= tol) return .{ .cursor = edgesCursor(h.edges) };
    }
    const over = for (doc.selection.items) |id| {
        const b = containerBox(id) orelse continue;
        if (canvas_pick.contains(b, at)) break true;
    } else false;
    if (!over) return null;
    return if (selectionMovable()) .grab else .locked;
}

fn edgesCursor(e: Edges) dvui.enums.Cursor {
    const h = e.left or e.right;
    const v = e.bottom or e.top;
    if (h and v) return if ((e.left and e.top) or (e.right and e.bottom)) .arrow_nw_se else .arrow_ne_sw;
    return if (h) .arrow_w_e else .arrow_n_s;
}

fn selectionMovable() bool {
    const key = app.mergeKey(.{doc.selection.items});
    if (doc.movable_cache) |c| if (c.rev == doc.state.model.revision and c.key == key) return c.movable;
    var movable = true;
    for (doc.selection.items) |id| {
        if (doc.state.model.group(id) != null) continue;
        const f = if (doc.selection.items.len == 1) freedomOf(id) else (constrain.freedom(doc.state.gpa, &doc.state.model, id) catch constrain.Freedom{});
        if (!f.x and !f.y) movable = false;
    }
    doc.movable_cache = .{ .rev = doc.state.model.revision, .key = key, .movable = movable };
    return movable;
}

// Engagement points ---------------------------------------------------------
//
// As in sketches, the pointer engages what it is near: every container on
// the canvas offers its corners and edge midpoints (resize two edges, one
// edge), its edges (resize one) and its centre (move). The nearest within
// a few pixels is highlighted, and an annunciator beside the pointer says
// what a press would do, or what holds it. Tab locks onto it (and on to the
// next-nearest; Shift+Tab back; Esc lets go, as does going well away). A
// drag from an engagement point moves that point itself, so it lands
// exactly where it is taken; the system pointer cannot be put on it
// (Wayland does not allow it), so while dragging it is hidden and the
// point, standing in for it, scintillates.
//
// A policy for the whole interface: a point that stands in for the
// pointer (a locked point, a point being dragged with the pointer hidden)
// scintillates, to draw the eye.

/// What an engagement point does: the origin and the centre move the
/// container (the origin is its grab point: a track's top-left mark); a
/// corner resizes two edges, an edge's midpoint or the edge itself one.
pub const EngageKind = enum { origin, centre, corner, edge_mid, edge, dim_value, dim_line };

/// Whether a hit is a constraint's dimension (its `id` the constraint's).
pub fn isDimKind(k: EngageKind) bool {
    return k == .dim_value or k == .dim_line;
}

/// Whether a press there moves the whole (else it resizes).
fn engageMoves(k: EngageKind) bool {
    return k == .origin or k == .centre;
}

pub const EngageHit = struct {
    id: layout.model.ObjectId,
    kind: EngageKind,
    /// The edges it moves (none: it moves the whole).
    edges: Edges,
    /// Where it is, on the canvas (the shown space's frame), mm.
    at: geom.Point,
    /// Distance from the pointer, device pixels.
    d: f32,
};

var engage_hits: [16]EngageHit = undefined;

pub var engage_n: usize = 0;

pub var engage_lock_px: dvui.Point.Physical = .{};

var engage_lock_index: usize = 0;

/// Where the pointer was at the last position event (one comes every
/// frame, moved or not).
pub var engage_last_px: dvui.Point.Physical = .{};

/// Whether engaging is on: the select tool, the canvas itself (no sketch,
/// panel editing or equation on the canvas).
/// Whether an engagement point or edge of the selection is under the
/// pointer (or locked): moving and sizing come before pointing.
pub fn engagingPoint() bool {
    return engaging() and (engage_n > 0 or doc.engage_lock != null);
}

pub fn engaging() bool {
    return doc.state.tool == .select and doc.sketch_edit == null and doc.panel_edit == null and doc.canvas_eq == null and !app.canvas_prompt;
}

/// Finds the engagement points near device point `px` (canvas mm `at`),
/// nearest first: points within 10 px before edges within 6 px.
pub fn findEngagements(area: dvui.Rect.Physical, at: geom.Point) void {
    engage_n = 0;
    doc.engage_at = at;
    doc.engage_rev = doc.state.model.revision;
    if (!engaging()) return;
    const a = dvui.currentWindow().arena();
    const ns = dvui.windowNaturalScale();
    const point_r: f32 = canvas_pointer.pick_radius * ns;
    const edge_r: f32 = 6 * ns;
    var points: std.ArrayList(EngageHit) = .empty;
    var edges: std.ArrayList(EngageHit) = .empty;
    const pp = doc.state.view.toPx(area, at);
    for (constrainables(a)) |id| {
        if (canvas_pointer.isControlPoint(id)) continue;
        // Drag points are the selection's (decided 2026-11-21): with
        // nothing selected, the halo shows what a click would select.
        if (std.mem.indexOfScalar(layout.model.ObjectId, doc.selection.items, id) == null) continue;
        const b = containerBox(id) orelse continue;
        const mx = (b.x0 + b.x1) / 2;
        const my = (b.y0 + b.y1) / 2;
        const group = doc.state.model.group(id) != null;
        // Its origin, on the canvas: where it is held from, its grab point.
        const origin: ?geom.Point = if (group) null else if (constrain.originOf(&doc.state.model, id)) |o| blk: {
            const pr = constrain.parentOf(&doc.state.model, id) orelse break :blk null;
            const off = constrain.frameOffset(&doc.state.model, pr);
            break :blk geom.Point{ .x = o.x + off.x, .y = o.y + off.y };
        } else null;
        if (origin) |o| {
            const q = doc.state.view.toPx(area, o);
            const d = @sqrt((q.x - pp.x) * (q.x - pp.x) + (q.y - pp.y) * (q.y - pp.y));
            if (d <= point_r) points.append(a, .{ .id = id, .kind = .origin, .edges = .{}, .at = o, .d = d }) catch {};
        }
        const cands = [_]struct { at: geom.Point, kind: EngageKind, edges: Edges }{
            .{ .at = .{ .x = mx, .y = my }, .kind = .centre, .edges = .{} },
            .{ .at = .{ .x = b.x0, .y = b.y0 }, .kind = .corner, .edges = .{ .left = true, .bottom = true } },
            .{ .at = .{ .x = b.x1, .y = b.y0 }, .kind = .corner, .edges = .{ .right = true, .bottom = true } },
            .{ .at = .{ .x = b.x0, .y = b.y1 }, .kind = .corner, .edges = .{ .left = true, .top = true } },
            .{ .at = .{ .x = b.x1, .y = b.y1 }, .kind = .corner, .edges = .{ .right = true, .top = true } },
            .{ .at = .{ .x = b.x0, .y = my }, .kind = .edge_mid, .edges = .{ .left = true } },
            .{ .at = .{ .x = b.x1, .y = my }, .kind = .edge_mid, .edges = .{ .right = true } },
            .{ .at = .{ .x = mx, .y = b.y0 }, .kind = .edge_mid, .edges = .{ .bottom = true } },
            .{ .at = .{ .x = mx, .y = b.y1 }, .kind = .edge_mid, .edges = .{ .top = true } },
        };
        for (cands) |c| {
            // A group moves as a whole: only its centre.
            if (group and c.kind != .centre) continue;
            const q = doc.state.view.toPx(area, c.at);
            const d = @sqrt((q.x - pp.x) * (q.x - pp.x) + (q.y - pp.y) * (q.y - pp.y));
            if (d <= point_r) points.append(a, .{ .id = id, .kind = c.kind, .edges = c.edges, .at = c.at, .d = d }) catch {};
        }
        if (group) continue;
        // Whole edges are not engaged (the owner, 2026-11-21): the drag
        // points (corners, edge middles, origin) do their work.
    }
    // Nearest first; at one place (a track's origin is its top-left
    // corner), moving before resizing.
    // Constraint dimensions: the value (a point) and the line (none while
    // the Constraints layer is hidden).
    if (canvas_grids.ViewLayer.constraints.shown()) for (doc.state.model.constraints.items) |c| {
        const g = canvas_dims.dimGeom(c) orelse continue;
        const lq = doc.state.view.toPx(area, g.d.text_at);
        const dl = @sqrt((lq.x - pp.x) * (lq.x - pp.x) + (lq.y - pp.y) * (lq.y - pp.y));
        var tb: [32]u8 = undefined;
        if (strokefont.hit(canvas_dims.dimText(&tb, c), canvas_dims.dimTextPlace(area, g), .{ .x = pp.x, .y = pp.y }, 4 * ns)) {
            points.append(a, .{ .id = c.id, .kind = .dim_value, .edges = .{}, .at = g.d.text_at, .d = dl }) catch {};
            continue;
        }
        const dd = canvas_dims.segDistPx(pp, doc.state.view.toPx(area, g.d.line[0]), doc.state.view.toPx(area, g.d.line[1]));
        if (dd <= edge_r) edges.append(a, .{ .id = c.id, .kind = .dim_line, .edges = .{}, .at = at, .d = dd }) catch {};
    };
    const by_d = struct {
        fn lt(_: void, x: EngageHit, y: EngageHit) bool {
            if (@abs(x.d - y.d) > 0.5) return x.d < y.d;
            return @backingInt(x.kind) < @backingInt(y.kind);
        }
    }.lt;
    std.mem.sort(EngageHit, points.items, {}, by_d);
    std.mem.sort(EngageHit, edges.items, {}, by_d);
    for (points.items) |h| if (engage_n < engage_hits.len) {
        engage_hits[engage_n] = h;
        engage_n += 1;
    };
    for (edges.items) |h| if (engage_n < engage_hits.len) {
        engage_hits[engage_n] = h;
        engage_n += 1;
    };
}

/// What is engaged, as a number that changes when it does (the target,
/// whether locked, where an edge's point is).
pub fn engageKey() u64 {
    const t = engageTarget() orelse return 0;
    return app.mergeKey(.{ t.id, @backingInt(t.kind), t.edges.left, t.edges.right, t.edges.bottom, t.edges.top, @as(i64, @intFromFloat(@round(t.at.x * 100))), @as(i64, @intFromFloat(@round(t.at.y * 100))), doc.engage_lock != null });
}

/// What a press would engage: the locked point, else the nearest.
pub fn engageTarget() ?EngageHit {
    if (doc.engage_lock) |l| return l;
    if (engage_n > 0) return engage_hits[0];
    return null;
}

/// What of hit `h` its container's constraints leave free: for a move,
/// the axes; for a resize, the edges. As in sketches, a point goes as far
/// as its constraints let it: along a free axis though the other is held.
fn engageFreedom(h: EngageHit) struct { x: bool, y: bool, edges: Edges } {
    if (isDimKind(h.kind) or doc.state.model.group(h.id) != null) return .{ .x = true, .y = true, .edges = h.edges };
    const f = freedomOf(h.id);
    return .{
        .x = f.x,
        .y = f.y,
        .edges = .{ .left = h.edges.left and f.left, .right = h.edges.right and f.right, .bottom = h.edges.bottom and f.bottom, .top = h.edges.top and f.top },
    };
}

fn anyEdge(e: Edges) bool {
    return e.left or e.right or e.bottom or e.top;
}

/// Whether hit `h` can do anything at all: move along one axis, or move
/// one of its edges.
fn engageFree(h: EngageHit) bool {
    if (isDimKind(h.kind)) return true;
    const fr = engageFreedom(h);
    return if (engageMoves(h.kind)) fr.x or fr.y else anyEdge(fr.edges);
}

/// Whether hit `h` is held in part: a corner with one edge held, a move
/// along one axis only.
fn engagePartly(h: EngageHit) bool {
    if (isDimKind(h.kind)) return false;
    const fr = engageFreedom(h);
    if (engageMoves(h.kind)) return fr.x != fr.y;
    return !std.meta.eql(fr.edges, h.edges) and anyEdge(fr.edges);
}

fn edgesName(e: Edges) []const u8 {
    if (e.left and e.bottom) return "bottom-left corner";
    if (e.right and e.bottom) return "bottom-right corner";
    if (e.left and e.top) return "top-left corner";
    if (e.right and e.top) return "top-right corner";
    if (e.left) return "left edge";
    if (e.right) return "right edge";
    if (e.bottom) return "bottom edge";
    return "top edge";
}

var engage_text_buf: [160]u8 = undefined;

/// The annunciator's words for hit `h`.
fn engageText(h: EngageHit) []const u8 {
    if (isDimKind(h.kind)) {
        const c = canvas_dims.constraintById(h.id) orelse return "";
        var b1: [120]u8 = undefined;
        var lb: [32]u8 = undefined;
        var b2: [120]u8 = undefined;
        return std.fmt.bufPrint(&engage_text_buf, "{s}: {s} from {s} · drag {s} to place it, click to pick it", .{ canvas_events.lengthText(&lb, @abs(c.value)), canvas_pointer.endText(&b1, c.a, null), canvas_pointer.endText(&b2, c.b, c.a.object), if (h.kind == .dim_value) "the value" else "the line" }) catch "";
    }
    const name = canvas_pointer.objectName(h.id);
    if (!engageFree(h)) {
        return std.fmt.bufPrint(&engage_text_buf, "{s}: {s} held by a constraint", .{ name, if (engageMoves(h.kind)) "position" else edgesName(h.edges) }) catch "";
    }
    if (engagePartly(h)) {
        const fr = engageFreedom(h);
        if (engageMoves(h.kind)) {
            return std.fmt.bufPrint(&engage_text_buf, "Move {s}{s}: {s} only, {s} held by a constraint", .{ name, if (h.kind == .origin) " by its origin" else "", if (fr.x) "across" else "up and down", if (fr.x) "up and down" else "across" }) catch "";
        }
        var held: Edges = .{ .left = h.edges.left and !fr.edges.left, .right = h.edges.right and !fr.edges.right, .bottom = h.edges.bottom and !fr.edges.bottom, .top = h.edges.top and !fr.edges.top };
        _ = &held;
        return std.fmt.bufPrint(&engage_text_buf, "Resize {s}: {s} ({s} only; {s} held by a constraint)", .{ name, edgesName(h.edges), edgesName(fr.edges), edgesName(held) }) catch "";
    }
    return switch (h.kind) {
        .centre => std.fmt.bufPrint(&engage_text_buf, "Move {s}", .{name}) catch "",
        .origin => std.fmt.bufPrint(&engage_text_buf, "Move {s} by its origin", .{name}) catch "",
        else => std.fmt.bufPrint(&engage_text_buf, "Resize {s}: {s}", .{ name, edgesName(h.edges) }) catch "",
    };
}

/// Tab: locks the pointer onto the nearest engagement point, then onto
/// the next (Shift+Tab: the one before). Whether there was one.
pub fn engageLock(back: bool) bool {
    if (engage_n == 0 and doc.engage_lock == null) return false;
    if (engage_n == 0) return true;
    if (doc.engage_lock == null) {
        engage_lock_index = 0;
    } else {
        engage_lock_index = if (back) (engage_lock_index + engage_n - 1) % engage_n else (engage_lock_index + 1) % engage_n;
    }
    doc.engage_lock = engage_hits[@min(engage_lock_index, engage_n - 1)];
    engage_lock_px = dvui.currentWindow().mouse_pt;
    warpPointerTo(doc.engage_lock.?.at);
    return true;
}

/// Puts the system pointer on canvas point `p` where the system allows it
/// (X11; not Wayland).
fn warpPointerTo(p: geom.Point) void {
    const area = doc.canvas_px orelse return;
    const q = doc.state.view.toPx(area, p);
    if (canvas_loupe.warpPointerToPx(q)) engage_lock_px = q;
}

/// A press with the select tool at canvas point `at` on an engagement
/// point: a drag from it starts. Whether it was on one (one held by a
/// constraint takes the press and says so).
pub fn engagePress(at: geom.Point) bool {
    const h = engageTarget() orelse return false;
    if (isDimKind(h.kind)) {
        canvas_dims.dimPress(h, at);
        return true;
    }
    if (!engageFree(h)) {
        app.tell(engageText(h));
        return true;
    }
    const parent = constrain.parentOf(&doc.state.model, h.id);
    const offset = if (parent) |pr| constrain.frameOffset(&doc.state.model, pr) else geom.Point{ .x = 0, .y = 0 };
    const box = if (doc.state.model.group(h.id) != null) (containerBox(h.id) orelse return false) else (constrain.boxOf(&doc.state.model, h.id) orelse return false);
    drag_count += 1;
    doc.engage_drag = .{ .hit = h, .box = box, .offset = offset, .pointer0 = at, .key = app.mergeKey(.{ "engage", drag_count }), .now = h.at };
    return true;
}

/// The drag goes on: the engaged point follows the pointer's motion from
/// where it was taken; its container moves or resizes to put it there.
pub fn engageMotion(at: geom.Point) void {
    const d = &(doc.engage_drag orelse return);
    const dx = at.x - d.pointer0.x;
    const dy = at.y - d.pointer0.y;
    if (!d.moved and @sqrt(dx * dx + dy * dy) * doc.state.view.ppm < 3) return;
    d.moved = true;
    // The point goes only where it may: a held axis keeps it in place.
    const fr0 = engageFreedom(d.hit);
    const free_x = if (engageMoves(d.hit.kind)) fr0.x else (fr0.edges.left or fr0.edges.right);
    const free_y = if (engageMoves(d.hit.kind)) fr0.y else (fr0.edges.bottom or fr0.edges.top);
    const mv = &[_]layout.model.ObjectId{d.hit.id};
    const raw: geom.Point = .{ .x = d.hit.at.x + (if (free_x) dx else 0), .y = d.hit.at.y + (if (free_y) dy else 0) };
    // A move snaps its whole box (edges and centre onto other objects'
    // and lines), else the point on the grid; a resize snaps the point.
    var p = raw;
    if (engageMoves(d.hit.kind)) {
        const sn = canvas_snap.dragSnapper(mv);
        const tol = canvas_snap.snapTol();
        const b0: geom.Box = .{ .x0 = d.box.x0 + d.offset.x, .x1 = d.box.x1 + d.offset.x, .y0 = d.box.y0 + d.offset.y, .y1 = d.box.y1 + d.offset.y };
        const sx = raw.x - d.hit.at.x;
        const sy = raw.y - d.hit.at.y;
        const m: geom.Box = .{ .x0 = b0.x0 + sx, .x1 = b0.x1 + sx, .y0 = b0.y0 + sy, .y1 = b0.y1 + sy };
        canvas_snap.snap_guide = .{};
        if (free_x) if (sn.axis(false, &.{ m.x0, (m.x0 + m.x1) / 2, m.x1 }, .{ m.y0, m.y1 }, tol) orelse sn.gridAxis(raw.x)) |h| {
            p.x += h.shift;
            canvas_snap.snap_guide.x = h.guide;
        };
        if (free_y) if (sn.axis(true, &.{ m.y0, (m.y0 + m.y1) / 2, m.y1 }, .{ m.x0, m.x1 }, tol) orelse sn.gridAxis(raw.y)) |h| {
            p.y += h.shift;
            canvas_snap.snap_guide.y = h.guide;
        };
    } else p = canvas_snap.snapPointOf(raw, free_x, free_y, mv);
    d.now = p;
    // The point in the container's parent's frame.
    const q: geom.Point = .{ .x = p.x - d.offset.x, .y = p.y - d.offset.y };
    const h0: geom.Point = .{ .x = d.hit.at.x - d.offset.x, .y = d.hit.at.y - d.offset.y };
    var b = d.box;
    const fr = engageFreedom(d.hit);
    if (engageMoves(d.hit.kind)) {
        // Along the free axes only: a held one stays where it is.
        const mx = if (fr.x) q.x - h0.x else 0;
        const my = if (fr.y) q.y - h0.y else 0;
        b = .{ .x0 = b.x0 + mx, .x1 = b.x1 + mx, .y0 = b.y0 + my, .y1 = b.y1 + my };
        if (doc.state.model.group(d.hit.id) != null) {
            app.actM(app.mergeKey(.{ "moveGroupKey", d.key }), .moveGroup, .{ d.hit.id, b.x0 - groupBox0(d).x0, b.y0 - groupBox0(d).y0 }) catch {};
            return;
        }
    } else {
        const min = 1.0;
        // Edges go exactly where the point is (a midpoint moves its one
        // edge; an edge's point moves it across).
        // Only the edges its constraints leave free.
        if (fr.edges.left) b.x0 = @min(q.x, b.x1 - min);
        if (fr.edges.right) b.x1 = @max(q.x, b.x0 + min);
        if (fr.edges.bottom) b.y0 = @min(q.y, b.y1 - min);
        if (fr.edges.top) b.y1 = @max(q.y, b.y0 + min);
        // A placed figure keeps its proportions.
        if (canvas_grids.figureProportions(d.hit.id)) |pr| b = canvas_grids.keepFigureProportions(pr, d.box, b, fr.edges);
    }
    _ = app.actM(d.key, .placeObjects, .{ &[_]layout.model.ObjectId{d.hit.id}, &[_]geom.Box{b} }) catch {};
}

/// A group's box as it is now (it moves by steps, from where it was).
fn groupBox0(d: anytype) geom.Box {
    return containerBox(d.hit.id) orelse d.box;
}

/// The drag ends; a press that did not move was a click.
pub fn engageRelease() bool {
    const d = doc.engage_drag orelse return false;
    doc.engage_drag = null;
    doc.engage_lock = null;
    return d.moved;
}

/// What engaging draws: the hovered point (a ring; an edge, thickened) and
/// the annunciator; a locked or dragged point scintillates.
pub fn drawEngagement(area: dvui.Rect.Physical) void {
    doc.canvas_px = area;
    if (!engaging()) return;
    // The model changed under them (an undo, a redo, an edit): the points
    // as they are now, and a lock on one no longer there lets go.
    if (doc.engage_drag == null and doc.state.model.revision != doc.engage_rev) {
        if (doc.engage_at) |at| findEngagements(area, at) else engage_n = 0;
        doc.engage_rev = doc.state.model.revision;
        if (doc.engage_lock) |l| {
            const still = for (engage_hits[0..engage_n]) |h| {
                if (h.id == l.id and h.kind == l.kind and std.meta.eql(h.edges, l.edges)) break true;
            } else false;
            if (!still) doc.engage_lock = null;
        }
    }
    const ns = dvui.windowNaturalScale();
    if (doc.engage_drag) |d| {
        if (!d.moved) return;
        const q = doc.state.view.toPx(area, d.now);
        if (!canvas_pointer.sparkCursor(q, false)) {
            canvas_pointer.scintillate(q, 8 * ns);
            dvui.cursorSet(.hidden);
        }
        canvas_pointer.annunciate(area, q, engageText(d.hit));
        return;
    }
    if (doc.dim_drag) |d| {
        if (d.moved) if (canvas_dims.constraintById(d.id)) |c| if (canvas_dims.dimGeom(c)) |g| canvas_pointer.annunciate(area, (struct {
            fn below(q: dvui.Point.Physical) dvui.Point.Physical {
                return .{ .x = q.x, .y = q.y + 30 * dvui.windowNaturalScale() };
            }
        }).below(doc.state.view.toPx(area, g.d.text_at)), engageText(.{ .id = d.id, .kind = d.kind, .edges = .{}, .at = g.d.text_at, .d = 0 }));
        return;
    }
    const h = engageTarget() orelse return;
    if (isDimKind(h.kind)) {
        // The dimension draws itself highlighted (drawConstraintMarks).
        const mp = dvui.currentWindow().mouse_pt;
        canvas_pointer.annunciate(area, .{ .x = mp.x, .y = mp.y + 30 * dvui.windowNaturalScale() }, engageText(h));
        return;
    }
    const free = engageFree(h);
    const colour = if (free) app.colors.select else app.colors.overflow;
    const q = doc.state.view.toPx(area, h.at);
    if (h.kind == .edge) {
        const b = containerBox(h.id) orelse return;
        const pts: [2]geom.Point = if (h.edges.left) .{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x0, .y = b.y1 } } else if (h.edges.right) .{ .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 } } else if (h.edges.bottom) .{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 } } else .{ .{ .x = b.x0, .y = b.y1 }, .{ .x = b.x1, .y = b.y1 } };
        // The edge, haloed.
        canvas_tracks.haloBox(area, .{ .x0 = @min(pts[0].x, pts[1].x), .y0 = @min(pts[0].y, pts[1].y), .x1 = @max(pts[0].x, pts[1].x), .y1 = @max(pts[0].y, pts[1].y) }, colour);
    }
    if (doc.engage_lock != null) {
        if (!canvas_pointer.sparkCursor(q, true)) canvas_pointer.scintillate(q, 8 * ns);
    } else {
        // The drag point, haloed.
        canvas_tracks.haloPoint(q, 4 * ns, colour);
        sketch_draw.skRing(q, 6 * ns, colour, 1.5 * ns);
    }
    canvas_pointer.annunciate(area, q, engageText(h));
}

// The spark as the cursor --------------------------------------------------
//
// A point standing in for the pointer scintillates (see "Engagement
// points"). Where SDL can make an animated cursor, the spark is the
// cursor: its image holds the spark where the point is, off from the
// hotspot by the point's offset from the pointer, and the compositor plays
// it, so Graven draws nothing while it runs. Made afresh when the offset
// changes; otherwise (no animated cursors, a point too far for a cursor's
// image, or GRAVEN_DRAWN_SPARK set) the spark is drawn, redrawing the
// canvas 25 times a second.
