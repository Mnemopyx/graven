//! The text cursor, drawn: the one place it is, wherever text is edited in a
//! space (tracks on the canvas, expressions, sketches' text, a flow's editor
//! and its tables, a sheet's cell), so it looks the same in all of them
//! (Mnemopyx, 2026-12-31). A field in a pane or a dialog keeps its own.
//! Where the caret is: `writing.zig`, a sheet's `sheet/entry.zig`.

const std = @import("std");
const dvui = @import("dvui");
const platform = @import("graven_platform");
const geom = @import("graven_layout").geom;
const app = @import("main.zig");
const doc = @import("doc.zig");
const in_view = @import("in_view.zig");
const fitted = @import("fitted.zig");
const flow_view = @import("flow/root.zig");
const canvas_colours = @import("canvas/colours.zig");
const canvas_paint = @import("canvas/paint.zig");

/// What typing at a place takes, shown by the caret there: wider for bold,
/// leaning (12°, about its middle) for italic.
pub const Look = struct {
    bold: bool = false,
    italic: bool = false,
};

pub fn lookAt(c: flow_view.TrackCursor) Look {
    const ar = dvui.currentWindow().arena();
    const here = c.pos();
    return .{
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
    const wide: f32 = if (look.bold) 2.5 else 1;
    app.markCaret(in_view.physical(q0), in_view.physical(q1));
    // (Its grains only where they show.)
    const shown = geom.window.part(q0, q1, in_view.clip(16)) orelse return;
    const p0 = in_view.physical(geom.window.along(q0, q1, shown[0]));
    const p1 = in_view.physical(geom.window.along(q0, q1, shown[1]));
    const Index = dvui.Vertex.Index;
    animate();
    const ns: f32 = dvui.windowNaturalScale();
    const dx = p1.x - p0.x;
    const dy = p1.y - p0.y;
    const len = @sqrt(dx * dx + dy * dy);
    if (!(len > 0)) return;
    const u: [2]f32 = .{ dx / len, dy / len };
    const nrm: [2]f32 = .{ -u[1], u[0] };
    // The core: where the caret is, always legible.
    dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, .{ .thickness = 1.2 * ns * wide, .color = .{ .color = canvas_colours.now.caret.opacity(0.55) } });
    const cell: f32 = 1.3 * ns;
    const along: usize = @intFromFloat(@ceil(len / cell));
    const across: usize = if (wide > 1) 9 else 5;
    const sigma: f32 = 1.4 * ns * wide;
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
    const te = fitted.entry(src, init_opts, opts);
    dvui.themeSet(theme);
    if (dvui.focusedWidgetId() != te.data().id) return te;
    te.data().focusBorder();
    if (te.textLayout.selectionGet(te.len).empty()) {
        const was = dvui.clip(te.data().contentRectScale().r);
        defer dvui.clipSet(was);
        var r = te.textLayout.cursor_rect.plus(.{ .x = -1 });
        r.w = 2;
        down(te.textLayout.screenRectScale(r).r, .{});
    }
    return te;
}

/// Keeps the window redrawing about 25 times a second while something
/// in it moves.
pub fn animate() void {
    // (One timer for whatever moves, in any view.)
    const id = dvui.Id.extendId(null, @src(), 0);
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, 40_000);
}
