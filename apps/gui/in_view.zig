//! What of the drawing a view shows, given to the renderer and nothing else
//! (Mnemopyx, 2026-12-31: "convert and filter, then send what is actually
//! viewable to be rendered"). A place in the drawing is made a place on the
//! screen in doubles (`View.at`, `Px`), what crosses the clip is cut there,
//! what is outside it is dropped, and only then are they the f32 pixels the
//! renderer takes: an f32 holds a pixel only up to some 16 million, and a
//! line seen from near may end a million million away.
//!
//! Lines, outlines, areas and dashes placed in the drawing come here.
//! `View.toPx` is for one point whose mark is the screen's own size (a dot,
//! a label); `scripts/check-in-view.py` (in `zig build checks`) refuses a
//! line drawn from its points.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const canvas_paint = @import("canvas/paint.zig");

const window = geom.window;

/// A place on the screen, pixels, not yet cut to it.
pub const Px = geom.Point;

/// How far past the clip a shape is kept whole, pixels: an f32 is good to a
/// five hundredth of one there. Enough that a stroke's own width, its joins
/// and its ends stay as they are.
const room = 4096;

/// The clip, `past` pixels larger all round.
pub fn clip(past: f64) geom.Box {
    const c = dvui.clipGet();
    return .{ .x0 = c.x - past, .y0 = c.y - past, .x1 = @as(f64, c.x) + c.w + past, .y1 = @as(f64, c.y) + c.h + past };
}

pub fn physical(p: Px) dvui.Point.Physical {
    return .{ .x = @floatCast(p.x), .y = @floatCast(p.y) };
}

pub fn of(p: dvui.Point.Physical) Px {
    return .{ .x = p.x, .y = p.y };
}

fn cast(a: std.mem.Allocator, pts: []const Px) ?[]const dvui.Point.Physical {
    const out = a.alloc(dvui.Point.Physical, pts.len) catch return null;
    for (pts, out) |p, *o| o.* = physical(p);
    return out;
}

/// A polyline, or a closed outline (`opts.closed`), stroked where it shows.
pub fn stroke(pts: []const Px, opts: dvui.Path.StrokeOptions) void {
    const a = dvui.currentWindow().arena();
    const r = window.runs(a, pts, opts.closed, clip(room + opts.thickness)) catch return;
    if (r.whole) return dvui.Path.stroke(.{ .points = cast(a, pts) orelse return }, opts);
    var open = opts;
    open.closed = false;
    for (r.runs) |run| dvui.Path.stroke(.{ .points = cast(a, run) orelse return }, open);
}

/// A convex polygon filled where it shows.
pub fn fillConvex(pts: []const Px, opts: dvui.Path.FillConvexOptions) void {
    const a = dvui.currentWindow().arena();
    const cut = window.convex(a, pts, clip(room)) catch return;
    if (cut.len >= 3) dvui.Path.fillConvex(.{ .points = cast(a, cut) orelse return }, opts);
}

/// Triangles in a frame `to` maps to the screen, those that show. `shade`
/// gives a place in that frame its look: `at(q) Look`.
pub fn triangles(tris: []const [3]geom.Point, to: geom.Affine, shade: anytype, tex: ?dvui.Texture) void {
    const back = to.inverse() orelse return;
    const near = clip(room);
    const seen = clip(1);
    const a = dvui.currentWindow().arena();
    var b: Batch = .{ .tex = tex };
    defer b.flush();
    for (tris) |t| {
        const q = [3]Px{ to.apply(t[0]), to.apply(t[1]), to.apply(t[2]) };
        var own: geom.Box = .empty;
        for (q) |p| own = own.addPoint(p);
        if (!(own.x0 <= seen.x1 and own.x1 >= seen.x0 and own.y0 <= seen.y1 and own.y1 >= seen.y0)) continue;
        if (own.x0 >= near.x0 and own.y0 >= near.y0 and own.x1 <= near.x1 and own.y1 <= near.y1) {
            b.add(&q, &.{ shade.at(t[0]), shade.at(t[1]), shade.at(t[2]) });
            continue;
        }
        const cut = window.convex(a, &q, near) catch return;
        if (cut.len < 3) continue;
        const looks = a.alloc(Look, cut.len) catch return;
        for (cut, looks) |p, *l| l.* = shade.at(back.apply(p));
        b.add(cut, looks);
    }
}

/// A band a pixel wide round closed loops, in from the loops' look to
/// nothing, where they show: what antialiases an area's edge. The loops keep
/// what is filled on their left, in their own frame.
pub fn fringe(loops: []const []const geom.Point, to: geom.Affine, shade: anytype, tex: ?dvui.Texture) void {
    const back = to.inverse() orelse return;
    const near = clip(room);
    const seen = clip(4);
    const a = dvui.currentWindow().arena();
    // A map that mirrors puts what is filled on the other side.
    const side: f64 = if (to.det() < 0) -1 else 1;
    var b: Batch = .{ .tex = tex };
    defer b.flush();
    for (loops) |loop| {
        const n = loop.len;
        if (n < 3) continue;
        const pts = a.alloc(Px, n) catch return;
        for (loop, pts) |q, *p| p.* = to.apply(q);
        // How far out each corner's band goes: mitred, within reason.
        const out = a.alloc(geom.Point, n) catch return;
        var before = outward(pts[n - 1], pts[0], side);
        for (pts, out, 0..) |p, *o, i| {
            const after = outward(p, pts[(i + 1) % n], side);
            var v: geom.Point = .{ .x = (before.x + after.x) / 2, .y = (before.y + after.y) / 2 };
            before = after;
            const d2 = v.x * v.x + v.y * v.y;
            if (d2 > 1e-6) v = .{ .x = v.x / d2, .y = v.y / d2 };
            const len = @sqrt(v.x * v.x + v.y * v.y);
            if (len > 2) v = .{ .x = v.x * 2 / len, .y = v.y * 2 / len };
            o.* = v;
        }
        for (0..n) |i| {
            const j = (i + 1) % n;
            if (window.part(pts[i], pts[j], seen) == null) continue;
            const t = window.part(pts[i], pts[j], near) orelse continue;
            const p = window.along(pts[i], pts[j], t[0]);
            const q = window.along(pts[i], pts[j], t[1]);
            const po = window.along(out[i], out[j], t[0]);
            const qo = window.along(out[i], out[j], t[1]);
            const lp: Look = shade.at(if (t[0] <= 0) loop[i] else back.apply(p));
            const lq: Look = shade.at(if (t[1] >= 1) loop[j] else back.apply(q));
            b.add(
                &.{ p, .{ .x = p.x + po.x, .y = p.y + po.y }, .{ .x = q.x + qo.x, .y = q.y + qo.y }, q },
                &.{ lp, .{ .col = .transparent, .uv = lp.uv }, .{ .col = .transparent, .uv = lq.uv }, lq },
            );
        }
    }
}

/// The unit normal out of the edge from `p` to `q`.
fn outward(p: Px, q: Px, side: f64) geom.Point {
    const dx = q.x - p.x;
    const dy = q.y - p.y;
    const len = @sqrt(dx * dx + dy * dy);
    if (len == 0) return .{ .x = 0, .y = 0 };
    return .{ .x = side * dy / len, .y = -side * dx / len };
}

/// A rectangle's image, `corners` where its corners are on the screen from
/// (0, 1) round to (0, 0) of the picture, drawn where it shows.
pub fn picture(corners: [4]Px, tex: dvui.Texture, colour: dvui.Color) void {
    const o = corners[0];
    const u: geom.Point = .{ .x = corners[1].x - o.x, .y = corners[1].y - o.y };
    const v: geom.Point = .{ .x = corners[3].x - o.x, .y = corners[3].y - o.y };
    const Shade = struct {
        col: dvui.Color.PMA,
        pub fn at(s: @This(), q: geom.Point) Look {
            return .{ .col = s.col, .uv = .{ @floatCast(q.x), @floatCast(1 - q.y) } };
        }
    };
    const unit = [2][3]geom.Point{
        .{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 0 }, .{ .x = 1, .y = 1 } },
        .{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 }, .{ .x = 0, .y = 1 } },
    };
    triangles(&unit, .{ .a = u.x, .b = u.y, .c = v.x, .d = v.y, .e = o.x, .f = o.y }, Shade{ .col = .fromColor(colour) }, tex);
}

pub const Look = struct { col: dvui.Color.PMA, uv: @Vector(2, f32) = @splat(0) };

/// Convex polygons gathered into as few draws as there may be.
pub const Batch = struct {
    tex: ?dvui.Texture = null,
    vtx: std.ArrayList(dvui.Vertex) = .empty,
    idx: std.ArrayList(dvui.Vertex.Index) = .empty,
    bounds: geom.Box = .empty,

    /// Vertex indices may be 16-bit.
    const most = 60000;

    pub fn add(b: *Batch, pts: []const Px, looks: []const Look) void {
        const a = dvui.currentWindow().arena();
        if (b.vtx.items.len + pts.len > most) b.flush();
        const from: dvui.Vertex.Index = @intCast(b.vtx.items.len);
        b.vtx.ensureUnusedCapacity(a, pts.len) catch return;
        b.idx.ensureUnusedCapacity(a, 3 * (pts.len - 2)) catch return;
        for (pts, looks) |p, l| {
            b.vtx.appendAssumeCapacity(.{ .pos = physical(p), .col = l.col, .uv = l.uv });
            b.bounds = b.bounds.addPoint(p);
        }
        const v = b.vtx.items[from..];
        for (1..pts.len - 1) |k| {
            const i: dvui.Vertex.Index = @intCast(k);
            b.idx.appendSliceAssumeCapacity(&canvas_paint.ccw(v[0].pos, v[k].pos, v[k + 1].pos, from, from + i, from + i + 1));
        }
    }

    pub fn flush(b: *Batch) void {
        if (b.idx.items.len > 0) {
            const o = b.bounds;
            dvui.renderTriangles(.{ .vertexes = b.vtx.items, .indices = b.idx.items, .bounds = .{ .x = @floatCast(o.x0), .y = @floatCast(o.y0), .w = @floatCast(o.width()), .h = @floatCast(o.height()) } }, b.tex) catch {};
        }
        b.vtx = .empty;
        b.idx = .empty;
        b.bounds = .empty;
    }
};
