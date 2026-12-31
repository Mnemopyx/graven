const std = @import("std");
const dvui = @import("dvui");
const text_cursor = @import("text_cursor.zig");
const in_view = @import("in_view.zig");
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
const writing = @import("writing.zig");
const source = writing.source;
const regions = writing.regions;
const canvas_tracks = @import("canvas/tracks.zig");
const flow_view = @import("flow/root.zig");
const canvas_paint = @import("canvas/paint.zig");

// Ctrl+\ at the flow cursor builds an equation there, or opens the one it is
// at or in, edited on the canvas (below). At or in an equation in the flow,
// Tab goes round its anchor points, the argument slots, for editing it in
// place.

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

/// Tab at or in an equation: the cursor goes to its next anchor point
/// (with `back`, the one before), round from the last to the first.
pub fn tabEquation(back: bool) void {
    const c = writing.flow() orelse return;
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
    writing.put(.{ .parent = c.parent, .region = c.region, .index = eq.item, .offset = to });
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

// What is typed and where the caret goes are the writing tool's
// (`writing.zig`, `lib/tools/writing/expression.zig`); here are the heads'
// keys, Tab's stops, and how it is drawn.

/// What is edited's source, while it is still there (and an equation is
/// still one).
pub fn eqContent(q: writing.Expression) ?[]const u8 {
    return q.source(dvui.currentWindow().arena(), &doc.state.model);
}

/// The object from byte `from` to `to` chosen.
fn choose(from: usize, to: usize) void {
    writing.act(.{ .object = .{ .from = @intCast(from), .to = @intCast(to) } });
}

/// The caret at byte `at`.
fn moveTo(at: u32) void {
    writing.act(.{ .byte = .{ .at = at } });
}

/// The object chosen in `q`, in parse `p`: by its span when its end is
/// known, else the structure whose head starts there.
pub fn pickAt(p: *const source.Parse, q: writing.Expression) ?glyphic.Id {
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

/// The structure whose head starts at byte `at`.
fn headAt(p: *const source.Parse, at: u32) ?glyphic.Id {
    for (p.e.nodes.items, 0..) |n, k| {
        if (!n.live or !n.kind.hasHead()) continue;
        const id: glyphic.Id = @fromBackingInt(@intCast(k));
        if (p.spans.get(id).start == at) return id;
    }
    return null;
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

/// Copies the selection: its source, as typed, when that stands on its own
/// (its braces pair up); else what its characters read as.
fn eqCopy() void {
    const q = writing.expression() orelse return;
    const sel = q.selection() orelse return;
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

/// Equation mode, at the flow cursor.
pub fn enterEquation() void {
    const c = writing.flow() orelse return;
    const how = "type into it; Shift+arrows or a drag select; Up and Down: the numerator, the scripts; Tab: heads and fields; Ctrl+> or a click chooses an object: arrows nudge it, Tab the next, o out, = - [ ] 0 i u b style it, l a large operator's limits, Esc back to typing; Esc leaves. ";
    // In a text run's math (between dollars): that run, its source edited
    // on the canvas as a legend.
    if (inlineMathAt(c)) |at| {
        writing.enterExpression(.{ .target = .{ .run = .{ .parent = c.parent, .region = c.region, .item = at.item } }, .math = false, .offset = at.offset });
        app.tell("Inline math: " ++ how);
        return;
    }
    if (equationAtCursor(c)) |eq| {
        writing.enterExpression(.{ .target = .{ .run = .{ .parent = c.parent, .region = c.region, .item = eq.item } }, .math = true, .offset = eq.offset });
    } else writing.act(.equation);
    if (writing.expression() != null) app.tell("Equation: " ++ how);
}

/// Ctrl+\ on a selected tile: its track's text (the expression line's
/// track) edited on the canvas as a legend, the caret at its end.
pub fn enterTileTrack(id: TileId) void {
    const tr = app.exprTrackOf(id) orelse return;
    const target: writing.Target = .{ .tile_track = .{ .tile = id, .track = tr } };
    const src = target.source(dvui.currentWindow().arena(), &doc.state.model) orelse return;
    writing.enterExpression(.{ .target = target, .math = false, .offset = @intCast(src.len) });
    app.tell("Tile text: type into it ($ starts math); Shift+arrows or a drag select; Up and Down: the numerator, the scripts; Tab: heads and fields; Ctrl+> or a click chooses an object: arrows nudge it, Tab the next, o out, = - [ ] 0 i u b style it, l a large operator's limits, Esc back to typing; Esc leaves. ");
}

/// Leaves the equation: one with nothing in it goes; the flow cursor goes
/// after it (in a text run, after the math the caret was in).
pub fn leaveCanvasEquation() void {
    const q = writing.expression() orelse return;
    const content = eqContent(q);
    writing.leaveExpression();
    doc.state.status = "";
    const src = content orelse return;
    const r = switch (q.target) {
        .run => |r| r,
        // A tile stays selected.
        .tile_track => return,
    };
    var to: writing.FlowPos = .{ .index = r.item + 1 };
    if (!q.math) {
        // A text run: the flow cursor after the math the caret was in.
        const end = if (layout.edit.mathAt(src, q.offset)) |m| m[1] + 1 else q.offset;
        if (end < src.len) to = .{ .index = r.item, .offset = end };
    } else if (!(layout.edit.hasChars(dvui.currentWindow().arena(), src, true) catch true)) {
        // Nothing in it (empty, or only empty structures): it goes.
        to = app.act(.deleteRange, .{ r.parent, r.region, writing.FlowPos{ .index = r.item }, writing.FlowPos{ .index = r.item + 1 } }) catch return;
    }
    const c = writing.flow() orelse return;
    if (c.parent.eql(r.parent) and c.region == r.region) writing.put(.{ .parent = c.parent, .region = c.region, .index = to.index, .offset = to.offset });
}

/// Out of whatever text the caret is in: something else is chosen.
pub fn leaveText() void {
    leaveCanvasEquation();
    writing.leave();
}

/// While typing in an expression on the canvas: the object at the caret
/// chosen (else its first object). Whether one was.
pub fn eqChooseAtCaret() bool {
    const q = writing.expression() orelse return false;
    const src = eqContent(q) orelse return false;
    const a = dvui.currentWindow().arena();
    const p = source.parse(a, src, q.math) orelse return false;
    if (glyphic.entry.objectAt(&p.e, p.spans, q.offset)) |id| {
        const sp = p.spans.get(id);
        choose(sp.start, sp.end);
        return true;
    }
    for ((source.objects(a, &p) catch &.{})) |x| if (!x.field) {
        choose(x.start, x.end);
        return true;
    };
    return false;
}

/// The chosen object's holder (the structure its field belongs to)
/// chosen. Whether it has one.
pub fn eqOut() bool {
    const q = writing.expression() orelse return false;
    const src = eqContent(q) orelse return false;
    const a = dvui.currentWindow().arena();
    const p = source.parse(a, src, q.math) orelse return false;
    const id = pickAt(&p, q) orelse return false;
    const h = p.e.holder(id) orelse return false;
    const sp = p.spans.get(h.structure);
    if (sp.start == glyphic.entry.Span.none.start) return false;
    choose(sp.start, sp.end);
    return true;
}

/// Back to typing: the caret after what was chosen.
pub fn eqRelease() void {
    const q = writing.expression() orelse return;
    const a = dvui.currentWindow().arena();
    const p = if (eqContent(q)) |src| source.parse(a, src, q.math) else null;
    const end: u32 = if (p) |pp| (if (pickAt(&pp, q)) |id| @intCast(pp.spans.get(id).end) else q.offset) else q.offset;
    moveTo(end);
}

/// The chosen object's first part chosen (the first object inside it).
/// Whether it has one.
pub fn eqIn() bool {
    const q = writing.expression() orelse return false;
    const src = eqContent(q) orelse return false;
    const a = dvui.currentWindow().arena();
    const p = source.parse(a, src, q.math) orelse return false;
    const id = pickAt(&p, q) orelse return false;
    const sp = p.spans.get(id);
    for ((source.objects(a, &p) catch &.{})) |x| {
        if (x.field or x.start < sp.start or x.end > sp.end) continue;
        if (x.start == sp.start and x.end == sp.end) continue;
        choose(x.start, x.end);
        return true;
    }
    return false;
}

/// How far an arrow nudges the chosen object, cap heights.
const nudge_step: f32 = 0.02;

/// A head's key: a parameter changed, or a slot opened, hidden or shown.
/// `dx`, `dy`: an arrow's nudge, cap heights.
fn eqHeadKey(ch: u8, dx: f32, dy: f32) void {
    const q = writing.expression() orelse return;
    const head = q.head orelse return;
    const src = eqContent(q) orelse return;
    const a = dvui.currentWindow().arena();
    var p = source.parse(a, src, q.math) orelse return;
    const id = pickAt(&p, q) orelse {
        moveTo(q.offset);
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
        writing.act(.{ .source = .{ .text = next, .then = .{ .byte = o.at + o.caret } } });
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
    // It starts where it did (its call, if any, begins there); its end
    // moved by what the call added or took.
    const grown: i64 = @as(i64, @intCast(next.len)) - @as(i64, @intCast(src.len));
    writing.act(.{ .source = .{ .text = next, .then = .{ .object = .{ head, @intCast(@as(i64, @intCast(sp.end)) + grown) } } } });
}

/// L on a large operator's head: its limits round the three ways, auto
/// (above and below in display style, beside in text), above and below
/// (`\limits`), beside (`\nolimits`), written after its symbol as LaTeX
/// has them. The head stays chosen.
fn eqLimits(a: std.mem.Allocator, src: []const u8, p: *const source.Parse, id: glyphic.Id) void {
    const q = writing.expression() orelse return;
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
    app.tell(switch (next_mode) {
        .auto => "Limits: automatic (above and below in display style, beside in text). ",
        .stacked => "Limits: above and below. ",
        .side => "Limits: beside. ",
    });
    const grown: i64 = @as(i64, @intCast(next.len)) - @as(i64, @intCast(src.len));
    writing.act(.{ .source = .{ .text = next, .then = .{ .object = .{ head, @intCast(@as(i64, @intCast(sp.end)) + grown) } } } });
}

/// A key while editing an equation on the canvas; whether it was one.
/// An action of mode `canvas.equation` (or, on a head,
/// `canvas.equation.head`); whether it was done.
pub fn eqAction(inv: keymap.Invocation) bool {
    const q = writing.expression() orelse return false;
    const src = eqContent(q) orelse {
        writing.leaveExpression();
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
            const p = source.parse(a, src, q.math) orelse return true;
            const all = (source.objects(a, &p) catch &.{});
            if (all.len == 0) return true;
            const cur: source.Object = .{ .start = q.head.?, .end = q.head_end orelse if (pickAt(&p, q)) |id| @intCast(p.spans.get(id).end) else q.head.?, .field = false };
            const at: ?usize = for (all, 0..) |x, k| {
                if (x.start == cur.start and x.end == cur.end and !x.field) break k;
            } else null;
            const to: source.Object = if (back) blk: {
                const k = at orelse all.len;
                break :blk if (k == 0) all[all.len - 1] else all[k - 1];
            } else blk: {
                const k = if (at) |i| i + 1 else 0;
                break :blk if (k >= all.len) all[0] else all[k];
            };
            if (to.field) moveTo(to.start) else choose(to.start, to.end);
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
            var p = source.parse(a, src, q.math) orelse return true;
            var g = glyphic.Engine.init(doc.state.gpa);
            defer g.deinit();
            const r = glyphic.Resolver.init(&g, &p.e, &.{});
            const on: ?glyphic.Id = if (q.head) |h| headAt(&p, h) else null;
            const to = (glyphic.stops.tabStop(a, &r, p.spans, q.offset, on, back) catch null) orelse return true;
            const off: u32 = @intCast(glyphic.stops.offset(p.spans, to) orelse return true);
            if (to == .head) writing.act(.{ .object = .{ .from = off, .to = null } }) else writing.act(.{ .byte = .{ .at = off, .inside = true } });
            return true;
        },
        kact("canvas.equation.select.all") => writing.act(.select_all),
        kact("canvas.equation.copy") => eqCopy(),
        kact("canvas.equation.cut") => {
            eqCopy();
            writing.apart();
            if (q.selection() != null) writing.act(.{ .erase = .{ .by = .char_prev } });
        },
        kact("canvas.equation.paste") => writing.act(.{ .paste = .{ .text = dvui.clipboardText() } }),
        kact("canvas.equation.caret.left") => go(.char_prev, false),
        kact("canvas.equation.caret.right") => go(.char_next, false),
        kact("canvas.equation.caret.up") => goVertical(.line_up),
        kact("canvas.equation.caret.down") => goVertical(.line_down),
        kact("canvas.equation.caret.start") => go(.line_start, false),
        kact("canvas.equation.caret.end") => go(.line_end, false),
        kact("canvas.equation.select.left") => go(.char_prev, true),
        kact("canvas.equation.select.right") => go(.char_next, true),
        kact("canvas.equation.select.start") => go(.line_start, true),
        kact("canvas.equation.select.end") => go(.line_end, true),
        kact("canvas.equation.delete-back") => writing.act(.{ .erase = .{ .by = .char_prev } }),
        kact("canvas.equation.delete-forward") => writing.act(.{ .erase = .{ .by = .char_next } }),
        else => return false,
    }
    return true;
}

fn go(by: layout.caret.Motion, select: bool) void {
    writing.act(.{ .go = .{ .by = by, .select = select } });
}

/// Which part of what is edited placed label `l` of panel `pi` draws: its
/// run's source bytes [`from`, `from + len`) (len 0: all of it), counted
/// from `base` in what is edited (0 for a run of a flow; for a tile's
/// track, past the runs and breaks before it). Null when it draws
/// something else.
const EqPiece = struct { from: u32, len: u32, base: u32 };

pub fn eqPiece(pi: Parent, l: layout.place.PlacedLabel) ?EqPiece {
    const q = writing.expression() orelse return null;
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
    const q = writing.expression() orelse return null;
    const src = eqContent(q) orelse return null;
    const p = source.parse(a, src, q.math) orelse return null;
    const id = pickAt(&p, q) orelse glyphic.entry.objectAt(&p.e, p.spans, q.offset) orelse return null;
    const span = struct {
        pub fn of(pp: *const source.Parse, x: glyphic.Id) ?EqChoice.Span {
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
pub fn eqTargetName(buf: []u8, q: writing.Expression) []const u8 {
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
    var pts: [4]in_view.Px = undefined;
    for (c, &pts) |q, *o| o.* = doc.state.view.at(area, eqPt(lin, at, q));
    in_view.stroke(&pts, .{ .thickness = width, .color = .{ .color = colour }, .closed = true });
}

/// The equation in placed label `l` of panel `pi`, while it is edited:
/// every layout object's box, the slot's baseline, the chosen object
/// strong (its neighbours a little stronger than the rest), then the
/// caret: a bar, or on a head nothing more (its box is the choice).
/// Drawn at worksheet offset `o`.
pub fn drawCanvasEq(area: dvui.Rect.Physical, pi: Parent, l: layout.place.PlacedLabel, o: geom.Point) void {
    const q = writing.expression() orelse return;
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
        const p0 = doc.state.view.at(area, eqPt(l.lin, at, .{ .x = x0, .y = 0 }));
        const p1 = doc.state.view.at(area, eqPt(l.lin, at, .{ .x = x1, .y = 0 }));
        in_view.stroke(&.{ p0, p1 }, .{ .thickness = px, .color = .{ .color = canvas_colours.now.measure_baseline.opacity(0.7) } });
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
        // (Drawn while it is chosen: while typing, the caret's region is.)
        if (q.head != null) for ([_]?layout.render.ObjectBox{ before, after }) |x| if (x) |b| {
            strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected.opacity(0.6), 1.5 * px);
        };
        if (mine) |b| {
            if (q.head != null) {
                strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected, 2 * px);
                // Its own baseline, where it stands.
                const p0 = doc.state.view.at(area, eqPt(l.lin, at, b.baseline[0]));
                const p1 = doc.state.view.at(area, eqPt(l.lin, at, b.baseline[1]));
                in_view.stroke(&.{ p0, p1 }, .{ .thickness = 2 * px, .color = .{ .color = canvas_colours.now.measure_baseline } });
            }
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
    if (q.selection()) |sel| drawEqSelection(area, r, piece, sel, at, l.lin);
    if (q.head != null) return;
    const src = eqContent(q) orelse return;
    const place: regions.Place = .{ .at = q.offset, .inside = q.inside };
    if (!inPiece(piece, place.at)) return;
    const rows = regions.Rows.of(a, src, q.math) catch return;
    const in = rows.at(place);
    // The region it is in, over the rest.
    if (in != 0) for (r.boxes) |b| {
        const row = rows.list[in];
        if (b.kind == .field and b.start + piece.base == row.from and b.end + piece.base == row.to)
            strokeQuad(area, b.corners, at, l.lin, canvas_colours.now.selected, 2 * px);
    };
    const c = caretIn(r, piece, rows, place) orelse return;
    const p0 = doc.state.view.at(area, eqPt(l.lin, at, .{ .x = c.caret.x, .y = c.caret.y0 }));
    const p1 = doc.state.view.at(area, eqPt(l.lin, at, .{ .x = c.caret.x, .y = c.caret.y1 }));
    text_cursor.draw(p0, p1, .{ .stem = text_cursor.onCanvas(c.stem, l.lin) });
}

/// Whether piece `p` draws the caret at source byte `at`.
fn inPiece(p: EqPiece, at: u32) bool {
    if (at < p.base) return false;
    return p.len == 0 or (at - p.base >= p.from and at - p.base <= p.from + p.len);
}

/// Where the caret at `p` stands in render `r` (`piece` of what is edited,
/// its regions `rows`): as high as the text of its region, on its
/// baseline, by what is there: after what ends there, else before what
/// starts there; a word before a structure.
fn caretIn(r: *const layout.render.Render, piece: EqPiece, rows: regions.Rows, p: regions.Place) ?struct { caret: layout.render.Caret, rise: f64, stem: f64 } {
    const in = rows.at(p);
    const row = rows.list[in];
    const local = p.at -| piece.base;
    const faces = app.faceTable();
    const set = r.setIn(faces, local, row.from -| piece.base, row.to -| piece.base);
    const any = r.setIn(faces, local, 0, std.math.maxInt(u32));
    // (An empty field's is as a script's would be.)
    const cap = if (set) |s| s.cap else if (any) |s| 0.7 * s.cap else 1;
    const stem = if (set) |s| s.stem else if (any) |s| 0.7 * s.stem else 0;
    var best: u8 = 0;
    var x: f64 = 0;
    var y: f64 = 0;
    for (r.boxes) |b| {
        const from = b.start + piece.base;
        const to = b.end + piece.base;
        if (p.at < from or p.at > to) continue;
        const bb = boxBounds(b);
        const rank: u8, const bx: f64 = if (b.kind == .field) blk: {
            if (from != to or from != row.from or to != row.to) continue;
            break :blk .{ 6, (bb.x0 + bb.x1) / 2 };
        } else blk: {
            if (rows.holding(.{ from, to }) != in) continue;
            // A leaf's edges are its characters' (inside \mathrm{…}'s braces).
            if (b.kind == .leaf) {
                if (local == b.inner_end) break :blk .{ 5, bb.x1 };
                if (local == b.inner_start) break :blk .{ 3, bb.x0 };
                if (local < b.inner_start or local > b.inner_end) continue;
                break :blk .{ 4, (r.caret(local) orelse continue).x };
            }
            break :blk if (p.at == to) .{ 2, bb.x1 } else if (p.at == from) .{ 1, bb.x0 } else continue;
        };
        if (rank <= best) continue;
        best = rank;
        x = bx;
        y = b.baseline[0].y;
    }
    if (best == 0) {
        const c = r.caret(local) orelse return null;
        return .{ .caret = c, .rise = 0, .stem = stem };
    }
    return .{ .caret = .by(x, y, cap), .rise = y, .stem = stem };
}

/// Where each place in the expression `target` shows on the canvas
/// (`writing.zig` gives the caret's motions this).
pub fn seenPlaces(a: std.mem.Allocator, target: writing.Target, _: []const u8, rows: regions.Rows, places: []const regions.Place, out: []regions.Seen) void {
    _ = a;
    const q = writing.expression() orelse return;
    if (!std.meta.eql(q.target, target)) return;
    for (doc.state.solved, 0..) |placed, k| {
        const pi = doc.state.model.parentAt(k);
        for (placed.labels) |l| {
            const piece = eqPiece(pi, l) orelse continue;
            // Its line by where its baseline is, square to the way it runs.
            const run = eqPt(l.lin, .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 0 });
            const long = @max(1e-12, @sqrt(run.x * run.x + run.y * run.y));
            const u: geom.Point = .{ .x = run.x / long, .y = run.y / long };
            const across = l.origin.y * u.x - l.origin.x * u.y;
            const line = std.hash.Wyhash.hash(k, std.mem.asBytes(&@as(i64, @intFromFloat(@round(across * 1000)))));
            for (places, out) |p, *o| {
                if (o.line != null or !inPiece(piece, p.at)) continue;
                const c = caretIn(l.render, piece, rows, p) orelse continue;
                o.* = .{ .along = l.origin.x * u.x + l.origin.y * u.y + c.caret.x * long, .rise = c.rise, .line = line };
            }
        }
    }
}

/// Up or Down: to the region above or below, or on the line of the
/// expression's own text there; with neither, out of it to the next line
/// of the track.
fn goVertical(by: layout.caret.Motion) void {
    const was = writing.expression() orelse return;
    go(by, false);
    const q = writing.expression() orelse return;
    if (q.offset != was.offset or q.inside != was.inside) return;
    const r = switch (q.target) {
        .run => |r| r,
        .tile_track => return,
    };
    const stops = flow_view.shownStops(r.parent, r.region);
    const i = layout.caret.at(stops, .{ .index = r.item, .offset = q.offset }) orelse return;
    const to = stops[layout.caret.motion(stops, i, by, null)];
    if (to.parent.eql(stops[i].parent) and to.segment == stops[i].segment) return;
    const rev = doc.state.model.revision;
    leaveCanvasEquation();
    // (One left empty has gone, and the caret is where it was.)
    if (doc.state.model.revision != rev) return;
    writing.put(.{ .parent = r.parent, .region = r.region, .index = to.index, .offset = to.offset });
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
    var pts: [4]in_view.Px = undefined;
    for (c, &pts) |q, *o| o.* = doc.state.view.at(area, eqPt(lin, at, q));
    in_view.fillConvex(&pts, .{ .color = .{ .color = colour } });
}

// Pointing (decided 2026-11-20): near a container's outline the
// pointer highlights the container, and a press selects it; inside, away
// from the outline, it highlights the content, and a press goes into it:
// an editable text at the nearest place between its glyphs. Inside an
// expression being edited, the same for its objects: near an object's
// box, the object (chosen); inside it, the caret.
