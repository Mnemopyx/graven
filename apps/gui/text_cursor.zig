//! The text cursor, drawn: the one place it is, wherever text is edited in a
//! space (tracks on the canvas, expressions, sketches' text, a flow's editor
//! and its tables, a sheet's cell), so it looks the same in all of them
//! (Mnemopyx, 2026-12-31). A field in a pane or a dialog keeps its own.
//! Where the caret is: `writing.zig`, a sheet's `sheet/entry.zig`.

const std = @import("std");
const dvui = @import("dvui");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const geom = layout.geom;
const app = @import("main.zig");
const doc = @import("doc.zig");
const in_view = @import("in_view.zig");
const fitted = @import("fitted.zig");
const keymap = @import("keymap.zig");
const redraw = @import("redraw.zig");
const flow_view = @import("flow/root.zig");
const canvas_colours = @import("canvas/colours.zig");
const canvas_paint = @import("canvas/paint.zig");

/// What typing at a place takes, shown by the caret there: as wide as the
/// text's stems, so wider for bold, and leaning (12°, about its middle) for
/// italic.
pub const Look = struct {
    bold: bool = false,
    italic: bool = false,
    /// The stem width of the text there, device pixels: its face's, at the
    /// size it is set and shown (Mnemopyx, 2026-12-31). 0: not known.
    stem: f64 = 0,

    /// How wide it is drawn, over the narrowest there is: that one's light
    /// is 3.3 logical pixels wide at half its height, and no text is given
    /// less than it can be seen by, bold always more than plain.
    fn width(l: Look, ns: f64) f32 {
        const least: f64 = if (l.bold) 1.4 else 0.8;
        return @floatCast(@max(least, l.stem / (3.3 * ns)));
    }
};

/// The stem width of the text at flow position `c`, space mm: the text just
/// before it, else just after; in a track with none, its style's.
fn stemMm(c: flow_view.TrackCursor) f64 {
    const Near = struct { label: layout.place.PlacedLabel, at: u32, item: usize, from: u32 };
    var prev: ?Near = null;
    var next: ?Near = null;
    for (doc.state.solved) |placed| for (placed.labels) |l| {
        const r = l.run orelse continue;
        if (!r.parent.eql(c.parent) or r.region != c.region) continue;
        if (r.item < c.index or (r.item == c.index and r.from < c.offset)) {
            if (prev) |p| if (p.item > r.item or (p.item == r.item and p.from > r.from)) continue;
            prev = .{ .label = l, .at = if (r.item == c.index) c.offset else r.from + r.len, .item = r.item, .from = r.from };
        } else {
            if (next) |p| if (p.item < r.item or (p.item == r.item and p.from < r.from)) continue;
            next = .{ .label = l, .at = r.from, .item = r.item, .from = r.from };
        }
    };
    for ([_]?Near{ prev, next }) |n| {
        const x = n orelse continue;
        if (x.label.render.stemAt(app.faceTable(), x.at)) |s| return s * scaleOf(x.label.lin);
    }
    const regions = doc.state.model.regionsIn(c.parent);
    if (c.region >= regions.len) return 0;
    const labels = if (doc.state.labels) |*l| l else return 0;
    const st = labels.context(layout.model.refId(regions[c.region].style)) orelse return 0;
    const units = (st.text.weightOf(.stem) catch null) orelse return 0;
    return units * st.cap_height / layout.legend.capUnits(st.text);
}

fn scaleOf(m: geom.Affine) f64 {
    return @sqrt(@abs(m.a * m.d - m.b * m.c));
}

/// A stem `mm` wide in a label on the canvas, device pixels (`lin`: what
/// the label is turned and scaled by).
pub fn onCanvas(mm: f64, lin: geom.Affine) f64 {
    return mm * scaleOf(lin) * doc.state.view.ppm;
}

/// The stem of text the interface sets in `font` (a flow's editor, a cell),
/// device pixels, at `scale` of them to one of the font's.
pub fn stemOf(font: dvui.Font, scale: f64) f64 {
    const source = font.findSource() orelse return 0;
    const kept = ratios.getOrPut(std.heap.c_allocator, @intFromPtr(source.bytes.ptr)) catch return 0;
    if (!kept.found_existing) kept.value_ptr.* = ratioOf(source.bytes);
    // (DVUI's size is the height of the capitals.)
    return kept.value_ptr.* * font.size * scale;
}

/// A font's stem over the height of its capitals, by where its bytes are
/// (the interface's fonts stay for the run).
var ratios: std.AutoHashMapUnmanaged(usize, f64) = .empty;

fn ratioOf(bytes: []const u8) f64 {
    const face = layout.Face.init(std.heap.c_allocator, bytes, 0) catch return 0;
    defer face.deinit();
    const stem = (face.weightOf(.stem) catch null) orelse return 0;
    return stem / layout.legend.capUnits(face);
}

/// What typing at `c` takes, its text seen on the canvas.
pub fn lookAt(c: flow_view.TrackCursor) Look {
    const ar = dvui.currentWindow().arena();
    const here = c.pos();
    return .{
        .stem = stemMm(c) * doc.state.view.ppm,
        .bold = doc.state.model.emphasisOver(ar, c.parent, c.region, here, here, .bold) catch false,
        .italic = doc.state.model.emphasisOver(ar, c.parent, c.region, here, here, .italic) catch false,
    };
}

/// The caret from `p0` (the line's foot) to `p1` made to lean forward;
/// `up` is 1 where y goes up, -1 on the screen.
pub fn lean(p0: *geom.Point, p1: *geom.Point, up: f64) void {
    const t = up * std.math.tan(12.0 * std.math.pi / 180.0) / 2;
    const dx = t * (p1.y - p0.y);
    const dy = -t * (p1.x - p0.x);
    p0.* = .{ .x = p0.x - dx, .y = p0.y - dy };
    p1.* = .{ .x = p1.x + dx, .y = p1.y + dy };
}

/// The caret down the middle of `r`, upright text on the screen.
pub fn down(r: dvui.Rect.Physical, look: Look) void {
    const x = @as(f64, r.x) + r.w / 2;
    var p0: in_view.Px = .{ .x = x, .y = @as(f64, r.y) + r.h };
    var p1: in_view.Px = .{ .x = x, .y = r.y };
    if (look.italic) lean(&p0, &p1, -1);
    draw(p0, p1, look);
}

/// The caret drawn as laser speckle (decided 2026-11-21: in content
/// editing the caret attracts the eye, and nothing is haloed): from `p0` to
/// `p1` (device pixels), a faint core line under grains whose brightness
/// follows laser speckle's statistics, negative exponential (most grains
/// dim, a few blazing: I = −ln U), peaked across the bar, the pattern
/// re-drawn 25 times a second so it boils as a laser spot does.
pub fn draw(q0: in_view.Px, q1: in_view.Px, look: Look) void {
    const ns: f32 = dvui.windowNaturalScale();
    const wide = look.width(ns);
    const sigma: f32 = 1.4 * ns * wide;
    app.markCaret(in_view.physical(q0), in_view.physical(q1));
    // (Its grains only where they show.)
    const shown = geom.window.part(q0, q1, in_view.clip(16 + 2 * sigma)) orelse return;
    const p0 = in_view.physical(geom.window.along(q0, q1, shown[0]));
    const p1 = in_view.physical(geom.window.along(q0, q1, shown[1]));
    const Index = dvui.Vertex.Index;
    animate();
    const dx = p1.x - p0.x;
    const dy = p1.y - p0.y;
    const len = @sqrt(dx * dx + dy * dy);
    if (!(len > 0)) return;
    const u: [2]f32 = .{ dx / len, dy / len };
    const nrm: [2]f32 = .{ -u[1], u[0] };
    // The core: where the caret is, always legible.
    dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = 1.2 * ns * wide, .color = .{ .color = canvas_colours.now.caret.opacity(0.55) } });
    // Its grains, over 1.5 sigma each way: coarser as it widens, and never
    // more than a few thousand of them.
    const cell: f32 = @max(1.3 * ns * @max(1, @sqrt(wide)), @sqrt(len * 3 * sigma / (0.8 * 4000)));
    const along: usize = @intFromFloat(@ceil(len / cell));
    const across: usize = 2 * @as(usize, @intFromFloat(@round(1.5 * sigma / (0.8 * cell)))) + 1;
    // The pattern: one per 40 ms, the same within a frame.
    const tick: u64 = @intCast(@divTrunc(@max(0, platform.monotonicNs()), 40 * std.time.ns_per_ms));
    var prng = std.Random.DefaultPrng.init(tick *% 0x9E3779B97F4A7C15 +% @as(u64, @intFromFloat(@abs(p0.x) * 7 + @abs(p0.y))));
    const rnd = prng.random();
    const n = along * across;
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, 4 * n, 6 * n) catch return;
    defer tb.deinit(lifo);
    var k: usize = 0;
    for (0..along) |i| for (0..across) |jj| {
        const j: f32 = @as(f32, @floatFromInt(jj)) - @as(f32, @floatFromInt(across - 1)) / 2.0;
        const off = j * cell * 0.8;
        const env = @exp(-(off * off) / (2 * sigma * sigma));
        const intensity: f32 = -@log(1 - rnd.float(f32) * 0.999);
        const a = std.math.clamp(0.75 * intensity * env, 0, 1);
        if (a < 0.04) continue;
        const t = (@as(f32, @floatFromInt(i)) + 0.5 + (rnd.float(f32) - 0.5) * 0.6) * cell;
        if (t > len) continue;
        const cx = p0.x + u[0] * t + nrm[0] * (off + (rnd.float(f32) - 0.5) * 0.5 * cell);
        const cy = p0.y + u[1] * t + nrm[1] * (off + (rnd.float(f32) - 0.5) * 0.5 * cell);
        const h = 0.5 * cell * (0.6 + 0.4 * @min(1, intensity / 2));
        const col: dvui.Color.PMA = .fromColor(canvas_colours.now.caret.opacity(a));
        const base: Index = @intCast(4 * k);
        tb.appendVertex(.{ .pos = .{ .x = cx - h, .y = cy - h }, .col = col });
        tb.appendVertex(.{ .pos = .{ .x = cx + h, .y = cy - h }, .col = col });
        tb.appendVertex(.{ .pos = .{ .x = cx + h, .y = cy + h }, .col = col });
        tb.appendVertex(.{ .pos = .{ .x = cx - h, .y = cy + h }, .col = col });
        const v = tb.vertexes.items;
        tb.appendTriangles(&canvas_paint.ccw(v[base].pos, v[base + 1].pos, v[base + 2].pos, base, base + 1, base + 2));
        tb.appendTriangles(&canvas_paint.ccw(v[base].pos, v[base + 2].pos, v[base + 3].pos, base, base + 2, base + 3));
        k += 1;
    };
    if (k > 0) dvui.renderTriangles(tb.build_unowned(), null) catch {};
}

/// A text entry that stands in a space (a sheet's cell), its cursor this
/// one instead of the bar DVUI draws.
pub fn entry(src: std.builtin.SourceLocation, init_opts: dvui.TextEntryWidget.InitOptions, opts: dvui.Options) *dvui.TextEntryWidget {
    const theme = dvui.themeGet();
    var bare = theme;
    bare.focus = .transparent;
    dvui.themeSet(bare);
    const te = fitted.entryBy(src, init_opts, opts, keys);
    dvui.themeSet(theme);
    if (dvui.focusedWidgetId() != te.data().id) return te;
    typing_in = te.data().id;
    te.data().focusBorder();
    if (te.textLayout.selectionGet(te.len).empty()) {
        const was = dvui.clip(te.data().contentRectScale().r);
        defer dvui.clipSet(was);
        var r = te.textLayout.cursor_rect.plus(.{ .x = -1 });
        r.w = 2;
        const rs = te.textLayout.screenRectScale(r);
        down(rs.r, .{ .stem = stemOf(opts.fontGet(), rs.s) });
    }
    return te;
}

/// The entry in a space that had the keyboard last.
var typing_in: ?dvui.Id = null;

/// Whether key `e` is one an entry in a space takes, and it has the
/// keyboard: before the window's own (Ctrl+E) and a digraph's (Ctrl+K), as
/// in a flow.
pub fn takes(e: *const dvui.Event) bool {
    const id = typing_in orelse return false;
    return dvui.focusedWidgetId() == id and keyOf(e) != null;
}

const Key = union(enum) {
    select_all,
    delete_line,
    delete_line_end,
    motion: @typeInfo(@TypeOf(flow_view.caret.textMotion(undefined))).optional.child,
};

/// What key `e` does in an entry, of what the flow's keys do. (Up and Down
/// are the sheet's.)
fn keyOf(e: *const dvui.Event) ?Key {
    if (e.evt != .key) return null;
    const inv = keymap.match1(e, keymap.mode("canvas.flow")) orelse return null;
    if (inv.action == keymap.act("text.select.all")) return .select_all;
    if (inv.action == keymap.act("text.delete.line")) return .delete_line;
    if (inv.action == keymap.act("text.delete.line-end")) return .delete_line_end;
    const tm = flow_view.caret.textMotion(inv.action) orelse return null;
    return if (tm.move == .line_up or tm.move == .line_down) null else .{ .motion = tm };
}

/// An entry's events: the keys text has everywhere in a space (the flow's:
/// `canvas.flow`), by the same motions, and DVUI's for the rest (typing,
/// the pointer, the clipboard).
fn keys(te: *dvui.TextEntryWidget) void {
    for (dvui.events()) |*e| {
        if (!te.matchEvent(e)) continue;
        if (keyed(te, e)) e.handle(@src(), te.data()) else te.processEvent(e);
    }
}

fn keyed(te: *dvui.TextEntryWidget, e: *const dvui.Event) bool {
    const key = keyOf(e) orelse return false;
    const sel = te.textLayout.selectionGet(te.len);
    switch (key) {
        .select_all => put(sel, 0, te.len),
        .delete_line => {
            put(sel, 0, te.len);
            te.textTyped("", false);
        },
        .delete_line_end => {
            if (sel.empty()) put(sel, sel.cursor, te.len);
            te.textTyped("", false);
        },
        .motion => |tm| {
            const stops = layout.caret.textStops(dvui.currentWindow().arena(), te.textGet(), .{ .space = 0 }) catch return false;
            const i = layout.caret.at(stops, .{ .index = 0, .offset = @intCast(sel.cursor) }) orelse return false;
            const to = stops[layout.caret.motion(stops, i, tm.move, null)].offset;
            switch (tm.op) {
                .select => put(sel, if (sel.cursor == sel.start) sel.end else sel.start, to),
                // A selection falls to its end first.
                .move => if (!sel.empty() and (tm.move == .char_prev or tm.move == .char_next)) {
                    const at = if (tm.move == .char_prev) sel.start else sel.end;
                    put(sel, at, at);
                } else put(sel, to, to),
                .delete => {
                    if (sel.empty()) put(sel, sel.cursor, to);
                    if (!sel.empty()) te.textTyped("", false);
                },
            }
        },
    }
    te.textLayout.scroll_to_cursor = true;
    redraw.ask();
    return true;
}

fn put(sel: *dvui.TextLayoutWidget.Selection, anchor: usize, cursor: usize) void {
    sel.* = .{ .cursor = cursor, .start = @min(anchor, cursor), .end = @max(anchor, cursor) };
}

/// Keeps the window redrawing about 25 times a second while something
/// in it moves.
pub fn animate() void {
    // (One timer for whatever moves, in any view.)
    const id = dvui.Id.extendId(null, @src(), 0);
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, 40_000);
}
