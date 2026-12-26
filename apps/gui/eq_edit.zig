const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const glyphic = @import("graven_glyphic");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const geom = layout.geom;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const app = @import("main.zig");
const canvas_colours = @import("canvas/colours.zig");
const doc = @import("doc.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const flow_view = @import("flow/root.zig");
const canvas_paint = @import("canvas/paint.zig");

/// Set when a new run wants the expression line to take the keyboard.
pub var focus_expression = false;

/// Where the expression line's cursor goes when it takes the keyboard.
pub var focus_expression_at: ?usize = null;

// Equation mode ---------------------------------------------------------------
//
// Ctrl+\ at the flow cursor builds an equation there: an equation run of
// its own, whose markup the expression line takes while typing goes to it.
// At or in an equation already, it opens that one. Ctrl+\ again (or Enter,
// or Esc) returns typing to the flow, after the equation; one left empty
// goes. At or in an equation in the flow, Tab goes round its anchor
// points, the argument slots, for editing it in place.

/// The equation being built, while it is still one.
pub fn equationEdited() ?@TypeOf(doc.equation_edit.?) {
    const e = doc.equation_edit orelse return null;
    if (!doc.state.model.hasParent(e.parent) or e.region >= doc.state.model.regionsIn(e.parent).len) return null;
    const items = doc.state.model.flowItems(e.parent, e.region);
    if (e.item >= items.len or items[e.item].what != .run or !items[e.item].what.run.equation) return null;
    return e;
}

/// The equation at or around the cursor: the one it is in, else the one
/// just before it, else the one just after it; with the cursor's offset in
/// its markup.
pub fn equationAtCursor(c: flow_view.TrackCursor) ?struct { item: usize, offset: u32 } {
    const items = doc.state.model.flowItems(c.parent, c.region);
    const isEq = struct {
        fn f(its: []const layout.model.Item, i: usize) bool {
            return i < its.len and its[i].what == .run and its[i].what.run.equation;
        }
    }.f;
    if (c.offset > 0 and isEq(items, c.index)) return .{ .item = c.index, .offset = c.offset };
    if (c.offset == 0 and c.index > 0 and isEq(items, c.index - 1)) return .{ .item = c.index - 1, .offset = @intCast(items[c.index - 1].what.run.content.len) };
    if (c.offset == 0 and isEq(items, c.index)) return .{ .item = c.index, .offset = 0 };
    return null;
}

/// Ends equation mode: an empty equation goes; with `to_flow`, the flow
/// cursor goes after it.
pub fn leaveEquation(to_flow: bool) void {
    const e = equationEdited() orelse {
        doc.equation_edit = null;
        return;
    };
    doc.equation_edit = null;
    flow_view.edit.typing_seq += 1;
    doc.state.status = "";
    const content = doc.state.model.flowItems(e.parent, e.region)[e.item].what.run.content;
    // Empty: nothing typed (an equation of empty slots stays).
    if (content.len == 0) {
        const pos = app.act(.deleteRange, .{ e.parent, e.region, layout.model.FlowPos{ .index = e.item }, layout.model.FlowPos{ .index = e.item + 1 } }) catch return;
        if (doc.track_cursor) |*tc| if (tc.parent.eql(e.parent) and tc.region == e.region) {
            tc.index = pos.index;
            tc.offset = pos.offset;
        };
        return;
    }
    if (!to_flow) return;
    if (doc.track_cursor) |*tc| if (tc.parent.eql(e.parent) and tc.region == e.region) {
        tc.index = e.item + 1;
        tc.offset = 0;
    };
    doc.flow_anchor = null;
}

/// Tab at or in an equation: the cursor goes to its next anchor point
/// (with `back`, the one before), round from the last to the first.
pub fn tabEquation(back: bool) void {
    const c = doc.track_cursor orelse return;
    const eq = equationAtCursor(c) orelse return;
    const content = doc.state.model.flowItems(c.parent, c.region)[eq.item].what.run.content;
    const anchors = layout.edit.slots(dvui.currentWindow().arena(), content) catch return;
    if (anchors.len == 0) {
        app.tell("This equation has no slots to go round. ");
        return;
    }
    // From outside it (before or after), Tab starts at its first slot and
    // Shift+Tab at its last.
    const inside = c.index == eq.item and c.offset > 0;
    var to = if (back) anchors[anchors.len - 1] else anchors[0];
    if (inside) {
        if (back) {
            var k = anchors.len;
            while (k > 0) {
                k -= 1;
                if (anchors[k] < c.offset) {
                    to = anchors[k];
                    break;
                }
            }
        } else for (anchors) |x| if (x > c.offset) {
            to = x;
            break;
        };
    }
    doc.track_cursor.?.index = eq.item;
    doc.track_cursor.?.offset = to;
    doc.flow_anchor = null;
    flow_view.edit.typing_seq += 1;
}

// Editing an equation on the canvas -------------------------------------------
//
// Ctrl+\ at or in an equation (or a new one) puts an editing caret into it.
// Typing goes into its source as it is typed (math: ^ is a script), { pairs
// with its }, Left and Right step through the source's characters and
// fields, Backspace and Delete take a character. Tab and Shift+Tab go
// through its stops in field order: each structure's head (its own
// symbol: a fraction's rule, √, Σ, a fence, an accent), then its fields.
// On a head, single keys style it, written into the source in the call
// form (\set(…){…}): = and - scale it by a tenth, the arrow keys nudge it,
// [ and ] turn it 15°, 0 clears what was set; i opens or hides a root's
// index, u and b the upper and lower slots (limits, scripts). Esc, Enter
// or Ctrl+\ leave, the flow cursor after the equation.

pub const CanvasEq = struct {
    /// What is edited: a run of a track's flow (an equation, or a text
    /// run's math between dollars), or a tile's track.
    target: app.ExprTarget,
    /// Its source is all math (an equation); else a legend (text, math
    /// between dollars).
    math: bool,
    /// The caret: a byte offset in the source (a tile track's text: its
    /// runs, a newline for each break).
    offset: u32,
    /// An object chosen (a head reached by Tab, or any object chosen by
    /// a click, ↑ or Tab among objects): its source start (the caret's
    /// offset), and its end when known (a structure and its base can
    /// start at the same byte: d² and d).
    head: ?u32 = null,
    head_end: ?u32 = null,
    /// The selection's other end, while there is one: what lies between
    /// it and the caret is selected (Shift with the caret keys, a drag,
    /// Shift+click).
    anchor: ?u32 = null,
};

pub var canvas_eq_seq: u64 = 0;

/// What is edited's source, while it is still there (and an equation is
/// still one).
pub fn eqContent(q: CanvasEq) ?[]const u8 {
    switch (q.target) {
        .run => |r| {
            if (!doc.state.model.hasParent(r.parent) or r.region >= doc.state.model.regionsIn(r.parent).len) return null;
            const items = doc.state.model.flowItems(r.parent, r.region);
            if (r.item >= items.len or items[r.item].what != .run or items[r.item].what.run.equation != q.math) return null;
            return items[r.item].what.run.content;
        },
        .tile_track => |tt| {
            if (doc.state.model.tileIndex(tt.tile) == null or doc.state.model.tileTrackIndex(tt.tile, tt.track) == null) return null;
            return doc.state.model.tileTrackText(dvui.currentWindow().arena(), tt.tile, tt.track) catch null;
        },
    }
}

const EqParse = struct { e: glyphic.Expr, spans: glyphic.entry.Spans };

fn eqParse(a: std.mem.Allocator, src: []const u8, math: bool) ?EqParse {
    var p: EqParse = .{ .e = glyphic.Expr.init(a) catch return null, .spans = .{} };
    glyphic.latex.parse(&p.e, &p.spans, src, if (math) .math else .legend) catch return null;
    return p;
}

/// Chooses the object whose source is [`start`, `end`).
pub fn eqPick(from: u32, to: u32) void {
    eqMove(from, from);
    doc.canvas_eq.?.head_end = to;
}

/// The object chosen in `q`, in parse `p`: by its span when its end is
/// known, else the structure whose head starts there.
pub fn pickAt(p: *const EqParse, q: CanvasEq) ?glyphic.Id {
    const h = q.head orelse return null;
    if (q.head_end) |end| {
        for (p.e.nodes.items, 0..) |n, k| {
            if (!n.live or n.kind == .row) continue;
            const id: glyphic.Id = @fromBackingInt(@intCast(k));
            if (id == p.e.root) continue;
            const sp = p.spans.get(id);
            if (sp.start == h and sp.end == end) return id;
        }
    }
    return headAt(p, h);
}

/// The objects of parse `p` in source order, what holds others before
/// them (d² before d), and empty fields (places to type): Tab's order
/// among objects.
const EqStop = struct { start: u32, end: u32, field: bool };

fn eqStops(a: std.mem.Allocator, p: *const EqParse) []EqStop {
    var out: std.ArrayList(EqStop) = .empty;
    for (p.e.nodes.items, 0..) |n, k| {
        if (!n.live) continue;
        const id: glyphic.Id = @fromBackingInt(@intCast(k));
        if (id == p.e.root or n.kind == .soft_hyphen) continue;
        const sp = p.spans.get(id);
        if (sp.start == glyphic.entry.Span.none.start) continue;
        if (n.kind == .row) {
            if (n.items.items.len > 0) continue;
            out.append(a, .{ .start = @intCast(sp.start), .end = @intCast(sp.end), .field = true }) catch {};
            continue;
        }
        out.append(a, .{ .start = @intCast(sp.start), .end = @intCast(sp.end), .field = false }) catch {};
    }
    std.mem.sort(EqStop, out.items, {}, struct {
        fn lt(_: void, x: EqStop, y: EqStop) bool {
            if (x.start != y.start) return x.start < y.start;
            return x.end > y.end;
        }
    }.lt);
    return out.items;
}

/// The structure whose head starts at byte `at`.
fn headAt(p: *const EqParse, at: u32) ?glyphic.Id {
    for (p.e.nodes.items, 0..) |n, k| {
        if (!n.live or !n.kind.hasHead()) continue;
        const id: glyphic.Id = @fromBackingInt(@intCast(k));
        if (p.spans.get(id).start == at) return id;
    }
    return null;
}

fn eqStore(q: CanvasEq, text: []const u8) void {
    const key = app.mergeKey(.{ "canvas equation", q.target.key(), canvas_eq_seq });
    const done = switch (q.target) {
        .run => |r| app.actM(key, .setRunContent, .{ r.parent, r.region, r.item, text }),
        .tile_track => |tt| app.setSlotText(key, tt.tile, tt.track, text),
    };
    done catch {
        app.tell("The text could not be changed. ");
    };
}

/// Sets the caret, leaving any head; the inspector follows it.
pub fn eqMove(offset: u32, head: ?u32) void {
    if (doc.canvas_eq == null) return;
    doc.canvas_eq.?.offset = offset;
    doc.canvas_eq.?.head = head;
    doc.canvas_eq.?.head_end = null;
    doc.canvas_eq.?.anchor = null;
    app.expr_inspect = .{ .key = doc.canvas_eq.?.target.key(), .offset = offset };
}

/// Moves the caret to `offset`, extending the selection (its anchor where
/// the caret was, when there was none).
pub fn eqExtend(offset: u32) void {
    const q = doc.canvas_eq orelse return;
    const anchor = q.anchor orelse q.offset;
    eqMove(offset, null);
    if (anchor != offset) doc.canvas_eq.?.anchor = anchor;
}

/// The selection in `q`'s source, [start, end), when there is one.
fn eqSelection(q: CanvasEq) ?[2]u32 {
    const an = q.anchor orelse return null;
    if (q.head != null or an == q.offset) return null;
    return .{ @min(an, q.offset), @max(an, q.offset) };
}

/// `src` without selection `sel`: the objects wholly inside it go with
/// their source (a fraction, its braces and all), and of what is left in
/// it, the characters (a structure partly selected keeps its command and
/// braces, as Backspace leaves them). Allocated from `a`.
fn eqDeleteRange(a: std.mem.Allocator, src: []const u8, sel: [2]u32, math: bool) ?[]u8 {
    var cut: std.ArrayList([2]u32) = .empty;
    if (eqParse(a, src, math)) |p| {
        // Outermost first: eqStops puts what holds others before them.
        for (eqStops(a, &p)) |x| {
            if (x.field or x.start < sel[0] or x.end > sel[1] or x.start == x.end) continue;
            const inside = for (cut.items) |c| {
                if (x.start >= c[0] and x.end <= c[1]) break true;
            } else false;
            if (!inside) cut.append(a, .{ x.start, x.end }) catch return null;
        }
    }
    for (layout.edit.chars(a, src, math) catch return null) |c| {
        if (c.start < sel[0] or c.start >= sel[1]) continue;
        const inside = for (cut.items) |k| {
            if (c.start >= k[0] and c.start < k[1]) break true;
        } else false;
        if (!inside) cut.append(a, .{ c.start, c.end }) catch return null;
    }
    std.mem.sort([2]u32, cut.items, {}, struct {
        fn lt(_: void, x: [2]u32, y: [2]u32) bool {
            return x[0] < y[0];
        }
    }.lt);
    var out: std.ArrayList(u8) = .empty;
    var at: u32 = 0;
    for (cut.items) |c| {
        if (c[0] < at) {
            at = @max(at, c[1]);
            continue;
        }
        out.appendSlice(a, src[at..c[0]]) catch return null;
        at = c[1];
    }
    out.appendSlice(a, src[@min(at, src.len)..]) catch return null;
    return out.items;
}

/// Deletes the selection, the caret where it began. Whether there was one.
fn eqDeleteSelection() bool {
    const q = doc.canvas_eq orelse return false;
    const sel = eqSelection(q) orelse return false;
    const src = eqContent(q) orelse return false;
    const next = eqDeleteRange(dvui.currentWindow().arena(), src, sel, q.math) orelse return false;
    eqStore(q, next);
    eqMove(sel[0], null);
    return true;
}

/// Whether `s`'s braces pair up (none left open or closed too soon).
fn bracesBalanced(s: []const u8) bool {
    var depth: i32 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) switch (s[i]) {
        '\\' => i += 1,
        '{' => depth += 1,
        '}' => {
            depth -= 1;
            if (depth < 0) return false;
        },
        else => {},
    };
    return depth == 0;
}

/// Copies the selection (with `cut`, deletes it too): its source, as
/// typed, when that stands on its own (its braces pair up); else what its
/// characters read as.
fn eqCopy(cut: bool) void {
    const q = doc.canvas_eq orelse return;
    const sel = eqSelection(q) orelse return;
    const src = eqContent(q) orelse return;
    const a = dvui.currentWindow().arena();
    const piece = src[sel[0]..sel[1]];
    if (bracesBalanced(piece)) {
        dvui.clipboardTextSet(piece);
    } else {
        var out: std.ArrayList(u8) = .empty;
        layout.edit.plainText(a, src, sel[0], sel[1], q.math, &out) catch return;
        dvui.clipboardTextSet(out.items);
    }
    if (cut) {
        canvas_eq_seq += 1;
        _ = eqDeleteSelection();
    }
}

/// Every place in `src` the caret can stop, in order: its ends, each
/// character's ends, each field's ends.
fn eqPlaces(a: std.mem.Allocator, src: []const u8, math: bool) []u32 {
    var out: std.ArrayList(u32) = .empty;
    out.append(a, 0) catch {};
    out.append(a, @intCast(src.len)) catch {};
    // In a legend, inside each pair of dollars too.
    if (!math) for (src, 0..) |ch, i| if (ch == '$' and (i == 0 or src[i - 1] != '\\')) {
        out.append(a, @intCast(i)) catch {};
        out.append(a, @intCast(i + 1)) catch {};
    };
    for (layout.edit.chars(a, src, math) catch &.{}) |c| {
        out.append(a, c.start) catch {};
        out.append(a, c.end) catch {};
    }
    if (eqParse(a, src, math)) |p| for (p.e.nodes.items, 0..) |n, k| {
        if (!n.live or n.kind != .row or k == @backingInt(p.e.root)) continue;
        const sp = p.spans.get(@fromBackingInt(@intCast(k)));
        if (sp.start == glyphic.entry.Span.none.start) continue;
        out.append(a, sp.start) catch {};
        out.append(a, sp.end) catch {};
    };
    std.mem.sort(u32, out.items, {}, std.sort.asc(u32));
    return out.items;
}

/// The text run whose math (between dollars) the flow cursor is in, or
/// just after (past its closing $, or at the start of the item after a run
/// ending in math), with the caret's place in that run's source.
fn inlineMathAt(c: flow_view.TrackCursor) ?struct { item: usize, offset: u32 } {
    const items = doc.state.model.flowItems(c.parent, c.region);
    const isText = struct {
        fn f(its: []const layout.model.Item, i: usize) bool {
            return i < its.len and its[i].what == .run and !its[i].what.run.equation;
        }
    }.f;
    var item = c.index;
    var off = c.offset;
    if (off == 0 and c.index > 0 and isText(items, c.index - 1)) {
        item = c.index - 1;
        off = @intCast(items[item].what.run.content.len);
    }
    if (!isText(items, item)) return null;
    const src = items[item].what.run.content;
    if (layout.edit.mathAt(src, off) != null) return .{ .item = item, .offset = off };
    // Just past a closing $: before it, inside.
    if (off > 0 and src[off - 1] == '$') if (layout.edit.mathAt(src, off - 1)) |m| return .{ .item = item, .offset = m[1] };
    return null;
}

pub fn enterEquation() void {
    const c = doc.track_cursor orelse return;
    var item: usize = 0;
    var offset: u32 = 0;
    // In a text run's math (between dollars): that run, its source edited
    // on the canvas as a legend.
    if (inlineMathAt(c)) |at| {
        {
            doc.flow_anchor = null;
            doc.canvas_eq = .{ .target = .{ .run = .{ .parent = c.parent, .region = c.region, .item = at.item } }, .math = false, .offset = at.offset };
            canvas_eq_seq += 1;
            eqMove(at.offset, null);
            app.tell("Inline math: type into it; Shift+arrows or a drag select; Tab: heads and fields; Up or a click chooses an object: arrows nudge it, Tab the next, o out, = - [ ] 0 i u b style it, l a large operator's limits, Esc back to typing; Esc leaves. ");
            return;
        }
    }
    if (equationAtCursor(c)) |eq| {
        item = eq.item;
        offset = eq.offset;
    } else {
        _ = flow_view.deleteFlowSelection();
        const cc = doc.track_cursor orelse return;
        const style = flow_view.typingStyle(cc.parent, cc.region) orelse return;
        item = app.act(.insertEquation, .{ cc.parent, cc.region, flow_view.flowPos(cc), style }) catch return;
    }
    doc.flow_anchor = null;
    doc.canvas_eq = .{ .target = .{ .run = .{ .parent = c.parent, .region = c.region, .item = item } }, .math = true, .offset = offset };
    canvas_eq_seq += 1;
    eqMove(offset, null);
    app.tell("Equation: type into it; Shift+arrows or a drag select; Tab: heads and fields; Up or a click chooses an object: arrows nudge it, Tab the next, o out, = - [ ] 0 i u b style it, l a large operator's limits, Esc back to typing; Esc leaves. ");
}

/// Ctrl+\ on a selected tile: its track's text (the expression line's
/// track) edited on the canvas as a legend, the caret at its end.
pub fn enterTileTrack(id: TileId) void {
    const tr = app.exprTrackOf(id) orelse return;
    const target: app.ExprTarget = .{ .tile_track = .{ .tile = id, .track = tr } };
    doc.canvas_eq = .{ .target = target, .math = false, .offset = 0 };
    const src = eqContent(doc.canvas_eq.?) orelse {
        doc.canvas_eq = null;
        return;
    };
    canvas_eq_seq += 1;
    eqMove(@intCast(src.len), null);
    app.tell("Tile text: type into it ($ starts math); Shift+arrows or a drag select; Tab: heads and fields; Up or a click chooses an object: arrows nudge it, Tab the next, o out, = - [ ] 0 i u b style it, l a large operator's limits, Esc back to typing; Esc leaves. ");
}

/// Leaves the equation: one with nothing in it goes; the flow cursor goes
/// after it (in a text run, after the math the caret was in).
pub fn leaveCanvasEquation() void {
    const q = doc.canvas_eq orelse return;
    const content = eqContent(q);
    doc.canvas_eq = null;
    doc.state.status = "";
    flow_view.edit.typing_seq += 1;
    const src = content orelse return;
    const r = switch (q.target) {
        .run => |r| r,
        // A tile stays selected.
        .tile_track => return,
    };
    if (!q.math) {
        // A text run: the flow cursor after the math the caret was in.
        if (doc.track_cursor) |*tc| if (tc.parent.eql(r.parent) and tc.region == r.region) {
            const end = if (layout.edit.mathAt(src, q.offset)) |m| @min(m[1] + 1, @as(u32, @intCast(src.len))) else q.offset;
            tc.index = r.item;
            tc.offset = end;
            if (end >= src.len) {
                tc.index = r.item + 1;
                tc.offset = 0;
            }
        };
        doc.flow_anchor = null;
        return;
    }
    // Nothing in it (empty, or only empty structures): it goes.
    if (!(layout.edit.hasChars(dvui.currentWindow().arena(), src, true) catch true)) {
        const pos = app.act(.deleteRange, .{ r.parent, r.region, layout.model.FlowPos{ .index = r.item }, layout.model.FlowPos{ .index = r.item + 1 } }) catch return;
        if (doc.track_cursor) |*tc| {
            tc.index = pos.index;
            tc.offset = pos.offset;
        }
        return;
    }
    if (doc.track_cursor) |*tc| if (tc.parent.eql(r.parent) and tc.region == r.region) {
        tc.index = r.item + 1;
        tc.offset = 0;
    };
    doc.flow_anchor = null;
}

/// Text typed into the equation (or, on a head, a head's key).
pub fn eqType(txt: []const u8) void {
    if (doc.canvas_eq) |q0| if (eqSelection(q0) != null) {
        // Over a selection: it goes, the typing in its place (one undo
        // step with it).
        if (!eqDeleteSelection()) return;
    };
    const q = doc.canvas_eq orelse return;
    const src = eqContent(q) orelse {
        doc.canvas_eq = null;
        return;
    };
    const a = dvui.currentWindow().arena();
    const at = @min(q.offset, @as(u32, @intCast(src.len)));
    // } over a } already there, or in a legend's math $ over its closing
    // $: step past it.
    const closes = (std.mem.eql(u8, txt, "}") and at < src.len and src[at] == '}') or
        (!q.math and std.mem.eql(u8, txt, "$") and at < src.len and src[at] == '$' and layout.edit.mathAt(src, at) != null);
    if (closes) {
        eqMove(at + 1, null);
        return;
    }
    // { with its }, and in a legend's text $ with its $: the caret between.
    const pair = std.mem.eql(u8, txt, "{") or (!q.math and std.mem.eql(u8, txt, "$") and layout.edit.mathAt(src, at) == null);
    const insert = if (!pair) txt else if (txt[0] == '{') "{}" else "$$";
    const next = std.mem.concat(a, u8, &.{ src[0..at], insert, src[at..] }) catch return;
    eqStore(q, next);
    eqMove(at + @as(u32, @intCast(if (pair) 1 else txt.len)), null);
}

/// While typing in an expression on the canvas: the object at the caret
/// chosen (else its first object). Whether one was.
pub fn eqChooseAtCaret() bool {
    const q = doc.canvas_eq orelse return false;
    const src = eqContent(q) orelse return false;
    const a = dvui.currentWindow().arena();
    const p = eqParse(a, src, q.math) orelse return false;
    if (glyphic.entry.objectAt(&p.e, p.spans, q.offset)) |id| {
        const sp = p.spans.get(id);
        canvas_eq_seq += 1;
        eqPick(@intCast(sp.start), @intCast(sp.end));
        return true;
    }
    for (eqStops(a, &p)) |x| if (!x.field) {
        canvas_eq_seq += 1;
        eqPick(x.start, x.end);
        return true;
    };
    return false;
}

/// The chosen object's holder (the structure its field belongs to)
/// chosen. Whether it has one.
pub fn eqOut() bool {
    const q = doc.canvas_eq orelse return false;
    const src = eqContent(q) orelse return false;
    const a = dvui.currentWindow().arena();
    const p = eqParse(a, src, q.math) orelse return false;
    const id = pickAt(&p, q) orelse return false;
    const h = p.e.holder(id) orelse return false;
    const sp = p.spans.get(h.structure);
    if (sp.start == glyphic.entry.Span.none.start) return false;
    canvas_eq_seq += 1;
    eqPick(@intCast(sp.start), @intCast(sp.end));
    return true;
}

/// Back to typing: the caret after what was chosen.
pub fn eqRelease() void {
    const q = doc.canvas_eq orelse return;
    const a = dvui.currentWindow().arena();
    const p = if (eqContent(q)) |src| eqParse(a, src, q.math) else null;
    const end: u32 = if (p) |pp| (if (pickAt(&pp, q)) |id| @intCast(pp.spans.get(id).end) else q.offset) else q.offset;
    canvas_eq_seq += 1;
    eqMove(end, null);
}

/// The chosen object's first part chosen (the first object inside it).
/// Whether it has one.
pub fn eqIn() bool {
    const q = doc.canvas_eq orelse return false;
    const src = eqContent(q) orelse return false;
    const a = dvui.currentWindow().arena();
    const p = eqParse(a, src, q.math) orelse return false;
    const id = pickAt(&p, q) orelse return false;
    const sp = p.spans.get(id);
    for (eqStops(a, &p)) |x| {
        if (x.field or x.start < sp.start or x.end > sp.end) continue;
        if (x.start == sp.start and x.end == sp.end) continue;
        canvas_eq_seq += 1;
        eqPick(x.start, x.end);
        return true;
    }
    return false;
}

/// How far an arrow nudges the chosen object, cap heights.
const nudge_step: f32 = 0.02;

/// A head's key: a parameter changed, or a slot opened, hidden or shown.
/// `dx`, `dy`: an arrow's nudge, cap heights.
fn eqHeadKey(ch: u8, dx: f32, dy: f32) void {
    const q = doc.canvas_eq orelse return;
    const head = q.head orelse return;
    const src = eqContent(q) orelse return;
    const a = dvui.currentWindow().arena();
    var p = eqParse(a, src, q.math) orelse return;
    const id = pickAt(&p, q) orelse {
        eqMove(q.offset, null);
        return;
    };
    const n = p.e.node(id);
    const P = glyphic.Param;
    const num = struct {
        fn f(e: *const glyphic.Expr, i: glyphic.Id, prm: P) f32 {
            return if (e.override(i, prm)) |v| v.number else glyphic.param.def(prm).default.number;
        }
        fn round(x: f32) f32 {
            return @round(x * 1000) / 1000;
        }
    };
    // Opening a slot the source does not have yet: written in, the caret
    // in it.
    const open: ?struct { at: u32, text: []const u8, caret: u32 } = switch (ch) {
        'i' => blk: {
            if (n.kind != .radical or p.e.slot(id, .index) != .none) break :blk null;
            // After its \sqrt (a call around it comes first).
            const sp = p.spans.get(id);
            const at = std.mem.indexOfPos(u8, src[0..sp.end], sp.start, "\\sqrt") orelse break :blk null;
            break :blk .{ .at = @as(u32, @intCast(at + "\\sqrt".len)), .text = "[]", .caret = 1 };
        },
        'u', 'b' => blk: {
            const sl: glyphic.expr.Slot = if (ch == 'u') .sup else .sub;
            if (n.kind == .large_op and p.e.slot(id, sl) != .none) break :blk null;
            break :blk .{ .at = p.spans.get(id).end, .text = if (ch == 'u') "^{}" else "_{}", .caret = 2 };
        },
        else => null,
    };
    if (open) |o| {
        const next = std.mem.concat(a, u8, &.{ src[0..o.at], o.text, src[o.at..] }) catch return;
        eqStore(q, next);
        eqMove(o.at + o.caret, null);
        return;
    }
    if (ch == 'l') {
        eqLimits(a, src, &p, id);
        return;
    }
    switch (ch) {
        '=', '+' => p.e.set(id, .scale, glyphic.param.num(num.round(@min(10, num.f(&p.e, id, .scale) * 1.1)))) catch {},
        '-' => p.e.set(id, .scale, glyphic.param.num(num.round(@max(0.1, num.f(&p.e, id, .scale) / 1.1)))) catch {},
        '[' => p.e.set(id, .rotate, glyphic.param.num(std.math.clamp(num.f(&p.e, id, .rotate) - 15, -180, 180))) catch {},
        ']' => p.e.set(id, .rotate, glyphic.param.num(std.math.clamp(num.f(&p.e, id, .rotate) + 15, -180, 180))) catch {},
        '0' => {
            var k = p.e.node(id).overrides.items.len;
            while (k > 0) {
                k -= 1;
                const o = p.e.node(id).overrides.items[k];
                if (!glyphic.entry.implied(&p.e, id, o.param)) p.e.clear(id, o.param);
            }
        },
        'i', 'u', 'b' => {
            // A slot there: hidden (its contents kept), or shown again.
            const sl: glyphic.expr.Slot = if (ch == 'i') .index else if (ch == 'u') .sup else .sub;
            const prm = sl.showParam().?;
            const hidden = if (p.e.override(id, prm)) |v| glyphic.param.as(glyphic.param.SlotShow, v) == .hidden else false;
            if (hidden) p.e.clear(id, prm) else p.e.set(id, prm, glyphic.param.of(glyphic.param.SlotShow.hidden)) catch {};
        },
        0 => {
            // Nudged: further from (or closer to) the object before it,
            // what follows moving along; up or down from its baseline.
            if (dx != 0) p.e.set(id, .space_before, glyphic.param.num(num.round(std.math.clamp(num.f(&p.e, id, .space_before) + dx, -4, 4)))) catch {};
            if (dy != 0) p.e.set(id, .shift_y, glyphic.param.num(num.round(std.math.clamp(num.f(&p.e, id, .shift_y) + dy, -4, 4)))) catch {};
            // Back to nothing set: its own value cleared.
            inline for (.{ glyphic.Param.space_before, glyphic.Param.shift_y }) |prm| if (p.e.override(id, prm)) |v| if (v.number == 0) p.e.clear(id, prm);
        },
        else => return,
    }
    const sp = p.spans.get(id);
    const next = glyphic.entry.rewriteCall(a, src, sp, &p.e, id) catch return;
    eqStore(q, next);
    // It starts where it did (its call, if any, begins there); its end
    // moved by what the call added or took.
    const grown: i64 = @as(i64, @intCast(next.len)) - @as(i64, @intCast(src.len));
    eqPick(head, @intCast(@as(i64, @intCast(sp.end)) + grown));
}

/// L on a large operator's head: its limits round the three ways, auto
/// (above and below in display style, beside in text), above and below
/// (`\limits`), beside (`\nolimits`), written after its symbol as LaTeX
/// has them. The head stays chosen.
fn eqLimits(a: std.mem.Allocator, src: []const u8, p: *const EqParse, id: glyphic.Id) void {
    const q = doc.canvas_eq orelse return;
    const head = q.head orelse return;
    if (p.e.node(id).kind != .large_op) {
        app.tell("Only a large operator (Σ, ∏, ∫ …) has limits to place. ");
        return;
    }
    const sp = p.spans.get(id);
    // Its symbol: past a call wrapped round it, a command or a character.
    var i: usize = sp.start;
    if (std.mem.startsWith(u8, src[i..sp.end], "\\set(")) {
        var quoted = false;
        i += "\\set(".len;
        while (i < sp.end and (quoted or src[i] != ')')) : (i += 1) {
            if (src[i] == '"') quoted = !quoted;
        }
        i += 1;
        if (i < sp.end and src[i] == '{') i += 1;
    }
    if (i >= sp.end) return;
    if (src[i] == '\\') {
        i += 1;
        while (i < sp.end and std.ascii.isAlphabetic(src[i])) i += 1;
    } else i += std.unicode.utf8ByteSequenceLength(src[i]) catch 1;
    const sym_end = i;
    // What it says now, and where that is written.
    var j = sym_end;
    while (j < sp.end and src[j] == ' ') j += 1;
    const word = struct {
        fn at(s: []const u8, k: usize, w: []const u8) bool {
            return std.mem.startsWith(u8, s[k..], w) and (k + w.len >= s.len or !std.ascii.isAlphabetic(s[k + w.len]));
        }
    };
    var now: glyphic.param.Limits = .auto;
    var old_end = sym_end;
    if (word.at(src, j, "\\limits")) {
        now = .stacked;
        old_end = j + "\\limits".len;
    } else if (word.at(src, j, "\\nolimits")) {
        now = .side;
        old_end = j + "\\nolimits".len;
    }
    const next_mode: glyphic.param.Limits = switch (now) {
        .auto => .stacked,
        .stacked => .side,
        .side => .auto,
    };
    const text: []const u8 = switch (next_mode) {
        .auto => "",
        .stacked => "\\limits",
        .side => "\\nolimits",
    };
    const next = std.mem.concat(a, u8, &.{ src[0..sym_end], text, src[old_end..] }) catch return;
    eqStore(q, next);
    doc.state.status = switch (next_mode) {
        .auto => "Limits: automatic (above and below in display style, beside in text). ",
        .stacked => "Limits: above and below. ",
        .side => "Limits: beside. ",
    };
    const grown: i64 = @as(i64, @intCast(next.len)) - @as(i64, @intCast(src.len));
    eqPick(head, @intCast(@as(i64, @intCast(sp.end)) + grown));
}

/// A key while editing an equation on the canvas; whether it was one.
/// An action of mode `canvas.equation` (or, on a head,
/// `canvas.equation.head`); whether it was done.
pub fn eqAction(inv: keymap.Invocation) bool {
    const q = doc.canvas_eq orelse return false;
    const src = eqContent(q) orelse {
        doc.canvas_eq = null;
        return false;
    };
    const a = dvui.currentWindow().arena();
    const back = inv.arg == 1;
    // On a head: its keys, as the character each is.
    const head_chars = [_]struct { name: []const u8, ch: u8 }{
        .{ .name = "scale-up", .ch = '=' },   .{ .name = "scale-down", .ch = '-' },
        .{ .name = "turn-left", .ch = '[' },  .{ .name = "turn-right", .ch = ']' },
        .{ .name = "reset", .ch = '0' },      .{ .name = "slot-index", .ch = 'i' },
        .{ .name = "slot-upper", .ch = 'u' }, .{ .name = "slot-lower", .ch = 'b' },
        .{ .name = "limits", .ch = 'l' },
    };
    inline for (head_chars) |hc| if (inv.action == kact("canvas.equation.head." ++ hc.name)) {
        if (q.head == null) return false;
        eqHeadKey(hc.ch, 0, 0);
        return true;
    };
    switch (inv.action) {
        kact("canvas.equation.leave") => {
            leaveCanvasEquation();
            return true;
        },
        kact("canvas.equation.head.nudge") => {
            if (q.head == null) return false;
            switch (inv.dir()) {
                .left => eqHeadKey(0, -nudge_step, 0),
                .right => eqHeadKey(0, nudge_step, 0),
                .up => eqHeadKey(0, 0, nudge_step),
                .down => eqHeadKey(0, 0, -nudge_step),
            }
            return true;
        },
        kact("canvas.equation.choose") => {
            _ = eqChooseAtCaret();
            return true;
        },
        kact("canvas.equation.head.next") => {
            // The next (or previous) object; an empty field: the caret in it.
            const p = eqParse(a, src, q.math) orelse return true;
            const all = eqStops(a, &p);
            if (all.len == 0) return true;
            const cur: EqStop = .{ .start = q.head.?, .end = q.head_end orelse if (pickAt(&p, q)) |id| @intCast(p.spans.get(id).end) else q.head.?, .field = false };
            const at: ?usize = for (all, 0..) |x, k| {
                if (x.start == cur.start and x.end == cur.end and !x.field) break k;
            } else null;
            const to: EqStop = if (back) blk: {
                const k = at orelse all.len;
                break :blk if (k == 0) all[all.len - 1] else all[k - 1];
            } else blk: {
                const k = if (at) |i| i + 1 else 0;
                break :blk if (k >= all.len) all[0] else all[k];
            };
            canvas_eq_seq += 1;
            if (to.field) eqMove(to.start, null) else eqPick(to.start, to.end);
            return true;
        },
        kact("canvas.equation.head.out") => {
            _ = eqOut();
            return true;
        },
        kact("canvas.equation.head.release") => {
            eqRelease();
            return true;
        },
        kact("canvas.equation.tab") => {
            var p = eqParse(a, src, q.math) orelse return true;
            var g = glyphic.Engine.init(doc.state.gpa);
            defer g.deinit();
            const r = glyphic.Resolver.init(&g, &p.e, &.{});
            const on: ?glyphic.Id = if (q.head) |h| headAt(&p, h) else null;
            const to = (glyphic.stops.tabStop(a, &r, p.spans, q.offset, on, back) catch null) orelse return true;
            const off: u32 = @intCast(glyphic.stops.offset(p.spans, to) orelse return true);
            canvas_eq_seq += 1;
            eqMove(off, if (to == .head) off else null);
            return true;
        },
        kact("canvas.equation.select.all") => {
            canvas_eq_seq += 1;
            eqMove(@intCast(src.len), null);
            if (src.len > 0) doc.canvas_eq.?.anchor = 0;
            return true;
        },
        kact("canvas.equation.copy"), kact("canvas.equation.cut") => {
            eqCopy(inv.action == kact("canvas.equation.cut"));
            return true;
        },
        kact("canvas.equation.paste") => {
            const text = dvui.clipboardText();
            // One line: a break in what is pasted ends it.
            const line = text[0 .. std.mem.indexOfAny(u8, text, "\r\n") orelse text.len];
            canvas_eq_seq += 1;
            if (line.len > 0) eqType(line);
            return true;
        },
        kact("canvas.equation.caret.left"), kact("canvas.equation.caret.right"), kact("canvas.equation.caret.start"), kact("canvas.equation.caret.end"), kact("canvas.equation.select.left"), kact("canvas.equation.select.right"), kact("canvas.equation.select.start"), kact("canvas.equation.select.end") => {
            const places = eqPlaces(a, src, q.math);
            const select = switch (inv.action) {
                kact("canvas.equation.select.left"), kact("canvas.equation.select.right"), kact("canvas.equation.select.start"), kact("canvas.equation.select.end") => true,
                else => false,
            };
            // Left or Right with a selection: the caret to its edge.
            if (!select) if (eqSelection(q)) |sel| switch (inv.action) {
                kact("canvas.equation.caret.left"), kact("canvas.equation.caret.right") => {
                    canvas_eq_seq += 1;
                    eqMove(if (inv.action == kact("canvas.equation.caret.left")) sel[0] else sel[1], null);
                    return true;
                },
                else => {},
            };
            var to = q.offset;
            switch (inv.action) {
                kact("canvas.equation.caret.start"), kact("canvas.equation.select.start") => to = 0,
                kact("canvas.equation.caret.end"), kact("canvas.equation.select.end") => to = @intCast(src.len),
                kact("canvas.equation.caret.left"), kact("canvas.equation.select.left") => {
                    var i = places.len;
                    while (i > 0) : (i -= 1) if (places[i - 1] < q.offset) {
                        to = places[i - 1];
                        break;
                    };
                },
                else => for (places) |x| if (x > q.offset) {
                    to = x;
                    break;
                },
            }
            canvas_eq_seq += 1;
            if (select) eqExtend(to) else eqMove(to, null);
            return true;
        },
        kact("canvas.equation.delete-back"), kact("canvas.equation.delete-forward") => {
            const backspace = inv.action == kact("canvas.equation.delete-back");
            if (q.head != null) {
                eqMove(q.offset, null);
                return true;
            }
            if (eqDeleteSelection()) return true;
            const cs = layout.edit.chars(a, src, q.math) catch return true;
            var hit: ?layout.edit.Char = null;
            if (backspace) {
                for (cs) |c| if (c.end <= q.offset) {
                    hit = c;
                };
            } else for (cs) |c| if (c.start >= q.offset) {
                hit = c;
                break;
            };
            const c = hit orelse return true;
            const next = layout.edit.deleteChars(a, src, c.start, c.start + 1, q.math) catch return true;
            eqStore(q, next);
            eqMove(if (backspace) c.start else q.offset, null);
            return true;
        },
        else => return false,
    }
}

/// Which part of what is edited placed label `l` of panel `pi` draws: its
/// run's source bytes [`from`, `from + len`) (len 0: all of it), counted
/// from `base` in what is edited (0 for a run of a flow; for a tile's
/// track, past the runs and breaks before it). Null when it draws
/// something else.
const EqPiece = struct { from: u32, len: u32, base: u32 };

pub fn eqPiece(pi: Parent, l: layout.place.PlacedLabel) ?EqPiece {
    const q = doc.canvas_eq orelse return null;
    if (app.placedOf(pi) == null) return null;
    return switch (q.target) {
        .run => |t| blk: {
            const run = l.run orelse return null;
            if (!run.parent.eql(t.parent) or run.region != t.region or run.item != t.item) return null;
            break :blk .{ .from = run.from, .len = run.len, .base = 0 };
        },
        .tile_track => |tt| blk: {
            const tr = l.tile_run orelse return null;
            if (l.tile == null or l.tile.? != tt.tile) return null;
            const k = doc.state.model.tileTrackIndex(tt.tile, tt.track) orelse return null;
            if (l.slot != k) return null;
            const f = doc.state.model.tileFlow(tt.tile, tt.track) orelse return null;
            var base: u32 = 0;
            for (f.items.items[0..@min(tr.item, f.items.items.len)]) |it| base += switch (it.what) {
                .run => |r| @intCast(r.content.len),
                .hard_break, .paragraph => 1,
                .tile, .table => 0,
            };
            break :blk .{ .from = tr.from, .len = tr.len, .base = base };
        },
    };
}

/// The object chosen while an expression is edited on the canvas (the
/// head's structure, else the object at the caret), with its neighbours
/// in its row: source spans in what is edited, and its own nudges.
const EqChoice = struct {
    const Span = struct { start: u32, end: u32 };
    object: Span,
    prev: ?Span,
    next: ?Span,
    kind: glyphic.Kind,
    text: []const u8,
    /// Its own space_before and shift_y, cap heights.
    space_before: f32,
    shift_y: f32,
};

pub fn eqChoice(a: std.mem.Allocator) ?EqChoice {
    const q = doc.canvas_eq orelse return null;
    const src = eqContent(q) orelse return null;
    const p = eqParse(a, src, q.math) orelse return null;
    const id = pickAt(&p, q) orelse glyphic.entry.objectAt(&p.e, p.spans, q.offset) orelse return null;
    const span = struct {
        pub fn of(pp: *const EqParse, x: glyphic.Id) ?EqChoice.Span {
            const sp = pp.spans.get(x);
            if (sp.start == glyphic.entry.Span.none.start) return null;
            return .{ .start = @intCast(sp.start), .end = @intCast(sp.end) };
        }
    };
    const n = p.e.node(id);
    var prev: ?EqChoice.Span = null;
    var next: ?EqChoice.Span = null;
    if (n.parent != .none) {
        const items = p.e.node(n.parent).items.items;
        if (std.mem.indexOfScalar(glyphic.Id, items, id)) |k| {
            if (k > 0) prev = span.of(&p, items[k - 1]);
            if (k + 1 < items.len) next = span.of(&p, items[k + 1]);
        }
    }
    const num = struct {
        fn f(e: *const glyphic.Expr, i: glyphic.Id, prm: glyphic.Param) f32 {
            return if (e.override(i, prm)) |v| v.number else 0;
        }
    };
    return .{
        .object = span.of(&p, id) orelse return null,
        .prev = prev,
        .next = next,
        .kind = n.kind,
        .text = n.text,
        .space_before = num.f(&p.e, id, .space_before),
        .shift_y = num.f(&p.e, id, .shift_y),
    };
}

/// The box in render `r` drawing source span `sp` of what is edited (a
/// piece at `base`): a leaf's or a structure's, not a field's.
fn eqBoxOf(r: *const layout.render.Render, sp: ?EqChoice.Span, base: u32) ?layout.render.ObjectBox {
    const s = sp orelse return null;
    if (s.start < base) return null;
    for (r.boxes) |b| if (b.kind != .field and b.start == s.start - base and b.end == s.end - base) return b;
    return null;
}

/// What an expression edited on the canvas is, for the properties: a
/// tile's slot ("K12, slot top") or a run of a flow ("equation 3 in Row1").
pub fn eqTargetName(buf: []u8, q: CanvasEq) []const u8 {
    return switch (q.target) {
        .tile_track => |tt| blk: {
            const t = doc.state.model.tileConst(tt.tile);
            const slot = for (doc.state.model.prototypeOf(tt.tile).tracks.items) |tr| {
                if (tr.id == tt.track) break tr.name;
            } else "?";
            break :blk std.fmt.bufPrint(buf, "{s}, slot {s}", .{ if (t.designator.len > 0) t.designator else "a tile", slot }) catch "a tile's slot";
        },
        .run => |r| std.fmt.bufPrint(buf, "{s} {d} in {s}", .{ if (q.math) "equation" else "text run", r.item + 1, doc.state.model.nameOf(doc.state.model.regionsIn(r.parent)[r.region]) }) catch "a run",
    };
}

/// What the chosen object measures, as last drawn: its gaps to its
/// neighbours along the baseline and its baseline's height above the
/// slot's, mm; its cap height, for the nudges in cap heights.
const EqMeasure = struct { of: struct { offset: u32, head: ?u32, head_end: ?u32 }, gap_before: ?f64, gap_after: ?f64, raised: f64, cap: f64, width: f64, height: f64, depth: f64 };

pub var eq_measure: ?EqMeasure = null;

pub fn boxBounds(b: layout.render.ObjectBox) geom.Box {
    var out: geom.Box = .empty;
    for (b.corners) |c| out = out.addPoint(c);
    return out;
}

/// A point `q` of a label's render (its own frame, mm) on the worksheet:
/// from `at` (its origin there), turned by `lin` with its text (a turned
/// tile's, a turned track's).
fn eqPt(lin: geom.Affine, at: geom.Point, q: geom.Point) geom.Point {
    const m = lin.apply(q);
    return .{ .x = at.x + m.x, .y = at.y + m.y };
}

/// Worksheet point `p` in label `l`'s own frame (its render's), where `o`
/// is its parent's origin: back through the turn its text was set with.
pub fn eqLocal(l: layout.place.PlacedLabel, o: geom.Point, p: geom.Point) geom.Point {
    const d: geom.Point = .{ .x = p.x - l.origin.x - o.x, .y = p.y - l.origin.y - o.y };
    const inv = l.lin.inverse() orelse return d;
    return inv.apply(d);
}

pub fn strokeQuad(area: dvui.Rect.Physical, c: [4]geom.Point, at: geom.Point, lin: geom.Affine, colour: dvui.Color, width: f32) void {
    var pts: [4]dvui.Point.Physical = undefined;
    for (c, &pts) |q, *o| o.* = doc.state.view.toPx(area, eqPt(lin, at, q));
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = width, .color = .{ .color = colour }, .closed = true });
}

/// The equation in placed label `l` of panel `pi`, while it is edited:
/// every layout object's box, the slot's baseline, the chosen object
/// strong (its neighbours a little stronger than the rest), then the
/// caret: a bar, or on a head nothing more (its box is the choice).
/// Drawn at worksheet offset `o`.
pub fn drawCanvasEq(area: dvui.Rect.Physical, pi: Parent, l: layout.place.PlacedLabel, o: geom.Point) void {
    const q = doc.canvas_eq orelse return;
    const piece = eqPiece(pi, l) orelse return;
    const px = dvui.windowNaturalScale();
    const at: geom.Point = .{ .x = l.origin.x + o.x, .y = l.origin.y + o.y };
    const a = dvui.currentWindow().arena();
    const r = l.render;

    // The slot's baseline, across what this piece draws.
    if (r.boxes.len > 0) {
        var x0: f64 = r.design.x0;
        var x1: f64 = r.design.x1;
        for (r.boxes) |b| {
            x0 = @min(x0, b.baseline[0].x);
            x1 = @max(x1, b.baseline[1].x);
        }
        const p0 = doc.state.view.toPx(area, eqPt(l.lin, at, .{ .x = x0, .y = 0 }));
        const p1 = doc.state.view.toPx(area, eqPt(l.lin, at, .{ .x = x1, .y = 0 }));
        dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = px, .color = .{ .color = canvas_colours.now.measure_baseline.opacity(0.7) } });
    }
    // Every object's box: fields faintest, then leaves and structures.
    for (r.boxes) |b| {
        const alpha: f32 = if (b.kind == .field) 0.18 else 0.35;
        strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected.opacity(alpha), px);
    }
    const choice = eqChoice(a);
    if (choice) |c| {
        const mine = eqBoxOf(r, c.object, piece.base);
        const before = eqBoxOf(r, c.prev, piece.base);
        const after = eqBoxOf(r, c.next, piece.base);
        if (before) |b| strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected.opacity(0.6), 1.5 * px);
        if (after) |b| strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected.opacity(0.6), 1.5 * px);
        if (mine) |b| {
            strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected, 2 * px);
            // Its own baseline, where it stands.
            const p0 = doc.state.view.toPx(area, eqPt(l.lin, at, b.baseline[0]));
            const p1 = doc.state.view.toPx(area, eqPt(l.lin, at, b.baseline[1]));
            dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = 2 * px, .color = .{ .color = canvas_colours.now.measure_baseline } });
            const bb = boxBounds(b);
            const cap: f64 = if (b.element < r.elements.len) r.elements[b.element].cap_height else 1;
            const m: EqMeasure = .{
                .of = .{ .offset = q.offset, .head = q.head, .head_end = q.head_end },
                .gap_before = if (before) |p| bb.x0 - boxBounds(p).x1 else null,
                .gap_after = if (after) |n| boxBounds(n).x0 - bb.x1 else null,
                .raised = b.baseline[0].y,
                .cap = cap,
                .width = b.baseline[1].x - b.baseline[0].x,
                .height = bb.y1 - b.baseline[0].y,
                .depth = b.baseline[0].y - bb.y0,
            };
            const changed = if (eq_measure) |was| !std.meta.eql(was, m) else true;
            eq_measure = m;
            if (changed) redraw.ask();
        }
    }
    if (eqSelection(q)) |sel| drawEqSelection(area, r, piece, sel, at, l.lin);
    if (q.head != null) return;
    if (q.offset < piece.base) return;
    const local = q.offset - piece.base;
    if (piece.len > 0 and (local < piece.from or local > piece.from + piece.len)) return;
    const c = canvas_tracks.caretAt(r, local) orelse return;
    const p0 = doc.state.view.toPx(area, eqPt(l.lin, at, .{ .x = c.x, .y = c.y0 }));
    const p1 = doc.state.view.toPx(area, eqPt(l.lin, at, .{ .x = c.x, .y = c.y1 }));
    app.markCaret(p0, p1);
    canvas_tracks.speckleCaret(p0, p1);
}

/// The selection in an expression edited on the canvas, over what piece
/// `piece` (render `r`, drawn at `at`) draws: each object wholly inside it
/// (the outermost), and a leaf partly inside it (some of a word's
/// letters) from caret to caret.
fn drawEqSelection(area: dvui.Rect.Physical, r: *const layout.render.Render, piece: EqPiece, sel: [2]u32, at: geom.Point, lin: geom.Affine) void {
    if (sel[1] <= piece.base) return;
    const lo = if (sel[0] > piece.base) sel[0] - piece.base else 0;
    const hi = sel[1] - piece.base;
    const tint = canvas_colours.now.selected.opacity(0.28);
    const a = dvui.currentWindow().arena();
    var whole: std.ArrayList([2]u32) = .empty;
    // Outermost objects first, so their parts are not drawn twice.
    var order: std.ArrayList(usize) = .empty;
    for (r.boxes, 0..) |b, k| if (b.kind != .field) order.append(a, k) catch return;
    std.mem.sort(usize, order.items, r, struct {
        fn lt(rr: *const layout.render.Render, x: usize, y: usize) bool {
            return rr.boxes[x].nest < rr.boxes[y].nest;
        }
    }.lt);
    for (order.items) |k| {
        const b = r.boxes[k];
        const inside = for (whole.items) |w| {
            if (b.start >= w[0] and b.end <= w[1]) break true;
        } else false;
        if (inside) continue;
        if (b.start >= lo and b.end <= hi and b.start < b.end) {
            whole.append(a, .{ b.start, b.end }) catch return;
            fillQuad(area, b.corners, at, lin, tint);
            continue;
        }
        // A leaf partly selected: between the carets at the selection's
        // ends within its characters.
        if (b.kind != .leaf or b.inner_end <= lo or b.inner_start >= hi) continue;
        const c0 = canvas_tracks.caretAt(r, @max(lo, b.inner_start)) orelse continue;
        const c1 = canvas_tracks.caretAt(r, @min(hi, b.inner_end)) orelse continue;
        const bb = boxBounds(b);
        const x0 = @min(c0.x, c1.x);
        const x1 = @max(c0.x, c1.x);
        if (x1 <= x0) continue;
        fillQuad(area, .{ .{ .x = x0, .y = bb.y0 }, .{ .x = x1, .y = bb.y0 }, .{ .x = x1, .y = bb.y1 }, .{ .x = x0, .y = bb.y1 } }, at, lin, tint);
    }
}

fn fillQuad(area: dvui.Rect.Physical, c: [4]geom.Point, at: geom.Point, lin: geom.Affine, colour: dvui.Color) void {
    var pts: [4]dvui.Point.Physical = undefined;
    for (c, &pts) |q, *o| o.* = doc.state.view.toPx(area, eqPt(lin, at, q));
    dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
}

// Pointing (decided 2026-11-20): near a container's outline the
// pointer highlights the container, and a press selects it; inside, away
// from the outline, it highlights the content, and a press goes into it:
// an editable text at the nearest place between its glyphs. Inside an
// expression being edited, the same for its objects: near an object's
// box, the object (chosen); inside it, the caret.
