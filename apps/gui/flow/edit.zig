const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const ghost_pane = @import("../ghost.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const sheet_view = @import("../sheet/root.zig");
const geom = layout.geom;
const Parent = layout.model.Parent;
const eq_edit = @import("../eq_edit.zig");
const app = @import("../main.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const caret = @import("caret.zig");
const cases = @import("cases.zig");

/// Acts on a key for the flow cursor; whether it was one.
/// An action of mode `canvas.flow`, at the flow cursor; whether it was
/// done.
pub fn flowAction(inv: keymap.Invocation) bool {
    const c = doc.track_cursor orelse return false;
    // Movement as in a text field (the toolkit's bindings), Shift
    // selecting.
    if (caret.flowMoveAction(inv.action)) {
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
        kact("text.edit.paste-placed") => pastePlaced(c),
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
        kact("text.style.underline"), kact("text.style.strike"), kact("text.style.superscript"), kact("text.style.subscript") => {
            const which: layout.model.Model.Mark = if (inv.action == kact("text.style.underline")) .underline else if (inv.action == kact("text.style.strike")) .strike else if (inv.action == kact("text.style.superscript")) .sup else .sub;
            toggleMark(which);
            typing_seq += 1;
        },
        kact("text.insert-table") => @import("table.zig").insertTable(),
        kact("text.table.add-row") => @import("table.zig").reshape(true, false),
        kact("text.table.add-column") => @import("table.zig").reshape(true, true),
        kact("text.table.remove-row") => @import("table.zig").reshape(false, false),
        kact("text.table.remove-column") => @import("table.zig").reshape(false, true),
        kact("text.paragraph.heading-1"), kact("text.paragraph.heading-2"), kact("text.paragraph.heading-3"), kact("text.paragraph.body") => {
            const kind: layout.model.ParaKind = if (inv.action == kact("text.paragraph.heading-1")) .heading_1 else if (inv.action == kact("text.paragraph.heading-2")) .heading_2 else if (inv.action == kact("text.paragraph.heading-3")) .heading_3 else .body;
            setParaKind(kind, inv.action != kact("text.paragraph.body"));
            typing_seq += 1;
        },
        kact("text.select.all") => {
            const stops = caret.flowStops(c.parent, c.region);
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
            const pos = app.act(.breakAt, .{ cc.parent, cc.region, flowPos(cc), !(line or region.style.obj() == null) }) catch return true;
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
            var to = caret.motionStop(c, .line_end) orelse return true;
            if (to.index == c.index and to.offset == c.offset) to = caret.motionStop(c, .char_next) orelse return true;
            deleteFlowTo(c, .{ .index = to.index, .offset = to.offset });
        },
        kact("text.delete.line") => {
            if (deleteFlowSelection()) return true;
            const from = caret.motionStop(c, .line_start) orelse return true;
            const to = caret.motionStop(c, .line_end) orelse return true;
            const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, layout.model.FlowPos{ .index = from.index, .offset = from.offset }, layout.model.FlowPos{ .index = to.index, .offset = to.offset } }) catch return true;
            setFlowPos(pos);
        },
        kact("text.edit.transpose") => transposeChars(c),
        kact("canvas.flow.choose-case") => {
            cases.case_picker = true;
            cases.case_query_len = 0;
            cases.case_hi = 0;
        },
        // A digit: the row it numbers; Enter: the highlighted row.
        kact("canvas.flow.case-picker.pick"), kact("canvas.flow.case-picker.take") => {
            // A digit is bound by its key's place: the text it types is not
            // typed.
            if (inv.action == kact("canvas.flow.case-picker.pick")) swallow_text = true;
            var buf: [cases.case_rows_max]?usize = undefined;
            const rows = cases.caseRows(&buf);
            const n: usize = if (inv.action == kact("canvas.flow.case-picker.take")) cases.case_hi else @intCast(inv.arg);
            if (n >= @min(rows.len, 10)) return true;
            cases.case_picker = false;
            cases.chooseCase(rows[n]);
        },
        kact("canvas.flow.case-picker.move") => {
            var buf: [cases.case_rows_max]?usize = undefined;
            const rows = cases.caseRows(&buf);
            if (rows.len == 0) return true;
            cases.case_hi = if (inv.arg < 0) cases.case_hi -| 1 else @min(cases.case_hi + 1, @min(rows.len, 10) - 1);
        },
        kact("canvas.flow.case-picker.back") => if (cases.case_query_len > 0) {
            cases.case_query_len -= 1;
            cases.case_hi = 0;
        },
        // Space: the case before, unless a name is being typed (then a
        // space in it); Ctrl+Space (arg 0) always.
        kact("canvas.flow.case-picker.previous") => {
            if (inv.arg == 1 and cases.case_query_len > 0) {
                cases.caseQueryAdd(" ");
                return true;
            }
            cases.case_picker = false;
            cases.chooseCase(cases.prev_case);
        },
        kact("canvas.flow.case-picker.cancel") => cases.case_picker = false,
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
            const tm = caret.textMotion(inv.action) orelse return false;
            if (tm.op != .delete) return false;
            if (deleteFlowSelection()) return true;
            const to = caret.motionStop(c, tm.move) orelse return true;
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

pub fn flowPos(c: caret.TrackCursor) layout.model.FlowPos {
    return .{ .index = c.index, .offset = c.offset };
}

pub fn setFlowPos(p: layout.model.FlowPos) void {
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

/// Whether the next typed text is dropped: a key bound by its place
/// (`@E01`) acted, and its text event follows.
pub var swallow_text = false;

/// Deletes between the cursor and `to` (either side of it).
fn deleteFlowTo(c: caret.TrackCursor, to: layout.model.FlowPos) void {
    const here = flowPos(c);
    if (to.index == here.index and to.offset == here.offset) return;
    const pos = app.actM(typingKey(), .deleteRange, .{ c.parent, c.region, here, to }) catch return;
    setFlowPos(pos);
}

/// Swaps the characters before and at the cursor, moving on past both (at
/// a line's end, the two before it), as linenoise's Ctrl+T. Only plain
/// characters of text: never a break, a tile or part of an equation.
fn transposeChars(c: caret.TrackCursor) void {
    const stops = caret.flowStops(c.parent, c.region);
    var i = caret.stopAt(stops, c.index, c.offset) orelse return;
    if (i + 1 >= stops.len or stops[i + 1].segment != stops[i].segment or !stops[i + 1].parent.eql(stops[i].parent)) i -|= 1;
    if (i == 0 or i + 1 >= stops.len) return;
    const items = doc.state.model.flowItems(c.parent, c.region);
    for ([_]caret.Stop{ stops[i - 1], stops[i] }) |st| {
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
var flow_clip: struct {
    plain: []u8 = &.{},
    markup: []u8 = &.{},
    /// The flow it came from and the items its ends lie in: what Paste as
    /// placed paragraphs places (`Model.placeFlowRange`).
    flow: layout.model.ObjectId = .none,
    lo: usize = 0,
    hi: usize = 0,
} = .{};

/// The selection's two ends in flow order.
pub fn orderedSelection() ?[2]layout.model.FlowPos {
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
    if (doc.state.model.trackFlow(c.parent, c.region)) |f| {
        flow_clip.flow = f.id;
        flow_clip.lo = sel[0].index;
        // An end just past an item (offset 0) lies in the one before.
        flow_clip.hi = if (sel[1].offset == 0 and sel[1].index > sel[0].index) sel[1].index - 1 else sel[1].index;
    }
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
        if (m.styleIndex(refId(f.style)) != null) return refId(f.style);
        for (f.items.items) |it| if (it.what == .run) if (m.styleIndex(refId(it.what.run.style)) != null) return refId(it.what.run.style);
    };
    const rs = m.regionsIn(parent)[region].style;
    return if (rs.obj() != null) refId(rs) else (app.labelStyle() catch null);
}

/// The paragraph at the flow cursor made of kind `kind` (a heading made
/// body text again when it is one already and `toggle`). A flow style
/// that assigns the level no style is given heading styles first, in the
/// same step, so the heading shows as one on its tracks.
pub fn setParaKind(kind: layout.model.ParaKind, toggle: bool) void {
    const c = doc.track_cursor orelse return;
    const m = &doc.state.model;
    const now = m.paraKindAt(c.parent, c.region, c.index);
    const to: layout.model.ParaKind = if (toggle and now == kind) .body else kind;
    if (to == now) return;
    const f = m.trackFlow(c.parent, c.region) orelse return;
    const needs = to != .body and (if (m.styleTemplate(refId(f.template))) |t| t.heading(to) == .none else true);
    if (!needs) {
        _ = app.act(.setParaKindAt, .{ c.parent, c.region, c.index, to }) catch return;
        return;
    }
    headingStyled(c.parent, c.region, to) catch {
        app.tell("The heading's style was not made. ");
    };
}

/// The paragraph at the flow cursor made of heading kind `kind`, its
/// flow style given heading styles first; a flow with no style template
/// is given one holding its own styles, so its body text looks the same.
fn headingStyled(parent: Parent, region: usize, kind: layout.model.ParaKind) !void {
    const m = &doc.state.model;
    const c = doc.track_cursor orelse return;
    doc.hist.beginStep();
    const f = m.trackFlow(parent, region) orelse return;
    var template = refId(f.template);
    if (m.styleTemplate(template) == null) {
        // Its body text's style: the flow's, else what its runs are set in.
        const first_run: ?layout.model.StyleId = for (f.items.items) |it| {
            if (it.what == .run and it.what.run.style.obj() != null and m.styleIndex(refId(it.what.run.style)) != null) break refId(it.what.run.style);
        } else null;
        const text = if (f.style.obj() != null and m.styleIndex(refId(f.style)) != null) refId(f.style) else first_run orelse typingStyle(parent, region) orelse return error.NoSuchStyle;
        var nb: [32]u8 = undefined;
        const tname = m.freshName(&nb, .flows, "Template");
        const fid = f.id;
        const para = f.paragraph_default;
        const lead = f.leading;
        template = try doc.hist.join(m, .addStyleTemplate, .{ tname, text, refId(para), lead });
        try doc.hist.join(m, .setFlowTemplate, .{ fid, template });
    }
    try doc.hist.join(m, .addHeadingStyles, .{template});
    try doc.hist.join(m, .setParaKindAt, .{ c.parent, c.region, c.index, kind });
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

/// Mark `which` toggled over the selection (or for what is typed next) in
/// a Native flow; elsewhere a word on how that entry style says it.
fn toggleMark(which: layout.model.Model.Mark) void {
    const c = doc.track_cursor orelse return;
    if (doc.state.model.markupOf(c.parent, c.region) != .native) {
        app.tell(switch (doc.state.model.markupOf(c.parent, c.region)) {
            .latex => "In a LaTeX-style flow, write \\underline{…}, \\sout{…}, \\textsuperscript{…} or \\textsubscript{…}. ",
            .none => "A flow with no entry style takes no marks. ",
            else => "Underline, strike and scripts are marks of Native flows; this entry style has none. ",
        });
        return;
    }
    const style = typingStyle(c.parent, c.region) orelse return;
    const sel = orderedSelection() orelse [2]layout.model.FlowPos{ flowPos(c), flowPos(c) };
    const all = doc.state.model.markOver(c.parent, c.region, sel[0], sel[1], which);
    const r = app.act(.setMark, .{ c.parent, c.region, sel[0], sel[1], which, !all, style }) catch return;
    if (flowSelection() != null) setFlowSelection(r[0], r[1]) else setFlowPos(r[0]);
}

/// Where the character before the cursor starts: in the run it is in,
/// else at the end of the run before, else the item before.
fn charBeforeCursor(c: caret.TrackCursor) ?layout.model.FlowPos {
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
fn charAfterCursor(c: caret.TrackCursor, len: usize) ?layout.model.FlowPos {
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
            const pal = cases.paletteFor(c.parent, c.region) orelse return;
            _ = app.act(.insertTile, .{ c.parent, c.region, c.index, pal.prototype, size }) catch return;
        },
        .blank => {
            const pal = cases.paletteFor(c.parent, c.region) orelse return;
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

/// The text-mark keys of the flow's ribbon (bold … subscript): whether
/// one applies to the flow being edited (bold and italic to any entry
/// style but None; underline, strike and scripts to Native flows, whose
/// styling is by tools, not escapes), and whether the selection (or what
/// is typed next) has it.
pub const TextMark = enum { bold, italic, underline, strike, superscript, subscript };

pub fn textMarkState(which: TextMark) struct { applies: bool, on: bool } {
    const c = doc.track_cursor orelse return .{ .applies = false, .on = false };
    const markup = doc.state.model.markupOf(c.parent, c.region);
    const sel = orderedSelection() orelse [2]layout.model.FlowPos{ flowPos(c), flowPos(c) };
    switch (which) {
        .bold, .italic => {
            if (markup == .none) return .{ .applies = false, .on = false };
            const e: layout.edit.Emphasis = if (which == .bold) .bold else .italic;
            const on = doc.state.model.emphasisOver(dvui.currentWindow().arena(), c.parent, c.region, sel[0], sel[1], e) catch false;
            return .{ .applies = true, .on = on };
        },
        else => {
            if (markup != .native) return .{ .applies = false, .on = false };
            const m: layout.model.Model.Mark = switch (which) {
                .underline => .underline,
                .strike => .strike,
                .superscript => .sup,
                else => .sub,
            };
            return .{ .applies = true, .on = doc.state.model.markOver(c.parent, c.region, sel[0], sel[1], m) };
        },
    }
}

/// The text-mark keys as ribbon buttons: the same actions their keys run.
pub const handlers = blk: {
    const names = [_][]const u8{
        "text.style.bold",             "text.style.italic",          "text.style.underline",        "text.style.strike",
        "text.style.superscript",      "text.style.subscript",       "text.paragraph.heading-1",    "text.paragraph.heading-2",
        "text.paragraph.heading-3",    "text.paragraph.body",        "text.insert-table",           "text.table.add-row",
        "text.table.add-column",       "text.table.remove-row",      "text.table.remove-column",
    };
    var out: [names.len]app.ButtonHandler = undefined;
    for (names, &out) |n, *h| h.* = app.handler(n, struct {
        fn f(_: i32) void {
            _ = flowAction(.{ .action = kact(n), .arg = 0 });
        }
    }.f);
    break :blk out;
};

/// Whether Paste as placed paragraphs has something to place here: text
/// copied from a flow, still on the clipboard, and the cursor in a track
/// of another flow.
pub fn canPastePlaced() bool {
    const c = doc.track_cursor orelse return false;
    if (flow_clip.flow == .none or flow_clip.plain.len == 0) return false;
    const f = doc.state.model.trackFlow(c.parent, c.region) orelse return false;
    if (f.id == flow_clip.flow or doc.state.model.isReading(c.parent, c.region)) return false;
    return std.mem.eql(u8, dvui.clipboardText(), flow_clip.plain);
}

/// Places the paragraphs last copied from a flow in the cursor's content
/// layout (Mnemopyx, 2026-12-19): they reflow through its rows, and stay
/// the flow's: edits there show here.
fn pastePlaced(c: @import("root.zig").TrackCursor) void {
    if (!canPastePlaced()) {
        app.tell("Copy paragraphs from a flow first, then paste them into a track of another flow. ");
        return;
    }
    const target = doc.state.model.regionsIn(c.parent)[c.region].id;
    _ = app.act(.placeFlowRange, .{ flow_clip.flow, flow_clip.lo, flow_clip.hi, target }) catch {
        app.tell("Those paragraphs could not be placed there. ");
        return;
    };
    doc.flow_anchor = null;
    app.tell("Placed: the paragraphs reflow through its rows and follow the flow's edits. ");
}
