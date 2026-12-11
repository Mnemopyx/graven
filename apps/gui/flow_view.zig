const std = @import("std");
const title_bar = @import("title_bar.zig");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const display = @import("display.zig");
const docviews = @import("views.zig");
const accepted = @import("fields.zig");
const Parent = layout.model.Parent;
const app = @import("main.zig");
const style_props = @import("style_props.zig");
const flow_edit = @import("flow_edit.zig");
const browser_pane = @import("browser_pane.zig");
const doc = @import("doc.zig");
const canvas_select = @import("canvas_select.zig");
const canvas_grids = @import("canvas_grids.zig");

/// The flow editor's face and size (the owner, 2026-12-05: the face a flow
/// is edited in is the editor's comfort, not the flow's; its size real
/// points on the screen, by its measured density): preferences
/// `flow_editor.face` (a family, its Regular) and `flow_editor.size_pt`,
/// in shared.toml. The editor shows its galley at actual size.
pub var flow_editor_face: []const u8 = "Source Serif 4";

pub var flow_editor_face_buf: [96]u8 = undefined;

pub var flow_editor_pt: f32 = 12;

/// The editor's em, mm: its point size.
fn flowEditorEm() f64 {
    return @as(f64, flow_editor_pt) * 25.4 / 72.0;
}

/// Sets the flow editor's text size, points, and keeps it.
pub fn setFlowEditorPt(pt: f32) void {
    flow_editor_pt = std.math.clamp(pt, 6, 48);
    _ = flowEditorStyle();
    const ps = &(app.prefs_store orelse return);
    ps.put("flow_editor.size_pt", .{ .float = app.roundTo(flow_editor_pt, 10) }, .shared);
    if (ps.save(dvui.io)) |msg| app.tell(msg);
}

/// The entry style new flows are written in (editor configuration,
/// `flow_editor.markup`: latex, markdown or typst); each flow keeps its own.
/// Entry styles, not the languages: Graven reads them itself, using none of
/// their official software (the owner, 2026-12-05).
pub var flow_editor_markup: layout.model.Markup = .latex;

pub fn setFlowEditorMarkup(k: layout.model.Markup) void {
    flow_editor_markup = k;
    const ps = &(app.prefs_store orelse return);
    ps.put("flow_editor.markup", .{ .string = @tagName(k) }, .shared);
    if (ps.save(dvui.io)) |msg| app.tell(msg);
}

const flow_editor_style_name = "Flow editor";

/// The style a flow's galley is set in: the document's "Flow editor"
/// style, made, or brought into line with the preferences.
fn flowEditorStyle() ?layout.model.StyleId {
    const m = &doc.state.model;
    const face: layout.model.FontName = .{ .family = flow_editor_face };
    for (m.styles.items) |st| if (std.mem.eql(u8, st.name, flow_editor_style_name)) {
        const has = if (st.face("text")) |f| f.eql(face) else false;
        if (!has) _ = app.act(.setStyleFace, .{ st.id, "text", @as(?layout.model.FontName, face) }) catch {};
        if (st.em_size == null or @abs(st.em_size.? - flowEditorEm()) > 1e-9) _ = app.act(.setEmSize, .{ st.id, flowEditorEm() }) catch {};
        return st.id;
    };
    const id = app.act(.addStyle, .{ flow_editor_style_name, .{ .cap_height = flowEditorEm() * 0.7, .em_size = flowEditorEm() } }) catch return null;
    _ = app.act(.setStyleFace, .{ id, "text", @as(?layout.model.FontName, face) }) catch {};
    return id;
}

/// Whether the shown space is a flow's workspace.
pub fn galleyShown() bool {
    return doc.shown_space < doc.state.model.spaces.items.len and doc.state.model.spaces.items[doc.shown_space].galley != .none;
}

/// The flow workspace's margin round its content, natural pixels.
const galley_margin: f32 = 28;

/// A flow's workspace as a page of content (the owner, 2026-12-05): the
/// galley's lines as wide as the view less a slight margin, its left
/// edge at the margin, scrolled up and down only, never past its top or
/// its last line. The galley's width is editor state: set straight on
/// the model, outside the history.
fn fitGalley(area: dvui.Rect.Physical) void {
    const m = &doc.state.model;
    const sp = &m.spaces.items[doc.shown_space];
    if (sp.regions.items.len == 0) return;
    const ns = dvui.windowNaturalScale();
    // At actual size: its text the editor's points on the screen.
    if (doc.state.view.fit != null or !(doc.state.view.ppm > 0)) doc.state.view.cy = std.math.floatMax(f64);
    doc.state.view.fit = null;
    doc.state.view.ppm = display.pxPerMm(ns);
    const ppm = doc.state.view.ppm;
    // What the panes leave clear of the view.
    const clear = if (doc.canvas_free) |cf| cf.free else area;
    const margin: f64 = galley_margin * ns / ppm;
    const avail: f64 = @max(10, clear.w / ppm - 2 * margin);
    const r = &sp.regions.items[0];
    // Its line pitch: the editor style's, should its size have changed.
    if (r.style) |st| if (app.styleLinePitch(st)) |p| if (@abs(r.pitch - p) > 1e-9) {
        r.h = r.h * r.pitch / p;
        r.pitch = p;
        m.revision += 1;
    };
    const w = avail / r.pitch;
    if (@abs(r.w - w) > 1e-6) {
        r.w = w;
        m.revision += 1;
    }
    // Its content's depth: down to its last placed line.
    var bottom: f64 = -r.pitch;
    if (app.placedOf(.{ .space = doc.shown_space })) |pl| for (pl.tracks) |t| {
        bottom = @min(bottom, t.box.y0);
    };
    const half: f64 = area.h / 2 / ppm;
    const top_cy = margin - half;
    const low_cy = bottom - margin + half;
    // The galley's left edge at the clear part's, past the margin.
    doc.state.view.cx = -margin - (clear.x - area.x) / ppm + area.w / 2 / ppm;
    doc.state.view.cy = if (low_cy > top_cy) top_cy else std.math.clamp(doc.state.view.cy, low_cy, top_cy);
}

/// The galley's text, as DVUI lays it out: where each flow item starts in
/// it (its gap's space before), for the flow cursor both ways.
var galley_text: std.ArrayList(u8) = .empty;

/// Where in the flow each byte shown is (item, offset into its markup).
var galley_pos: std.ArrayList(layout.model.FlowPos) = .empty;

const GalleySpan = struct { from: usize, to: usize, kind: enum { text, equation, tile }, italic: bool = false, bold: bool = false };

/// Text `t` shown at flow position `pos` (every byte of it), as a span.
fn galleyPut(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), t: []const u8, pos: layout.model.FlowPos, kind: @FieldType(GalleySpan, "kind")) !void {
    const from = galley_text.items.len;
    try galley_text.appendSlice(a, t);
    for (t) |_| try galley_pos.append(a, pos);
    try spans.append(a, .{ .from = from, .to = galley_text.items.len, .kind = kind });
}

/// A Markdown or Typst run (item `index`) as shown: its emphasis
/// delimiters read (Markdown `*`/`_` italic, `**`/`__` bold; Typst `_`
/// italic, `*` bold) and left out, an escaped character as itself.
fn galleyDelimited(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), index: usize, src: []const u8, markup: layout.model.Markup) !void {
    var italic = false;
    var bold = false;
    var span_from = galley_text.items.len;
    var i: usize = 0;
    var math = false;
    while (i < src.len) {
        const c = src[i];
        if (!math and (c == '*' or c == '_')) {
            const double = markup == .markdown and i + 1 < src.len and src[i + 1] == c;
            const in_word = markup == .markdown and c == '_' and i > 0 and std.ascii.isAlphanumeric(src[i - 1]) and i + 1 < src.len and std.ascii.isAlphanumeric(src[i + 1]);
            if (!in_word) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = italic, .bold = bold });
                span_from = galley_text.items.len;
                const is_bold = if (markup == .typst) c == '*' else double;
                if (is_bold) bold = !bold else italic = !italic;
                i += if (double) 2 else 1;
                continue;
            }
        }
        if (c == '$') math = !math;
        if (!math and c == '\\' and i + 1 < src.len) {
            try galley_text.append(a, src[i + 1]);
            try galley_pos.append(a, .{ .index = index, .offset = @intCast(i) });
            i += 2;
            continue;
        }
        try galley_text.append(a, c);
        try galley_pos.append(a, .{ .index = index, .offset = @intCast(i) });
        i += 1;
    }
    if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = italic, .bold = bold });
}

/// Run `r` (item `index`) as shown: its emphasis tags read (\emph,
/// \textit: italic; \strong, \textbf: bold; other groups and braces
/// kept as they were) and left out, an escaped character as itself, the
/// rest of its markup as written; an equation as its source.
fn galleyRun(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), index: usize, r: layout.model.Run, markup: layout.model.Markup) !void {
    const src = r.content;
    if (r.equation) {
        const from = galley_text.items.len;
        try galley_text.appendSlice(a, src);
        for (0..src.len) |k| try galley_pos.append(a, .{ .index = index, .offset = @intCast(k) });
        try spans.append(a, .{ .from = from, .to = galley_text.items.len, .kind = .equation });
        return;
    }
    if (markup != .latex) return galleyDelimited(a, spans, index, src, markup);
    const Open = enum { italic, bold, plain };
    var stack: [32]Open = undefined;
    var depth: usize = 0;
    var span_from = galley_text.items.len;
    var it_on = false;
    var bf_on = false;
    var i: usize = 0;
    var math = false;
    while (i < src.len) {
        const tags = [_]struct { []const u8, Open }{
            .{ "\\emph{", .italic },      .{ "\\textit{", .italic }, .{ "\\strong{", .bold },
            .{ "\\textbf{", .bold },      .{ "\\textrm{", .plain },  .{ "\\textup{", .plain },
            .{ "\\textnormal{", .plain }, .{ "{", .plain },
        };
        const opens: ?struct { usize, Open } = if (math) null else for (tags) |t| {
            if (std.mem.startsWith(u8, src[i..], t[0])) break .{ t[0].len, t[1] };
        } else null;
        const closes = !math and src[i] == '}' and depth > 0;
        if (opens != null or closes) {
            if (opens) |o| {
                if (depth < stack.len) {
                    stack[depth] = o[1];
                    depth += 1;
                }
                i += o[0];
            } else {
                depth -= 1;
                i += 1;
            }
            var ni = false;
            var nb = false;
            for (stack[0..depth]) |o| switch (o) {
                .italic => ni = !ni,
                .bold => nb = true,
                .plain => {},
            };
            if (ni != it_on or nb != bf_on) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = it_on, .bold = bf_on });
                span_from = galley_text.items.len;
                it_on = ni;
                bf_on = nb;
            }
            continue;
        }
        if (src[i] == '$') math = !math;
        // An escaped character (\%, \{): the character.
        if (!math and src[i] == '\\' and i + 1 < src.len and !std.ascii.isAlphabetic(src[i + 1])) {
            try galley_text.append(a, src[i + 1]);
            try galley_pos.append(a, .{ .index = index, .offset = @intCast(i) });
            i += 2;
            continue;
        }
        try galley_text.append(a, src[i]);
        try galley_pos.append(a, .{ .index = index, .offset = @intCast(i) });
        i += 1;
    }
    if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = it_on, .bold = bf_on });
}

var galley_sel: dvui.TextLayoutWidget.Selection = .{};

/// Up and down presses this frame (negative: up), for the text layout.
var galley_updown: i8 = 0;

var galley_updown_select = false;

/// The byte the cursor was put at, to see the layout move it.
var galley_set_byte: usize = 0;

/// Up or Down, which move by the galley's own lines: counted, consumed.
pub fn galleyLineKey(e: *dvui.Event, wd: *const dvui.WidgetData) bool {
    const ke = e.evt.key;
    if (ke.action != .down and ke.action != .repeat) return false;
    if (ke.mod.control() or ke.mod.alt()) return false;
    const d: i8 = switch (ke.code) {
        .up => -1,
        .down => 1,
        else => return false,
    };
    if (doc.track_cursor == null) return false;
    e.handle(@src(), wd);
    galley_updown +|= d;
    galley_updown_select = ke.mod.shift();
    return true;
}

/// Source Serif 4's cap height, per em (its OS/2 sCapHeight, 670 of 1000).
const editor_cap_per_em: f32 = 0.670;

/// The editor's size for DVUI, logical pixels: its points at the screen's
/// real density. DVUI sizes a face by its M's height (the cap height), not
/// its em, so the em is scaled to that.
fn galleyFontSize() f32 {
    const ns = dvui.windowNaturalScale();
    const mm: f32 = @floatCast(flow_editor_pt * 25.4 / 72.0);
    return mm * @as(f32, @floatCast(display.pxPerMm(ns))) / ns * editor_cap_per_em;
}

/// A flow's workspace (the owner, 2026-12-05): its content alone, drawn by
/// DVUI's FreeType text layout in the editor's face and size, lines as wide
/// as the view less a slight margin, scrolled up and down only. Graven's
/// flow cursor does the editing; clicks and the line keys move it through
/// the layout.
pub fn drawGalley(box: *dvui.BoxWidget, area: dvui.Rect.Physical, active: bool) void {
    // A page to write on: the paper colour, nothing of the canvas.
    area.fill(.{}, .{ .color = .{ .color = app.colors.paper } });
    const g: Parent = .{ .space = doc.shown_space };
    const items = doc.state.model.flowItems(g, 0);
    const a = doc.state.gpa;
    galley_text.clearRetainingCapacity();
    galley_pos.clearRetainingCapacity();
    // The flow as text, its markup read: tags' content in the face's
    // italic and bold, the tags themselves not shown; a space for a gap,
    // breaks as lines. Each byte shown keeps where it is in the flow.
    var spans: std.ArrayList(GalleySpan) = .empty;
    defer spans.deinit(a);
    for (items, 0..) |it, i| {
        if (it.gap > 0 and i > 0 and !items[i - 1].breaks()) {
            // The gap's space: at the end of what is before it.
            const before: u32 = if (items[i - 1].what == .run) @intCast(items[i - 1].what.run.content.len) else 0;
            galleyPut(a, &spans, " ", .{ .index = i - 1, .offset = before }, .text) catch return;
        }
        switch (it.what) {
            .run => |r| galleyRun(a, &spans, i, r, doc.state.model.markupOf(g, 0)) catch return,
            .tile => galleyPut(a, &spans, "\u{25A1}", .{ .index = i }, .tile) catch return,
            .hard_break, .paragraph => galleyPut(a, &spans, "\n", .{ .index = i }, .text) catch return,
        }
    }

    // The flow cursor's place in it, and the selection's.
    const in_galley = if (doc.track_cursor) |c| c.parent.eql(g) and c.region == 0 else false;
    if (in_galley) {
        const c = doc.track_cursor.?;
        const at = byteOf(c.index, c.offset);
        galley_set_byte = at;
        galley_sel.cursor = at;
        galley_sel.start = at;
        galley_sel.end = at;
        if (doc.flow_anchor) |fa| {
            const other = byteOf(fa.index, fa.offset);
            galley_sel.start = @min(at, other);
            galley_sel.end = @max(at, other);
        }
    }

    const ns = dvui.windowNaturalScale();
    const font = dvui.themeGet().font_body.withFamily(app.editor_face_family).withSize(galleyFontSize());
    const ink = dvui.themeGet().color(.content, .text);
    var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    const free = if (doc.canvas_free) |cf| cf.free else box.data().contentRectScale().r;
    const content = box.data().contentRectScale().r;
    const m: f32 = galley_margin;
    const left = m + (free.x - content.x) / ns;
    const right = m + ((content.x + content.w) - (free.x + free.w)) / ns;
    var tl = dvui.textLayout(@src(), .{ .selection = &galley_sel, .break_lines = true, .focused = active and in_galley }, .{
        .expand = .both,
        .margin = .{ .x = left, .y = m, .w = right, .h = m },
        .padding = .{},
        .font = font,
        .color_text = .{ .color = ink },
        .background = false,
    });
    if (galley_updown != 0) {
        tl.sel_move = .{ .cursor_updown = .{ .count = galley_updown, .select = galley_updown_select } };
        galley_updown = 0;
    }
    for (spans.items) |sp| {
        const t = galley_text.items[sp.from..sp.to];
        switch (sp.kind) {
            .text => {
                var f = font;
                if (sp.italic) f = f.withStyle(.italic);
                if (sp.bold) f = f.withWeight(.bold);
                tl.addText(t, .{ .font = f });
            },
            .equation => tl.addText(t, .{ .font = dvui.themeGet().font_mono.withSize(font.size * 1.2), .color_text = .{ .color = app.colors.construction } }),
            .tile => tl.addText(t, .{ .color_text = .{ .color = app.colors.construction } }),
        }
    }
    tl.addTextDone(.{});
    // The cursor, as a text entry draws it.
    if (active and in_galley and galley_sel.empty()) {
        var cr = tl.cursor_rect.plus(.{ .x = -1 });
        cr.w = 2;
        tl.screenRectScale(cr).r.fill(.{}, .{ .color = .{ .color = app.colors.select } });
    }
    tl.deinit();
    // The keyboard stays the canvas's (Graven's flow keys), whatever in
    // the galley a press gave it to.
    for (dvui.events()) |e| if (e.evt == .mouse and e.evt.mouse.action == .press and area.contains(e.evt.mouse.p)) {
        if (dvui.focusedWidgetId() != box.data().id) dvui.focusWidget(box.data().id, null, null);
        if (!in_galley) {
            doc.track_cursor = .{ .parent = g, .region = 0, .index = items.len };
            doc.state.context = .{ .region = .{ .parent = g, .region = 0 } };
        }
        break;
    };
    // A click or a line key moved the layout's cursor: the flow cursor follows.
    if (galley_sel.cursor != galley_set_byte or (in_galley and !galley_sel.empty() and doc.flow_anchor == null)) {
        const c = itemAt(galley_sel.cursor);
        const was = doc.track_cursor;
        doc.track_cursor = .{ .parent = g, .region = 0, .index = c.index, .offset = c.offset };
        doc.state.context = .{ .region = .{ .parent = g, .region = 0 } };
        if (!galley_sel.empty()) {
            const other = if (galley_sel.cursor == galley_sel.start) galley_sel.end else galley_sel.start;
            const o = itemAt(other);
            doc.flow_anchor = .{ .index = o.index, .offset = o.offset };
        } else doc.flow_anchor = null;
        if (was == null) dvui.focusWidget(box.data().id, null, null);
        dvui.refresh(null, @src(), null);
    }
}

/// The galley text's byte for flow position (index, offset): the first
/// shown at or past it.
fn byteOf(index: usize, offset: u32) usize {
    for (galley_pos.items, 0..) |p, b| {
        if (p.index > index or (p.index == index and p.offset >= offset)) return b;
    }
    return galley_text.items.len;
}

/// The flow position at the galley text's byte `b` (past the end: the
/// flow's end).
fn itemAt(b: usize) layout.model.FlowPos {
    if (b < galley_pos.items.len) return galley_pos.items[b];
    return .{ .index = doc.state.model.flowItems(.{ .space = doc.shown_space }, 0).len };
}

/// A flow whose workspace opens between frames (as a sketch's does).
pub var open_flow_pending: ?layout.model.ObjectId = null;

pub var env_flow_done = false;

var open_flow_tries: u8 = 0;

/// Flow `id`'s workspace (the owner, 2026-12-05): its own space, made
/// if it has none, holding a galley that shows the whole flow set as it
/// prints, opened in a tab of the active window (brought forward if
/// open), the galley made the context to type in.
pub fn openFlowSpace(id: layout.model.ObjectId) void {
    const m = &doc.state.model;
    const fi = m.flowIndex(id) orelse return;
    _ = fi;
    const style = flowEditorStyle() orelse {
        app.tell("No text style to set the flow in. ");
        return;
    };
    // A part with no panels yet (a flow its first content: no default
    // canvas) has had no solve to make its styles' contexts: make them.
    if (doc.state.labels) |*l| l.sync(&doc.state.model) catch {};
    const pitch = app.styleLinePitch(style) orelse {
        // A style just made is known to the setting a frame later.
        if (open_flow_tries < 10) {
            open_flow_tries += 1;
            open_flow_pending = id;
            dvui.refresh(null, @src(), null);
            return;
        }
        open_flow_tries = 0;
        app.tell("The flow editor's face was not found: set flow_editor.face to an installed family. ");
        return;
    };
    open_flow_tries = 0;
    const sp = app.act(.galleySpace, .{ id, style, pitch }) catch {
        app.tell("The flow's workspace was not made. ");
        return;
    };
    var shown = false;
    for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (!doc.partView(j) or app.vl.views[j].kind != .canvas) continue;
        if (app.viewSpace(j) == sp) {
            app.activateView(j);
            shown = true;
            break;
        }
    }
    if (!shown) {
        const leaf = app.vl.leafOf(app.vl.active) orelse return;
        _ = app.openInWindow(leaf, .{ .target = app.spaceTarget(sp) }, sp, false) orelse return;
    }
    // The galley the context, the cursor at the flow's end: ready to type.
    if (doc.state.model.spaces.items[sp].regions.items.len > 0) {
        const g: Parent = .{ .space = sp };
        doc.state.context = .{ .region = .{ .parent = g, .region = 0 } };
        doc.track_cursor = .{ .parent = g, .region = 0, .index = doc.state.model.flowItems(g, 0).len };
    }
    app.tell("The flow's workspace: its content as markup, set in the editor's face (flow_editor.face). What you type here changes every track the flow runs through. ");
}

/// Gives the flow of text layout `ri` of panel `pi` the styles of
/// template `tid` (null: the Default), with no overrides, joined to the
/// step under way.
fn styleFlowFrom(pi: Parent, ri: usize, tid: ?layout.model.ObjectId) !void {
    const m = &doc.state.model;
    const fid = (m.trackFlow(pi, ri) orelse return).id;
    const id = tid orelse try style_props.defaultTemplate();
    const t = (m.styleTemplate(id) orelse return).*;
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, t.text, t.paragraph, @as(?layout.model.Leading, null), id });
}

/// A new text layout's flow: the styles of the template chosen in the
/// Add tracks tool's options (the Default when none is, or it is gone).
pub fn styleNewFlow(pi: Parent, ri: usize) !void {
    const tid = app.tracks_tool.template;
    try styleFlowFrom(pi, ri, if (doc.state.model.styleTemplate(tid) != null) tid else null);
}

/// The flow of track `ri` of panel `pi`, when it has a flow style.
pub fn flowStyled(pi: Parent, ri: usize) ?*const layout.model.Flow {
    const head = doc.state.model.threadHead(pi, ri);
    const fl = doc.state.model.trackFlow(head.parent, head.region) orelse return null;
    if (fl.style == .none or doc.state.model.styleIndex(fl.style) == null) return null;
    return fl;
}

/// The template flow `fl` takes its styles from, if it has one.
fn flowTemplate(fl: *const layout.model.Flow) ?layout.model.StyleTemplate {
    return if (doc.state.model.styleTemplate(fl.template)) |t| t.* else null;
}

/// What a flow overrides of its template.
const Overrides = struct {
    size: bool = false,
    paragraph: bool = false,
    leading: bool = false,

    fn any(o: Overrides) bool {
        return o.size or o.paragraph or o.leading;
    }
};

fn flowOverrides(fl: *const layout.model.Flow) Overrides {
    const m = &doc.state.model;
    const t = flowTemplate(fl) orelse return .{};
    const para = if (fl.paragraph_default == t.paragraph) false else if (fl.paragraph_default) |own| (if (t.paragraph) |tp| (if (m.paraStyle(own)) |a| (if (m.paraStyle(tp)) |b| !paraSame(a.*, b.*) else true) else false) else true) else true;
    return .{
        .size = fl.style != t.text and m.styleIndex(t.text) != null and @abs(style_props.styleEmMm(fl.style) - style_props.styleEmMm(t.text)) > 1e-6,
        .paragraph = para,
        .leading = fl.leading != null,
    };
}

/// Whether two paragraph styles set the same (their names aside).
fn paraSame(a: layout.model.ParagraphStyle, b: layout.model.ParagraphStyle) bool {
    var x = a;
    const y = b;
    x.name = y.name;
    x.id = y.id;
    return std.meta.eql(x, y);
}

/// Flow `fid`'s own text style: made (based on its template's, joined to
/// the step under way) when it takes the template's.
fn flowOwnText(fid: layout.model.ObjectId) !layout.model.StyleId {
    const m = &doc.state.model;
    const fl = &m.flows.items[m.flowIndex(fid) orelse return error.NoSuchObject];
    const t = flowTemplate(fl) orelse return fl.style;
    if (fl.style != t.text) return fl.style;
    var nb: [128]u8 = undefined;
    const name = std.fmt.bufPrint(&nb, "{s} text", .{fl.name}) catch "Flow text";
    // One made for it before and since let go, else a new one.
    const own = blk: {
        for (m.styles.items) |st| if (st.base == t.text and std.mem.eql(u8, st.name, name)) break :blk st.id;
        break :blk try doc.hist.join(m, .deriveStyle, .{ t.text, name });
    };
    const f2 = m.flows.items[m.flowIndex(fid).?];
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, own, f2.paragraph_default, f2.leading, f2.template });
    return own;
}

/// Flow `fid`'s own paragraph style: a copy of its template's, made
/// (joined to the step under way) when it takes the template's.
fn flowOwnParagraph(fid: layout.model.ObjectId) !?layout.model.ParaId {
    const m = &doc.state.model;
    const fl = &m.flows.items[m.flowIndex(fid) orelse return error.NoSuchObject];
    const t = flowTemplate(fl) orelse return fl.paragraph_default;
    if (fl.paragraph_default != t.paragraph) return fl.paragraph_default;
    const src = t.paragraph orelse return null;
    var nb: [128]u8 = undefined;
    const name = std.fmt.bufPrint(&nb, "{s} paragraph", .{fl.name}) catch "Flow paragraph";
    const own = blk: {
        for (m.paragraph_styles.items) |ps| if (std.mem.eql(u8, ps.name, name)) break :blk ps.id;
        break :blk try doc.hist.join(m, .copyParagraphStyle, .{ src, name });
    };
    const f2 = m.flows.items[m.flowIndex(fid).?];
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, f2.style, @as(?layout.model.ParaId, own), f2.leading, f2.template });
    return own;
}

/// A style template: its name, its text size, its leading and its
/// paragraph settings, shared by every flow made from it (those that
/// override one keep their own).
pub fn templateProperties(id: layout.model.ObjectId) !void {
    const m = &doc.state.model;
    const t = (m.styleTemplate(id) orelse return).*;
    if (app.textProp("Name", t.name, 1)) |name| _ = try app.act(.renameStyleTemplate, .{ id, name });
    if (m.styleIndex(t.text)) |si| app.propText("Text style", "{s}", .{m.styles.items[si].name}, 2);
    if (m.styleIndex(t.text) != null) try styleSizeProps(t.text, false);
    {
        if (leadingProp("Leading", t.leading, style_props.styleEmMm(t.text), 4)) |edit| switch (edit) {
            .auto => _ = try app.act(.setTemplateLeading, .{ id, @as(?layout.model.Leading, null) }),
            .quantity => |l| if ((l.resolve(style_props.styleEmMm(t.text)) orelse 0) > 0.01) {
                _ = try app.act(.setTemplateLeading, .{ id, @as(?layout.model.Leading, l) });
            } else {
                app.tell("That leading is too small: baselines must be apart. ");
            },
        };
    }
    if (t.paragraph) |pid| if (m.paraStyle(pid)) |p| {
        var ps = p.*;
        if (style_props.paragraphFields(&ps, 2000, null)) _ = try app.actM(app.mergeKey(.{ "paragraph style", pid }), .setParagraphStyle, .{ pid, ps });
    };
    var n: usize = 0;
    var own: usize = 0;
    for (m.flows.items) |*f| {
        if (f.template != id) continue;
        n += 1;
        if (flowOverrides(f).any()) own += 1;
    }
    app.propText("Flows made from it", "{d}", .{n}, 5);
    app.propText("Flows overriding it", "{d}", .{own}, 6);
}

/// The track the flow-style buttons act on: the context's, else the
/// flow cursor's.
fn flowStyleTrack() ?struct { Parent, usize } {
    return switch (doc.state.context) {
        .region => |r| .{ r.parent, r.region },
        else => if (doc.track_cursor) |c| .{ c.parent, c.region } else null,
    };
}

/// Drops the flow's overrides: it takes its template's styles again.
pub fn flowStyleClear() void {
    const tr = flowStyleTrack() orelse return;
    const fl = flowStyled(tr[0], tr[1]) orelse return;
    const t = flowTemplate(fl) orelse {
        app.tell("This flow has no template: Save as template makes one. ");
        return;
    };
    if (!flowOverrides(fl).any() and fl.style == t.text and fl.paragraph_default == t.paragraph) {
        app.tell("This flow overrides nothing of its template. ");
        return;
    }
    app.act(.setFlowStyle, .{ fl.id, t.text, t.paragraph, @as(?layout.model.Leading, null), t.id }) catch {
        app.tell("The overrides were not cleared. ");
        return;
    };
    app.tell("Overrides cleared: the flow takes its template's styles. ");
}

/// Puts the flow's overrides into its template (FrameMaker's Update All):
/// every flow made from it that does not override them follows.
pub fn flowStyleUpdateAll() void {
    const tr = flowStyleTrack() orelse return;
    const fl = flowStyled(tr[0], tr[1]) orelse return;
    const t = flowTemplate(fl) orelse {
        app.tell("This flow has no template: Save as template makes one. ");
        return;
    };
    if (!flowOverrides(fl).any()) {
        app.tell("This flow overrides nothing of its template. ");
        return;
    }
    updateTemplate(fl.id, t) catch {
        app.tell("The template was not updated. ");
        return;
    };
    app.tell("Template updated: every flow made from it follows. ");
}

fn updateTemplate(fid: layout.model.ObjectId, t: layout.model.StyleTemplate) !void {
    const m = &doc.state.model;
    const f = m.flows.items[m.flowIndex(fid) orelse return];
    doc.hist.beginStep();
    if (f.style != t.text) {
        const own = m.textStyle(f.style).*;
        if (own.em_size) |em| try doc.hist.join(m, .setEmSize, .{ t.text, em }) else try doc.hist.join(m, .setCapHeight, .{ t.text, own.cap_height });
    }
    if (f.paragraph_default) |pid| if (t.paragraph) |tp| if (pid != tp) {
        if (m.paraStyle(pid)) |own| if (m.paraStyle(tp)) |shared| {
            var ps = own.*;
            ps.name = shared.name;
            _ = try doc.hist.join(m, .setParagraphStyle, .{ tp, ps });
        };
    };
    if (f.leading) |l| _ = try doc.hist.join(m, .setTemplateLeading, .{ t.id, @as(?layout.model.Leading, l) });
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, t.text, t.paragraph, @as(?layout.model.Leading, null), t.id });
}

/// A new style template from the flow's style; the flow then takes it.
pub fn flowStyleSaveTemplate() void {
    const tr = flowStyleTrack() orelse return;
    const fl = flowStyled(tr[0], tr[1]) orelse return;
    saveTemplate(fl.id) catch {
        app.tell("The style template was not made. ");
        return;
    };
    app.tell("Saved as a style template: new flows can be made from it. ");
}

fn saveTemplate(fid: layout.model.ObjectId) !void {
    const m = &doc.state.model;
    const f = m.flows.items[m.flowIndex(fid) orelse return];
    const lead = m.flowLeading(&f);
    var nb: [32]u8 = undefined;
    const tname = m.freshName(&nb, .flows, "Template");
    var b1: [64]u8 = undefined;
    const text = try app.act(.copyStyle, .{ f.style, std.fmt.bufPrint(&b1, "{s} text", .{tname}) catch "Template text" });
    var b2: [64]u8 = undefined;
    const para: ?layout.model.ParaId = if (f.paragraph_default) |p| try doc.hist.join(m, .copyParagraphStyle, .{ p, std.fmt.bufPrint(&b2, "{s} paragraph", .{tname}) catch "Template paragraph" }) else null;
    const tid = try doc.hist.join(m, .addStyleTemplate, .{ tname, text, para, lead });
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, text, para, @as(?layout.model.Leading, null), tid });
}

/// The flow style: its template (choosing another takes that one's
/// styles), and its text size, leading and paragraph settings, each the
/// template's unless the flow overrides it (marked *); Update style for
/// all flows, Clear overrides, Save as template.
pub fn flowStyleProperties(pi: Parent, ri: usize) !void {
    const fl = flowStyled(pi, ri) orelse return;
    const saved_group = app.pushGroup("flow-style");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    app.heading("Flow style", .{}, 3000);
    // Its own box: the fields it shares with Text style and Paragraph
    // keep ids apart from theirs.
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .id_extra = 3000 });
    defer box.deinit();
    const fid = fl.id;
    const t = flowTemplate(fl);
    const o = flowOverrides(fl);
    if (m.templates.items.len > 0) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3001 });
        defer row.deinit();
        app.prop_marked = o.any();
        app.propName("From template");
        const a = dvui.currentWindow().arena();
        const names = try a.alloc([]const u8, m.templates.items.len);
        var choice: usize = 0;
        for (m.templates.items, names, 0..) |tt, *n, k| {
            n.* = tt.name;
            if (tt.id == fl.template) choice = k;
        }
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 3001 })) {
            const tt = m.templates.items[choice];
            _ = try app.act(.setFlowStyle, .{ fid, tt.text, tt.paragraph, @as(?layout.model.Leading, null), tt.id });
            return;
        }
    }
    if (t != null and o.any()) {
        app.actionButton(@src(), "flow-style.update-style-for-all-flows", null, 0, .{ .expand = .horizontal, .id_extra = 3002 });
        app.actionButton(@src(), "flow-style.clear-overrides", null, 0, .{ .expand = .horizontal, .id_extra = 3003 });
    }
    app.actionButton(@src(), "flow-style.save-as-template", null, 0, .{ .expand = .horizontal, .id_extra = 3006 });
    // Its text size: an override makes it a text style of its own.
    if (styleSizeFields(fl.style, false, o.size)) |e| {
        doc.hist.beginStep();
        const own = try flowOwnText(fid);
        try joinSize(own, e);
        return;
    }
    // Its leading, kept as typed; "auto" takes the template's.
    {
        const em = style_props.styleEmMm(fl.style);
        app.prop_marked = o.leading;
        if (leadingProp(app.asElement("track.leading"), m.flowLeading(fl), em, 3004)) |edit| {
            switch (edit) {
                .auto => _ = try app.act(.setFlowStyle, .{ fid, fl.style, fl.paragraph_default, @as(?layout.model.Leading, null), fl.template }),
                .quantity => |l| if ((l.resolve(em) orelse 0) > 0.01) {
                    _ = try app.act(.setFlowStyle, .{ fid, fl.style, fl.paragraph_default, @as(?layout.model.Leading, l), fl.template });
                } else {
                    app.tell("That leading is too small: baselines must be apart. ");
                },
            }
            return;
        }
        const region = m.regionsIn(pi)[ri];
        const pt = region.pitch / layout.model.mm_per_pt;
        const em_pt = em / layout.model.mm_per_pt;
        const extra = pt - em_pt;
        app.propText(app.asElement("track.baselines"), "{d:.2} mm ({d:.1} pt; size {d:.1} pt {s} {d:.1})", .{ region.pitch, pt, em_pt, if (extra >= 0) "+" else "−", @abs(extra) }, 3005);
    }
    // The paragraph settings its paragraphs take (each may have its own
    // style instead: Paragraph, below); an override makes them a copy.
    if (fl.paragraph_default) |pid| if (m.paraStyle(pid)) |p| {
        var ps = p.*;
        const ref: ?*const layout.model.ParagraphStyle = if (t) |tt| (if (tt.paragraph) |tp| m.paraStyle(tp) else null) else null;
        if (style_props.paragraphFields(&ps, 2000, ref)) {
            doc.hist.beginStep();
            const own = (try flowOwnParagraph(fid)) orelse return;
            ps.name = (m.paraStyle(own) orelse return).name;
            _ = try doc.hist.join(m, .setParagraphStyle, .{ own, ps });
        }
    };
}

/// A text layout's leading: typed fixed ("12pt", "5mm") or relative to
/// its style's font size ("+2pt", "+3mm", "+10%", "120%"); "auto" for the
/// style's own line spacing. Below it, what it comes to.
pub fn leadingProps(pi: Parent, ri: usize) void {
    const region = doc.state.model.regionsIn(pi)[ri];
    const sid = region.style orelse return;
    if (doc.state.model.styleIndex(sid) == null) return;
    const em = style_props.styleEmMm(sid);
    if (leadingProp(app.asElement("track.leading"), region.leading, em, 4)) |edit| switch (edit) {
        .auto => if (app.styleLinePitch(sid)) |p| app.act(.setLeading, .{ pi, ri, null, p }) catch {},
        .quantity => |l| app.act(.setLeading, .{ pi, ri, l, l.resolve(em) orelse 0 }) catch {
            app.tell("That leading is too small: baselines must be apart. ");
        },
    };
    const pt = region.pitch / layout.model.mm_per_pt;
    const em_pt = em / layout.model.mm_per_pt;
    const extra = pt - em_pt;
    app.propText(app.asElement("track.baselines"), "{d:.2} mm ({d:.1} pt; size {d:.1} pt {s} {d:.1})", .{ region.pitch, pt, em_pt, if (extra >= 0) "+" else "−", @abs(extra) }, 4000);
}

/// A style's size, two ways: as a point size (its em, as other software
/// gives it) and as cap height (Graven's own), each shown as its font
/// resolves it. Typing either sets the style by that one; the one that
/// sets it is shown plain, the other muted.
pub fn styleSizeProps(sid: layout.model.StyleId, default: bool) !void {
    if (styleSizeFields(sid, default, null)) |e| applySize(sid, e);
}

/// A size typed into `styleSizeFields`.
const SizeEdit = union(enum) { em: f64, cap: f64 };

fn applySize(sid: layout.model.StyleId, e: SizeEdit) void {
    switch (e) {
        .em => |em| app.act(.setEmSize, .{ sid, em }) catch {},
        .cap => |c| app.act(.setCapHeight, .{ sid, c }) catch {},
    }
    if (doc.state.label_style == sid) doc.state.label_style_set = true;
}

/// As `applySize`, joined to the step under way.
fn joinSize(sid: layout.model.StyleId, e: SizeEdit) !void {
    switch (e) {
        .em => |em| try doc.hist.join(&doc.state.model, .setEmSize, .{ sid, em }),
        .cap => |c| try doc.hist.join(&doc.state.model, .setCapHeight, .{ sid, c }),
    }
}

/// The size fields of `styleSizeProps`; what was typed, not applied.
/// `marked`: both shown as overrides.
fn styleSizeFields(sid: layout.model.StyleId, default: bool, marked: ?bool) ?SizeEdit {
    var edit: ?SizeEdit = null;
    const style = doc.state.model.textStyle(sid).*;
    const ctx = if (doc.state.labels) |*l| l.context(sid) else null;
    const cap = if (ctx) |c| c.cap_height else style.cap_height;
    const em_mm = style.em_size orelse if (ctx) |c| cap * @as(f64, @floatFromInt(c.text.upem)) / layout.legend.capUnits(c.text) else cap / layout.model.cap_per_em;
    const by_em = style.em_size != null;
    const muted: dvui.Options = .{ .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) } };
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 1 });
        defer row.deinit();
        app.prop_marked = marked orelse false;
        app.propName("Size, pt");
        const pt0 = @round(em_mm / layout.model.mm_per_pt * 100) / 100;
        const opts: dvui.Options = .{ .expand = .horizontal, .font = app.styled(.theme(.body), default), .id_extra = 1 };
        if (accepted.numberField(@src(), f64, pt0, 0.5, 2000, if (by_em) opts else opts.override(muted))) |pt| edit = .{ .em = pt * layout.model.mm_per_pt };
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2 });
        defer row.deinit();
        app.prop_marked = marked orelse false;
        app.propName("Cap height, mm");
        const c0 = @round(cap * 1000) / 1000;
        const opts: dvui.Options = .{ .expand = .horizontal, .font = app.styled(.theme(.body), default), .id_extra = 2 };
        if (accepted.numberField(@src(), f64, c0, 0.1, 200, if (by_em) opts.override(muted) else opts)) |c| edit = .{ .cap = c };
    }
    return edit;
}

/// An editable text property. Returns the new text once accepted (Enter,
/// or leaving the field), not empty; the model copies it.
/// A leading row: kept as typed, its unit in a pop-up beside it (see
/// `accepted.quantityField`); "auto" for none of its own. `em` is the font
/// size its relative values are of.
fn leadingProp(name: []const u8, lead: ?layout.model.Leading, em: ?f64, n: usize) ?accepted.QuantityEdit {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.propName(name);
    accepted.measure_id = accepted.current_id;
    return accepted.quantityField(@src(), lead, .pt, em, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
}

/// A track's flow: which it is (chosen from the document's), where the
/// track comes in it, what it continues and goes on into, and buttons to
/// join a track after it or take it out of its flow.
pub fn threadProperties(pi: Parent, ri: usize) void {
    const m = &doc.state.model;
    const before = m.threadBefore(pi, ri);
    const after = m.threadAfter(pi, ri);
    var buf: [160]u8 = undefined;
    // Where its text comes from (the owner, 2026-12-05): a text sheet's
    // cell, a flow of its own, or a first-order flow.
    {
        const tr = m.regionsIn(pi)[ri];
        var sb: [200]u8 = undefined;
        const from: []const u8 = for (m.sheets.items) |sh| {
            if (!sh.texts) continue;
            const row = for (sh.dataRows()) |rw| {
                if (rw.target == tr.id or (tr.caption != .none and rw.target == tr.caption)) break rw;
            } else continue;
            const col = if (sh.columnCount() > 0) sh.title(@min(sh.shown, sh.columnCount() - 1)) else "default";
            break std.fmt.bufPrint(&sb, "sheet {s}, row {s}, {s}", .{ sh.name, row.key(), col }) catch sh.name;
        } else if (m.isReading(pi, ri)) "the flow, read in its workspace" else if (m.trackFlow(pi, ri)) |f| (if (f.first_order) std.fmt.bufPrint(&sb, "flow {s}", .{f.name}) catch f.name else "its own flow") else "nothing";
        app.propText(app.asElement("track.text-from"), "{s}", .{from}, 31);
    }
    if (m.trackFlow(pi, ri)) |cur| {
        const a = dvui.currentWindow().arena();
        const names = a.alloc([]const u8, m.flows.items.len) catch return;
        var choice: usize = 0;
        for (m.flows.items, names, 0..) |f, *n, k| {
            n.* = if (f.tracks.items.len == 0) (std.fmt.allocPrint(a, "{s} · unplaced", .{f.name}) catch f.name) else f.name;
            if (f.id == cur.id) choice = k;
        }
        const was = choice;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
            defer row.deinit();
            app.propName(app.asElement("track.flow.choice"));
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 29 })) if (choice != was) {
                const to = m.flows.items[choice].id;
                if (app.act(.assignTrack, .{ pi, ri, to, null })) {
                    app.tell("The track now runs the flow chosen, after its other tracks. ");
                } else |err| app.tell(if (err == error.BadJoin) "That flow's tracks run the other way. " else "The track was not moved to that flow. ");
            };
        }
        if (m.trackFlow(pi, ri)) |f| {
            const k = for (f.tracks.items, 0..) |t, i| {
                if (t == m.regionsIn(pi)[ri].id) break i;
            } else 0;
            app.propText(app.asElement("track.flow.position"), "track {d} of {d}", .{ k + 1, f.tracks.items.len }, 32);
            app.actionButton(@src(), "track.flow.show", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        }
    }
    if (before) |b| app.propText(app.asElement("track.flow.before"), "{s}", .{canvas_select.trackLabel(&buf, b, pi)}, 30);
    if (after) |n| app.propText(app.asElement("track.flow.after"), "{s}", .{canvas_select.trackLabel(&buf, n, pi)}, 31);
    app.actionButton(@src(), "track.flow.join-after", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
    const f = m.trackFlow(pi, ri);
    const detachable = f != null and (f.?.tracks.items.len > 1 or f.?.items.items.len > 0);
    if (detachable) app.actionButton(@src(), "track.flow.take-out", null, 0, .{ .expand = .horizontal });
}

/// The document's flows: how many, how many unplaced, and a new one.
pub fn flowsProperties() void {
    const saved_group = app.pushGroup("flows");
    defer app.popGroup(saved_group);
    var unplaced: usize = 0;
    for (doc.state.model.flows.items) |f| {
        if (f.tracks.items.len == 0) unplaced += 1;
    }
    app.propText("Flows", "{d}", .{doc.state.model.flows.items.len}, 1);
    app.propText("Unplaced", "{d}", .{unplaced}, 2);
    app.actionButton(@src(), "flows.new", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A flow: its name, its tracks in order (or unplaced), what it holds,
/// and its removal.
pub fn flowProperties(id: layout.model.ObjectId) void {
    const saved_group = app.pushGroup("flow");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const fi = m.flowIndex(id) orelse return;
    const f = m.flows.items[fi];
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        app.propName("Name");
        if (accepted.textField(@src(), f.name, .{ .expand = .horizontal, .id_extra = @backingInt(id) }, .{}, accepted.nonEmpty)) |name| app.act(.renameFlow, .{ id, name }) catch {};
    }
    {
        // Its entry style: changed, its text is not converted.
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 }, .id_extra = 5 });
        defer row.deinit();
        app.propName(app.asElement("flow.markup"));
        const names = [_][]const u8{ "LaTeX-style", "Markdown (no HTML)", "Typst-style" };
        var choice: usize = @backingInt(f.markup);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 5 })) app.actV(.setFlowMarkup, .{ id, @as(layout.model.Markup, @fromBackingInt(@intCast(choice))) });
    }
    if (f.tracks.items.len == 0) {
        app.propText("Tracks", "{s}", .{"none: unplaced"}, 2);
    } else for (f.tracks.items, 0..) |tid, k| {
        var nb: [24]u8 = undefined;
        var tb: [160]u8 = undefined;
        const label = std.fmt.bufPrint(&nb, "Track {d}", .{k + 1}) catch "Track";
        const where = if (m.trackById(tid)) |t| browser_pane.trackPlaceLabel(&tb, t) else "missing";
        // Its tracks in order: flow.track.1, flow.track.2 …
        var gb: [32]u8 = undefined;
        const saved = app.pushGroup("flow.track");
        app.next_element = std.fmt.bufPrint(&gb, "flow.track.{d}", .{k + 1}) catch null;
        app.propText(label, "{s}", .{where}, 10 + k);
        app.popGroup(saved);
    }
    // What it holds.
    var runs: usize = 0;
    var tiles: usize = 0;
    var words: usize = 0;
    for (f.items.items) |item| switch (item.what) {
        .run => |r| {
            runs += 1;
            var it = std.mem.tokenizeAny(u8, r.content, " \t\n");
            while (it.next()) |_| words += 1;
        },
        .tile => tiles += 1,
        else => {},
    };
    if (tiles > 0) app.propText("Holds", "{d} words, {d} tiles", .{ words, tiles }, 3) else app.propText("Holds", "{d} words", .{words}, 3);
    // Where its imported text came from.
    for (f.sources.items, 0..) |src, k| {
        var tb: [24]u8 = undefined;
        app.propText(if (k == 0) "Source" else "", "{s}, {s}", .{ src.uri, app.stamp(&tb, src.imported, ':') }, 40 + k);
    }
    app.actionButton(@src(), "flow.open", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    if (!f.first_order) app.actionButton(@src(), "flow.make-independent", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    if (doc.flow_remove_armed != null and doc.flow_remove_armed.? != id) doc.flow_remove_armed = null;
    const armed = doc.flow_remove_armed != null;
    app.actionButton(@src(), "flow.remove", if (armed) "Remove it and all it holds: press again" else "Remove flow", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A flow's workspace's properties: the flow's, and the editor's text
/// size (real points on the screen).
pub fn galleyProperties(pi: Parent, ri: usize) void {
    {
        const saved = app.pushGroup("flow-editor");
        defer app.popGroup(saved);
        if (canvas_grids.numberProp(app.asElement("flow-editor.text-size"), flow_editor_pt, 6, 48, 1)) |v| setFlowEditorPt(@floatCast(v));
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 });
            defer row.deinit();
            app.propName(app.asElement("flow-editor.markup"));
            const names = [_][]const u8{ "LaTeX-style", "Markdown (no HTML)", "Typst-style" };
            var choice: usize = @backingInt(flow_editor_markup);
            if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 3 })) setFlowEditorMarkup(@fromBackingInt(@intCast(choice)));
        }
    }
    if (doc.state.model.trackFlow(pi, ri)) |f| flowProperties(f.id);
}
