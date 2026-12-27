//! The construction style: one look for everything drawn to help drawing
//! and never output (the owner, 2026-12-02). Construction geometry in a
//! sketch, a Bézier curve's handles and their control points, a tool's
//! guide from its last click and the clicks themselves, snap guides, the
//! canvas's construction lines: all are stroked by `line` and marked by
//! `point`, in the colour, line pattern and point mark chosen here
//! (View › Construction style; `view.construction_*` in the settings).
//!
//! The colour is the palette's `construction` slot: `colour` is what the
//! palette puts there (the canvas theme's own pigment, or the one chosen).

const std = @import("std");
const dvui = @import("dvui");

pub const Pattern = enum {
    dashed,
    dotted,
    dash_dot,
    long_dash,
    solid,

    pub fn label(p: Pattern) []const u8 {
        return switch (p) {
            .dashed => "Dashed",
            .dotted => "Dotted",
            .dash_dot => "Dash-dot",
            .long_dash => "Long dashes",
            .solid => "Solid",
        };
    }

    /// On and off lengths, alternately, in natural pixels (the pattern
    /// keeps its size on the screen at every zoom).
    fn dashes(p: Pattern) []const f32 {
        return switch (p) {
            .dashed => &.{ 5, 4 },
            .dotted => &.{ 1.2, 3 },
            .dash_dot => &.{ 8, 3, 1.2, 3 },
            .long_dash => &.{ 12, 5 },
            .solid => &.{},
        };
    }
};

/// How a construction point is marked.
pub const Mark = enum {
    cross,
    ring,
    dot,
    square,

    pub fn label(m: Mark) []const u8 {
        return switch (m) {
            .cross => "Crosses",
            .ring => "Rings",
            .dot => "Dots",
            .square => "Squares",
        };
    }
};

/// The colours offered in the menu (any `#rrggbb` may be set in the
/// settings file). `theme` is the canvas theme's own construction pigment.
pub const Hue = struct { name: []const u8, label: []const u8, rgb: ?[3]u8 };
pub const hues = [_]Hue{
    .{ .name = "theme", .label = "The canvas theme's", .rgb = null },
    .{ .name = "violet", .label = "Violet", .rgb = .{ 0x8a, 0x4f, 0xd8 } },
    .{ .name = "blue", .label = "Blue", .rgb = .{ 0x2a, 0x6c, 0xd6 } },
    .{ .name = "cyan", .label = "Cyan", .rgb = .{ 0x00, 0x8c, 0xa8 } },
    .{ .name = "orange", .label = "Orange", .rgb = .{ 0xd2, 0x6a, 0x10 } },
    .{ .name = "gray", .label = "Gray", .rgb = .{ 0x76, 0x78, 0x80 } },
};

pub const Style = struct {
    /// Null: the canvas theme's construction pigment.
    rgb: ?[3]u8 = null,
    pattern: Pattern = .dashed,
    mark: Mark = .cross,
};

pub var style: Style = .{};

/// The construction colour: the one chosen, else `theme`'s.
pub fn colour(theme: dvui.Color) dvui.Color {
    const c = style.rgb orelse return theme;
    return .{ .r = c[0], .g = c[1], .b = c[2], .a = theme.a };
}

/// Which of `hues` the style's colour is, if one.
pub fn hueIndex() ?usize {
    for (hues, 0..) |h, i| {
        if (h.rgb == null and style.rgb == null) return i;
        if (h.rgb != null and style.rgb != null and std.mem.eql(u8, &h.rgb.?, &style.rgb.?)) return i;
    }
    return null;
}

/// The colour as the settings store it: a hue's name or `#rrggbb`.
pub fn colourName(buf: *[8]u8) []const u8 {
    if (hueIndex()) |i| return hues[i].name;
    const c = style.rgb.?;
    return std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ c[0], c[1], c[2] }) catch "theme";
}

/// Sets the colour from a hue's name or `#rrggbb`; false if neither.
pub fn setColourName(s: []const u8) bool {
    for (hues) |h| if (std.ascii.eqlIgnoreCase(s, h.name)) {
        style.rgb = h.rgb;
        return true;
    };
    const hex = if (std.mem.startsWith(u8, s, "#")) s[1..] else s;
    if (hex.len != 6) return false;
    var c: [3]u8 = undefined;
    for (&c, 0..) |*o, i| o.* = std.fmt.parseInt(u8, hex[2 * i .. 2 * i + 2], 16) catch return false;
    style.rgb = c;
    return true;
}

/// Reads `pattern,mark,colour` (any of them, in any order), as
/// GRAVEN_CONSTRUCTION gives it.
pub fn parse(s: []const u8) void {
    var it = std.mem.tokenizeAny(u8, s, ", ");
    while (it.next()) |w| {
        if (std.meta.stringToEnum(Pattern, w)) |p| {
            style.pattern = p;
        } else if (std.meta.stringToEnum(Mark, w)) |m| {
            style.mark = m;
        } else _ = setColourName(w);
    }
}

/// An open polyline in the construction pattern, its dashes running on
/// from one piece to the next.
pub fn line(pts: []const dvui.Point.Physical, c: dvui.Color, thick: f32) void {
    if (pts.len < 2) return;
    const d = style.pattern.dashes();
    if (d.len == 0) {
        dvui.Path.stroke(.{ .points = pts }, .{ .thickness = thick, .color = .{ .color = c } });
        return;
    }
    const ns = dvui.windowNaturalScale();
    // The dashes scale a little with the stroke, so a heavier
    // construction line (a chosen one) keeps its look.
    const k = ns * @max(1, thick / ns);
    var period: f32 = 0;
    for (d) |x| period += x * k;
    // Every dash in one batch of triangles, drawn once (a dash a draw
    // call was most of a frame on a busy canvas); dashes off the clip
    // skipped.
    var batch: Dashes = .{ .c = c, .thick = thick };
    defer batch.flush();
    // Only the stretch of each piece near the clip is walked, in doubles:
    // a line running far off the view (zoomed well in) has more dashes than
    // can be counted, and an f32 stops moving along it.
    const clip = dvui.clipGet();
    const m = thick + period;
    const lo = [2]f64{ clip.x - m, clip.y - m };
    const hi = [2]f64{ clip.x + clip.w + m, clip.y + clip.h + m };
    var walked: f64 = 0;
    for (1..pts.len) |i| {
        const a = [2]f64{ pts[i - 1].x, pts[i - 1].y };
        const v = [2]f64{ pts[i].x - a[0], pts[i].y - a[1] };
        const len = std.math.hypot(v[0], v[1]);
        if (len == 0 or !std.math.isFinite(len)) continue;
        defer walked += len;
        // Where it comes into the clip and leaves it, along its length.
        var t: f64 = 0;
        var end = len;
        for (0..2) |x| {
            if (v[x] == 0) {
                if (a[x] < lo[x] or a[x] > hi[x]) end = 0;
                continue;
            }
            const t0 = (lo[x] - a[x]) / v[x] * len;
            const t1 = (hi[x] - a[x]) / v[x] * len;
            t = @max(t, @min(t0, t1));
            end = @min(end, @max(t0, t1));
        }
        while (t < end) {
            // Where in the pattern this point is, and how far to its next
            // change.
            var at = @mod(walked + t, period);
            var j: usize = 0;
            while (j < d.len and at >= d[j] * k) : (j += 1) at -= d[j] * k;
            if (j >= d.len) j = d.len - 1;
            const step = @max(@min(end - t, d[j] * k - at), 0.01);
            if (j % 2 == 0) batch.add(along(a, v, t / len), along(a, v, (t + step) / len));
            t += step;
        }
    }
}

fn along(a: [2]f64, v: [2]f64, f: f64) dvui.Point.Physical {
    return .{ .x = @floatCast(a[0] + v[0] * f), .y = @floatCast(a[1] + v[1] * f) };
}

/// Dashes gathered into one set of triangles (`line`), drawn when full
/// and at the end.
const Dashes = struct {
    c: dvui.Color,
    thick: f32,
    vtx: std.ArrayList(dvui.Vertex) = .empty,
    idx: std.ArrayList(dvui.Vertex.Index) = .empty,
    bounds: dvui.Rect.Physical = .{},

    fn add(self: *Dashes, p0: dvui.Point.Physical, p1: dvui.Point.Physical) void {
        const cw = dvui.currentWindow();
        const opts: dvui.Path.StrokeOptions = .{ .thickness = self.thick, .color = .{ .color = self.c } };
        // Outside a frame's drawing, the stroke is deferred as before.
        if (!cw.render_target.rendering) return dvui.Path.stroke(.{ .points = &.{ p0, p1 } }, opts);
        const clip = dvui.clipGet();
        const m = self.thick + 2;
        if (@max(p0.x, p1.x) < clip.x - m or @min(p0.x, p1.x) > clip.x + clip.w + m or
            @max(p0.y, p1.y) < clip.y - m or @min(p0.y, p1.y) > clip.y + clip.h + m) return;
        const arena = cw.arena();
        const tris = dvui.Path.strokeTriangles(.{ .points = &.{ p0, p1 } }, arena, opts) catch return;
        if (tris.vertexes.len == 0) return;
        if (self.vtx.items.len + tris.vertexes.len > std.math.maxInt(dvui.Vertex.Index)) self.flush();
        const base: dvui.Vertex.Index = @intCast(self.vtx.items.len);
        self.vtx.appendSlice(arena, tris.vertexes) catch return;
        self.idx.ensureUnusedCapacity(arena, tris.indices.len) catch return;
        for (tris.indices) |k| self.idx.appendAssumeCapacity(base + k);
        self.bounds = if (self.bounds.w == 0 and self.bounds.h == 0) tris.bounds else self.bounds.unionWith(tris.bounds);
    }

    fn flush(self: *Dashes) void {
        if (self.idx.items.len > 0) dvui.renderTriangles(.{ .vertexes = self.vtx.items, .indices = self.idx.items, .bounds = self.bounds }, null) catch {};
        self.vtx = .empty;
        self.idx = .empty;
        self.bounds = .{};
    }
};

/// A construction point at `at`, `size` natural pixels across its arms.
pub fn point(at: dvui.Point.Physical, c: dvui.Color, size: f32) void {
    const ns = dvui.windowNaturalScale();
    const r = size * ns;
    const th = 1.2 * ns;
    switch (style.mark) {
        .cross => {
            dvui.Path.stroke(.{ .points = &.{ .{ .x = at.x - r, .y = at.y }, .{ .x = at.x + r, .y = at.y } } }, .{ .thickness = th, .color = .{ .color = c } });
            dvui.Path.stroke(.{ .points = &.{ .{ .x = at.x, .y = at.y - r }, .{ .x = at.x, .y = at.y + r } } }, .{ .thickness = th, .color = .{ .color = c } });
        },
        .ring => {
            var pts: [16]dvui.Point.Physical = undefined;
            for (&pts, 0..) |*p, i| {
                const t: f32 = @as(f32, @floatFromInt(i)) / 16 * 2 * std.math.pi;
                p.* = .{ .x = at.x + r * 0.8 * @cos(t), .y = at.y + r * 0.8 * @sin(t) };
            }
            dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = th, .color = .{ .color = c }, .closed = true });
        },
        .dot => {
            var pts: [12]dvui.Point.Physical = undefined;
            for (&pts, 0..) |*p, i| {
                const t: f32 = @as(f32, @floatFromInt(i)) / 12 * 2 * std.math.pi;
                p.* = .{ .x = at.x + r * 0.6 * @cos(t), .y = at.y + r * 0.6 * @sin(t) };
            }
            dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = c } });
        },
        .square => {
            const h = r * 0.7;
            dvui.Path.stroke(.{ .points = &.{ .{ .x = at.x - h, .y = at.y - h }, .{ .x = at.x + h, .y = at.y - h }, .{ .x = at.x + h, .y = at.y + h }, .{ .x = at.x - h, .y = at.y + h } } }, .{ .thickness = th, .color = .{ .color = c }, .closed = true });
        },
    }
}
