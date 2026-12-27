const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const sheet_view = @import("../sheet/root.zig");
const geom = layout.geom;
const Parent = layout.model.Parent;
const eq_edit = @import("../eq_edit.zig");
const app = @import("../main.zig");
const canvas_colours = @import("../canvas/colours.zig");
const prompts = @import("../prompts.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const laying = @import("../laying.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const flow_edit = @import("edit.zig");
const canvas_pick = @import("../canvas/pick.zig");

/// Where things go in: before item `index` of a track's flow.
/// The flow cursor: in the flow of track `region` of `panel` (the first of
/// its thread), before item `index`, or `offset` bytes into the run there.
pub const TrackCursor = struct { parent: Parent, region: usize, index: usize, offset: u32 = 0 };

/// The canvas, from the last frame: the cursor's keys work while it has
/// the keyboard.
pub var canvas_id: ?dvui.Id = null;

/// The region the context is, which the flow cursor belongs to. A track
/// as the context is for moving it, not filling it.
fn contextRegion() ?struct { parent: Parent, region: usize } {
    return switch (doc.state.context) {
        .region => |r| .{ .parent = r.parent, .region = r.region },
        else => null,
    };
}

/// The item of a region's flow that a click `along` mm into segment `seg`
/// goes before: the first in that segment whose middle lies beyond it, else
/// the segment's hard break (the end of its line), else past its last item.
fn indexAt(pi: Parent, region: usize, seg: usize, along: f64) usize {
    var after: ?usize = null;
    for (flowItems(pi, region)) |it| {
        if (it.segment != seg) continue;
        if (isBreak(pi, it)) return it.index;
        if ((it.span[0] + it.span[1]) / 2 > along) return it.index;
        after = it.index + 1;
    }
    return after orelse doc.state.model.flowItems(pi, region).len;
}

/// How many rows or columns a track's flow reached in the last solve.
pub fn segmentCount(pi: Parent, region: usize) usize {
    // A thread's flow has a part on each panel it runs through.
    var n: usize = 0;
    for (doc.state.solved) |pl| for (pl.flows) |f| {
        if (f.flow_parent.eql(pi) and f.region == region) n = @max(n, f.segments);
    };
    return n;
}

/// The placed items of the flow of track `region` of panel `pi` (the
/// first of its thread), on every panel it runs through.
pub fn flowItems(pi: Parent, region: usize) []const layout.place.PlacedItem {
    var list: std.ArrayList(layout.place.PlacedItem) = .empty;
    const a = dvui.currentWindow().arena();
    for (doc.state.solved) |pl| for (pl.items) |it| {
        if (it.flow_parent.eql(pi) and it.region == region) list.append(a, it) catch {};
    };
    return list.items;
}

/// Segment `t` of the flow of track `region` (the first of its thread), as
/// the last solve placed it.
pub fn placedTrack(pi: Parent, region: usize, t: usize) ?layout.place.PlacedTrack {
    for (doc.state.solved) |pl| for (pl.tracks) |tr| {
        if (tr.flow_parent.eql(pi) and tr.region == region and tr.track == t) return tr;
    };
    return null;
}

/// The segments lying in track `ri`, as the last solve placed them (a
/// threaded track's are its thread's flow's).
pub fn tracksIn(pi: Parent, ri: usize) []const layout.place.PlacedTrack {
    if (app.placedOf(pi) == null) return &.{};
    var list: std.ArrayList(layout.place.PlacedTrack) = .empty;
    const a = dvui.currentWindow().arena();
    for (app.placedOf(pi).?.tracks) |tr| if (tr.member == ri) list.append(a, tr) catch {};
    return list.items;
}

/// Where row or column `t` of a track's path lies, from the last solve.
pub fn segmentOrigin(pi: Parent, region: usize, t: usize) ?layout.model.Segment {
    return if (placedTrack(pi, region, t)) |tr| tr.origin else null;
}

/// The model's item for a placed one, while the model still has it: the
/// placement is from the last solve, and an edit since may have removed it.
pub fn modelItem(pi: Parent, it: layout.place.PlacedItem) ?layout.model.Item {
    _ = pi;
    // The flow is its thread's first track's, on whichever panel.
    if (!doc.state.model.hasParent(it.flow_parent)) return null;
    if (it.region >= doc.state.model.regionsIn(it.flow_parent).len) return null;
    const items = doc.state.model.flowItems(it.flow_parent, it.region);
    if (it.index >= items.len) return null;
    return items[it.index];
}

pub fn isBreak(pi: Parent, it: layout.place.PlacedItem) bool {
    const item = modelItem(pi, it) orelse return false;
    return item.breaks();
}

/// The cursor a click at worksheet point `at` puts in the context region's
/// tracks: in the row or column under it, between the items either side.
/// Sheet point `at` in placed track `t`'s own frame (before its track's
/// transform), and its band there, both on the sheet: what the pointer is
/// measured against along a turned track.
pub fn trackLocal(pi: Parent, t: layout.place.PlacedTrack, at: geom.Point) struct { at: geom.Point, b: geom.Box } {
    const b = sheet_view.onSheet(pi, t.unmapped());
    const mx = t.map orelse return .{ .at = at, .b = b };
    const inv = mx.inverse() orelse return .{ .at = at, .b = b };
    const po = app.parentOrigin(pi);
    const q = inv.apply(.{ .x = at.x - po.x, .y = at.y - po.y });
    return .{ .at = .{ .x = q.x + po.x, .y = q.y + po.y }, .b = b };
}

pub fn cursorAt(at_sheet: geom.Point) ?TrackCursor {
    if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
    const cr = contextRegion() orelse return null;
    const crp = app.placedOf(cr.parent) orelse return null;
    // In any of the context's thread's segments on its panel: a cursor in
    // the thread's flow.
    const head = doc.state.model.threadHead(cr.parent, cr.region);
    for (crp.tracks) |t| {
        if (!t.flow_parent.eql(head.parent) or t.region != head.region) continue;
        const tl = trackLocal(cr.parent, t, at_sheet);
        const b = tl.b;
        const at = tl.at;
        if (!canvas_pick.contains(b, at)) continue;
        const along = if (t.major == .row) at.x - b.x0 else b.y1 - at.y;
        doc.flow_anchor = null;
        flow_edit.typing_seq += 1;
        // The nearest place in that segment the cursor can stop.
        var best: ?Stop = null;
        for (flowStops(head.parent, head.region)) |st| {
            if (!st.parent.eql(cr.parent) or st.segment != t.track) continue;
            if (best == null or @abs(st.along - along) < @abs(best.?.along - along)) best = st;
        }
        if (best) |st| return .{ .parent = head.parent, .region = head.region, .index = st.index, .offset = st.offset };
        return .{ .parent = head.parent, .region = head.region, .index = indexAt(head.parent, head.region, t.track, along) };
    }
    // An empty flow has no segment placed yet: a click in one of its
    // tracks starts it, at its beginning.
    if (doc.state.model.flowItems(head.parent, head.region).len == 0) {
        const r = doc.state.model.regionsIn(cr.parent)[cr.region];
        if (canvas_pick.contains(sheet_view.onSheet(cr.parent, r.bounds(doc.state.model.posOf(r))), at_sheet)) {
            doc.flow_anchor = null;
            flow_edit.typing_seq += 1;
            return .{ .parent = head.parent, .region = head.region, .index = 0 };
        }
    }
    return null;
}

// Clicking into text ------------------------------------------------------------
//
// A press well inside a used segment of a text track (one holding content,
// so placed) puts the flow cursor there and starts typing, in Select
// boundaries too: only within reach of a segment's edge does the press go
// to the boundaries. A drag from there selects text; Shift-click extends
// the selection.

/// The text track one of whose placed segments holds worksheet point `at`
/// clearly inside: farther than a couple of edge widths from its sides (a
/// quarter of the segment's height or width at most).
fn textSegmentAt(at_sheet: geom.Point) ?struct { parent: Parent, region: usize } {
    const margin_full = 2 * canvas_tracks.edgeMm();
    for (0..doc.state.model.parentCount()) |k| {
        const pi = doc.state.model.parentAt(k);
        if (!app.shownIn(pi) or !app.parentLayerOpen(pi)) continue;
        const pl = app.placedOf(pi) orelse continue;
        const regions = doc.state.model.regionsIn(pi);
        for (pl.tracks) |t| {
            if (t.member >= regions.len or regions[t.member].style.obj() == null) continue;
            const tl = trackLocal(pi, t, at_sheet);
            const b = tl.b;
            const at = tl.at;
            const m = @min(margin_full, 0.25 * @min(b.width(), b.height()));
            if (at.x >= b.x0 + m and at.x <= b.x1 - m and at.y >= b.y0 + m and at.y <= b.y1 - m) return .{ .parent = pi, .region = t.member };
        }
    }
    return null;
}

/// The place in the flow of thread head `head` nearest worksheet point
/// `at` on panel `pi`: in the segment holding it, else (`clamp`, for a
/// drag) the nearest of the thread's segments there.
fn flowPlaceAt(pi: Parent, head: layout.model.TrackRef, at_sheet: geom.Point, clamp: bool) ?layout.model.FlowPos {
    const pl = app.placedOf(pi) orelse return null;
    var best_t: ?layout.place.PlacedTrack = null;
    var best_d: f64 = std.math.inf(f64);
    for (pl.tracks) |t| {
        if (!t.flow_parent.eql(head.parent) or t.region != head.region) continue;
        const tl = trackLocal(pi, t, at_sheet);
        const b = tl.b;
        const at = tl.at;
        const dx = @max(@max(b.x0 - at.x, at.x - b.x1), 0);
        const dy = @max(@max(b.y0 - at.y, at.y - b.y1), 0);
        const d = dx * dx + dy * dy;
        if (d < best_d) {
            best_d = d;
            best_t = t;
        }
    }
    const t = best_t orelse return null;
    if (best_d > 0 and !clamp) return null;
    const tl = trackLocal(pi, t, at_sheet);
    const b = tl.b;
    const at = tl.at;
    const cx = std.math.clamp(at.x, b.x0, b.x1);
    const cy = std.math.clamp(at.y, b.y0, b.y1);
    const along = if (t.major == .row) cx - b.x0 else b.y1 - cy;
    var best: ?Stop = null;
    for (flowStops(head.parent, head.region)) |st| {
        if (!st.parent.eql(pi) or st.segment != t.track) continue;
        if (best == null or @abs(st.along - along) < @abs(best.?.along - along)) best = st;
    }
    if (best) |st| return .{ .index = st.index, .offset = st.offset };
    return .{ .index = indexAt(head.parent, head.region, t.track, along), .offset = 0 };
}

/// A drag in text under way: the pointer selects from where it went down.
pub var text_drag = false;

/// A plain press at `at` clearly inside a text track's segment: that track
/// the context and the flow cursor where pressed, ready for typing (and a
/// drag from here selecting). With `extend` (Shift), the selection runs
/// from the cursor that was to here, in the same flow. Whether it was one.
pub fn textPress(at: geom.Point, extend: bool) bool {
    // In an expression edited on the canvas: inside its text, the caret
    // there (with Shift, the selection to there), a drag selecting on.
    if (doc.canvas_eq != null) if (canvas_tracks.hoverTargetAt(at)) |h| switch (h) {
        .eq_caret => |x| {
            if (extend) eq_edit.eqExtend(x.offset) else {
                eq_edit.canvas_eq_seq += 1;
                eq_edit.eqMove(x.offset, null);
            }
            text_drag = true;
            eq_drag = true;
            doc.last_click = null;
            return true;
        },
        // Near an object's box: the object chosen (hoverPress).
        .eq_object => return false,
        else => {},
    };
    // The innermost text first: a slot's text in a tile (a sort in this
    // flow, or a key anywhere) edited where pressed. While an expression
    // is edited, its own objects and caret places come first (hoverPress).
    if (!extend) if (canvas_tracks.slotTextAt(at)) |x| {
        const in_edited = if (doc.canvas_eq != null) if (canvas_tracks.hoverTargetAt(at)) |h| h == .eq_object or h == .eq_caret else false else false;
        if (!in_edited) return canvas_tracks.slotPress(x);
    };
    // A tile's body elsewhere is the tile's: not the flow's text.
    if (canvas_tracks.tileBodyAt(at)) return false;
    const t = textSegmentAt(at) orelse return false;
    const head = doc.state.model.threadHead(t.parent, t.region);
    if (extend) {
        const c = doc.track_cursor orelse return false;
        if (!c.parent.eql(head.parent) or c.region != head.region) return false;
    }
    const pos = flowPlaceAt(t.parent, head, at, true) orelse return false;
    if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
    if (extend) {
        const c = doc.track_cursor.?;
        if (doc.flow_anchor == null) doc.flow_anchor = .{ .index = c.index, .offset = c.offset };
    } else {
        doc.flow_anchor = null;
        canvas_select.hunt_clear();
        doc.selection.clearRetainingCapacity();
        doc.state.context = .{ .region = .{ .parent = t.parent, .region = t.region } };
    }
    doc.track_cursor = .{ .parent = head.parent, .region = head.region, .index = pos.index, .offset = pos.offset };
    flow_edit.typing_seq += 1;
    text_drag = true;
    text_drag_parent = t.parent;
    doc.last_click = null;
    return true;
}

var text_drag_parent: Parent = .{ .space = 0 };

/// The text drag is in an expression edited on the canvas.
pub var eq_drag = false;

/// The pointer at `at` in a text drag: the cursor follows it, the anchor
/// staying where the drag began.
pub fn textDragTo(at: geom.Point) void {
    if (eq_drag) {
        if (doc.canvas_eq != null) if (canvas_tracks.hoverTargetAt(at)) |h| switch (h) {
            .eq_caret => |x| if (x.offset != doc.canvas_eq.?.offset) eq_edit.eqExtend(x.offset),
            else => {},
        };
        return;
    }
    const c = doc.track_cursor orelse return;
    const pos = flowPlaceAt(text_drag_parent, .{ .parent = c.parent, .region = c.region }, at, true) orelse return;
    if (pos.index == c.index and pos.offset == c.offset) return;
    if (doc.flow_anchor == null) doc.flow_anchor = .{ .index = c.index, .offset = c.offset };
    doc.track_cursor.?.index = pos.index;
    doc.track_cursor.?.offset = pos.offset;
}

// The character cursor ------------------------------------------------------
//
// The places the flow cursor can stop, and the motions over them, are the
// library's (`layout.caret`): every text action is an operator (move,
// select, delete) applied to a motion, named `text.<operator>.<motion>`.

pub const Stop = layout.caret.Stop;

const Motion = layout.caret.Motion;

/// Every place the cursor can stop in the flow of track `fr` of panel `fp`
/// (the first of its thread), in order, from the last solve.
pub fn flowStops(fp: Parent, fr: usize) []Stop {
    const key: StopsKey = .{ .fp = fp, .fr = fr, .serial = laying.serial, .revision = doc.state.model.revision, .generation = doc.doc_generation };
    if (stops_kept) |k| if (std.meta.eql(k.key, key)) return k.stops;
    const gpa = std.heap.c_allocator;
    const worked = layout.caret.stops(dvui.currentWindow().arena(), &doc.state.model, doc.state.solved, fp, fr) catch return &.{};
    const made = gpa.dupe(Stop, worked) catch return worked;
    // The one replaced is freed a frame later: a caller may still hold it.
    const frame = dvui.currentWindow().frame_time_ns;
    if (stops_retired_frame != frame) {
        for (stops_retired.items) |r| gpa.free(r);
        stops_retired.clearRetainingCapacity();
        stops_retired_frame = frame;
    }
    if (stops_kept) |k| stops_retired.append(gpa, k.stops) catch gpa.free(k.stops);
    stops_kept = .{ .key = key, .stops = made };
    return made;
}

/// The last flow's stops, kept while its layout is the same: a long flow's
/// take a large part of a second to work out, and every caret key and the
/// reveal after it asked again.
const StopsKey = struct { fp: Parent, fr: usize, serial: u64, revision: u64, generation: u64 };
var stops_kept: ?struct { key: StopsKey, stops: []Stop } = null;
var stops_retired: std.ArrayList([]Stop) = .empty;
var stops_retired_frame: i128 = 0;

/// The stop for flow position (`index`, `offset`): its own, else the last
/// before it.
pub fn stopAt(stops: []const Stop, index: usize, offset: u32) ?usize {
    return layout.caret.at(stops, .{ .index = index, .offset = offset });
}

/// Where up and down keep the cursor: the distance along where vertical
/// movement began (any other motion forgets it).
var caret_column: ?f64 = null;

/// Where motion `move` takes the cursor `c`: the stop it lands on. Home and
/// End pressed where they would go already go on to the paragraph's start
/// or end.
pub fn motionStop(c: TrackCursor, move: Motion) ?Stop {
    const stops = flowStops(c.parent, c.region);
    const i = stopAt(stops, c.index, c.offset) orelse return null;
    const items = doc.state.model.flowItems(c.parent, c.region);
    var j = layout.caret.motion(stops, items, i, move, caret_column);
    if (j == i and move == .line_start) j = layout.caret.motion(stops, items, i, .paragraph_start, null);
    if (j == i and move == .line_end) j = layout.caret.motion(stops, items, i, .paragraph_end, null);
    return stops[j];
}

/// The motion an action names (`text.move.word-next`), and its operator.
pub fn textMotion(a: keymap.ActionId) ?struct { move: Motion, op: enum { move, select, delete } } {
    inline for (comptime std.enums.values(Motion)) |mo| {
        const n = comptime mo.name();
        if (comptime keymap.R.hasAction("text.move." ++ n)) if (a == kact("text.move." ++ n)) return .{ .move = mo, .op = .move };
        if (comptime keymap.R.hasAction("text.select." ++ n)) if (a == kact("text.select." ++ n)) return .{ .move = mo, .op = .select };
        if (comptime keymap.R.hasAction("text.delete." ++ n)) if (a == kact("text.delete." ++ n)) return .{ .move = mo, .op = .delete };
    }
    return null;
}

/// A caret motion of the flow (`text.move.*`, or with Shift
/// `text.select.*`); whether `a` was one.
pub fn flowMoveAction(a: keymap.ActionId) bool {
    const c = doc.track_cursor orelse return false;
    const tm = textMotion(a) orelse return false;
    if (tm.op == .delete) return false;
    const vertical = tm.move == .line_up or tm.move == .line_down;
    // Without Shift, a selection collapses to its start or end first.
    if (tm.op == .move and !vertical and (tm.move == .char_prev or tm.move == .char_next)) if (flow_edit.orderedSelection()) |sel| {
        const to = if (tm.move == .char_prev) sel[0] else sel[1];
        doc.flow_anchor = null;
        caret_column = null;
        doc.track_cursor.?.index = to.index;
        doc.track_cursor.?.offset = to.offset;
        return true;
    };
    if (vertical) {
        if (caret_column == null) {
            const stops = flowStops(c.parent, c.region);
            if (stopAt(stops, c.index, c.offset)) |k| caret_column = stops[k].along;
        }
    } else caret_column = null;
    const j = motionStop(c, tm.move) orelse return true;
    if (tm.op == .select) {
        if (doc.flow_anchor == null) doc.flow_anchor = .{ .index = c.index, .offset = c.offset };
    } else doc.flow_anchor = null;
    doc.track_cursor.?.index = j.index;
    doc.track_cursor.?.offset = j.offset;
    return true;
}

/// The selection in the flow, faintly: across each segment it covers.
pub fn drawFlowSelection(area: dvui.Rect.Physical, pi: Parent, placed: *const layout.place.Placed, c: TrackCursor) void {
    const an = doc.flow_anchor orelse return;
    const stops = flowStops(c.parent, c.region);
    const a0 = stopAt(stops, an.index, an.offset) orelse return;
    const c0 = stopAt(stops, c.index, c.offset) orelse return;
    if (a0 == c0) return;
    const lo = @min(a0, c0);
    const hi = @max(a0, c0);
    var k = lo;
    while (k < hi) {
        // A run of stops on one segment.
        const st = stops[k];
        var e = k;
        while (e + 1 <= hi and stops[e + 1].parent.eql(st.parent) and stops[e + 1].segment == st.segment) e += 1;
        const to = if (e < hi) stops[e].along else stops[hi].along;
        // Past its last stop the selection runs on to the segment's end
        // when it goes on beyond it.
        if (st.parent.eql(pi)) for (placed.tracks) |t| {
            if (!t.flow_parent.eql(c.parent) or t.region != c.region or t.track != st.segment) continue;
            const b = sheet_view.onSheet(pi, t.unmapped());
            const x1 = if (e < hi) b.x1 else b.x0 + to;
            const r: geom.Box = .{ .x0 = b.x0 + st.along, .x1 = @max(b.x0 + st.along, x1), .y0 = b.y0, .y1 = b.y1 };
            const sel_px = canvas_tracks.mappedBoxPx(area, sheet_view.sheetMap(pi, t), r);
            dvui.Path.fillConvex(.{ .points = sel_px[0..4] }, .{ .color = .{ .color = canvas_colours.now.selected.opacity(0.22) } });
            break;
        };
        k = e + 1;
    }
}

/// Where the cursor shows: the segment and the distance along it, mm.
pub fn cursorPlace(c: TrackCursor) ?struct { segment: usize, along: f64 } {
    if (app.placedOf(c.parent) == null) return null;
    var prev: ?layout.place.PlacedItem = null;
    var here: ?layout.place.PlacedItem = null;
    for (flowItems(c.parent, c.region)) |it| {
        // A run set word by word has several pieces: the cursor goes after
        // the last of the item before it, before the first of its own.
        if (it.index + 1 == c.index) prev = it;
        if (it.index == c.index and here == null) here = it;
    }
    // After a hard break: the start of the next segment.
    if (prev) |p| if (isBreak(c.parent, p)) {
        const seg = if (here) |h| h.segment else @min(p.segment + 1, @max(1, segmentCount(c.parent, c.region)) - 1);
        return .{ .segment = seg, .along = 0 };
    };
    if (here) |h| {
        if (prev) |p| if (p.segment == h.segment) return .{ .segment = h.segment, .along = (p.span[1] + h.span[0]) / 2 };
        return .{ .segment = h.segment, .along = h.span[0] };
    }
    if (prev) |p| return .{ .segment = p.segment, .along = p.span[1] };
    return .{ .segment = 0, .along = 0 };
}

/// The run of text or an equation the expression line edits while the
/// cursor is in a track: the one just before the cursor, else the one just
/// after it.
pub fn runAtCursor() ?struct { parent: Parent, region: usize, item: usize } {
    const c = doc.track_cursor orelse return null;
    const items = doc.state.model.flowItems(c.parent, c.region);
    if (c.offset > 0 and c.index < items.len and items[c.index].what == .run) return .{ .parent = c.parent, .region = c.region, .item = c.index };
    if (c.index > 0 and c.index <= items.len and items[c.index - 1].what == .run) return .{ .parent = c.parent, .region = c.region, .item = c.index - 1 };
    if (c.index < items.len and items[c.index].what == .run) return .{ .parent = c.parent, .region = c.region, .item = c.index };
    return null;
}

/// Fits a region's rows or columns to their content: as long as its
/// longest paragraph needs, from the last solve. Whether it changed.
pub fn fitRegion(pi: Parent, region: usize) bool {
    if (app.placedOf(pi) == null) return false;
    for (app.placedOf(pi).?.flows) |f| {
        if (f.region != region) continue;
        const r = doc.state.model.regionsIn(pi)[region];
        if (!(f.natural > 0) or @abs(f.natural - r.segmentLength()) < 1e-9) return false;
        app.act(.setSegmentLength, .{ pi, region, f.natural }) catch return false;
        return true;
    }
    return false;
}

/// Drops the cursor when its region stops being the context, and keeps it
/// within the flow as items come and go.
pub fn validateCursor() void {
    const c = doc.track_cursor orelse return;
    const cr = contextRegion() orelse {
        doc.track_cursor = null;
        return;
    };
    const head = doc.state.model.threadHead(cr.parent, cr.region);
    if (!head.parent.eql(c.parent) or head.region != c.region or !doc.state.model.hasParent(c.parent)) {
        doc.track_cursor = null;
        return;
    }
    const r_items = doc.state.model.flowItems(c.parent, c.region);
    doc.track_cursor.?.index = @min(c.index, r_items.len);
    // Within a run, only while there is a run there and the offset is in it.
    const tc = &doc.track_cursor.?;
    if (tc.offset > 0) {
        const in_run = tc.index < r_items.len and r_items[tc.index].what == .run;
        if (!in_run) tc.offset = 0 else if (tc.offset >= r_items[tc.index].what.run.content.len) {
            tc.index += 1;
            tc.offset = 0;
        }
    }
}

pub fn cursorKeysReach() bool {
    // A drop open with the keyboard (a tool's variant strip takes its
    // numbers): its keys, not the canvas's.
    if (ribbon_pane.drop_win) |w| if (dvui.focusedSubwindowId() == w) return false;
    // A prompt's the same: Enter answers it, and is not typed into the
    // text behind it.
    if (prompts.hasKeyboard()) return false;
    const focused = dvui.focusedWidgetId() orelse return true;
    if (canvas_id != null and focused == canvas_id.?) return true;
    // A button (a ribbon key, a tool's option) keeps the keyboard after
    // a click, but types nothing: the keys still reach the canvas. Only a
    // field that takes text keeps them.
    if (text_focus) |t| return t != focused;
    return true;
}

/// The widget that took text last frame (a focused entry asks DVUI for
/// text input as it draws), so a key this frame knows a field has it.
var text_focus: ?dvui.Id = null;

pub fn noteTextFocus() void {
    text_focus = if (dvui.currentWindow().text_input_rect != null) dvui.focusedWidgetId() else null;
}
