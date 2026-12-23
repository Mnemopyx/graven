const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("../views.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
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
const sketch_select = @import("select.zig");
const cdim = @import("graven_layout").model.sketch_.constraint.dimension;
const skl = layout.model.sketch_;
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

pub fn skVal(s: *const skl.Sketch, p: skl.Pt) geom.Point {
    return .{ .x = s.vars.items[p.x], .y = s.vars.items[p.y] };
}

pub fn skDist(a: geom.Point, b: geom.Point) f64 {
    return @sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

pub fn normAngle(t: f64) f64 {
    var x = @mod(t, 2 * std.math.pi);
    if (x < 0) x += 2 * std.math.pi;
    return x;
}

/// A straight geometry's point and unit direction.
pub fn skLineOf(s: *const skl.Sketch, g: skl.Geometry) ?struct { p: geom.Point, d: geom.Point } {
    switch (g.kind) {
        .segment => |sg| {
            const a = skVal(s, sg.a);
            const b = skVal(s, sg.b);
            const l = skDist(a, b);
            if (l == 0) return null;
            return .{ .p = a, .d = .{ .x = (b.x - a.x) / l, .y = (b.y - a.y) / l } };
        },
        .line => |ln| {
            const th = s.vars.items[ln.theta];
            const rho = s.vars.items[ln.rho];
            return .{ .p = .{ .x = rho * @cos(th), .y = rho * @sin(th) }, .d = .{ .x = -@sin(th), .y = @cos(th) } };
        },
        .ray => |ry| {
            const an = s.vars.items[ry.angle];
            return .{ .p = skVal(s, ry.o), .d = .{ .x = @cos(an), .y = @sin(an) } };
        },
        else => return null,
    }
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
        var pts: std.ArrayList(geom.Point) = .empty;
        pts.append(a, seg.start()) catch return null;
        app.flatten(a, &pts, seg, 0.1 / doc.state.view.ppm) catch return null;
        for (pts.items[0 .. pts.items.len - 1], pts.items[1..]) |p0, p1| {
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
            const l = skLineOf(s, g) orelse return null;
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

/// The points of a geometry, with their roles: a macro's bind points too,
/// the last of each run as `last` (it stays the last as counts change).
pub fn skPointsOf(s: *const skl.Sketch, g: skl.Geometry, buf: *[sketch_session.sk_points_max]skl.PointRef, id: skl.GeomId) []skl.PointRef {
    switch (g.kind) {
        // A grid fill's: its centre and its tiles' corners inside its area.
        .tessellation => |t| if (t.grid) {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            const ns = skl.tessellation.nodes(s, dvui.currentWindow().arena(), t) catch &.{};
            for (ns) |x| {
                if (n >= buf.len) break;
                const r = skl.geometry.Tessellation.nodeRef(x.i, x.j, x.k);
                buf[n] = .{ .geom = id, .role = .node, .i = r[0], .j = r[1] };
                n += 1;
            }
            return buf[0..n];
        },
        // A dial's: each large tick's two ends and label place, each
        // small tick's inner end (the last tick as `last`).
        .polar_grid => |pg| if (pg.dial != null) {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            for (0..pg.cols + 1) |i| {
                if (n + 3 > buf.len) break;
                const ii: u32 = if (i == pg.cols) skl.geometry.last else @intCast(i);
                const k: u32 = @intCast(i);
                // A small tick's inner end only: its outer ends crowd the
                // rim (they are still bind points, on its ring's pieces).
                if (pg.large(k)) {
                    buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = 0 };
                    n += 1;
                }
                buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = pg.innerRing(k) };
                n += 1;
                if (pg.large(k)) {
                    buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = skl.geometry.last };
                    n += 1;
                }
            }
            return buf[0..n];
        } else {
            buf[0] = .{ .geom = id, .role = .centre };
            var n: usize = 1;
            for (0..pg.rings + 1) |j| for (0..pg.cols + 1) |i| {
                if (n >= buf.len) break;
                const ii: u32 = if (i == pg.cols) skl.geometry.last else @intCast(i);
                const jj: u32 = if (j == pg.rings) skl.geometry.last else @intCast(j);
                buf[n] = .{ .geom = id, .role = .node, .i = ii, .j = jj };
                n += 1;
            };
            return buf[0..n];
        },
        else => {},
    }
    const roles: []const @FieldType(skl.PointRef, "role") = switch (g.kind) {
        .point, .affine => &.{.point},
        .segment => &.{ .start, .end },
        .circle => &.{.centre},
        // As it was drawn (the owner, 2026-12-02): a three-point arc by
        // its three points, a tangent arc by its ends; only an arc drawn
        // about its centre offers its centre.
        .arc => |ar| switch (ar.by) {
            .centre => &.{ .centre, .start, .end },
            .three_points => if (ar.through != null) &.{ .start, .through, .end } else &.{ .start, .end },
            .tangent => &.{ .start, .end },
        },
        .ellipse => |e| if (e.ends != null) &.{ .centre, .major, .minor, .start, .end } else &.{ .centre, .major, .minor },
        .bezier => &.{ .start, .control1, .control2, .end },
        .ray => &.{.origin},
        .line, .polar_grid => &.{},
        .tessellation => &.{.centre},
    };
    for (roles, 0..) |r, i| buf[i] = .{ .geom = id, .role = r };
    return buf[0..roles.len];
}

/// The points of interest within `radius` of `q`: points first, nearest
/// first, then curves.
/// Only what is drawn is hit: nothing of a kind `hidden` hides.
pub fn skFindHits(s: *const skl.Sketch, q: geom.Point, radius: f64, hidden: Tags) void {
    sk_nhits = 0;
    var curves: [24]SkHit = undefined;
    var ncurves: usize = 0;
    var pdist: [24]f64 = undefined;
    var cdist: [24]f64 = undefined;
    for (s.geometry.items, 0..) |g, gi| {
        if (g.removed) continue;
        const tags = layout.tags.ofGeometry(g);
        if (!hidden.shows(tags)) continue;
        var buf: [sketch_session.sk_points_max]skl.PointRef = undefined;
        for (skPointsOf(s, g, &buf, @intCast(gi))) |r| {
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
            if (d0 > radius or ncurves >= curves.len) continue;
            // The sketch's axes after its own curves (an edge's middle is
            // often on one).
            const d = if (g.reference) d0 + radius else d0;
            var k = ncurves;
            while (k > 0 and cdist[k - 1] > d) : (k -= 1) {
                curves[k] = curves[k - 1];
                cdist[k] = cdist[k - 1];
            }
            curves[k] = .{ .pick = .{ .curve = @intCast(gi) }, .at = p };
            cdist[k] = d;
            ncurves += 1;
        }
    }
    // Where curves cross (no point there yet), among the points: a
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
    // curves): pressed and dragged, they are placed.
    const px = dvui.windowNaturalScale();
    for (s.constraints.items, 0..) |c, ci| {
        if (sk_nhits >= sk_hits.len) break;
        if (c.place.hidden or !hidden.showsTag(.dimensions)) continue;
        const text_at: geom.Point, const near = if (sketch_annotate.skDimMeasure(s, c)) |ms| blk: {
            const d = cdim.linear(ms, sketch_annotate.skPlaceOf(c), cdim.Style.screen(doc.state.view.ppm / px, 0));
            break :blk .{ d.text_at, @min(skDist(d.text_at, q), segPointDist(d.line[0], d.line[1], q)) };
        } else if (sketch_annotate.skRound(s, c)) |m| blk: {
            var tb: [64]u8 = undefined;
            const w = strokefont.width(sketch_annotate.skDimLabel(&tb, c)) * canvas_dims.dim_cap;
            const d = cdim.radial(m, c.place, cdim.Style.screen(doc.state.view.ppm / px, w));
            // The value sits above its line: its middle there picks it too.
            const lift = canvas_dims.dim_cap / 2 / doc.state.view.ppm;
            const mid: geom.Point = .{ .x = d.text_at.x - d.text_dir.y * lift, .y = d.text_at.y + d.text_dir.x * lift };
            break :blk .{ d.text_at, @min(@min(skDist(d.text_at, q), skDist(mid, q)), segPointDist(d.line[0], d.line[1], q)) };
        } else continue;
        if (near > radius) continue;
        sk_hits[sk_nhits] = .{ .pick = .{ .constraint = @intCast(ci) }, .at = text_at };
        sk_nhits += 1;
    }
    // Constraint marks (H, V, ||, a coincidence's ring, an angle's value
    // beside its corner, an equal set's "=" on each member), as drawn:
    // one under the pointer before the curves; one only near it after
    // them (a mark sits beside its curve, which a click there means).
    var near_marks: [8]SkHit = undefined;
    var nnear: usize = 0;
    for (0..s.constraints.items.len) |ci| {
        const spot = skMarkSpot(s, @intCast(ci), hidden) orelse continue;
        skMarkHit(spot, .{ .constraint = @intCast(ci) }, q, radius, &near_marks, &nnear);
    }
    if (hidden.showsTag(.constraints)) {
        var eq_sets: sketch_annotate.EqualSets = .{};
        eq_sets.build(dvui.currentWindow().arena(), s);
        for (eq_sets.members.items) |m| {
            const ci = skEqualMemberConstraint(s, m) orelse continue;
            const at = sketch_annotate.skMemberAt(s, m) orelse continue;
            const mark: []const u8 = if (m.kind == .angle) "≅" else "=";
            const hw = strokefont.width(mark) * canvas_dims.dim_cap * px / 2 / doc.state.view.ppm;
            const hh = canvas_dims.dim_cap * px / 2 / doc.state.view.ppm;
            skMarkHit(.{ .at = at, .hw = hw, .hh = hh }, .{ .constraint = ci }, q, radius, &near_marks, &nnear);
        }
    }
    // A divided path's marks (after points and dimensions, before
    // curves): a click on one chooses the path's marks; Tab locks on.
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
    for (curves[0..ncurves]) |c| {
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

/// A constraint's mark where it is drawn: its middle in the sketch's
/// frame and its half width and height (mm). Null for one drawn as a
/// dimension line (picked by its line and value), an equal one (its
/// set's marks stand for it), or one not shown.
const SkMarkSpot = struct { at: geom.Point, hw: f64, hh: f64 };

fn skMarkSpot(s: *const skl.Sketch, ci: skl.ConstraintId, hidden: Tags) ?SkMarkSpot {
    const c = s.constraints.items[ci];
    if (!hidden.showsTag(sketch_annotate.skConstraintTag(c))) return null;
    if (sketch_annotate.skConstraintTucked(s, ci)) return null;
    switch (c.kind) {
        .equal, .equal_angle => return null,
        .distance, .distance_x, .distance_y, .line_distance => if (sketch_annotate.skDimMeasure(s, c) != null) return null,
        .radius, .diameter => if (sketch_annotate.skRound(s, c) != null) return null,
        else => {},
    }
    const anchor = sketch_annotate.skAnchor(s, c) orelse return null;
    const px = dvui.windowNaturalScale();
    const ppm = @max(doc.state.view.ppm, 1e-6);
    if (c.kind == .coincident) return .{ .at = anchor, .hw = 5 * px / ppm, .hh = 5 * px / ppm };
    // A sigil: where it is placed, a little larger than drawn to pick.
    const at = sketch_annotate.skSigilAt(s, c) orelse return null;
    const sz = sketch_annotate.skSigilSize(c);
    return .{ .at = at, .hw = sz.hw + 2 * px / ppm, .hh = sz.hh + 2 * px / ppm };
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
/// naming it as its second (where its "=" is drawn when chosen), else
/// as its first.
fn skEqualMemberConstraint(s: *const skl.Sketch, m: sketch_annotate.EqualSets.Member) ?skl.ConstraintId {
    var first: ?skl.ConstraintId = null;
    var i = s.constraints.items.len;
    while (i > 0) {
        i -= 1;
        if (sketch_annotate.skConstraintTucked(s, @intCast(i))) continue;
        const pr = sketch_annotate.EqualSets.pair(s.constraints.items[i], s) orelse continue;
        if (std.meta.eql(pr[1], m)) return @intCast(i);
        if (first == null and std.meta.eql(pr[0], m)) first = @intCast(i);
    }
    return first;
}

/// A constraint's mark as text (a coincidence's is a ring, drawn apart):
/// what `drawSketchMode` writes beside its anchor, and what is picked.
pub fn skMarkText(buf: *[64]u8, c: skl.Constraint) []const u8 {
    return switch (c.kind) {
        .coincident => "",
        .horizontal => "H",
        .vertical => "V",
        // Marks drawn in the stroke font's private glyphs: a point on
        // an arc, a line touching an arc (the owner's, 2026-11-24).
        .point_on => "\u{E001}",
        .fixed => "lock",
        .parallel => "||",
        .perpendicular => "perp",
        .tangent => "\u{E000}",
        .equal_angle => "≅",
        .equal => "=",
        .symmetric => "sym",
        .normal => "\u{E000}",
        .direction => "dir",
        .equal_distance => "=",
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length, .joint_angle => sketch_annotate.skDimLabel(buf, c),
    };
}

/// How far point `q` is from the segment `a`–`b`.
fn segPointDist(a: geom.Point, b: geom.Point, q: geom.Point) f64 {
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
