//! Curves on the screen. "It's like the drawing of the screen should happen
//! in screen coordinates" (Mnemopyx, 2026-12-31): an exact curve is taken to
//! the screen first, in doubles, the view's place taken off before anything
//! is multiplied (`Seen.to`), and made into straight pieces there, none of
//! them further than `px` of a physical pixel from it, however near it is
//! seen. What is out of the view is not refined (`geom.flat`), so nothing
//! limits how fine the rest may be. A tolerance in millimetres is right for
//! a file, never for the screen. `scripts/check-curves.py` (in `zig build
//! checks`) refuses others; `in_view.zig` draws what is made here.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const doc = @import("doc.zig");
const canvas_paint = @import("canvas/paint.zig");
const Px = @import("in_view.zig").Px;

const Allocator = std.mem.Allocator;

/// How far a drawn piece may be from its curve, physical pixels: at half of
/// one a large circle's corners show.
pub const px = 0.1;

/// How geometry is seen: what takes it to the screen, and the part of the
/// screen it may show in (null: all of it).
pub const Seen = struct {
    to: geom.Affine,
    box: ?geom.Box = null,
};

/// Lines are this wide at most, natural pixels, where a curve just out of
/// the view may still show.
const margin = 32;

/// `px` where a millimetre is `ppm` pixels, for what is flattened in a
/// plane of a 3D view before it is projected.
pub fn at(ppm: f64) f64 {
    return px / @max(ppm, 1e-9);
}

/// Geometry drawn in the active view, its origin at space point `o`.
pub fn view(area: dvui.Rect.Physical, o: geom.Point) Seen {
    return mapped(area, geom.Affine.translate(o.x, o.y));
}

/// Geometry drawn in the active view as `to` takes it into the space.
pub fn mapped(area: dvui.Rect.Physical, to: geom.Affine) Seen {
    const v = doc.state.view;
    var m = to;
    m.e -= v.cx;
    m.f -= v.cy;
    return .{
        .to = m.then(.{ .a = v.ppm, .d = -v.ppm, .e = area.x + area.w / 2, .f = area.y + area.h / 2 }),
        .box = around(area),
    };
}

/// Geometry drawn through pixel frame `fr` into `area`.
pub fn through(area: dvui.Rect.Physical, fr: canvas_paint.PxFrame) Seen {
    return .{ .to = fr.affine(), .box = around(area) };
}

fn around(area: dvui.Rect.Physical) geom.Box {
    const m: f64 = margin * dvui.windowNaturalScale();
    return .{ .x0 = area.x - m, .y0 = area.y - m, .x1 = area.x + area.w + m, .y1 = area.y + area.h + m };
}

/// The largest stretch of `m`.
fn stretch(m: geom.Affine) f64 {
    const s = m.a * m.a + m.b * m.b + m.c * m.c + m.d * m.d;
    const d = m.det();
    return @sqrt((s + @sqrt(@max(0, s * s - 4 * d * d))) / 2);
}

fn pieces(a: Allocator, segs: []const geom.Segment, seen: Seen, close: f64, start: bool) Allocator.Error![]const Px {
    var pts: std.ArrayList(Px) = .empty;
    if (segs.len == 0) return pts.items;
    if (start) try pts.append(a, seen.to.apply(segs[0].start()));
    for (segs) |s| try geom.flat.append(a, &pts, s.transformed(seen.to), .{ .tol = close, .box = seen.box });
    return pts.items;
}

/// A run of segments on the screen, its start included.
pub fn run(a: Allocator, segs: []const geom.Segment, seen: Seen) Allocator.Error![]const Px {
    return pieces(a, segs, seen, px, true);
}

/// A run of segments in a plane of a 3D view seen at `ppm`, its start
/// included, to be projected after.
pub fn inPlane(a: Allocator, segs: []const geom.Segment, ppm: f64) Allocator.Error![]const geom.Point {
    return geom.flat.run(a, segs, .{ .tol = at(ppm) });
}

/// A closed wire on the screen, its first point not repeated.
pub fn ring(a: Allocator, segs: []const geom.Segment, seen: Seen) Allocator.Error![]const Px {
    return pieces(a, segs, seen, px, false);
}

/// Points on the screen back where they are drawn from (in `to`'s own
/// frame), for what is measured there: what is under the pointer is found
/// on the very pieces that are drawn.
pub fn placed(a: Allocator, pts: []const Px, seen: Seen, to: geom.Affine) Allocator.Error![]geom.Point {
    const out = try a.alloc(geom.Point, pts.len);
    const back = (seen.to.inverse() orelse geom.Affine.scale(0)).then(to);
    for (pts, out) |p, *o| o.* = back.apply(p);
    return out;
}

/// Outline `o` as it is drawn in the active view when `to` takes it into
/// the space, as a boundary there.
pub fn boundary(a: Allocator, area: dvui.Rect.Physical, o: geom.Region, to: geom.Affine) Allocator.Error!geom.path.Path {
    const seen = mapped(area, to);
    var rings: std.ArrayList(geom.path.Ring) = .empty;
    for (o.wires) |c| {
        const pts = try ring(a, c.segments, seen);
        if (pts.len >= 2) try rings.append(a, .{ .pts = try placed(a, pts, seen, to) });
    }
    return .{ .rings = rings.items };
}

/// A curve known only by its points (`f(ctx, t)`, space mm, `t` from 0 to
/// 1), as at least `least` pieces, each halved until it is as close as the
/// view needs or out of it.
pub fn followed(a: Allocator, area: dvui.Rect.Physical, ctx: anytype, comptime f: fn (@TypeOf(ctx), f64) geom.Point, least: usize) Allocator.Error![]const geom.Point {
    const seen = view(area, .{ .x = 0, .y = 0 });
    const Walk = struct {
        a: Allocator,
        c: @TypeOf(ctx),
        seen: Seen,
        out: std.ArrayList(geom.Point) = .empty,

        fn between(w: *@This(), t0: f64, t1: f64, p0: geom.Point, p1: geom.Point, left: u8) Allocator.Error!void {
            if (left == 0) return;
            const tm = (t0 + t1) / 2;
            const m = f(w.c, tm);
            const q = [_]Px{ w.seen.to.apply(p0), w.seen.to.apply(f(w.c, (t0 + tm) / 2)), w.seen.to.apply(m), w.seen.to.apply(f(w.c, (tm + t1) / 2)), w.seen.to.apply(p1) };
            var off: f64 = 0;
            var own: geom.Box = .empty;
            for (q, 0..) |x, i| {
                const k = @as(f64, @floatFromInt(i)) / 4;
                off = @max(off, std.math.hypot(x.x - q[0].x - (q[4].x - q[0].x) * k, x.y - q[0].y - (q[4].y - q[0].y) * k));
                own = own.addPoint(x);
            }
            if (off <= px) return;
            if (w.seen.box) |b| if (own.x0 - off > b.x1 or own.x1 + off < b.x0 or own.y0 - off > b.y1 or own.y1 + off < b.y0) return;
            try w.between(t0, tm, p0, m, left - 1);
            try w.out.append(w.a, m);
            try w.between(tm, t1, m, p1, left - 1);
        }
    };
    var w: Walk = .{ .a = a, .c = ctx, .seen = seen };
    var p = f(ctx, 0);
    try w.out.append(a, p);
    const n: f64 = @floatFromInt(@max(1, least));
    for (0..@max(1, least)) |i| {
        const t0 = @as(f64, @floatFromInt(i)) / n;
        const t1 = @as(f64, @floatFromInt(i + 1)) / n;
        const q = f(ctx, t1);
        try w.between(t0, t1, p, q, 40);
        try w.out.append(a, q);
        p = q;
    }
    return w.out.items;
}

/// A circle of `r` pixels about `c`, for a mark whose size is the screen's.
pub fn circle(c: dvui.Point.Physical, r: f32) []const dvui.Point.Physical {
    const pts = dvui.currentWindow().arena().alloc(dvui.Point.Physical, geom.flat.sides(r, px)) catch return &.{};
    for (pts, 0..) |*p, k| {
        const t = 2 * std.math.pi * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(pts.len));
        p.* = .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
    }
    return pts;
}

/// An outline on the screen: its wires and what fills it, as they were made
/// for some view, and what takes them to the screen now (a pan's move, a
/// little of a zoom).
pub const Drawn = struct {
    lines: []const []const Px = &.{},
    region: geom.fill.Region = .{ .loops = &.{}, .triangles = &.{} },
    now: geom.Affine = .identity,
    /// To the outline's own frame, where its paint is laid.
    back: geom.Affine = .identity,

    /// One of its lines where it is now.
    pub fn line(d: Drawn, a: Allocator, l: []const Px) []const Px {
        const out = a.alloc(Px, l.len) catch return &.{};
        for (l, out) |p, *o| o.* = d.now.apply(p);
        return out;
    }
};

/// An outline as it is drawn, kept from frame to frame: made on the screen
/// for one view, moved with the next ones, and made again when a view comes
/// nearer than it is good for or moves past the part it was made for.
pub const Shown = struct {
    outline: geom.Region,
    lines: []const []const Px = &.{},
    region: geom.fill.Region = .{ .loops = &.{}, .triangles = &.{} },
    /// The view they were made for (null: not made yet).
    made: ?Seen = null,

    pub fn of(o: geom.Region) Shown {
        return .{ .outline = o };
    }

    /// It as `seen`, made again in `a` when what is kept will not do.
    pub fn get(s: *Shown, a: Allocator, seen: Seen) Drawn {
        if (s.outline.wires.len == 0) return .{};
        if (!s.serves(seen)) s.make(a, seen) catch |err| {
            std.log.warn("an outline not drawn: {s}", .{@errorName(err)});
            return .{};
        };
        const back = s.made.?.to.inverse() orelse return .{};
        return .{ .lines = s.lines, .region = s.region, .now = back.then(seen.to), .back = back };
    }

    /// Whether what is kept is as close as `seen` needs, and all of what it
    /// shows.
    fn serves(s: *const Shown, seen: Seen) bool {
        const made = s.made orelse return false;
        const back = made.to.inverse() orelse return true;
        // (Made twice as close as a view needs.)
        if (stretch(back.then(seen.to)) > 2) return false;
        const kept = made.box orelse return true;
        const b = seen.box orelse return false;
        const there = seen.to.inverse() orelse return true;
        const needed = mappedBox(b, there.then(made.to));
        const part = meet(needed, geom.mappedBounds(s.outline, made.to)) orelse return true;
        return part.x0 >= kept.x0 and part.y0 >= kept.y0 and part.x1 <= kept.x1 and part.y1 <= kept.y1;
    }

    fn make(s: *Shown, a: Allocator, seen: Seen) !void {
        const own = geom.mappedBounds(s.outline, seen.to);
        // Whole, when that takes few pieces; else a view's width round the
        // view, so that moving does not make it each frame.
        var w: Seen = .{ .to = seen.to };
        if (@max(own.width(), own.height()) > 1000) if (seen.box) |b| {
            w.box = .{ .x0 = b.x0 - b.width(), .y0 = b.y0 - b.height(), .x1 = b.x1 + b.width(), .y1 = b.y1 + b.height() };
        };
        const lines = try a.alloc([]const Px, s.outline.wires.len);
        for (s.outline.wires, lines) |c, *l| l.* = try pieces(a, c.segments, w, px / 2.0, false);
        // Its overlaps resolved: glyphs from variable fonts keep overlapping
        // and self-crossing contours, which DVUI's triangulator fills
        // wrongly. The triangles are drawn as they are.
        s.region = try geom.fill.nonzero(a, lines, px / 10.0);
        s.lines = lines;
        s.made = w;
    }
};

fn mappedBox(b: geom.Box, m: geom.Affine) geom.Box {
    var o: geom.Box = .empty;
    for ([_]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } }) |p| o = o.addPoint(m.apply(p));
    return o;
}

fn meet(a: geom.Box, b: geom.Box) ?geom.Box {
    const m: geom.Box = .{ .x0 = @max(a.x0, b.x0), .y0 = @max(a.y0, b.y0), .x1 = @min(a.x1, b.x1), .y1 = @min(a.y1, b.y1) };
    return if (m.x0 <= m.x1 and m.y0 <= m.y1) m else null;
}
