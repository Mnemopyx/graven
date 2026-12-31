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
const writing = @import("../writing.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const caret = @import("caret.zig");
const cases = @import("cases.zig");
const table = @import("table.zig");

/// An action of mode `canvas.flow`, at the caret; whether it was one, and
/// done.
pub fn flowAction(inv: keymap.Invocation) bool {
    const c = writing.flow() orelse return false;
    const act = writing.act;
    switch (inv.action) {
        kact("text.edit.copy") => copyFlowSelection(),
        kact("text.edit.cut") => {
            copyFlowSelection();
            writing.apart();
            if (writing.selection() != null or writing.cellSelection() != null) act(.{ .erase = .{ .by = .char_prev } });
            writing.apart();
        },
        kact("text.edit.paste"), kact("text.edit.paste-plain") => {
            // Copied here, with its emphasis, unless plain is asked for.
            const text = dvui.clipboardText();
            const markup = writing.cell() == null and inv.action == kact("text.edit.paste") and flow_clip.markup.len > 0 and std.mem.eql(u8, text, flow_clip.plain);
            act(.{ .paste = .{ .text = if (markup) flow_clip.markup else text, .markup = markup } });
        },
        kact("text.edit.paste-placed") => pastePlaced(c),
        kact("text.edit.case-upper") => {
            last_case = 0;
            act(.{ .restyle = .{ .case = .upper } });
        },
        kact("text.edit.case-lower") => {
            last_case = 1;
            act(.{ .restyle = .{ .case = .lower } });
        },
        kact("text.edit.case-title") => {
            last_case = 2;
            act(.{ .restyle = .{ .case = .title } });
        },
        kact("text.style.bold") => toggleEmphasis(.bold),
        kact("text.style.italic") => toggleEmphasis(.italic),
        kact("text.style.underline") => toggleMark(.underline),
        kact("text.style.strike") => toggleMark(.strike),
        kact("text.style.superscript") => toggleMark(.sup),
        kact("text.style.subscript") => toggleMark(.sub),
        kact("text.insert-table") => table.insertTable(),
        kact("text.table.add-row"), kact("text.table.add-column"), kact("text.table.remove-row"), kact("text.table.remove-column") => _ = table.tableAction(inv),
        kact("text.paragraph.heading-1") => setParaKind(.heading_1, true),
        kact("text.paragraph.heading-2") => setParaKind(.heading_2, true),
        kact("text.paragraph.heading-3") => setParaKind(.heading_3, true),
        kact("text.paragraph.body") => setParaKind(.body, false),
        kact("text.select.all") => act(.select_all),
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
        // is split where the caret is); in a track of tiles, Enter ends
        // the row.
        kact("text.edit.new-paragraph") => act(.{ .end = .paragraph }),
        kact("text.edit.new-line") => act(.{ .end = .line }),
        // linenoise's kills: to the line's end (at it, the break after
        // it), the whole line; and swapping two characters.
        kact("text.delete.line-end") => act(.{ .erase = .line_end }),
        kact("text.delete.line") => act(.{ .erase = .line }),
        kact("text.edit.transpose") => act(.transpose),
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
        kact("canvas.flow.leave") => {
            // A selection first; then the caret.
            if (writing.selection() != null) act(.unselect) else writing.leave();
        },
        else => {
            const tm = caret.textMotion(inv.action) orelse return false;
            act(switch (tm.op) {
                .move, .select => .{ .go = .{ .by = tm.move, .select = tm.op == .select } },
                .delete => .{ .erase = .{ .by = tm.move } },
            });
        },
    }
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

/// Copies the selection as plain text; within one run of text, its markup
/// is kept too, for Paste.
fn copyFlowSelection() void {
    const c = writing.flow() orelse return;
    if (writing.cell()) |e| {
        const sel = writing.cellSelection() orelse return;
        const t = doc.state.model.flowItems(e.parent, e.region)[e.index].what.table;
        dvui.clipboardTextSet(t.cells[e.cell][sel[0]..sel[1]]);
        return;
    }
    const sel = writing.selection() orelse return;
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
    const c = writing.flow() orelse return;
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
    const c = writing.flow() orelse return;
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
        // No paragraph style of its own: none for the template either
        // (`.none` passed as one is no style, and refused).
        const para_id: ?layout.model.ParaId = if (refId(para) == .none) null else refId(para);
        template = try doc.hist.join(m, .addStyleTemplate, .{ tname, text, para_id, lead });
        try doc.hist.join(m, .setFlowTemplate, .{ fid, template });
    }
    try doc.hist.join(m, .addHeadingStyles, .{template});
    try doc.hist.join(m, .setParaKindAt, .{ c.parent, c.region, c.index, kind });
}

/// Bold or italic on the selection: on, unless all of it has it already,
/// then off. With no selection, for what is typed next at the caret.
fn toggleEmphasis(which: layout.edit.Emphasis) void {
    const c = writing.flow() orelse return;
    const sel = writing.selection() orelse .{ c.pos(), c.pos() };
    const all = doc.state.model.emphasisOver(dvui.currentWindow().arena(), c.parent, c.region, sel[0], sel[1], which) catch return;
    writing.act(.{ .restyle = .{ .emphasis = .{ .which = which, .on = !all } } });
}

/// Mark `which` toggled over the selection (or for what is typed next) in
/// a Native flow; elsewhere a word on how that entry style says it.
fn toggleMark(which: layout.model.Model.Mark) void {
    const c = writing.flow() orelse return;
    if (doc.state.model.markupOf(c.parent, c.region) != .native) {
        app.tell(switch (doc.state.model.markupOf(c.parent, c.region)) {
            .latex => "In a LaTeX-style flow, write \\underline{…}, \\sout{…}, \\textsuperscript{…} or \\textsubscript{…}. ",
            .none => "A flow with no entry style takes no marks. ",
            else => "Underline, strike and scripts are marks of Native flows; this entry style has none. ",
        });
        return;
    }
    const sel = writing.selection() orelse .{ c.pos(), c.pos() };
    const all = doc.state.model.markOver(c.parent, c.region, sel[0], sel[1], which);
    writing.act(.{ .restyle = .{ .mark = .{ .which = which, .on = !all } } });
}

/// The text-mark keys of the flow's ribbon (bold … subscript): whether
/// one applies to the flow being edited (bold and italic to any entry
/// style but None; underline, strike and scripts to Native flows, whose
/// styling is by tools, not escapes), and whether the selection (or what
/// is typed next) has it.
pub const TextMark = enum { bold, italic, underline, strike, superscript, subscript };

pub fn textMarkState(which: TextMark) struct { applies: bool, on: bool } {
    const c = writing.flow() orelse return .{ .applies = false, .on = false };
    const markup = doc.state.model.markupOf(c.parent, c.region);
    const sel = writing.selection() orelse .{ c.pos(), c.pos() };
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

/// The letter case chosen last (upper, lower, title): the one the case
/// key stands for.
pub var last_case: usize = 0;

/// The text-mark keys as ribbon buttons: the same actions their keys run.
pub const handlers = blk: {
    const names = [_][]const u8{
        "text.style.bold",          "text.style.italic",     "text.style.underline",     "text.style.strike",
        "text.style.superscript",   "text.style.subscript",  "text.paragraph.heading-1", "text.paragraph.heading-2",
        "text.paragraph.heading-3", "text.paragraph.body",   "text.insert-table",        "text.table.add-row",
        "text.table.add-column",    "text.table.remove-row", "text.table.remove-column", "text.edit.case-upper",
        "text.edit.case-lower",     "text.edit.case-title",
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
    const c = writing.flow() orelse return false;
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
    writing.act(.unselect);
    app.tell("Placed: the paragraphs reflow through its rows and follow the flow's edits. ");
}
