const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const ghost_pane = @import("ghost.zig");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const sheet_view = @import("sheet/root.zig");
const geom = layout.geom;
const Parent = layout.model.Parent;
const eq_edit = @import("eq_edit.zig");
const app = @import("main.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const doc = @import("doc.zig");
const tracks_edit = @import("tracks_edit.zig");
const canvas_select = @import("canvas_select.zig");

/// Where things go in: before item `index` of a track's flow.
/// The flow cursor: in the flow of track `region` of `panel` (the first of
/// its thread), before item `index`, or `offset` bytes into the run there.
pub const TrackCursor = struct { parent: Parent, region: usize, index: usize, offset: u32 = 0 };

/// The canvas, from the last frame: the cursor's keys work while it has
/// the keyboard.
pub var canvas_id: ?dvui.Id = null;

/// How opaque the case overlay is over the canvas.
const palette_alpha = 0.6;

/// The palette's choices for a region: tile lengths along its tracks (the
/// prototype's allowed sizes, or its steps from the smallest) and blank
/// lengths (multiples of its step), ten of each at most.
const InsertPalette = struct {
    prototype: layout.model.PrototypeId,
    tiles: [10]f64 = undefined,
    tile_count: usize = 0,
    blanks: [10]f64 = undefined,
};

fn paletteFor(panel: Parent, region: usize) ?InsertPalette {
    if (doc.state.model.prototypes.items.len == 0) return null;
    const r = doc.state.model.regionsIn(panel)[region];
    // The track's own prototype.
    const id = if (r.prototype) |rp| (if (doc.state.model.protoIndex(rp) != null) rp else doc.state.model.prototypes.items[0].id) else doc.state.model.prototypes.items[0].id;
    const p = doc.state.model.proto(id).*;
    var out: InsertPalette = .{ .prototype = id };
    const sizes = if (r.major() == .row) p.widths else p.heights;
    const grows = if (r.major() == .row) p.expand.horizontal else p.expand.vertical;
    const step_ = p.step(r.major(), .along);
    if (grows and sizes.len > 0) {
        out.tile_count = @min(10, sizes.len);
        @memcpy(out.tiles[0..out.tile_count], sizes[0..out.tile_count]);
    } else if (grows) {
        const smallest = p.smallest(r.major(), .along);
        out.tile_count = 10;
        for (&out.tiles, 0..) |*t, k| t.* = smallest + @as(f64, @floatFromInt(k)) * step_;
    } else {
        out.tile_count = 1;
        out.tiles[0] = 1;
    }
    for (&out.blanks, 1..) |*b, k| b.* = @as(f64, @floatFromInt(k)) * step_;
    return out;
}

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
    for (doc.state.solved.items) |pl| for (pl.flows) |f| {
        if (f.flow_parent.eql(pi) and f.region == region) n = @max(n, f.segments);
    };
    return n;
}

/// The placed items of the flow of track `region` of panel `pi` (the
/// first of its thread), on every panel it runs through.
pub fn flowItems(pi: Parent, region: usize) []const layout.place.PlacedItem {
    var list: std.ArrayList(layout.place.PlacedItem) = .empty;
    const a = dvui.currentWindow().arena();
    for (doc.state.solved.items) |pl| for (pl.items) |it| {
        if (it.flow_parent.eql(pi) and it.region == region) list.append(a, it) catch {};
    };
    return list.items;
}

/// Segment `t` of the flow of track `region` (the first of its thread), as
/// the last solve placed it.
pub fn placedTrack(pi: Parent, region: usize, t: usize) ?layout.place.PlacedTrack {
    for (doc.state.solved.items) |pl| for (pl.tracks) |tr| {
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
        if (!app.contains(b, at)) continue;
        const along = if (t.major == .row) at.x - b.x0 else b.y1 - at.y;
        doc.flow_anchor = null;
        typing_seq += 1;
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
        if (app.contains(sheet_view.onSheet(cr.parent, r.bounds()), at_sheet)) {
            doc.flow_anchor = null;
            typing_seq += 1;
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
    const margin_full = 2 * tracks_edit.edgeMm();
    for (0..doc.state.model.parentCount()) |k| {
        const pi = doc.state.model.parentAt(k);
        if (!app.shownIn(pi) or !app.parentLayerOpen(pi)) continue;
        const pl = app.placedOf(pi) orelse continue;
        const regions = doc.state.model.regionsIn(pi);
        for (pl.tracks) |t| {
            if (t.member >= regions.len or regions[t.member].style == null) continue;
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
    if (doc.canvas_eq != null) if (tracks_edit.hoverTargetAt(at)) |h| switch (h) {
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
    if (!extend) if (tracks_edit.slotTextAt(at)) |x| {
        const in_edited = if (doc.canvas_eq != null) if (tracks_edit.hoverTargetAt(at)) |h| h == .eq_object or h == .eq_caret else false else false;
        if (!in_edited) return tracks_edit.slotPress(x);
    };
    // A tile's body elsewhere is the tile's: not the flow's text.
    if (tracks_edit.tileBodyAt(at)) return false;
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
    typing_seq += 1;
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
        if (doc.canvas_eq != null) if (tracks_edit.hoverTargetAt(at)) |h| switch (h) {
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

const Stop = layout.caret.Stop;

const Motion = layout.caret.Motion;

/// Every place the cursor can stop in the flow of track `fr` of panel `fp`
/// (the first of its thread), in order, from the last solve.
pub fn flowStops(fp: Parent, fr: usize) []Stop {
    return layout.caret.stops(dvui.currentWindow().arena(), &doc.state.model, doc.state.solved.items, fp, fr) catch &.{};
}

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
fn motionStop(c: TrackCursor, move: Motion) ?Stop {
    const stops = flowStops(c.parent, c.region);
    const i = stopAt(stops, c.index, c.offset) orelse return null;
    const items = doc.state.model.flowItems(c.parent, c.region);
    var j = layout.caret.motion(stops, items, i, move, caret_column);
    if (j == i and move == .line_start) j = layout.caret.motion(stops, items, i, .paragraph_start, null);
    if (j == i and move == .line_end) j = layout.caret.motion(stops, items, i, .paragraph_end, null);
    return stops[j];
}

/// The motion an action names (`text.move.word-next`), and its operator.
fn textMotion(a: keymap.ActionId) ?struct { move: Motion, op: enum { move, select, delete } } {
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
fn flowMoveAction(a: keymap.ActionId) bool {
    const c = doc.track_cursor orelse return false;
    const tm = textMotion(a) orelse return false;
    if (tm.op == .delete) return false;
    const vertical = tm.move == .line_up or tm.move == .line_down;
    // Without Shift, a selection collapses to its start or end first.
    if (tm.op == .move and !vertical and (tm.move == .char_prev or tm.move == .char_next)) if (orderedSelection()) |sel| {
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
            const sel_px = tracks_edit.mappedBoxPx(area, sheet_view.sheetMap(pi, t), r);
            dvui.Path.fillConvex(.{ .points = sel_px[0..4] }, .{ .color = .{ .color = app.colors.select.opacity(0.22) } });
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

/// Acts on a key for the flow cursor; whether it was one.
/// An action of mode `canvas.flow`, at the flow cursor; whether it was
/// done.
pub fn flowAction(inv: keymap.Invocation) bool {
    const c = doc.track_cursor orelse return false;
    // Movement as in a text field (the toolkit's bindings), Shift
    // selecting.
    if (flowMoveAction(inv.action)) {
        typing_seq += 1;
        return true;
    }
    const region = doc.state.model.regionsIn(c.parent)[c.region];
    const len = doc.state.model.flowItems(c.parent, c.region).len;
    switch (inv.action) {
        kact("text.edit.copy") => copyFlowSelection(false),
        kact("text.edit.cut") => copyFlowSelection(true),
        kact("text.edit.paste"), kact("text.edit.paste-plain") => {
            // Copied here, with its emphasis, unless plain is asked for.
            const text = dvui.clipboardText();
            if (inv.action == kact("text.edit.paste") and flow_clip.markup.len > 0 and std.mem.eql(u8, text, flow_clip.plain)) {
                pasteMarkup();
            } else if (text.len > 0) typeIntoFlow(text);
            typing_seq += 1;
        },
        kact("text.edit.case-upper"), kact("text.edit.case-lower"), kact("text.edit.case-title") => {
            const sel = flowSelection() orelse return true;
            const how: layout.edit.Case = if (inv.action == kact("text.edit.case-upper")) .upper else if (inv.action == kact("text.edit.case-lower")) .lower else .title;
            const r = app.act(.changeCase, .{ c.parent, c.region, sel[0], sel[1], how }) catch return true;
            setFlowSelection(r[0], r[1]);
            typing_seq += 1;
        },
        kact("text.style.bold"), kact("text.style.italic") => {
            toggleEmphasis(if (inv.action == kact("text.style.bold")) .bold else .italic);
            typing_seq += 1;
        },
        kact("text.select.all") => {
            const stops = flowStops(c.parent, c.region);
            if (stops.len > 0) {
                doc.flow_anchor = .{ .index = stops[0].index, .offset = stops[0].offset };
                doc.track_cursor.?.index = stops[stops.len - 1].index;
                doc.track_cursor.?.offset = stops[stops.len - 1].offset;
            }
        },
        // Equation mode, typing going to the expression line.
        kact("canvas.flow.edit-equation") => eq_edit.enterEquation(),
        kact("canvas.flow.tab") => {
            // In an empty track the guide ghosts: the ghost taken (plan 13).
            if (inv.arg != 1 and app.guideAcceptGhost(c)) return true;
            // At or in an equation, Tab goes round its anchor points
            // (Shift+Tab back).
            if (eq_edit.equationAtCursor(c) == null) return false;
            eq_edit.tabEquation(inv.arg == 1);
        },
        // In text, Enter ends the paragraph and Shift+Enter the line (a run
        // is split where the cursor is); in a track of tiles, Enter ends
        // the row.
        kact("text.edit.new-paragraph"), kact("text.edit.new-line") => {
            _ = deleteFlowSelection();
            const cc = doc.track_cursor.?;
            const line = inv.action == kact("text.edit.new-line");
            const pos = app.act(.breakAt, .{ cc.parent, cc.region, flowPos(cc), !(line or region.style == null) }) catch return true;
            setFlowPos(pos);
            typing_seq += 1;
        },
        kact("text.delete.char-prev") => {
            if (deleteFlowSelection()) return true;
            const from = charBeforeCursor(c) orelse return true;
            const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, from, flowPos(c) }) catch return true;
            setFlowPos(pos);
        },
        // linenoise's kills: to the line's end (at it, the break after
        // it), the whole line, the word before; and swapping two
        // characters.
        kact("text.delete.line-end") => {
            if (deleteFlowSelection()) return true;
            var to = motionStop(c, .line_end) orelse return true;
            if (to.index == c.index and to.offset == c.offset) to = motionStop(c, .char_next) orelse return true;
            deleteFlowTo(c, .{ .index = to.index, .offset = to.offset });
        },
        kact("text.delete.line") => {
            if (deleteFlowSelection()) return true;
            const from = motionStop(c, .line_start) orelse return true;
            const to = motionStop(c, .line_end) orelse return true;
            const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, layout.model.FlowPos{ .index = from.index, .offset = from.offset }, layout.model.FlowPos{ .index = to.index, .offset = to.offset } }) catch return true;
            setFlowPos(pos);
        },
        kact("text.edit.transpose") => transposeChars(c),
        kact("canvas.flow.choose-case") => {
            case_picker = true;
            case_query_len = 0;
            case_hi = 0;
        },
        // A digit: the row it numbers; Enter: the highlighted row.
        kact("canvas.flow.case-picker.pick"), kact("canvas.flow.case-picker.take") => {
            // A digit is bound by its key's place: the text it types is not
            // typed.
            if (inv.action == kact("canvas.flow.case-picker.pick")) swallow_text = true;
            var buf: [case_rows_max]?usize = undefined;
            const rows = caseRows(&buf);
            const n: usize = if (inv.action == kact("canvas.flow.case-picker.take")) case_hi else @intCast(inv.arg);
            if (n >= @min(rows.len, 10)) return true;
            case_picker = false;
            chooseCase(rows[n]);
        },
        kact("canvas.flow.case-picker.move") => {
            var buf: [case_rows_max]?usize = undefined;
            const rows = caseRows(&buf);
            if (rows.len == 0) return true;
            case_hi = if (inv.arg < 0) case_hi -| 1 else @min(case_hi + 1, @min(rows.len, 10) - 1);
        },
        kact("canvas.flow.case-picker.back") => if (case_query_len > 0) {
            case_query_len -= 1;
            case_hi = 0;
        },
        // Space: the case before, unless a name is being typed (then a
        // space in it); Ctrl+Space (arg 0) always.
        kact("canvas.flow.case-picker.previous") => {
            if (inv.arg == 1 and case_query_len > 0) {
                caseQueryAdd(" ");
                return true;
            }
            case_picker = false;
            chooseCase(prev_case);
        },
        kact("canvas.flow.case-picker.cancel") => case_picker = false,
        kact("text.delete.char-next") => {
            if (deleteFlowSelection()) return true;
            const to = charAfterCursor(c, len) orelse return true;
            const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, flowPos(c), to }) catch return true;
            setFlowPos(pos);
        },
        kact("canvas.flow.leave") => {
            // A selection first; then the cursor.
            if (doc.flow_anchor != null) {
                doc.flow_anchor = null;
                return true;
            }
            doc.track_cursor = null;
        },
        else => {
            // Deleting to where a motion goes (a word, the line's start).
            const tm = textMotion(inv.action) orelse return false;
            if (tm.op != .delete) return false;
            if (deleteFlowSelection()) return true;
            const to = motionStop(c, tm.move) orelse return true;
            deleteFlowTo(c, to.pos());
        },
    }
    return true;
}

// Editing the flow in place -----------------------------------------------------

/// Typing since the cursor last moved is one undo step.
pub var typing_seq: u64 = 0;

fn typingKey() u64 {
    const c = doc.track_cursor orelse return 0;
    return app.mergeKey(.{ "type", c.parent, c.region, typing_seq });
}

pub fn flowPos(c: TrackCursor) layout.model.FlowPos {
    return .{ .index = c.index, .offset = c.offset };
}

fn setFlowPos(p: layout.model.FlowPos) void {
    if (doc.track_cursor) |*c| {
        c.index = p.index;
        c.offset = p.offset;
    }
    doc.flow_anchor = null;
}

/// The selection in the flow, when there is one: its two ends.
pub fn flowSelection() ?[2]layout.model.FlowPos {
    const c = doc.track_cursor orelse return null;
    const an = doc.flow_anchor orelse return null;
    if (an.index == c.index and an.offset == c.offset) return null;
    return .{ .{ .index = an.index, .offset = an.offset }, flowPos(c) };
}

/// Deletes the selection, if there is one; whether there was.
pub fn deleteFlowSelection() bool {
    const c = doc.track_cursor orelse return false;
    const sel = flowSelection() orelse return false;
    const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, sel[0], sel[1] }) catch return true;
    setFlowPos(pos);
    return true;
}

// Cases of sorts ------------------------------------------------------------
//
// A case puts sorts on the keyboard's keys while typing in a flow (see
// `layout.model.Case`): Ctrl+Space, then a digit, chooses one (0: plain
// text); Space instead goes back to the case before, so Ctrl+Space, Space
// switches between two.

pub fn isModifierKey(k: dvui.enums.Key) bool {
    return switch (k) {
        .left_control, .right_control, .left_shift, .right_shift, .left_alt, .right_alt, .left_command, .right_command => true,
        else => false,
    };
}

/// The case the keys type from (an index into Graven's cases, then the
/// document's), null for plain text; the one before it.
var active_case: ?usize = null;

var prev_case: ?usize = null;

/// Whether the next typed text is dropped: a key bound by its place
/// (`@E01`) acted, and its text event follows.
pub var swallow_text = false;

/// Whether Ctrl+Space was pressed and a case is being chosen.
pub var case_picker = false;

/// Case `i`: Graven's own first, then the document's.
fn caseAt(i: usize) ?layout.model.Case {
    const b = layout.model.builtin_cases;
    if (i < b.len) return b[i];
    const d = doc.state.model.cases.items;
    return if (i - b.len < d.len) d[i - b.len] else null;
}

fn caseCount() usize {
    return layout.model.builtin_cases.len + doc.state.model.cases.items.len;
}

fn chooseCase(i: ?usize) void {
    if (i) |c| {
        // Most recent first.
        var k: usize = std.mem.indexOfScalar(usize, case_recent[0..case_recent_len], c) orelse @min(case_recent_len, case_recent.len - 1);
        if (k == case_recent_len) case_recent_len += 1;
        while (k > 0) : (k -= 1) case_recent[k] = case_recent[k - 1];
        case_recent[0] = c;
    }
    if (i == active_case) return;
    prev_case = active_case;
    active_case = i;
}

/// The name being typed to find a case, and the row highlighted.
var case_query: [64]u8 = undefined;

var case_query_len: usize = 0;

var case_hi: usize = 0;

/// The cases chosen lately, most recent first.
var case_recent: [32]usize = undefined;

var case_recent_len: usize = 0;

const case_rows_max = 512;

pub fn caseQueryAdd(txt: []const u8) void {
    const n = @min(txt.len, case_query.len - case_query_len);
    @memcpy(case_query[case_query_len..][0..n], txt[0..n]);
    case_query_len += n;
    case_hi = 0;
}

fn caseName(i: ?usize) []const u8 {
    const c = i orelse return "Text";
    return if (caseAt(c)) |cs| cs.name else "";
}

/// How well `name` answers `q` (ASCII case ignored): 3 starts with it, 2
/// has it, 1 has its characters in order; 0 not at all.
fn caseMatch(name: []const u8, q: []const u8) u8 {
    if (q.len == 0) return 3;
    if (std.ascii.startsWithIgnoreCase(name, q)) return 3;
    if (std.ascii.findIgnoreCase(name, q) != null) return 2;
    var k: usize = 0;
    for (name) |ch| {
        if (k < q.len and std.ascii.toLower(ch) == std.ascii.toLower(q[k])) k += 1;
    }
    return if (k == q.len) 1 else 0;
}

/// The picker's rows (null: plain text): with no name typed, Text, then
/// the cases chosen lately, then the rest in order; with one, the cases it
/// finds, best first.
fn caseRows(buf: *[case_rows_max]?usize) []?usize {
    var n: usize = 0;
    const q = case_query[0..case_query_len];
    const n_cases = caseCount();
    if (q.len == 0) {
        buf[n] = null;
        n += 1;
        for (case_recent[0..case_recent_len]) |c| if (c < n_cases and n < buf.len) {
            buf[n] = c;
            n += 1;
        };
        for (0..n_cases) |c| {
            if (n >= buf.len) break;
            if (std.mem.indexOfScalar(usize, case_recent[0..case_recent_len], c) != null) continue;
            buf[n] = c;
            n += 1;
        }
        return buf[0..n];
    }
    var grade: u8 = 3;
    while (grade > 0) : (grade -= 1) {
        if (caseMatch("Text", q) == grade and n < buf.len) {
            buf[n] = null;
            n += 1;
        }
        for (0..n_cases) |c| if (n < buf.len and caseMatch(caseName(c), q) == grade) {
            buf[n] = c;
            n += 1;
        };
    }
    return buf[0..n];
}

/// The sort typed text `txt` stands for in the active case, if any.
pub fn caseSort(txt: []const u8) ?layout.model.Sort {
    const i = active_case orelse return null;
    const c = caseAt(i) orelse return null;
    return c.sortFor(&keymap.layout, txt);
}

/// Puts `sort` in at the flow cursor (over the selection; a run it is in
/// split there), the cursor after it.
pub fn insertSort(sort: layout.model.Sort) void {
    if (sort == .text) return typeIntoFlow(sort.text);
    _ = deleteFlowSelection();
    const c = doc.track_cursor orelse return;
    const pal = paletteFor(c.parent, c.region) orelse return;
    const index = app.act(.splitAt, .{ c.parent, c.region, flowPos(c) }) catch return;
    setFlowPos(.{ .index = index });
    switch (sort) {
        .text => unreachable,
        .tile => |t| {
            const proto = if (t.prototype) |p| (if (doc.state.model.protoIndex(p) != null) p else pal.prototype) else pal.prototype;
            const size = switch (t.size) {
                .units => |u| u,
                .step => |k| if (k < pal.tile_count) pal.tiles[k] else return,
            };
            _ = app.act(.insertTile, .{ c.parent, c.region, index, proto, size }) catch return;
        },
        .blank => |b| {
            const size = switch (b.size) {
                .units => |u| u,
                .step => |k| if (k < pal.blanks.len) pal.blanks[k] else return,
            };
            const r = doc.state.model.regionsIn(c.parent)[c.region];
            const unit = doc.state.model.proto(pal.prototype).unitIn(r.pitch);
            _ = app.act(.insertBlank, .{ c.parent, c.region, index, size * unit / r.pitch }) catch return;
        },
    }
    setFlowPos(.{ .index = index + 1 });
}

/// A sort as a key of the overlay shows it: text as it is, a tile or a
/// blank by its length.
fn sortLabel(a: std.mem.Allocator, sort: layout.model.Sort) []const u8 {
    const c = doc.track_cursor;
    const pal = if (c) |cc| paletteFor(cc.parent, cc.region) else null;
    // The length it would have here, for its short id.
    const size: ?layout.model.SortSize = switch (sort) {
        .text => null,
        .tile => |t| t.size,
        .blank => |b| b.size,
    };
    const length: ?f64 = if (size) |sz| switch (sz) {
        .units => |u| u,
        .step => |k| if (pal) |p| (if (sort == .tile) (if (k < p.tile_count) p.tiles[k] else null) else (if (k < p.blanks.len) p.blanks[k] else null)) else null,
    } else null;
    const buf = a.alloc(u8, 32) catch return "";
    return sort.shortId(buf, length);
}

/// The active case on a keyboard, over the canvas's foot (the gray
/// overlay back, 2026-11-24): each key labelled as the user's layout has
/// it, its sort below, its upper case's above right. Keys the case leaves
/// alone are faint.
pub fn caseOverlay() void {
    if (doc.track_cursor == null or case_picker) return;
    const ci = active_case orelse return;
    const cs = caseAt(ci) orelse return;
    const a = dvui.currentWindow().arena();
    const kb = layout.keys;
    // Each position's key of the case.
    var at: [kb.count]?layout.model.CaseKey = @splat(null);
    for (cs.keys) |k| if (k.key.on(&keymap.layout)) |p| if (kb.index(p)) |i| {
        at[i] = k;
    };
    const rows = [_]struct { row: kb.Row, from: u8, to: u8, indent: f32 }{
        .{ .row = .E, .from = 0, .to = 12, .indent = 0 },
        .{ .row = .D, .from = 1, .to = 12, .indent = 1.5 },
        .{ .row = .C, .from = 1, .to = 11, .indent = 1.75 },
        .{ .row = .B, .from = 1, .to = 10, .indent = 2.25 },
    };
    const key_w: f32 = 56;
    const key_h: f32 = 54;
    const gap: f32 = 3;
    const w: f32 = 13.5 * (key_w + gap) + 16;
    const h: f32 = 4 * (key_h + gap) + 36;
    const cr = doc.canvas_rect;
    if (cr.w < w * 0.5) return;
    // Clear of the expression line and status bar at the window's foot.
    const foot = @min(cr.y + cr.h, dvui.windowRect().h - 96);
    const rect: dvui.Rect = .{ .x = cr.x + @max(0, (cr.w - w) / 2), .y = @max(cr.y, foot - h - 8), .w = @min(w, cr.w), .h = h };
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .mouse_events = false }, .{
        .rect = rect,
        .background = true,
        .color_fill = .{ .color = dvui.Color.gray.opacity(palette_alpha) },
        .corners = .all(8),
        .padding = .all(6),
    });
    defer fw.deinit();
    const small = ghost_pane.fieldFont().withSize(11);
    const big = ghost_pane.fieldFont().withSize(22);
    dvui.labelNoFmt(@src(), std.fmt.allocPrint(a, "Case: {s}   (Ctrl+Space: another)", .{cs.name}) catch "", .{}, .{ .font = small, .color_text = .{ .color = dvui.Color.white }, .padding = .{ .x = 2, .y = 0, .w = 2, .h = 4 } });
    for (rows, 0..) |r, ri| {
        var hb = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = ri, .margin = .{ .h = gap } });
        defer hb.deinit();
        _ = dvui.spacer(@src(), .{ .min_size_content = .{ .w = r.indent * (key_w + gap), .h = 1 } });
        var col = r.from;
        while (col <= r.to) : (col += 1) {
            const pos: kb.Position = .{ .row = r.row, .col = col };
            const i = kb.index(pos) orelse continue;
            const ck = at[i];
            const used = ck != null and (ck.?.lower != null or ck.?.upper != null);
            var kbx = dvui.overlay(@src(), .{
                .id_extra = col,
                .min_size_content = .{ .w = key_w, .h = key_h },
                .max_size_content = .{ .w = key_w, .h = key_h },
                .margin = .{ .w = gap },
                .background = true,
                .border = .all(1),
                .corners = .all(4),
                .color_fill = .{ .color = if (used) dvui.Color.black.opacity(0.35) else dvui.Color.black.opacity(0.12) },
                .color_border = .{ .color = dvui.Color.white.opacity(if (used) 0.45 else 0.15) },
            });
            defer kbx.deinit();
            // The key as the layout has it, top left; its upper sort top
            // right; its sort below.
            dvui.labelNoFmt(@src(), keymap.layout.typed(pos, false), .{}, .{ .font = small, .color_text = .{ .color = dvui.Color.white.opacity(0.55) }, .padding = .{ .x = 3, .y = 1 } });
            if (ck) |k| if (k.upper) |u| dvui.labelNoFmt(@src(), sortLabel(a, u), .{}, .{ .font = small, .color_text = .{ .color = dvui.Color.white.opacity(0.85) }, .gravity_x = 1.0, .padding = .{ .w = 3, .y = 1 } });
            if (ck) |k| if (k.lower) |l| dvui.labelNoFmt(@src(), sortLabel(a, l), .{}, .{ .font = if (l == .text) big else small, .color_text = .{ .color = dvui.Color.white }, .gravity_x = 0.5, .gravity_y = 1.0, .padding = .{ .h = 3 } });
        }
    }
}

/// By the caret while a case is active: its name; while one is chosen,
/// the cases with their digits.
pub fn caseHint() void {
    if (doc.track_cursor == null) {
        case_picker = false;
        return;
    }
    if (!case_picker and active_case == null) return;
    const S = struct {
        var shown: u64 = 0;
    };
    const key: u64 = (if (case_picker) @as(u64, 1) else 0) | (@as(u64, active_case orelse 0xff) << 1) | (@as(u64, caseCount()) << 10) | (@as(u64, case_query_len) << 30) | (@as(u64, case_hi) << 40) | (@as(u64, std.hash.Wyhash.hash(0, case_query[0..case_query_len]) & 0xfff) << 48);
    if (key != S.shown) dvui.refresh(null, @src(), null);
    S.shown = key;
    const a = dvui.currentWindow().arena();
    const font = ghost_pane.fieldFont();
    var lines: std.ArrayList([]const u8) = .empty;
    var hi_line: ?usize = null;
    if (case_picker) {
        var buf: [case_rows_max]?usize = undefined;
        const rows = caseRows(&buf);
        const q = case_query[0..case_query_len];
        lines.append(a, if (q.len == 0) "Case: type to find, a digit or Enter to take, Space for the one before" else std.fmt.allocPrint(a, "Case: {s}_", .{q}) catch "") catch {};
        for (rows[0..@min(rows.len, 10)], 0..) |r, k| {
            if (k == case_hi) hi_line = lines.items.len;
            lines.append(a, std.fmt.allocPrint(a, "{d}  {s}{s}", .{ k, caseName(r), if (r == active_case) "  (now)" else "" }) catch "") catch {};
        }
        if (rows.len > 10) lines.append(a, std.fmt.allocPrint(a, "   … {d} more: type to find", .{rows.len - 10}) catch "") catch {};
        if (rows.len == 0) lines.append(a, "   no case has that name") catch {};
    } else {
        const c = caseAt(active_case.?) orelse return;
        lines.append(a, std.fmt.allocPrint(a, "Case: {s}", .{c.name}) catch "") catch {};
    }
    const line_h = font.textHeight() + 6;
    var w: f32 = 0;
    for (lines.items) |l| w = @max(w, font.textSize(l).w);
    w += 24;
    const h: f32 = 10 + line_h * @as(f32, @floatFromInt(lines.items.len));
    const cm = app.caret_mark orelse return;
    const ns = dvui.windowNaturalScale();
    const win = dvui.windowRect();
    // Above the caret (a digraph's hint goes below it).
    const y = if (cm.y / ns - h - 8 >= 0) cm.y / ns - h - 8 else (cm.y + cm.h) / ns + 8;
    const at: dvui.Rect.Natural = .{ .x = @min(@max(0, cm.x / ns - 16), @max(0, win.w - w)), .y = y, .w = w, .h = h };
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .stay_above_parent = false, .mouse_events = false }, .{
        .rect = .{ .x = at.x, .y = at.y, .w = at.w, .h = at.h },
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .border = .all(1),
        .corners = .all(6),
        .padding = .all(4),
    });
    defer fw.deinit();
    dvui.raiseSubwindow(fw.data().id);
    for (lines.items, 0..) |l, i| {
        const hl = hi_line != null and hi_line.? == i;
        dvui.labelNoFmt(@src(), l, .{}, .{ .id_extra = i, .font = font, .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 }, .expand = .horizontal, .background = hl, .color_fill = if (hl) .{ .color = dvui.themeGet().color(.highlight, .fill) } else null });
    }
}

/// Deletes between the cursor and `to` (either side of it).
fn deleteFlowTo(c: TrackCursor, to: layout.model.FlowPos) void {
    const here = flowPos(c);
    if (to.index == here.index and to.offset == here.offset) return;
    const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, here, to }) catch return;
    setFlowPos(pos);
}

/// Swaps the characters before and at the cursor, moving on past both (at
/// a line's end, the two before it), as linenoise's Ctrl+T. Only plain
/// characters of text: never a break, a tile or part of an equation.
fn transposeChars(c: TrackCursor) void {
    const stops = flowStops(c.parent, c.region);
    var i = stopAt(stops, c.index, c.offset) orelse return;
    if (i + 1 >= stops.len or stops[i + 1].segment != stops[i].segment or !stops[i + 1].parent.eql(stops[i].parent)) i -|= 1;
    if (i == 0 or i + 1 >= stops.len) return;
    const items = doc.state.model.flowItems(c.parent, c.region);
    for ([_]Stop{ stops[i - 1], stops[i] }) |st| {
        if (st.index >= items.len or items[st.index].what != .run or items[st.index].what.run.equation) return;
    }
    const p0: layout.model.FlowPos = .{ .index = stops[i - 1].index, .offset = stops[i - 1].offset };
    const p1: layout.model.FlowPos = .{ .index = stops[i].index, .offset = stops[i].offset };
    const p2: layout.model.FlowPos = .{ .index = stops[i + 1].index, .offset = stops[i + 1].offset };
    const a = dvui.currentWindow().arena();
    const t0 = doc.state.model.flowText(a, c.parent, c.region, p0, p1) catch return;
    const t1 = doc.state.model.flowText(a, c.parent, c.region, p1, p2) catch return;
    if (t0.len == 0 or t1.len == 0 or std.mem.indexOfScalar(u8, t0, '\n') != null or std.mem.indexOfScalar(u8, t1, '\n') != null) return;
    const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, p0, p2 }) catch return;
    setFlowPos(pos);
    typeIntoFlow(std.mem.concat(a, u8, &.{ t1, t0 }) catch return);
}

/// Types `text` in at the cursor, over the selection if there is one.
pub fn typeIntoFlow(text: []const u8) void {
    _ = deleteFlowSelection();
    const c = doc.track_cursor orelse return;
    const style = typingStyle(c.parent, c.region) orelse return;
    const pos = app.actM(typingKey(), .insertText, .{ c.parent, c.region, flowPos(c), text, style }) catch return;
    setFlowPos(pos);
}

/// What was last copied from text here: as plain text (what went to the
/// clipboard) and, when it lay within one run of text, as markup with its
/// emphasis. Paste puts the markup in while the clipboard still holds that
/// text; Paste plain never does.
var flow_clip: struct { plain: []u8 = &.{}, markup: []u8 = &.{} } = .{};

/// The selection's two ends in flow order.
fn orderedSelection() ?[2]layout.model.FlowPos {
    const sel = flowSelection() orelse return null;
    const swap = sel[1].index < sel[0].index or (sel[1].index == sel[0].index and sel[1].offset < sel[0].offset);
    return if (swap) .{ sel[1], sel[0] } else sel;
}

/// Selects from `from` to `to` (the cursor there).
fn setFlowSelection(from: layout.model.FlowPos, to: layout.model.FlowPos) void {
    if (doc.track_cursor) |*c| {
        c.index = to.index;
        c.offset = to.offset;
    }
    doc.flow_anchor = .{ .index = from.index, .offset = from.offset };
}

/// Copies the selection as plain text (and with `cut`, deletes it); within
/// one run of text, its markup is kept too, for Paste.
fn copyFlowSelection(cut: bool) void {
    const c = doc.track_cursor orelse return;
    const sel = orderedSelection() orelse return;
    const text = doc.state.model.flowText(doc.state.gpa, c.parent, c.region, sel[0], sel[1]) catch return;
    defer doc.state.gpa.free(text);
    dvui.clipboardTextSet(text);
    doc.state.gpa.free(flow_clip.plain);
    doc.state.gpa.free(flow_clip.markup);
    flow_clip = .{};
    flow_clip.plain = doc.state.gpa.dupe(u8, text) catch &.{};
    const items = doc.state.model.flowItems(c.parent, c.region);
    const to_end = sel[1].index == sel[0].index + 1 and sel[1].offset == 0;
    if ((sel[1].index == sel[0].index or to_end) and sel[0].index < items.len and items[sel[0].index].what == .run and !items[sel[0].index].what.run.equation) {
        const content = items[sel[0].index].what.run.content;
        const hi: u32 = if (to_end) @intCast(content.len) else sel[1].offset;
        const m = layout.edit.slice(dvui.currentWindow().arena(), content, sel[0].offset, hi) catch "";
        flow_clip.markup = doc.state.gpa.dupe(u8, m) catch &.{};
    }
    if (cut) {
        _ = deleteFlowSelection();
        typing_seq += 1;
    }
}

/// Puts in what was last copied here, as markup (its emphasis kept), over
/// the selection.
fn pasteMarkup() void {
    _ = deleteFlowSelection();
    const c = doc.track_cursor orelse return;
    const style = typingStyle(c.parent, c.region) orelse return;
    const pos = app.actM(typingKey(), .insertMarkup, .{ c.parent, c.region, flowPos(c), flow_clip.markup, style }) catch return;
    setFlowPos(pos);
}

/// The style text typed into track `region` of `parent` is set in: its
/// own; in a flow's galley (a reading placement, set in the editor's
/// face), the flow's, never the editor's (which is the editor's, not the
/// content's).
pub fn typingStyle(parent: Parent, region: usize) ?layout.model.StyleId {
    const m = &doc.state.model;
    if (m.isReading(parent, region)) if (m.trackFlow(parent, region)) |f| {
        if (m.styleIndex(f.style) != null) return f.style;
        for (f.items.items) |it| if (it.what == .run) if (m.styleIndex(it.what.run.style) != null) return it.what.run.style;
    };
    return m.regionsIn(parent)[region].style orelse (app.labelStyle() catch null);
}

/// Bold or italic on the selection: on, unless all of it has it already,
/// then off. With no selection, for what is typed next at the cursor.
fn toggleEmphasis(which: layout.edit.Emphasis) void {
    const c = doc.track_cursor orelse return;
    const a = dvui.currentWindow().arena();
    const style = typingStyle(c.parent, c.region) orelse return;
    const sel = orderedSelection() orelse [2]layout.model.FlowPos{ flowPos(c), flowPos(c) };
    const all = doc.state.model.emphasisOver(a, c.parent, c.region, sel[0], sel[1], which) catch return;
    const r = app.act(.setEmphasis, .{ c.parent, c.region, sel[0], sel[1], which, !all, style }) catch return;
    if (flowSelection() != null) setFlowSelection(r[0], r[1]) else setFlowPos(r[0]);
}

/// Where the character before the cursor starts: in the run it is in,
/// else at the end of the run before, else the item before.
fn charBeforeCursor(c: TrackCursor) ?layout.model.FlowPos {
    const a = dvui.currentWindow().arena();
    const items = doc.state.model.flowItems(c.parent, c.region);
    if (c.offset > 0 and c.index < items.len and items[c.index].what == .run) {
        const at = layout.edit.charBefore(a, items[c.index].what.run.content, c.offset, items[c.index].what.run.equation) catch null;
        return .{ .index = c.index, .offset = at orelse 0 };
    }
    if (c.index == 0) return null;
    const k = c.index - 1;
    if (items[k].what == .run) {
        const content = items[k].what.run.content;
        if (layout.edit.charBefore(a, content, @intCast(content.len), items[k].what.run.equation) catch null) |at| return .{ .index = k, .offset = at };
    }
    return .{ .index = k };
}

/// Where the character at the cursor ends.
fn charAfterCursor(c: TrackCursor, len: usize) ?layout.model.FlowPos {
    if (c.index >= len) return null;
    const items = doc.state.model.flowItems(c.parent, c.region);
    if (items[c.index].what == .run) {
        const content = items[c.index].what.run.content;
        const end = (layout.edit.charAfter(dvui.currentWindow().arena(), content, c.offset, items[c.index].what.run.equation) catch null) orelse @as(u32, @intCast(content.len));
        return if (end >= content.len) .{ .index = c.index + 1 } else .{ .index = c.index, .offset = end };
    }
    return .{ .index = c.index + 1 };
}

/// Inserts at the cursor, which moves past it: a tile or a blank `size` u
/// long, a hard break, or an empty run of markup, whose text the expression
/// line then takes.
fn insertAtCursor(kind: enum { tile, blank, run, hard_break, paragraph }, size: f64) void {
    // Within a run, for now, what is put in goes after it.
    if (doc.track_cursor) |*tc| if (tc.offset > 0) {
        tc.index += 1;
        tc.offset = 0;
    };
    doc.flow_anchor = null;
    const c = doc.track_cursor orelse return;
    switch (kind) {
        .tile => {
            const pal = paletteFor(c.parent, c.region) orelse return;
            _ = app.act(.insertTile, .{ c.parent, c.region, c.index, pal.prototype, size }) catch return;
        },
        .blank => {
            const pal = paletteFor(c.parent, c.region) orelse return;
            // The palette's blanks are in the prototype's u, as its tiles
            // are; a blank is stored in its track's unit.
            const r = doc.state.model.regionsIn(c.parent)[c.region];
            const unit = doc.state.model.proto(pal.prototype).unitIn(r.pitch);
            _ = app.act(.insertBlank, .{ c.parent, c.region, c.index, size * unit / r.pitch }) catch return;
        },
        .hard_break => {
            // With the track's indent, a blank follows: the cursor goes past
            // it, to where the new paragraph's content starts.
            const n = app.act(.insertBreak, .{ c.parent, c.region, c.index }) catch return;
            doc.track_cursor.?.index += n;
            return;
        },
        .paragraph => {
            // The new paragraph takes the style of the one it splits; at
            // its end, that style's next (FrameMaker's Next ¶ Tag).
            const style = doc.state.model.paragraphStyleAfter(c.parent, c.region, c.index);
            app.act(.insertParagraph, .{ c.parent, c.region, c.index, style }) catch return;
        },
        .run => {
            const style = typingStyle(c.parent, c.region) orelse return;
            app.act(.insertRun, .{ c.parent, c.region, c.index, .{ .style = style, .content = "" } }) catch return;
            eq_edit.focus_expression = true;
        },
    }
    doc.track_cursor.?.index += 1;
}
