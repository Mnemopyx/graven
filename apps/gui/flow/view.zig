const std = @import("std");
const pointer_menu = @import("../pointer_menu.zig");
const signals = @import("../signals.zig");
const table_view = @import("table.zig");
const flow_caret = @import("caret.zig");
const title_bar = @import("../title_bar.zig");
const dvui = @import("dvui");
const text_cursor = @import("../text_cursor.zig");
const redraw = @import("../redraw.zig");
const glyphic = @import("graven_glyphic");
const layout = @import("graven_layout");
const display = @import("../display.zig");
const docviews = @import("graven_ui").views;
const accepted = @import("../fields.zig");
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const canvas_colours = @import("../canvas/colours.zig");
const style_props = @import("../style_props.zig");
const browser_pane = @import("../browser_pane.zig");
const doc = @import("../doc.zig");
const curves = @import("../curves.zig");
const writing = @import("../writing.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_paint = @import("../canvas/paint.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_arrays = @import("../canvas/arrays.zig");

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
/// `flow_editor.markup`: latex, markdown, typst, native or none); each flow
/// keeps its own, chosen when it is made.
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
    for (m.styles.items) |st| if (std.mem.eql(u8, doc.state.model.nameOf(st), flow_editor_style_name)) {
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
    return doc.shown_space < doc.state.model.spaces.items.len and doc.state.model.spaces.items[doc.shown_space].galley.obj() != null;
}

/// The flow workspace's margin round its content, natural pixels.
const galley_margin: f32 = 28;

/// The galley's text, as DVUI lays it out: where each flow item starts in
/// it (its gap's space before), for the flow cursor both ways.
var galley_text: std.ArrayList(u8) = .empty;
/// What the galley laid out last frame (its text, spans, size, width), hashed.
var galley_layout_key: u64 = 0;

/// Where in the flow each byte shown is (item, offset into its markup).
var galley_pos: std.ArrayList(layout.model.FlowPos) = .empty;

const GalleySpan = struct {
    from: usize,
    to: usize,
    kind: enum { text, equation, tile, table, math },
    /// A `.math` span: its source in its item's run (bytes `mfrom` on,
    /// `mlen` long; all math when `whole`, an equation run), its width
    /// in the layout's units and the size of its first stand-in space
    /// over the body's (tall math makes its line taller).
    mfrom: u32 = 0,
    mlen: u32 = 0,
    whole: bool = false,
    mwidth: f32 = 0,
    mscale: f32 = 1,
    italic: bool = false,
    bold: bool = false,
    marks: glyphic.Marks = .{},
    /// Markup's own characters (a tag, a delimiter, an escape's
    /// backslash), shown in the cursor's paragraph only, dimmed.
    syntax: bool = false,
    /// The heading level of its paragraph (0: body text).
    level: u8 = 0,
};

/// A heading level's size in the galley, over the body's (as the heading
/// styles a flow style is given are made: `Model.addHeadingStyles`).
fn headingScale(level: u8) f32 {
    return switch (level) {
        1 => 1.6,
        2 => 1.3,
        3 => 1.12,
        else => 1,
    };
}

/// Text `t` shown at flow position `pos` (every byte of it), as a span.
fn galleyPut(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), t: []const u8, pos: layout.model.FlowPos, kind: @FieldType(GalleySpan, "kind")) !void {
    const from = galley_text.items.len;
    try galley_text.appendSlice(a, t);
    for (t) |_| try galley_pos.append(a, pos);
    try spans.append(a, .{ .from = from, .to = galley_text.items.len, .kind = kind });
}

/// Markup characters `src[at..at + len]` of item `index` shown as they
/// are written (the cursor's paragraph: Mnemopyx, 2026-12-17, as Joplin
/// shows them), a span of their own.
fn galleySyntax(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), index: usize, src: []const u8, at: usize, len: usize) !void {
    const from = galley_text.items.len;
    try galley_text.appendSlice(a, src[at .. at + len]);
    for (0..len) |k| try galley_pos.append(a, .{ .index = index, .offset = @intCast(at + k) });
    try spans.append(a, .{ .from = from, .to = galley_text.items.len, .kind = .text, .syntax = true });
}

/// The galley's body font while its spans are made (math is measured in
/// it), and the flow's markup language.
var galley_font: dvui.Font = undefined;
var galley_syntax: layout.model.Markup = .latex;

/// The render of math `src` (an equation run's whole source, or what is
/// between a pair of dollars) as the canvas sets plain math, and its
/// scale to the layout's units.
fn mathRender(src: []const u8, whole: bool) ?struct { r: *const layout.Render, gs: f64 } {
    const labels = if (doc.state.labels) |*l| l else return null;
    const style = layout.Labels.plain_style;
    const st = labels.context(style) orelse return null;
    if (!(st.cap_height > 0)) return null;
    const markup = if (whole) src else std.fmt.allocPrint(dvui.currentWindow().arena(), "${s}$", .{src}) catch return null;
    const r = (labels.lineIn(style, markup, if (galley_syntax == .typst) .typst else .latex, whole) catch return null) orelse return null;
    // The body's cap height (a DVUI font's size is its cap height).
    return .{ .r = r, .gs = galley_font.size / st.cap_height };
}

const hair = "\u{200A}";
/// Lines made taller by set math, last frame (physical pixels).
var galley_tall: [32]dvui.Rect.Physical = undefined;
var galley_n_tall: usize = 0;

/// Math `src[from..from + len]` of item `index` typeset in place: hair
/// spaces stand in for it in the text (as wide as it is set, the first
/// as tall), drawn over once laid out. Its source as text when it does
/// not set.
fn galleyMath(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), index: usize, src: []const u8, from: usize, len: usize, whole: bool) !void {
    const m = mathRender(src[from .. from + len], whole) orelse {
        const start = galley_text.items.len;
        try galley_text.appendSlice(a, src[from .. from + len]);
        for (0..len) |k| try galley_pos.append(a, .{ .index = index, .offset = @intCast(from + k) });
        try spans.append(a, .{ .from = start, .to = galley_text.items.len, .kind = .equation });
        return;
    };
    const d = m.r.design;
    const w: f32 = @floatCast((d.x1 - d.x0) * m.gs);
    const above: f32 = @floatCast(@max(0, -d.y0) * m.gs);
    const below: f32 = @floatCast(@max(0, d.y1) * m.gs);
    var asc: f32 = 0;
    const lh = galley_font.textSizeEx("Xg", .{ .ascent_out = &asc }).h;
    const scale = @max(1, @max(above / @max(asc, 1), below / @max(lh - asc, 1)));
    const hw = galley_font.textSize(hair).w;
    const first_w = galley_font.withSize(galley_font.size * scale).textSize(hair).w;
    const rest: usize = if (hw > 0) @intFromFloat(@max(0, @round((w - first_w) / hw))) else 0;
    const start = galley_text.items.len;
    // Its stand-ins all at the math's start (a click there puts the
    // caret on its source).
    const at: u32 = @intCast(if (whole) from else from -| 1);
    for (0..rest + 1) |_| {
        try galley_text.appendSlice(a, hair);
        for (0..hair.len) |_| try galley_pos.append(a, .{ .index = index, .offset = at });
    }
    try spans.append(a, .{ .from = start, .to = galley_text.items.len, .kind = .math, .mfrom = @intCast(from), .mlen = @intCast(len), .whole = whole, .mwidth = w, .mscale = scale });
}

/// The closing dollar of math opening at `src[i]` (an unescaped `$`),
/// or null when none closes it.
fn mathClose(src: []const u8, i: usize) ?usize {
    var j = i + 1;
    while (j < src.len) : (j += 1) {
        if (src[j] == '\\') {
            j += 1;
            continue;
        }
        if (src[j] == '$') return j;
    }
    return null;
}

/// A piece of markup in a run: a tag or delimiter opening or closing a
/// group, or an escape; and its partner (an opening's closing).
const Ev = struct { at: usize, len: usize, kind: enum { open, close, escape }, partner: ?usize = null };

/// Which of a run's markup pieces show, the cursor at `cur` in it
/// (Mnemopyx, 2026-12-17, as Joplin: only the markup of the group the
/// cursor is in, from its opening to its closing, and an escape the
/// cursor is at).
fn shownEvents(a: std.mem.Allocator, evs: []Ev, cur: ?u32) ![]bool {
    const show = try a.alloc(bool, evs.len);
    @memset(show, false);
    const c = cur orelse return show;
    for (evs, show) |e, *sh| switch (e.kind) {
        .escape => sh.* = c >= e.at and c <= e.at + e.len + 1,
        .open, .close => {
            const o = if (e.kind == .open) e else if (e.partner) |p| evs[p] else e;
            const cl: ?Ev = if (e.kind == .close) e else if (e.partner) |p| evs[p] else null;
            const end = if (cl) |x| x.at + x.len else std.math.maxInt(usize);
            sh.* = c >= o.at and c <= end;
        },
    };
    return show;
}

/// A Markdown or Typst run's delimiters and escapes, paired, in the
/// order `galleyDelimited` meets them.
fn delimitedEvents(a: std.mem.Allocator, src: []const u8, markup: layout.model.Markup) ![]Ev {
    var evs: std.ArrayList(Ev) = .empty;
    var open_it: ?usize = null;
    var open_bf: ?usize = null;
    var i: usize = 0;
    var math = false;
    while (i < src.len) {
        const c = src[i];
        if (!math and (c == '*' or c == '_')) {
            const double = markup == .markdown and i + 1 < src.len and src[i + 1] == c;
            const in_word = markup == .markdown and c == '_' and i > 0 and std.ascii.isAlphanumeric(src[i - 1]) and i + 1 < src.len and std.ascii.isAlphanumeric(src[i + 1]);
            if (!in_word) {
                const is_bold = if (markup == .typst) c == '*' else double;
                const n: usize = if (double) 2 else 1;
                const slot = if (is_bold) &open_bf else &open_it;
                if (slot.*) |o| {
                    evs.items[o].partner = evs.items.len;
                    try evs.append(a, .{ .at = i, .len = n, .kind = .close, .partner = o });
                    slot.* = null;
                } else {
                    slot.* = evs.items.len;
                    try evs.append(a, .{ .at = i, .len = n, .kind = .open });
                }
                i += n;
                continue;
            }
        }
        if (c == '$') math = !math;
        if (!math and c == '\\' and i + 1 < src.len) {
            try evs.append(a, .{ .at = i, .len = 1, .kind = .escape });
            i += 2;
            continue;
        }
        i += 1;
    }
    return evs.items;
}

/// A LaTeX-style run's tags, braces and escapes, paired, in the order
/// `galleyRun` meets them.
fn latexEvents(a: std.mem.Allocator, src: []const u8) ![]Ev {
    var evs: std.ArrayList(Ev) = .empty;
    var stack: [32]usize = undefined;
    var depth: usize = 0;
    var i: usize = 0;
    var math = false;
    while (i < src.len) {
        const opens: ?usize = if (math) null else for (latex_tags) |t| {
            if (std.mem.startsWith(u8, src[i..], t[0])) break t[0].len;
        } else null;
        if (opens) |n| {
            if (depth < stack.len) {
                stack[depth] = evs.items.len;
                depth += 1;
            }
            try evs.append(a, .{ .at = i, .len = n, .kind = .open });
            i += n;
            continue;
        }
        if (!math and src[i] == '}' and depth > 0) {
            depth -= 1;
            const o = stack[depth];
            evs.items[o].partner = evs.items.len;
            try evs.append(a, .{ .at = i, .len = 1, .kind = .close, .partner = o });
            i += 1;
            continue;
        }
        if (src[i] == '$') math = !math;
        if (!math and src[i] == '\\' and i + 1 < src.len and !std.ascii.isAlphabetic(src[i + 1])) {
            try evs.append(a, .{ .at = i, .len = 1, .kind = .escape });
            i += 2;
            continue;
        }
        i += 1;
    }
    return evs.items;
}

const LatexOpen = enum { italic, bold, plain };
const latex_tags = [_]struct { []const u8, LatexOpen }{
    .{ "\\emph{", .italic },      .{ "\\textit{", .italic }, .{ "\\strong{", .bold },
    .{ "\\textbf{", .bold },      .{ "\\textrm{", .plain },  .{ "\\textup{", .plain },
    .{ "\\textnormal{", .plain }, .{ "{", .plain },
};

/// A Markdown or Typst run (item `index`) as shown: its emphasis
/// delimiters read (Markdown `*`/`_` italic, `**`/`__` bold; Typst `_`
/// italic, `*` bold) and left out, an escaped character as itself.
fn galleyDelimited(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), index: usize, src: []const u8, markup: layout.model.Markup, cur: ?u32) !void {
    const fa = dvui.currentWindow().arena();
    const show = try shownEvents(fa, try delimitedEvents(fa, src, markup), cur);
    var ek: usize = 0;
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
                const n: usize = if (double) 2 else 1;
                // An opening delimiter shown in the face it opens; a
                // closing one in the face it closes.
                if (ek < show.len and show[ek]) try galleySyntax(a, spans, index, src, i, n);
                ek += 1;
                if (is_bold) bold = !bold else italic = !italic;
                i += n;
                span_from = galley_text.items.len;
                continue;
            }
        }
        if (markup == .typst and !math and c == '$') if (mathClose(src, i)) |j| {
            const inside = if (cur) |cc| cc >= i and cc <= j + 1 else false;
            if (!inside and j > i + 1) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = italic, .bold = bold });
                try galleyMath(a, spans, index, src, i + 1, j - i - 1, false);
                span_from = galley_text.items.len;
                i = j + 1;
                continue;
            }
        };
        if (c == '$') math = !math;
        if (!math and c == '\\' and i + 1 < src.len) {
            const raw = ek < show.len and show[ek];
            ek += 1;
            if (raw) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = italic, .bold = bold });
                try galleySyntax(a, spans, index, src, i, 1);
                span_from = galley_text.items.len;
                try galley_text.append(a, src[i + 1]);
                try galley_pos.append(a, .{ .index = index, .offset = @intCast(i + 1) });
                i += 2;
                continue;
            }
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
fn galleyRun(a: std.mem.Allocator, spans: *std.ArrayList(GalleySpan), index: usize, r: layout.model.Run, markup: layout.model.Markup, cur: ?u32) !void {
    const src = r.content;
    // An equation typeset, unless the cursor is in it (then its source).
    if (r.equation and cur == null and (markup == .latex or markup == .typst) and src.len > 0) return galleyMath(a, spans, index, src, 0, src.len, true);
    if (r.equation) {
        const from = galley_text.items.len;
        try galley_text.appendSlice(a, src);
        for (0..src.len) |k| try galley_pos.append(a, .{ .index = index, .offset = @intCast(k) });
        try spans.append(a, .{ .from = from, .to = galley_text.items.len, .kind = .equation });
        return;
    }
    switch (markup) {
        .latex => {},
        .markdown, .typst => return galleyDelimited(a, spans, index, src, markup, cur),
        .native, .none => {
            // No markup: every byte as itself; a Native run's marks as
            // the face's italic and bold, its rules and scripts.
            const from = galley_text.items.len;
            try galley_text.appendSlice(a, src);
            for (0..src.len) |k| try galley_pos.append(a, .{ .index = index, .offset = @intCast(k) });
            const mk: @TypeOf(r.marks) = if (markup == .native) r.marks else .{};
            try spans.append(a, .{ .from = from, .to = galley_text.items.len, .kind = .text, .italic = mk.emphasis, .bold = mk.strong, .marks = mk });
            return;
        },
    }
    const Open = LatexOpen;
    const fa = dvui.currentWindow().arena();
    const show = try shownEvents(fa, try latexEvents(fa, src), cur);
    var ek: usize = 0;
    var stack: [32]Open = undefined;
    var depth: usize = 0;
    var span_from = galley_text.items.len;
    var it_on = false;
    var bf_on = false;
    var i: usize = 0;
    var math = false;
    while (i < src.len) {
        const opens: ?struct { usize, Open } = if (math) null else for (latex_tags) |t| {
            if (std.mem.startsWith(u8, src[i..], t[0])) break .{ t[0].len, t[1] };
        } else null;
        const closes = !math and src[i] == '}' and depth > 0;
        if (opens != null or closes) {
            const raw = ek < show.len and show[ek];
            ek += 1;
            if (raw) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = it_on, .bold = bf_on });
                try galleySyntax(a, spans, index, src, i, if (opens) |o| o[0] else 1);
                span_from = galley_text.items.len;
            }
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
        // Math between dollars typeset, unless the cursor is in it
        // (then its source, as written).
        if (!math and src[i] == '$') if (mathClose(src, i)) |j| {
            const inside = if (cur) |c| c >= i and c <= j + 1 else false;
            if (!inside and j > i + 1) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = it_on, .bold = bf_on });
                try galleyMath(a, spans, index, src, i + 1, j - i - 1, false);
                span_from = galley_text.items.len;
                i = j + 1;
                continue;
            }
        };
        if (src[i] == '$') math = !math;
        // An escaped character (\%, \{): the character.
        if (!math and src[i] == '\\' and i + 1 < src.len and !std.ascii.isAlphabetic(src[i + 1])) {
            const raw = ek < show.len and show[ek];
            ek += 1;
            if (raw) {
                if (galley_text.items.len > span_from) try spans.append(a, .{ .from = span_from, .to = galley_text.items.len, .kind = .text, .italic = it_on, .bold = bf_on });
                try galleySyntax(a, spans, index, src, i, 1);
                span_from = galley_text.items.len;
                try galley_text.append(a, src[i + 1]);
                try galley_pos.append(a, .{ .index = index, .offset = @intCast(i + 1) });
                i += 2;
                continue;
            }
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

/// The byte the cursor was put at, to see the layout move it.
var galley_set_byte: usize = 0;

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
/// flow cursor does the editing, by the lines shown (`galleyStops`); a
/// click moves it through the layout.
/// The galley's body font (the editor's face at its size).
fn galleyBodyFont() dvui.Font {
    return dvui.themeGet().font_body.withFamily(app.editor_face_family).withSize(galleyFontSize());
}

/// The galley text's width, in the layout's units: the box less its
/// margins (and the part a pane covers).
fn galleyTextWidth(box: *dvui.BoxWidget) f32 {
    const ns = dvui.windowNaturalScale();
    const free = if (doc.canvas_free) |cf| cf.free else box.data().contentRectScale().r;
    const content = box.data().contentRectScale().r;
    const m: f32 = galley_margin;
    const left = m + (free.x - content.x) / ns;
    const right = m + ((content.x + content.w) - (free.x + free.w)) / ns;
    return @max(40, box.data().contentRect().w - left - right - 2);
}

pub fn drawGalley(box: *dvui.BoxWidget, area: dvui.Rect.Physical, active: bool) void {
    // A page to write on: the paper colour, nothing of the canvas.
    area.fill(.{}, .{ .color = .{ .color = canvas_colours.now.page } });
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
    var level: u8 = if (doc.state.model.trackFlow(g, 0)) |f| @backingInt(f.first_kind) else 0;
    galley_font = dvui.themeGet().font_body.withFamily(app.editor_face_family).withSize(galleyFontSize());
    galley_syntax = doc.state.model.markupOf(g, 0);
    // Markup shows where the cursor is, only for the groups it is in
    // (a tag's opening to its closing, an escape it is at), the rest
    // formatted (Mnemopyx, 2026-12-17: as recent Joplin does).
    const cur_item: ?usize, const cur_offset: ?u32 = blk: {
        const c = writing.flow() orelse break :blk .{ null, null };
        if (!c.parent.eql(g) or c.region != 0) break :blk .{ null, null };
        // At a run's very start the cursor may be held by the item
        // before it (its end); the run it is in is the one at its index.
        break :blk .{ c.index, c.offset };
    };
    for (items, 0..) |it, i| {
        const spans_before = spans.items.len;
        // Its spans take its paragraph's level; a separator's (shown as
        // a line's end) is the paragraph it ends, the next takes its kind.
        defer if (it.what == .paragraph) {
            level = @backingInt(it.what.paragraph.kind);
        };
        defer for (spans.items[spans_before..]) |*sp| {
            sp.level = level;
        };
        if (it.gap > 0 and i > 0 and !items[i - 1].breaks()) {
            // The gap's space: at the end of what is before it.
            const before: u32 = if (items[i - 1].what == .run) @intCast(items[i - 1].what.run.content.len) else 0;
            galleyPut(a, &spans, " ", .{ .index = i - 1, .offset = before }, .text) catch return;
        }
        switch (it.what) {
            .run => |r| galleyRun(a, &spans, i, r, doc.state.model.markupOf(g, 0), if (cur_item == i) cur_offset else null) catch return,
            .tile => galleyPut(a, &spans, "\u{25A1}", .{ .index = i }, .tile) catch return,
            .hard_break, .paragraph => galleyPut(a, &spans, "\n", .{ .index = i }, .text) catch return,
            // A table: a line as tall as its grid, held by a space, the
            // grid drawn over it.
            .table => {
                // As many lines as its grid is tall (laid out below).
                const tg = table_view.layGalleyTable(dvui.currentWindow().arena(), it.what.table, i, galleyBodyFont(), galleyTextWidth(box)) catch return;
                const lh = galleyBodyFont().lineHeight();
                const n: usize = @max(1, @as(usize, @intFromFloat(@ceil(tg.height() / lh - 1e-3))));
                const from = galley_text.items.len;
                galleyPut(a, &spans, " ", .{ .index = i }, .table) catch return;
                for (1..n) |_| {
                    galley_text.append(a, '\n') catch return;
                    galley_pos.append(a, .{ .index = i }) catch return;
                }
                spans.items[spans.items.len - 1].to = galley_text.items.len;
                _ = from;
            },
        }
    }

    // The flow cursor's place in it, and the selection's.
    const in_galley = if (writing.flow()) |c| c.parent.eql(g) and c.region == 0 else false;
    if (in_galley) {
        const c = writing.flow().?;
        const at = byteOf(c.index, c.offset);
        galley_set_byte = at;
        galley_sel.cursor = at;
        galley_sel.start = at;
        galley_sel.end = at;
        if (writing.selection()) |sel| {
            galley_sel.start = byteOf(sel[0].index, sel[0].offset);
            galley_sel.end = byteOf(sel[1].index, sel[1].offset);
        }
    }

    const ns = dvui.windowNaturalScale();
    const font = dvui.themeGet().font_body.withFamily(app.editor_face_family).withSize(galleyFontSize());
    const ink = canvas_colours.now.ink; // the paper's own ink, whatever the chrome's scheme
    var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    const free = if (doc.canvas_free) |cf| cf.free else box.data().contentRectScale().r;
    const content = box.data().contentRectScale().r;
    const m: f32 = galley_margin;
    const left = m + (free.x - content.x) / ns;
    const right = m + ((content.x + content.w) - (free.x + free.w)) / ns;
    // What a pane covers at the bottom: the last lines scroll clear of it.
    const under = @max(0, (content.y + content.h) - (free.y + free.h)) / ns;
    // The same text, spans, size and width as last frame: DVUI lays out
    // only what shows (a long flow laid out whole each frame took seconds
    // a key).
    // Its tables laid out across the text's width.
    const fa = dvui.currentWindow().arena();
    const text_w: f32 = galleyTextWidth(box);
    var tables: std.ArrayList(table_view.GalleyTable) = .empty;
    for (spans.items) |sp| if (sp.kind == .table) {
        const ti = galley_pos.items[sp.from].index;
        const g_t = table_view.layGalleyTable(fa, items[ti].what.table, ti, font, text_w) catch continue;
        tables.append(fa, g_t) catch {};
    };
    var h = std.hash.Wyhash.init(0);
    h.update(galley_text.items);
    h.update(std.mem.sliceAsBytes(spans.items));
    for (tables.items) |tg| h.update(std.mem.sliceAsBytes(tg.ys));
    h.update(std.mem.asBytes(&[_]f32{ font.size, left, right, under, box.data().contentRect().w }));
    const layout_key = h.final();
    const same_layout = layout_key == galley_layout_key;
    galley_layout_key = layout_key;
    // DVUI hit-tests each piece of text in its own height from its line's
    // top, so on a line made taller by set math a click low on the line
    // misses the ordinary text: such a click is moved up into it.
    for (dvui.events()) |*e| {
        if (e.evt != .mouse) continue;
        const mp = &e.evt.mouse.p;
        for (galley_tall[0..galley_n_tall]) |band| if (mp.x >= band.x and mp.x <= band.x + band.w and mp.y >= band.y + band.h * 0.3 and mp.y <= band.y + band.h) {
            mp.y = band.y + band.h * 0.3;
            break;
        };
    }
    galley_n_tall = 0;
    var tl = dvui.textLayout(@src(), .{ .selection = &galley_sel, .break_lines = true, .focused = active and in_galley and writing.cell() == null, .cache_layout = same_layout }, .{
        .expand = .both,
        .margin = .{ .x = left, .y = m, .w = right, .h = m + under },
        .padding = .{},
        .font = font,
        .color_text = .{ .color = ink },
        .background = false,
    });
    galley_pieces.clearRetainingCapacity();
    galley_wrap = tl.data().contentRect().w;
    // Heading paragraphs: a tag in the left margin at their first line.
    var tags: [64]struct { y: f32, level: u8 } = undefined;
    var n_tags: usize = 0;
    var line_start = true;
    var table_k: usize = 0;
    var table_rs: [32]dvui.RectScale = undefined;
    // DVUI puts its cursor at the line's top, not on the baseline the
    // text sits on: a line made taller (set math) left it floating above.
    var caret_dy: f32 = 0;
    for (spans.items) |sp| {
        const t = galley_text.items[sp.from..sp.to];
        const seen_before = tl.cursor_seen;
        defer if (!seen_before and tl.cursor_seen) {
            var f = font;
            if (sp.level > 0) f = f.withSize(font.size * headingScale(sp.level));
            var asc: f32 = 0;
            _ = f.textSizeEx("x", .{ .ascent_out = &asc });
            caret_dy = @max(0, @max(tl.current_line_ascent, tl.current_line_ascent_recorded) - asc);
        };
        if (line_start and sp.level > 0 and n_tags < tags.len) {
            tags[n_tags] = .{ .y = tl.insert_pt.y, .level = sp.level };
            n_tags += 1;
        }
        if (t.len > 0) line_start = t[t.len - 1] == '\n';
        // Lit where it just changed (`signals`).
        const wash: ?dvui.ColorOrGradient = if (sp.from < galley_pos.items.len and galley_pos.items[sp.from].index < items.len) (if (signals.wash(items[galley_pos.items[sp.from].index].id)) |w| .{ .color = w } else null) else null;
        switch (sp.kind) {
            .text => if (sp.syntax) {
                var f = font;
                if (sp.level > 0) f = f.withSize(font.size * headingScale(sp.level));
                putText(tl, t, .{ .font = f, .color_text = .{ .color = ink.opacity(0.42) }, .color_fill = wash });
            } else {
                var f = font;
                if (sp.level > 0) f = f.withSize(font.size * headingScale(sp.level)).withWeight(.bold);
                if (sp.italic) f = f.withStyle(.italic);
                if (sp.bold) f = f.withWeight(.bold);
                if (sp.marks.underline) f = f.withUnderline(.{ .thick = 0.07 });
                if (sp.marks.strike) f = f.withStrike(.{ .thick = 0.07 });
                if (sp.marks.script == .none) {
                    putText(tl, t, .{ .font = f, .color_fill = wash });
                } else galleyScript(tl, t, f, sp.marks.script == .sup, ink);
            },
            .math => {
                const run = items[galley_pos.items[sp.from].index].what.run;
                const src = run.content[sp.mfrom .. sp.mfrom + sp.mlen];
                var f0 = font;
                if (sp.level > 0) f0 = f0.withSize(font.size * headingScale(sp.level));
                const clear: dvui.Color = ink.opacity(0);
                putText(tl, t[0..hair.len], .{ .font = f0.withSize(f0.size * sp.mscale), .color_text = .{ .color = clear } });
                if (sp.mscale > 1 and galley_n_tall < galley_tall.len) {
                    // The line's top to the bottom of ordinary text on it,
                    // as a band a click is moved into (see above).
                    const top = tl.screenRectScale(.{ .x = 0, .y = tl.insert_pt.y, .w = text_w, .h = f0.withSize(f0.size * sp.mscale).lineHeight() });
                    galley_tall[galley_n_tall] = top.r;
                    galley_n_tall += 1;
                }
                if (t.len > hair.len) putText(tl, t[hair.len..], .{ .font = f0, .color_text = .{ .color = clear } });
                const mr = mathRender(src, sp.whole) orelse continue;
                const base = tl.insert_pt.y + @max(tl.current_line_ascent, tl.current_line_ascent_recorded);
                const w = f0.withSize(f0.size * sp.mscale).textSize(t[0..hair.len]).w + f0.textSize(t[hair.len..]).w;
                const at = tl.screenRectScale(.{ .x = tl.insert_pt.x - w, .y = base, .w = w, .h = 1 });
                const gs = mr.gs * at.s;
                const fr: canvas_paint.PxFrame = .{ .ox = at.r.x - mr.r.design.x0 * gs, .oy = at.r.y, .s = gs };
                if (wash) |tint| (dvui.Rect.Physical{ .x = at.r.x, .y = at.r.y - @as(f32, @floatCast(mr.r.design.y1 * gs)), .w = at.r.w, .h = @floatCast(mr.r.design.height() * gs) }).fill(.{}, .{ .color = tint });
                const from_atlas = canvas_paint.drawRenderGlyphs(area, mr.r, fr, ink);
                const flat = doc.state.flat.getWith(mr.r, app.faceTable(), from_atlas, curves.through(area, fr)) catch &.{};
                for (flat) |piece| {
                    const color: dvui.Color = switch (piece.kind) {
                        .ink => ink,
                        .faint => ink.opacity(0.35),
                        .placeholder => canvas_colours.now.placeholder.opacity(0.7),
                    };
                    canvas_paint.fill(piece.drawn, .{ .flat = color });
                }
            },
            .equation => putText(tl, t, .{ .font = dvui.themeGet().font_mono.withSize(font.size * 1.2), .color_text = .{ .color = canvas_colours.now.construction } }),
            .tile => putText(tl, t, .{ .color_text = .{ .color = canvas_colours.now.construction } }),
            .table => {
                if (table_k < tables.items.len and table_k < table_rs.len) {
                    const tg = tables.items[table_k];
                    table_rs[table_k] = tl.screenRectScale(.{ .x = 0, .y = tl.insert_pt.y, .w = text_w, .h = tg.height() });
                    putText(tl, t, .{ .color_text = .{ .color = ink.opacity(0) } });
                } else putText(tl, t, .{});
                table_k += 1;
            },
        }
    }
    if (!tl.cursor_seen) {
        var asc: f32 = 0;
        _ = font.textSizeEx("x", .{ .ascent_out = &asc });
        caret_dy = @max(0, @max(tl.current_line_ascent, tl.current_line_ascent_recorded) - asc);
    }
    tl.addTextDone(.{});
    galley_line = tl.line;
    // The tags' places on screen, drawn once the layout (which clips to
    // its own lines) is done.
    const tag_font = dvui.themeGet().font_body.withSize(font.size * 0.62).withWeight(.bold);
    var tag_rs: [tags.len]dvui.RectScale = undefined;
    for (tags[0..n_tags], tag_rs[0..n_tags]) |tg, *rs| {
        const sz = tag_font.textSize("H0");
        const asc = font.size * headingScale(tg.level) * 0.95;
        rs.* = tl.screenRectScale(.{ .x = -sz.w - 8, .y = tg.y + asc - sz.h * 0.6, .w = sz.w, .h = sz.h });
    }
    // The cursor, as the canvas draws it.
    if (active and in_galley and galley_sel.empty() and writing.cell() == null) {
        var cr = tl.cursor_rect.plus(.{ .x = -1 });
        cr.y += caret_dy;
        cr.w = 2;
        const rs = tl.screenRectScale(cr);
        // (Its line's height over plain text's: a heading's size.)
        var look = text_cursor.lookAt(writing.flow().?);
        look.stem = text_cursor.stemOf(if (look.bold) font.withWeight(.bold) else font, rs.s * tl.cursor_rect.h / font.lineHeight());
        // Whole at a line's start too, where half of it is in the margin.
        const was = dvui.clipGet();
        defer dvui.clipSet(was);
        dvui.clipSet(area.intersect(dvui.windowRectPixels()));
        text_cursor.down(rs.r, look);
    }
    // Moved since it was last shown: brought into view, clear of the panes.
    if (active and in_galley and writing.cell() == null) {
        if (galley_sel.cursor != galley_seen_byte) {
            var cr = tl.cursor_rect;
            cr.h += under;
            dvui.scrollTo(.{ .screen_rect = tl.screenRectScale(cr).r, .over_scroll = true });
        }
        galley_seen_byte = galley_sel.cursor;
    }
    tl.deinit();
    // The tables' grids, over the lines that hold them.
    const shown_tables = @min(table_k, tables.items.len, table_rs.len);
    for (tables.items[0..shown_tables], table_rs[0..shown_tables]) |tg, rs| {
        const editing: ?writing.Cell = if (writing.cell()) |ce| (if (ce.parent.eql(g) and ce.region == 0 and ce.index == tg.index) ce else null) else null;
        table_view.drawGalleyTable(tg, items[tg.index].what.table, rs, font, ink, ink.opacity(0.45), canvas_colours.now.selected.opacity(0.14), if (active) editing else null);
    }
    for (tags[0..n_tags], tag_rs[0..n_tags]) |tg, rs| {
        var buf: [4]u8 = undefined;
        const label = std.fmt.bufPrint(&buf, "H{d}", .{tg.level}) catch continue;
        dvui.renderText(.{ .font = tag_font, .text = label, .rs = rs, .color = canvas_colours.now.construction }) catch {};
    }
    // A right-click, or a touch held still: the pop-up at the pointer
    // (pointer_menu.zig), its Edit commands acting at the caret.
    for (dvui.events()) |*e| if (e.evt == .mouse and area.contains(e.evt.mouse.p)) {
        const me = e.evt.mouse;
        if (me.action == .press and me.button == .right) {
            e.handled = true;
            pointer_menu.open(doc.state.context, me.p, .view, true);
        } else if (me.button.touch()) switch (me.action) {
            .press => pointer_menu.holdBegin(me.p),
            .motion => pointer_menu.holdMoved(me.p),
            .release => pointer_menu.holdEnd(),
            else => {},
        };
    };
    // The keyboard stays the canvas's (Graven's flow keys), whatever in
    // the galley a press gave it to.
    for (dvui.events()) |e| if (e.evt == .mouse and e.evt.mouse.action == .press and area.contains(e.evt.mouse.p)) {
        if (dvui.focusedWidgetId() != box.data().id) dvui.focusWidget(box.data().id, null, null);
        if (!in_galley) {
            writing.put(.{ .parent = g, .region = 0, .index = items.len });
            doc.state.context = .{ .region = .{ .parent = g, .region = 0 } };
        }
        break;
    };
    // Held and moved, it selects in the cell it went into.
    const in_cell = cell_drag;
    for (dvui.events()) |*e| if (cell_drag and e.evt == .mouse) switch (e.evt.mouse.action) {
        .release => cell_drag = false,
        .motion => if (writing.cell()) |ce| {
            for (tables.items[0..shown_tables], table_rs[0..shown_tables]) |tg, rs| {
                if (tg.index != ce.index or ce.cell >= (tg.ys.len - 1) * (tg.xs.len - 1)) continue;
                const p = e.evt.mouse.p;
                writing.act(.{ .byte = .{ .at = table_view.offsetAt(tg, items[tg.index].what.table, font, ce.cell, (p.x - rs.r.x) / rs.s, (p.y - rs.r.y) / rs.s), .select = true } });
            }
            redraw.ask();
        },
        else => {},
    };
    if (in_cell) {
        // (The layout under the table would select too.)
        galley_sel.cursor = galley_set_byte;
        galley_sel.start = galley_set_byte;
        galley_sel.end = galley_set_byte;
    }
    // A click in a table's grid: the caret into the cell clicked (not
    // where the layout put its cursor). Elsewhere: out of the table.
    for (dvui.events()) |e| if (e.evt == .mouse and e.evt.mouse.action == .press and area.contains(e.evt.mouse.p)) {
        const p = e.evt.mouse.p;
        var hit = false;
        for (tables.items[0..shown_tables], table_rs[0..shown_tables]) |tg, rs| {
            if (!rs.r.contains(p)) continue;
            const cell = tg.cellAt((p.x - rs.r.x) / rs.s, (p.y - rs.r.y) / rs.s) orelse continue;
            const at = table_view.offsetAt(tg, items[tg.index].what.table, font, @intCast(cell), (p.x - rs.r.x) / rs.s, (p.y - rs.r.y) / rs.s);
            // Shift: from where the caret is, in the same cell.
            const same = if (writing.cell()) |ce| ce.index == tg.index and ce.cell == cell else false;
            if (same and e.evt.mouse.mod.shift()) writing.act(.{ .byte = .{ .at = at, .select = true } }) else writing.enterCell(.{ .parent = g, .region = 0, .index = tg.index, .cell = @intCast(cell), .offset = at });
            cell_drag = true;
            hit = true;
        }
        if (hit) {
            galley_sel.cursor = galley_set_byte;
            galley_sel.start = galley_set_byte;
            galley_sel.end = galley_set_byte;
            redraw.ask();
            return;
        }
        if (writing.cell() != null) if (writing.flow()) |c| writing.put(c);
        break;
    };
    // A click or a line key moved the layout's cursor: the flow cursor follows.
    if (galley_sel.cursor != galley_set_byte or (in_galley and !galley_sel.empty() and writing.selection() == null)) {
        // Never inside a tag: a click on markup's own characters puts the
        // caret just past them (an opening tag: at its content).
        for (spans.items) |sp| if (sp.syntax and galley_sel.cursor > sp.from and galley_sel.cursor < sp.to) {
            const empty = galley_sel.empty();
            galley_sel.cursor = sp.to;
            if (empty) {
                galley_sel.start = sp.to;
                galley_sel.end = sp.to;
            }
            break;
        };
        const c = itemAt(galley_sel.cursor);
        const was = writing.flow();
        doc.state.context = .{ .region = .{ .parent = g, .region = 0 } };
        const from: ?layout.model.FlowPos = if (galley_sel.empty()) null else itemAt(if (galley_sel.cursor == galley_sel.start) galley_sel.end else galley_sel.start);
        writing.select(.{ .parent = g, .region = 0, .index = c.index, .offset = c.offset }, from);
        if (was == null) dvui.focusWidget(box.data().id, null, null);
        redraw.ask();
    }
}

/// Script text `t` in the galley (`f` the run's face): laid out smaller,
/// unseen, where the text goes (so lines, the cursor and selection count
/// it), then drawn over that place raised (`sup`) or lowered off the
/// line's baseline, as on a track.
fn galleyScript(tl: *dvui.TextLayoutWidget, t: []const u8, f: dvui.Font, sup: bool, ink: dvui.Color) void {
    const small = f.withSize(f.size * 0.7);
    putText(tl, t, .{ .font = small, .color_text = .{ .color = ink.opacity(0) } });
    const w = small.textSize(t).w;
    var ascent: f32 = 0;
    _ = small.textSizeEx(t, .{ .ascent_out = &ascent });
    const base = tl.insert_pt.y + @max(tl.current_line_ascent, tl.current_line_ascent_recorded);
    const shift: f32 = if (sup) f.size * 0.45 else -f.size * 0.25;
    const r: dvui.Rect = .{ .x = tl.insert_pt.x - w, .y = base - ascent - shift, .w = w, .h = small.lineHeight() };
    dvui.renderText(.{ .font = small, .text = t, .rs = tl.screenRectScale(r), .color = ink }) catch {};
}

/// Text the galley laid out, `to` its end in it, and the face it is in: what
/// its lines are worked out from again (`galleyStops`).
const Piece = struct { to: usize, font: dvui.Font };
var galley_pieces: std.ArrayList(Piece) = .empty;
/// How wide its lines are, in the layout's units.
var galley_wrap: f32 = 0;
/// The last line DVUI laid out (the first is 0).
var galley_line: usize = 0;

/// The last line as `Lines` breaks them, and as DVUI did: the same, or the
/// caret goes by lines that are not there (a GUI test).
pub fn galleyLastLines() [2]usize {
    var lines: Lines = .{};
    while (lines.next()) |_| {}
    return .{ lines.line, galley_line };
}

/// The pointer went down in a table's cell, and is held.
var cell_drag = false;

/// The caret's byte when it was last drawn.
var galley_seen_byte: usize = 0;

fn putText(tl: *dvui.TextLayoutWidget, t: []const u8, opts: dvui.Options) void {
    const from = if (galley_pieces.getLastOrNull()) |p| p.to else 0;
    galley_pieces.append(std.heap.c_allocator, .{ .to = from + t.len, .font = tl.data().options.override(opts).fontGet() }) catch {};
    tl.addText(t, opts);
}

/// The caret's stops in the galley's flow, on the lines it shows them on:
/// the flow's own (`layout.caret`), each with its line there and how far
/// along it, in the layout's units.
pub fn galleyStops() []const flow_caret.Stop {
    const own = flow_caret.flowStops(.{ .space = doc.shown_space }, 0);
    const key: ShownKey = .{ .own = @intFromPtr(own.ptr), .n = own.len, .revision = doc.state.model.revision, .layout = galley_layout_key, .wrap = galley_wrap };
    if (shown_key) |k| if (std.meta.eql(k, key)) return shown_stops.items;
    const gpa = std.heap.c_allocator;
    shown_stops.clearRetainingCapacity();
    shown_stops.appendSlice(gpa, own) catch return own;
    const sts = shown_stops.items;
    // The byte each stop is at, both in order: one pass over the text.
    var k: usize = 0;
    var b: usize = 0;
    var x: f32 = 0;
    var line: usize = 0;
    var lines: Lines = .{};
    while (lines.next()) |run| {
        if (run.line != line) x = 0;
        line = run.line;
        // The stops in this run (one at its end is the next's).
        while (k < sts.len) : (k += 1) {
            const at = byteFrom(b, sts[k].index, sts[k].offset);
            if (at >= run.to) break;
            const upto = @max(at, b);
            x += run.font.textSize(galley_text.items[b..upto]).w;
            b = upto;
            sts[k].segment = line;
            sts[k].along = x;
        }
        x += run.font.textSize(galley_text.items[b..run.to]).w;
        b = run.to;
    }
    // Those at the text's end: after its last break, on a line of its own.
    if (galley_text.items.len > 0 and galley_text.items[galley_text.items.len - 1] == '\n') {
        line += 1;
        x = 0;
    }
    for (sts[k..]) |*st| {
        st.segment = line;
        st.along = x;
    }
    shown_key = key;
    return sts;
}

const ShownKey = struct { own: usize, n: usize, revision: u64, layout: u64, wrap: f32 };
var shown_key: ?ShownKey = null;
var shown_stops: std.ArrayList(flow_caret.Stop) = .empty;

/// The galley's text a run at a time, each in one face on one line, its
/// lines broken where DVUI's text layout breaks them (`addTextEx`): at the
/// last space that fits, else on to the next line, else where it is full.
const Lines = struct {
    piece: usize = 0,
    at: usize = 0,
    line: usize = 0,
    x: f32 = 0,

    const Run = struct { to: usize, line: usize, font: dvui.Font };

    fn next(l: *Lines) ?Run {
        while (l.piece < galley_pieces.items.len and l.at >= galley_pieces.items[l.piece].to) l.piece += 1;
        if (l.piece >= galley_pieces.items.len) return null;
        const p = galley_pieces.items[l.piece];
        const text = galley_text.items[l.at..@min(p.to, galley_text.items.len)];
        if (text.len == 0) return null;
        var width = galley_wrap + 0.001 - l.x;
        const em = p.font.sizeM(1, 1).w;
        var end: usize = 0;
        var w: f32 = 0;
        while (true) {
            w = p.font.textSizeEx(text, .{ .max_width = width, .end_idx = &end }).w;
            if (end == 0) {
                end = @min(text.len, std.unicode.utf8ByteSequenceLength(text[0]) catch 1);
                w = p.font.textSizeEx(text[0..end], .{}).w;
            }
            if (end < text.len and text[end - 1] != '\n' and galley_wrap > 10 * em) if (std.mem.findLastLinear(u8, text[0 .. end + 1], " ")) |sp| {
                end = sp + 1;
                w = p.font.textSizeEx(text[0..end], .{}).w;
                break;
            };
            if (w > width and l.x > 0) {
                l.line += 1;
                l.x = 0;
                width = galley_wrap + 0.001;
                continue;
            }
            break;
        }
        const run: Run = .{ .to = l.at + end, .line = l.line, .font = p.font };
        l.at = run.to;
        l.x += w;
        if (text[end - 1] == '\n' or end < text.len) {
            l.line += 1;
            l.x = 0;
        }
        return run;
    }
};

/// The galley text's byte for flow position (index, offset): the first
/// shown at or past it.
fn byteOf(index: usize, offset: u32) usize {
    return byteFrom(0, index, offset);
}

/// The same, looked for from byte `from` on.
fn byteFrom(from: usize, index: usize, offset: u32) usize {
    for (galley_pos.items[@min(from, galley_pos.items.len)..], from..) |p, b| {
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
    const pitch = canvas_arrays.styleLinePitch(style) orelse {
        // A style just made is known to the setting a frame later.
        if (open_flow_tries < 10) {
            open_flow_tries += 1;
            open_flow_pending = id;
            redraw.ask();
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
        writing.put(.{ .parent = g, .region = 0, .index = doc.state.model.flowItems(g, 0).len });
    }
    app.tell("The flow's workspace: its content as markup, set in the editor's face (Settings › Appearance). What you type here changes every track the flow runs through. ");
}
