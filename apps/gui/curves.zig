//! Curves on the screen (Mnemopyx, 2026-12-30): "Flattened curve
//! approximations of exact geometry need to be drawn such that approximate
//! error compared to the exact curve is limited at the display resolution."
//! Every curve drawn is made into straight pieces here, none of them
//! further than `px` of a physical pixel from it, however near it is seen:
//! what is out of the view is not refined (`geom.flat`), so nothing limits
//! how fine the rest may be. A tolerance in millimetres is right for a file;
//! for the screen it is always a view's (`view`, `mapped`, `through`).
//! `scripts/check-curves.py` (in `zig build checks`) refuses others.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const doc = @import("doc.zig");
const canvas_paint = @import("canvas/paint.zig");

const Allocator = std.mem.Allocator;

/// How far a drawn piece may be from its curve, physical pixels: at half of
/// one a large circle's corners show.
pub const px = 0.1;

/// How close a view needs a curve, and which part of it is in sight.
pub const Seen = geom.flat.Within;

/// Lines are this wide at most, natural pixels, where a curve just out of
/// the view may still show.
const margin = 32;

/// `px` where a millimetre is `ppm` pixels.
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
    const m: f64 = margin * dvui.windowNaturalScale();
    const w = (area.w / 2 + m) / v.ppm;
    const h = (area.h / 2 + m) / v.ppm;
    return seenBy(.{ .x0 = v.cx - w, .y0 = v.cy - h, .x1 = v.cx + w, .y1 = v.cy + h }, to, v.ppm);
}

/// Geometry drawn through pixel frame `fr` into `area`.
pub fn through(area: dvui.Rect.Physical, fr: canvas_paint.PxFrame) Seen {
    const m: f64 = margin * dvui.windowNaturalScale();
    return seenBy(.{
        .x0 = (area.x - m - fr.ox) / fr.s,
        .y0 = (fr.oy - area.y - area.h - m) / fr.s,
        .x1 = (area.x + area.w + m - fr.ox) / fr.s,
        .y1 = (fr.oy - area.y + m) / fr.s,
    }, fr.lin, fr.s);
}

fn seenBy(b: geom.Box, to: geom.Affine, ppm: f64) Seen {
    // Its largest stretch: a curve drawn larger is drawn closer.
    const s = to.a * to.a + to.b * to.b + to.c * to.c + to.d * to.d;
    const d = to.det();
    const k = @sqrt((s + @sqrt(@max(0, s * s - 4 * d * d))) / 2);
    const back = to.inverse() orelse return .{ .tol = at(ppm * @max(k, 1e-9)) };
    var box: geom.Box = .empty;
    for ([_]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } }) |p| box = box.addPoint(back.apply(p));
    return .{ .tol = at(ppm * @max(k, 1e-9)), .box = box };
}

/// `seg`'s points after its start.
pub const append = geom.flat.append;
/// A run of segments, its start included.
pub const run = geom.flat.run;
/// A closed wire, its first point not repeated.
pub const ring = geom.flat.ring;

/// A circle of `r` pixels about `c`, for a mark whose size is the screen's.
pub fn circle(c: dvui.Point.Physical, r: f32) []const dvui.Point.Physical {
    const pts = dvui.currentWindow().arena().alloc(dvui.Point.Physical, geom.flat.sides(r, px)) catch return &.{};
    for (pts, 0..) |*p, k| {
        const t = 2 * std.math.pi * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(pts.len));
        p.* = .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
    }
    return pts;
}

/// An outline as it is drawn: its wires as points and the triangles that
/// fill it, kept while they are close enough and made again when a view
/// comes nearer or moves past the part they were made for.
pub const Shown = struct {
    outline: geom.Region,
    lines: []const []const geom.Point = &.{},
    region: geom.fill.Region = .{ .loops = &.{}, .triangles = &.{} },
    /// What they were made for (0: not made yet).
    made: Seen = .{ .tol = 0 },
    own: geom.Box = .empty,

    pub fn of(o: geom.Region) Shown {
        return .{ .outline = o };
    }

    /// It for `seen`, made again in `a` when what is kept will not do.
    pub fn get(s: *Shown, a: Allocator, seen: Seen) *const Shown {
        if (s.outline.wires.len == 0 or s.serves(seen)) return s;
        s.make(a, seen) catch |err| std.log.warn("an outline not drawn: {s}", .{@errorName(err)});
        return s;
    }

    /// Whether what is kept is as close as `seen` needs.
    pub fn serves(s: *const Shown, seen: Seen) bool {
        if (s.made.tol == 0) return false;
        const part = if (seen.box) |b| meet(b, s.own) orelse return true else s.own;
        if (s.made.tol > seen.tol) return false;
        const for_ = s.made.box orelse return true;
        return part.x0 >= for_.x0 and part.y0 >= for_.y0 and part.x1 <= for_.x1 and part.y1 <= for_.y1;
    }

    fn make(s: *Shown, a: Allocator, seen: Seen) !void {
        s.own = s.outline.bounds();
        // Twice as close as asked, so that coming nearer does not make it
        // each frame.
        var w: Seen = .{ .tol = seen.tol / 2 };
        // Whole, when that takes few pieces; else a view's width round the
        // view, so that moving does not either.
        const size = @max(s.own.width(), s.own.height());
        if (size > w.tol * 20000) if (seen.box) |b| {
            const mx = b.width();
            const my = b.height();
            w.box = .{ .x0 = b.x0 - mx, .y0 = b.y0 - my, .x1 = b.x1 + mx, .y1 = b.y1 + my };
        };
        const lines = try a.alloc([]const geom.Point, s.outline.wires.len);
        for (s.outline.wires, lines) |c, *l| l.* = try ring(a, c.segments, w);
        // Its overlaps resolved: glyphs from variable fonts keep overlapping
        // and self-crossing contours, which DVUI's triangulator fills
        // wrongly. The triangles are drawn as they are.
        s.region = try geom.fill.nonzero(a, lines, w.tol * 0.2);
        s.lines = lines;
        s.made = w;
    }
};

fn meet(a: geom.Box, b: geom.Box) ?geom.Box {
    const m: geom.Box = .{ .x0 = @max(a.x0, b.x0), .y0 = @max(a.y0, b.y0), .x1 = @min(a.x1, b.x1), .y1 = @min(a.y1, b.y1) };
    return if (m.x0 <= m.x1 and m.y0 <= m.y1) m else null;
}
