const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const curves = @import("../curves.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("session.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_sigils = @import("sigils.zig");
const sketch_select = @import("select.zig");
const cdim = @import("graven_layout").model.sketch_.constraint.dimension;
const skl = layout.model.sketch_;
const marks = layout.sketch_marks;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// Something picked in a sketch: a point of a geometry, a curve, or a
/// constraint (from the list).
pub const SkPick = union(enum) {
    point: skl.PointRef,
    curve: skl.GeomId,
    constraint: skl.ConstraintId,
    /// Part of a curve between its cuts (Shift+click): its ends, points
    /// on it, crossings (`skl.pieces`).
    piece: skl.pieces.Found,
    /// Where two curves cross (no point there yet): a constraint tool
    /// makes a point there, held on both, and constrains that (the owner,
    /// 2026-11-26).
    crossing: skl.pieces.Crossing,
    /// A path divided in equal parts (`skl.wires`), by one of its marks.
    wire: u32,
};

/// Points of interest near the pointer, nearest first (points before
/// curves), with where each is (the sketch's frame).
pub const SkHit = struct { pick: SkPick, at: geom.Point };

pub var sk_hits: [24]SkHit = undefined;

pub var sk_nhits: usize = 0;

pub var sk_lock_px: dvui.Point.Physical = .{};

/// Where the pointer was at the last position event in sketch mode.
pub var sk_last_px: dvui.Point.Physical = .{};

pub var sk_lock_index: usize = 0;

/// The pointer, in the sketch's frame.
pub var sk_pointer: ?geom.Point = null;

pub const skVal = marks.val;
pub const skDist = marks.dist;

pub fn normAngle(t: f64) f64 {
    var x = @mod(t, 2 * std.math.pi);
    if (x < 0) x += 2 * std.math.pi;
    return x;
}

/// The nearest point of geometry `g` as drawn (its curves flattened to a
/// tenth of a pixel, then on the chord there).
fn skNearestDrawn(s: *const skl.Sketch, g: skl.Geometry, q: geom.Point) ?geom.Point {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    s.appendSegments(a, g, &segs) catch return null;
    if (segs.items.len == 0) return null;
    var best: ?geom.Point = null;
    var bd = std.math.inf(f64);
    for (segs.items) |seg| {
        // On the screen, `q` at its middle (refined near it only: what is
        // far from it is not nearest), then back.
        const near = 1000;
        const ppm = doc.state.view.ppm;
        const seen: curves.Seen = .{ .to = .{ .a = ppm, .d = ppm, .e = -q.x * ppm, .f = -q.y * ppm }, .box = .{ .x0 = -near, .y0 = -near, .x1 = near, .y1 = near } };
        const pts = curves.placed(a, curves.run(a, &.{seg}, seen) catch return null, seen, .identity) catch return null;
        for (pts[0 .. pts.len - 1], pts[1..]) |p0, p1| {
            const vx = p1.x - p0.x;
            const vy = p1.y - p0.y;
            const l2 = vx * vx + vy * vy;
            const t = if (l2 > 0) std.math.clamp(((q.x - p0.x) * vx + (q.y - p0.y) * vy) / l2, 0, 1) else 0;
            const at: geom.Point = .{ .x = p0.x + t * vx, .y = p0.y + t * vy };
            const d = skDist(at, q);
            if (d < bd) {
                bd = d;
                best = at;
            }
        }
    }
    return best;
}

/// The nearest place on geometry `g` to `q`, if it has one there.
pub fn skNearestOn(s: *const skl.Sketch, g: skl.Geometry, gi: skl.GeomId, q: geom.Point) ?geom.Point {
    // Geometry under its object's transform: the nearest point of it as
    // drawn (mapped), whatever its kind.
    const mapped = s.groups.transformed and !std.meta.eql(s.groups.matrix(g.group), geom.Affine.identity);
    switch (g.kind) {
        .point, .affine, .tessellation => return null,
        .polar_grid => {},
        else => if (mapped) return skNearestDrawn(s, g, q),
    }
    switch (g.kind) {
        .point, .affine, .tessellation => return null,
        // An ellipse: the nearest point of it drawn finely (a tenth of a
        // pixel), then on the chord there.
        .ellipse => return skNearestDrawn(s, g, q),
        .bezier => |bz| return geom.cubicAt(s.bezierPoints(bz), geom.cubicNearest(s.bezierPoints(bz), q)),
        // Its nearest ring or border (indexed curves of it).
        .polar_grid => {
            const n = (skl.pieces.nearestPart(s, dvui.currentWindow().arena(), gi, q) catch null) orelse return null;
            return n.at;
        },
        .segment, .line, .ray => {
            const l = marks.lineOf(s, g) orelse return null;
            var t = (q.x - l.p.x) * l.d.x + (q.y - l.p.y) * l.d.y;
            switch (g.kind) {
                .segment => |sg| t = std.math.clamp(t, 0, skDist(skVal(s, sg.a), skVal(s, sg.b))),
                .ray => t = @max(t, 0),
                else => {},
            }
            return .{ .x = l.p.x + t * l.d.x, .y = l.p.y + t * l.d.y };
        },
        .circle => |ci| {
            const c = skVal(s, ci.c);
            const r = s.vars.items[ci.r];
            const d = skDist(q, c);
            if (d == 0) return null;
            return .{ .x = c.x + (q.x - c.x) * r / d, .y = c.y + (q.y - c.y) * r / d };
        },
        .arc => |ar| {
            const c = skVal(s, ar.c);
            const a = skVal(s, ar.a);
            const b = skVal(s, ar.b);
            const r = skDist(a, c);
            const d = skDist(q, c);
            if (d == 0) return null;
            const a0 = std.math.atan2(a.y - c.y, a.x - c.x);
            const sweep = normAngle(std.math.atan2(b.y - c.y, b.x - c.x) - a0);
            if (normAngle(std.math.atan2(q.y - c.y, q.x - c.x) - a0) > sweep) return null;
            return .{ .x = c.x + (q.x - c.x) * r / d, .y = c.y + (q.y - c.y) * r / d };
        },
    }
}

/// The points of interest within `radius` of `q`: points first, nearest
/// first, then curves.
/// Only what is drawn is hit: nothing of a kind `hidden` hides.
pub fn skFindHits(s: *const skl.Sketch, q: geom.Point, radius: f64, hidden: Tags) void {
    sk_nhits = 0;
    var on_curve: [24]SkHit = undefined;
    var ncurves: usize = 0;
    var pdist: [24]f64 = undefined;
    var cdist: [24]f64 = undefined;
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed) continue;
        const tags = layout.tags.ofGeometry(g);
        if (!hidden.shows(tags)) continue;
        var buf: [marks.most_points]skl.PointRef = undefined;
        for (marks.pointsOf(s, g, &buf, @intCast(gi), dvui.currentWindow().arena())) |r| {
            if (!hidden.showsTag(.points) and !g.reference) break;
            const p = s.point(r) catch continue;
            const d0 = skDist(p, q);
            if (d0 > radius or sk_nhits >= sk_hits.len) continue;
            // The sketch's own origin after its geometry at the same place
            // (an array's centre sits on it).
            const d = if (g.reference) d0 + radius else d0;
            // Insertion by distance.
            var k = sk_nhits;
            while (k > 0 and pdist[k - 1] > d) : (k -= 1) {
                sk_hits[k] = sk_hits[k - 1];
                pdist[k] = pdist[k - 1];
            }
            sk_hits[k] = .{ .pick = .{ .point = r }, .at = p };
            pdist[k] = d;
            sk_nhits += 1;
        }
        if (skNearestOn(s, g, @intCast(gi), q)) |p| {
            const d0 = skDist(p, q);
            if (d0 > radius or ncurves >= on_curve.len) continue;
            // The sketch's axes after its own on_curve (an edge's middle is
            // often on one).
            const d = if (g.reference) d0 + radius else d0;
            var k = ncurves;
            while (k > 0 and cdist[k - 1] > d) : (k -= 1) {
                on_curve[k] = on_curve[k - 1];
                cdist[k] = cdist[k - 1];
            }
            on_curve[k] = .{ .pick = .{ .curve = @intCast(gi) }, .at = p };
            cdist[k] = d;
            ncurves += 1;
        }
    }
    // Where on_curve cross (no point there yet), among the points: a
    // constraint's target, made a point when one names it.
    var xs: [8]skl.pieces.Crossing = undefined;
    for (xs[0..skl.pieces.crossingsNear(s, q, radius, &xs)]) |x| {
        if (sk_nhits >= sk_hits.len) break;
        // One inside an object (a polygon's side touching its own
        // inscribed circle) is its own construction: from outside, a
        // click there picks the object by its curve, as anywhere on it.
        if (sketch_select.skCrossingSealed(s, x)) continue;
        const d = skDist(x.at, q);
        var k = sk_nhits;
        while (k > 0 and pdist[k - 1] > d) : (k -= 1) {
            sk_hits[k] = sk_hits[k - 1];
            pdist[k] = pdist[k - 1];
        }
        sk_hits[k] = .{ .pick = .{ .crossing = x }, .at = x.at };
        pdist[k] = d;
        sk_nhits += 1;
    }
    // Dimensions, by their value or their line (after points, before
    // on_curve): pressed and dragged, they are placed.
    const px = dvui.windowNaturalScale();
    for (s.constraints.items, 0..) |c, ci| {
        if (sk_nhits >= sk_hits.len) break;
        if (c.place.hidden or !hidden.showsTag(.dimensions)) continue;
        const text_at: geom.Point, const near = if (marks.measure(s, c)) |ms| blk: {
            const d = sketch_annotate.skLinear(ms, c);
            break :blk .{ d.text_at, @min(skDist(d.text_at, q), segPointDist(d.line[0], d.line[1], q)) };
        } else if (marks.round(s, c)) |m| blk: {
            var tb: [64]u8 = undefined;
            const w = strokefont.width(sketch_annotate.skDimLabel(&tb, c)) * canvas_dims.dim_cap;
            const d = cdim.radial(m, c.place, cdim.Style.screen(doc.state.view.ppm / px, w));
            // The value sits above its line: its middle there picks it too.
            const lift = canvas_dims.dim_cap / 2 / doc.state.view.ppm;
            const mid: geom.Point = .{ .x = d.text_at.x - d.text_dir.y * lift, .y = d.text_at.y + d.text_dir.x * lift };
            break :blk .{ d.text_at, @min(@min(skDist(d.text_at, q), skDist(mid, q)), segPointDist(d.line[0], d.line[1], q)) };
        } else if (sketch_annotate.skAngled(s, c)) |d| .{ d.text_at, @min(skDist(d.text_at, q), d.off(q)) } else continue;
        if (near > radius) continue;
        sk_hits[sk_nhits] = .{ .pick = .{ .constraint = @intCast(ci) }, .at = text_at };
        sk_nhits += 1;
    }
    // Constraint marks (a coincidence's ring; the sigils and the values in
    // their rows, where `sigils.zig` puts them), as drawn:
    // one under the pointer before the on_curve; one only near it after
    // them (a mark sits beside its curve, which a click there means).
    var near_marks: [8]SkHit = undefined;
    var nnear: usize = 0;
    for (0..s.constraints.items.len) |ci| {
        const spot = skMarkSpot(s, @intCast(ci), hidden) orelse continue;
        skMarkHit(spot, .{ .constraint = @intCast(ci) }, q, radius, &near_marks, &nnear);
    }
    for (sketch_sigils.collect(dvui.currentWindow().arena(), s, hidden).sigils) |g| {
        // A little larger than drawn, to pick.
        const more = 2 * px / @max(doc.state.view.ppm, 1e-6);
        skMarkHit(.{ .at = g.at, .hw = g.hw + more, .hh = g.hh + more }, .{ .constraint = g.c }, q, radius, &near_marks, &nnear);
    }
    // A divided path's marks (after points and dimensions, before
    // on_curve): a click on one chooses the path's marks; Tab locks on.
    if (hidden.showsTag(.constraints)) {
        const ar = dvui.currentWindow().arena();
        for (s.wires.items, 0..) |w, wi| {
            if (w.removed) continue;
            for (skl.wires.marks(s, ar, w) catch continue) |mk| {
                if (sk_nhits >= sk_hits.len) break;
                if (skDist(mk.at, q) > radius) continue;
                sk_hits[sk_nhits] = .{ .pick = .{ .wire = @intCast(wi) }, .at = mk.at };
                sk_nhits += 1;
            }
        }
    }
    for (on_curve[0..ncurves]) |c| {
        if (sk_nhits >= sk_hits.len) break;
        sk_hits[sk_nhits] = c;
        sk_nhits += 1;
    }
    for (near_marks[0..nnear]) |c| {
        if (sk_nhits >= sk_hits.len) break;
        sk_hits[sk_nhits] = c;
        sk_nhits += 1;
    }
}

/// A mark where it is drawn: its middle in the sketch's frame and its
/// half width and height (mm).
const SkMarkSpot = struct { at: geom.Point, hw: f64, hh: f64 };

/// A coincidence's ring, when shown; null for any other constraint.
fn skMarkSpot(s: *const skl.Sketch, ci: skl.ConstraintId, hidden: Tags) ?SkMarkSpot {
    const c = s.constraints.items[ci];
    if (c.kind != .coincident or !hidden.showsTag(.constraints)) return null;
    if (sketch_annotate.skConstraintTucked(s, ci)) return null;
    const r = 5 * dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
    return .{ .at = sketch_annotate.skAnchor(s, c) orelse return null, .hw = r, .hh = r };
}

/// A mark's hit: before the curves when the pointer is on it (within
/// 3 px), kept in `near` (after them) when it is only within `radius`.
fn skMarkHit(spot: SkMarkSpot, what: SkPick, q: geom.Point, radius: f64, near: []SkHit, nnear: *usize) void {
    const dx = @max(@abs(q.x - spot.at.x) - spot.hw, 0);
    const dy = @max(@abs(q.y - spot.at.y) - spot.hh, 0);
    const d = @sqrt(dx * dx + dy * dy);
    if (d > radius) return;
    if (d * doc.state.view.ppm <= 3 * dvui.windowNaturalScale()) {
        if (sk_nhits >= sk_hits.len) return;
        sk_hits[sk_nhits] = .{ .pick = what, .at = spot.at };
        sk_nhits += 1;
    } else if (nnear.* < near.len) {
        near[nnear.*] = .{ .pick = what, .at = spot.at };
        nnear.* += 1;
    }
}

/// The equal constraint a set's member mark stands for: the latest
/// naming it as its second, else as its first.
pub fn skEqualMemberConstraint(s: *const skl.Sketch, m: sketch_annotate.EqualSets.Member) ?skl.ConstraintId {
    var first: ?skl.ConstraintId = null;
    var i = s.constraints.items.len;
    while (i > 0) {
        i -= 1;
        if (sketch_annotate.skConstraintTucked(s, @intCast(i))) continue;
        const c = s.constraints.items[i];
        const pr = sketch_annotate.EqualSets.pair(c, s) orelse continue;
        if (std.meta.eql(pr[1], m)) return @intCast(i);
        if (first == null and std.meta.eql(pr[0], m)) first = @intCast(i);
    }
    return first;
}

/// How far point `q` is from the segment `a`–`b`.
pub fn segPointDist(a: geom.Point, b: geom.Point, q: geom.Point) f64 {
    const vx = b.x - a.x;
    const vy = b.y - a.y;
    const len2 = vx * vx + vy * vy;
    const t = if (len2 > 0) std.math.clamp(((q.x - a.x) * vx + (q.y - a.y) * vy) / len2, 0, 1) else 0;
    return skDist(.{ .x = a.x + t * vx, .y = a.y + t * vy }, q);
}

/// Whether `g` is the sketch's origin or one of its axes.
fn isAxis(s: *const skl.Sketch, g: skl.GeomId) bool {
    return g < s.geometry.items.len and s.geometry.items[g].reference;
}

/// What the pointer is on: the locked hit, else the nearest.
pub fn skTarget() ?SkHit {
    if (doc.sk_lock) |l| return l;
    // Where a curve crosses an axis, the curve is meant, not the crossing
    // (Tab still locks onto that).
    if (sk_nhits > 0 and sk_hits[0].pick == .crossing) {
        const x = sk_hits[0].pick.crossing;
        if (sketch_session.skItem()) |it| if (isAxis(it.sketch, x.a) or isAxis(it.sketch, x.b)) for (sk_hits[1..sk_nhits]) |h| switch (h.pick) {
            .crossing => {},
            .curve => |g| if (!isAxis(it.sketch, g)) return h,
            else => return h,
        };
    }
    if (sk_nhits > 0) return sk_hits[0];
    return null;
}
