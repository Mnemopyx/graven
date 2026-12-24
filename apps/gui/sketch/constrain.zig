const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const marks = layout.sketch_marks;
const construction_style = @import("../canvas/construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const sketch_session = @import("session.zig");
const sketch_run = @import("run.zig");
const tools = @import("graven_tools");
const sketch_draw = @import("draw.zig");
const sketch_pick = @import("pick.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const sketch_paths = @import("paths.zig");
const cdim = skl.constraint.dimension;

pub const SkKind = enum { coincident, horizontal, vertical, point_on, distance, distance_x, distance_y, radius, diameter, angle, fixed, parallel, perpendicular, tangent, equal, symmetric };

/// Where the selection names a joint: two curves (segments, arcs,
/// Béziers) with an end of each at one place, or (one point chosen) the
/// joint there; for an angle, not two straight ones (those take Angle).
fn skJointFor(s: *const skl.Sketch, p: SkSelParts) ?[2]skl.PointRef {
    const tol = 1e-6;
    const ends = [_]@FieldType(skl.PointRef, "role"){ .start, .end };
    const has = struct {
        fn f(sk: *const skl.Sketch, g: skl.GeomId) bool {
            if (g >= sk.geometry.items.len) return false;
            return switch (sk.geometry.items[g].kind) {
                .segment, .arc, .bezier => true,
                else => false,
            };
        }
    }.f;
    if (p.np == 0 and p.nc == 2) {
        const a = p.curves[0];
        const b = p.curves[1];
        if (a == b or !has(s, a) or !has(s, b)) return null;
        for (ends) |ra| for (ends) |rb| {
            const ea: skl.PointRef = .{ .geom = a, .role = ra };
            const eb: skl.PointRef = .{ .geom = b, .role = rb };
            const qa = s.point(ea) catch continue;
            const qb = s.point(eb) catch continue;
            if (@abs(qa.x - qb.x) < tol and @abs(qa.y - qb.y) < tol) return .{ ea, eb };
        };
        return null;
    }
    // One end chosen: the other curve's end at the same place.
    if (p.np == 1 and p.nc == 0) {
        const r = p.points[0];
        if (r.role != .start and r.role != .end) return null;
        if (!has(s, r.geom)) return null;
        const q = s.point(r) catch return null;
        for (s.geometry.items, 0..) |_, gi| {
            const g: skl.GeomId = @intCast(gi);
            if (g == r.geom or !has(s, g) or s.geometry.items[g].removed) continue;
            for (ends) |rb| {
                const eb: skl.PointRef = .{ .geom = g, .role = rb };
                const qb = s.point(eb) catch continue;
                if (@abs(q.x - qb.x) < tol and @abs(q.y - qb.y) < tol) return .{ r, eb };
            }
        }
    }
    return null;
}

/// The way a curve leaves its end `r` into the curve (unit), as
/// `Local.endDirection` has it.
fn skEndDir(s: *const skl.Sketch, r: skl.PointRef) ?geom.Point {
    if (r.geom >= s.geometry.items.len) return null;
    const q = s.point(r) catch return null;
    const at_start = r.role == .start;
    const d: geom.Point = switch (s.geometry.items[r.geom].kind) {
        .segment, .bezier => blk: {
            const role: @FieldType(skl.PointRef, "role") = switch (s.geometry.items[r.geom].kind) {
                .segment => if (at_start) .end else .start,
                else => if (at_start) .control1 else .control2,
            };
            const o = s.point(.{ .geom = r.geom, .role = role }) catch return null;
            break :blk .{ .x = o.x - q.x, .y = o.y - q.y };
        },
        .arc => blk: {
            const c = s.point(.{ .geom = r.geom, .role = .centre }) catch return null;
            const v: geom.Point = .{ .x = q.x - c.x, .y = q.y - c.y };
            break :blk if (at_start) .{ .x = -v.y, .y = v.x } else .{ .x = v.y, .y = -v.x };
        },
        else => return null,
    };
    const l = @sqrt(d.x * d.x + d.y * d.y);
    if (l < 1e-12) return null;
    return .{ .x = d.x / l, .y = d.y / l };
}

/// Before a joint angle is made: a Bézier's handle at the joint turned
/// to meet it (the second curve's, else the first's), so the handle
/// moves rather than the least change the solve would find moving the
/// rest (the owner, 2026-12-01).
fn skJointHandleFirst(j: anytype) void {
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    const da = skEndDir(s, j.a) orelse return;
    const db = skEndDir(s, j.b) orelse return;
    const cv = @cos(j.value);
    const sv = @sin(j.value);
    // b's way out: a's way in turned by the value; a's: the reverse.
    const want_b: geom.Point = .{ .x = -(da.x * cv - da.y * sv), .y = -(da.x * sv + da.y * cv) };
    const want_a: geom.Point = .{ .x = -(db.x * cv + db.y * sv), .y = -(-db.x * sv + db.y * cv) };
    for ([_]struct { r: skl.PointRef, d: geom.Point }{ .{ .r = j.b, .d = want_b }, .{ .r = j.a, .d = want_a } }) |e| {
        if (e.r.geom >= s.geometry.items.len or s.geometry.items[e.r.geom].kind != .bezier) continue;
        const h: skl.PointRef = .{ .geom = e.r.geom, .role = if (e.r.role == .start) .control1 else .control2 };
        const q = s.point(e.r) catch return;
        const hp = s.point(h) catch return;
        const len = sketch_pick.skDist(q, hp);
        _ = sketch_session.skEdit(.{ .drag = .{ .p = h, .to = .{ .x = q.x + e.d.x * len, .y = q.y + e.d.y * len } } });
        return;
    }
}

/// A joint (`skJointFor`) with a curve at it.
fn skCurvedJoint(s: *const skl.Sketch, p: SkSelParts) ?[2]skl.PointRef {
    const j = skJointFor(s, p) orelse return null;
    if (skIsStraight(s, j[0].geom) and skIsStraight(s, j[1].geom)) return null;
    return j;
}

/// The selection as constraints take it, however much is chosen.
const SkSelParts = struct {
    points: []skl.PointRef = &.{},
    np: usize = 0,
    curves: []skl.GeomId = &.{},
    nc: usize = 0,
};

fn skParts() SkSelParts {
    const a = dvui.currentWindow().arena();
    const sel = sketch_select.skEffective(a);
    var out: SkSelParts = .{
        .points = a.alloc(skl.PointRef, sel.len) catch return .{},
        .curves = a.alloc(skl.GeomId, sel.len) catch return .{},
    };
    for (sel) |p| switch (p) {
        .point => |r| {
            out.points[out.np] = r;
            out.np += 1;
        },
        .curve => |g| {
            out.curves[out.nc] = g;
            out.nc += 1;
        },
        .piece => |f| {
            out.curves[out.nc] = f.geom;
            out.nc += 1;
        },
        // A stand-in, made a point when the constraint is (`skMakeCrossings`).
        .crossing => |x| {
            out.points[out.np] = skCrossingRef(x);
            out.np += 1;
        },
        .constraint, .wire => {},
    };
    return out;
}

/// A selected crossing's stand-in point reference, until it is made a
/// point: an ID past any geometry.
fn skCrossingRef(x: skl.pieces.Crossing) skl.PointRef {
    for (doc.sk_sel.items, 0..) |p, i| switch (p) {
        .crossing => |y| if (std.meta.eql(x, y)) return .{ .geom = std.math.maxInt(u32) - @as(u32, @intCast(i)), .role = .point },
        else => {},
    };
    return .{ .geom = std.math.maxInt(u32), .role = .point };
}

/// Where point `r` is: a selected crossing's stand-in, or a point of the
/// sketch.
fn skPartPoint(s: *const skl.Sketch, r: skl.PointRef) ?geom.Point {
    if (r.geom >= std.math.maxInt(u32) - 64) {
        const i = std.math.maxInt(u32) - r.geom;
        if (i < doc.sk_sel.items.len) switch (doc.sk_sel.items[i]) {
            .crossing => |x| return x.at,
            else => {},
        };
        return null;
    }
    return s.point(r) catch null;
}

/// The selected crossings made points (each held on both its curves),
/// put in the selection in their place: what a constraint tool does
/// before it constrains.
fn skMakeCrossings() void {
    for (doc.sk_sel.items) |*p| switch (p.*) {
        .crossing => |x| {
            const id = sketch_session.skEdit(.{ .crossing = x }) orelse continue;
            p.* = .{ .point = .{ .geom = id, .role = .point } };
        },
        else => {},
    };
}

fn skIsStraight(s: *const skl.Sketch, g: skl.GeomId) bool {
    return switch (s.geometry.items[g].kind) {
        .segment, .line, .ray => true,
        else => false,
    };
}

fn skIsRound(s: *const skl.Sketch, g: skl.GeomId) bool {
    return switch (s.geometry.items[g].kind) {
        .circle, .arc => true,
        else => false,
    };
}

/// FreeCAD's Horizontal/Vertical (A): horizontal or vertical, whichever
/// the selection (two points, or its first straight curve) is nearer now.
pub fn skHorizontalOrVertical() SkKind {
    // Being drawn: whichever is offered.
    if (sketch_run.offers()[1]) |o| return if (o.what == .across) .horizontal else .vertical;
    const it = sketch_session.skItem() orelse return .horizontal;
    const s = it.sketch;
    const p = skParts();
    var d: ?struct { x: f64, y: f64 } = null;
    if (p.np == 2 and p.nc == 0) {
        if (skPartPoint(s, p.points[0])) |a| if (skPartPoint(s, p.points[1])) |b| {
            d = .{ .x = b.x - a.x, .y = b.y - a.y };
        };
    } else if (p.np == 0 and p.nc > 0 and skIsStraight(s, p.curves[0])) {
        if (marks.lineOf(s, s.geometry.items[p.curves[0]])) |l| d = .{ .x = l.d.x, .y = l.d.y };
    }
    const v = d orelse return .horizontal;
    return if (@abs(v.y) > @abs(v.x)) .vertical else .horizontal;
}

/// FreeCAD's Radius/Diameter (R): a whole circle's diameter, an arc's
/// radius (by the first chosen).
pub fn skRadiusOrDiameter() SkKind {
    const it = sketch_session.skItem() orelse return .radius;
    const s = it.sketch;
    const p = skParts();
    if (p.nc == 0) return .radius;
    return switch (s.geometry.items[p.curves[0]].kind) {
        .circle => .diameter,
        else => .radius,
    };
}

/// The constraints `kind` makes from the selection, in the frame's arena:
/// none when it does not fit.
pub fn skConstraintsFor(kind: SkKind) []const skl.Constraint {
    const it = sketch_session.skItem() orelse return &.{};
    const p = skParts();
    const out = dvui.currentWindow().arena().alloc(skl.Constraint, @max(1, p.np + p.nc)) catch return &.{};
    return out[0..skMakes(it.sketch, kind, p, out)];
}

fn skMakes(s: *const skl.Sketch, kind: SkKind, p: SkSelParts, out: []skl.Constraint) usize {
    var n: usize = 0;
    switch (kind) {
        // The first with each of the others, however many.
        .coincident => if (p.np >= 2 and p.nc == 0) {
            for (p.points[1..p.np]) |q| {
                out[n] = .{ .kind = .{ .coincident = .{ p.points[0], q } } };
                n += 1;
            }
        },
        .horizontal, .vertical => {
            if (p.np >= 2 and p.nc == 0) {
                for (p.points[1..p.np]) |q| {
                    const lin: skl.Linear = .{ .points = .{ p.points[0], q } };
                    out[n] = if (kind == .horizontal) .{ .kind = .{ .horizontal = lin } } else .{ .kind = .{ .vertical = lin } };
                    n += 1;
                }
            } else if (p.np == 0 and p.nc > 0) {
                for (p.curves[0..p.nc]) |g| {
                    if (!skIsStraight(s, g)) return 0;
                    out[n] = if (kind == .horizontal) .{ .kind = .{ .horizontal = .{ .geom = g } } } else .{ .kind = .{ .vertical = .{ .geom = g } } };
                    n += 1;
                }
            }
        },
        .point_on => if (p.np >= 1 and p.nc == 1 and s.geometry.items[p.curves[0]].kind != .point) {
            for (p.points[0..p.np]) |q| {
                out[n] = .{ .kind = .{ .point_on = .{ .p = q, .on = p.curves[0] } } };
                n += 1;
            }
        },
        .distance, .distance_x, .distance_y => {
            var a: skl.PointRef = undefined;
            var b: skl.PointRef = undefined;
            if (p.np == 2 and p.nc == 0) {
                a = p.points[0];
                b = p.points[1];
            } else if (p.np == 0 and p.nc == 1 and s.geometry.items[p.curves[0]].kind == .segment) {
                a = .{ .geom = p.curves[0], .role = .start };
                b = .{ .geom = p.curves[0], .role = .end };
            } else if (kind == .distance and p.np == 0 and p.nc > 0 and skIsRound(s, p.curves[0])) {
                // A circle or arc: its diameter (D across it).
                return skMakes(s, .diameter, p, out);
            } else if (kind == .distance and p.np == 0 and p.nc == 2 and skIsStraight(s, p.curves[0]) and skIsStraight(s, p.curves[1])) {
                // Two parallel lines (FreeCAD's way): the first line's start
                // held at a distance from the second line.
                // The point comes from whichever is a segment.
                const first_seg = s.geometry.items[p.curves[0]].kind == .segment;
                const ga = if (first_seg) p.curves[0] else p.curves[1];
                const gb = if (first_seg) p.curves[1] else p.curves[0];
                if (s.geometry.items[ga].kind != .segment) return 0;
                const la = marks.lineOf(s, s.geometry.items[ga]) orelse return 0;
                const lb = marks.lineOf(s, s.geometry.items[gb]) orelse return 0;
                const na = @sqrt(la.d.x * la.d.x + la.d.y * la.d.y);
                const nb = @sqrt(lb.d.x * lb.d.x + lb.d.y * lb.d.y);
                if (na == 0 or nb == 0) return 0;
                if (@abs(la.d.x * lb.d.y - la.d.y * lb.d.x) / (na * nb) > 1e-6) return 0;
                const q = la.p;
                const d = @abs((q.x - lb.p.x) * lb.d.y - (q.y - lb.p.y) * lb.d.x) / nb;
                out[0] = .{ .kind = .{ .line_distance = .{ .p = .{ .geom = ga, .role = .start }, .line = gb, .value = d } } };
                return 1;
            } else if (kind == .distance and p.np == 1 and p.nc == 1 and skIsStraight(s, p.curves[0])) {
                const q = skPartPoint(s, p.points[0]) orelse return 0;
                const l = marks.lineOf(s, s.geometry.items[p.curves[0]]) orelse return 0;
                const d = @abs((q.x - l.p.x) * l.d.y - (q.y - l.p.y) * l.d.x);
                out[0] = .{ .kind = .{ .line_distance = .{ .p = p.points[0], .line = p.curves[0], .value = d } } };
                return 1;
            } else return 0;
            const pa = skPartPoint(s, a) orelse return 0;
            const pb = skPartPoint(s, b) orelse return 0;
            out[0] = switch (kind) {
                .distance => .{ .kind = .{ .distance = .{ .a = a, .b = b, .value = sketch_pick.skDist(pa, pb) } } },
                .distance_x => .{ .kind = .{ .distance_x = .{ .a = a, .b = b, .value = pb.x - pa.x } } },
                else => .{ .kind = .{ .distance_y = .{ .a = a, .b = b, .value = pb.y - pa.y } } },
            };
            n = 1;
        },
        .radius, .diameter => if (p.np == 0 and p.nc > 0) {
            for (p.curves[0..p.nc]) |g| {
                if (!skIsRound(s, g)) return 0;
                const r = switch (s.geometry.items[g].kind) {
                    .circle => |ci| s.vars.items[ci.r],
                    .arc => |ar| sketch_pick.skDist(sketch_pick.skVal(s, ar.a), sketch_pick.skVal(s, ar.c)),
                    else => unreachable,
                };
                out[n] = if (kind == .diameter) .{ .kind = .{ .diameter = .{ .g = g, .value = 2 * r } } } else .{ .kind = .{ .radius = .{ .g = g, .value = r } } };
                n += 1;
            }
        },
        // Two curves whose ends meet, not both straight: the turn at
        // their joint, as it is now.
        .angle => if (skCurvedJoint(s, p)) |j| {
            var c: skl.Constraint = .{ .kind = .{ .joint_angle = .{ .a = j[0], .b = j[1] } } };
            c.kind.joint_angle.value = s.measure(c) orelse 0;
            out[0] = c;
            n = 1;
        } else if (p.np == 0 and (p.nc == 1 or p.nc == 2)) {
            const ga = if (p.nc == 2) p.curves[0] else skl.h_axis;
            const gb = p.curves[p.nc - 1];
            if (!skIsStraight(s, ga) or !skIsStraight(s, gb)) return 0;
            const la = marks.lineOf(s, s.geometry.items[ga]) orelse return 0;
            const lb = marks.lineOf(s, s.geometry.items[gb]) orelse return 0;
            const v = std.math.atan2(la.d.x * lb.d.y - la.d.y * lb.d.x, la.d.x * lb.d.x + la.d.y * lb.d.y);
            out[0] = .{ .kind = .{ .angle = .{ .a = ga, .b = gb, .value = v } } };
            n = 1;
        },
        .fixed => if (p.np > 0 and p.nc == 0) {
            for (p.points[0..p.np]) |r| {
                out[n] = .{ .kind = .{ .fixed = .{ .p = r, .at = skPartPoint(s, r) orelse return 0 } } };
                n += 1;
            }
        },
        // Parallel: the first with each of the others.
        .parallel => if (p.np == 0 and p.nc >= 2) {
            for (p.curves[0..p.nc]) |g| if (!skIsStraight(s, g)) return 0;
            for (p.curves[1..p.nc]) |g| {
                out[n] = .{ .kind = .{ .parallel = .{ .a = p.curves[0], .b = g } } };
                n += 1;
            }
        },
        .perpendicular => if (p.np == 0 and p.nc == 2 and skIsStraight(s, p.curves[0]) and skIsStraight(s, p.curves[1])) {
            out[0] = .{ .kind = .{ .perpendicular = .{ .a = p.curves[0], .b = p.curves[1] } } };
            n = 1;
        },
        // Two curves whose ends meet: a smooth joint, the path going on
        // along one tangent there (the owner, 2026-12-01).
        .tangent => if (skJointFor(s, p)) |j| {
            out[0] = .{ .kind = .{ .joint_angle = .{ .a = j[0], .b = j[1], .value = 0 } } };
            n = 1;
        } else if (p.np == 0 and p.nc == 2) {
            const a = p.curves[0];
            const b = p.curves[1];
            const ok = (skIsRound(s, a) and skIsRound(s, b)) or (skIsRound(s, a) and skIsStraight(s, b)) or (skIsStraight(s, a) and skIsRound(s, b));
            if (ok) {
                out[0] = .{ .kind = .{ .tangent = .{ .a = a, .b = b } } };
                n = 1;
            }
        },
        // The first with each of the others: all segments, or all round.
        .equal => if (p.np == 0 and p.nc >= 2) {
            const round = skIsRound(s, p.curves[0]);
            for (p.curves[0..p.nc]) |g| {
                if (round != skIsRound(s, g)) return 0;
                if (!round and s.geometry.items[g].kind != .segment) return 0;
            }
            for (p.curves[1..p.nc]) |g| {
                out[n] = .{ .kind = .{ .equal = .{ .a = p.curves[0], .b = g } } };
                n += 1;
            }
        },
        // Two points about a straight geometry, or about a third point.
        .symmetric => {
            if (p.np == 2 and p.nc == 1 and skIsStraight(s, p.curves[0])) {
                out[0] = .{ .kind = .{ .symmetric = .{ .p = p.points[0], .q = p.points[1], .line = p.curves[0] } } };
                n = 1;
            } else if (p.np == 3 and p.nc == 0) {
                out[0] = .{ .kind = .{ .symmetric = .{ .p = p.points[0], .q = p.points[1], .point = p.points[2] } } };
                n = 1;
            }
        },
    }
    return n;
}

/// How constraint kind `kind` stands with the selection: what is still to
/// be made of it, and the constraints that hold it already. Null when it
/// does not fit.
pub const SkFit = struct {
    make: []const skl.Constraint,
    held: []const skl.ConstraintId,

    /// All of it holds: its button is lit, and takes it off.
    pub fn on(f: SkFit) bool {
        return f.make.len == 0;
    }
};

pub fn skFit(kind: SkKind) ?SkFit {
    const it = sketch_session.skItem() orelse return null;
    const s = it.sketch;
    const want = skConstraintsFor(kind);
    if (want.len == 0) return null;
    const a = dvui.currentWindow().arena();
    var make: std.ArrayList(skl.Constraint) = .empty;
    var held: std.ArrayList(skl.ConstraintId) = .empty;
    const f = switch (kind) {
        // Parallel to one parallel to another: held whichever pairs say so.
        .coincident, .parallel, .equal => skFitTogether(a, s, want, &make, &held),
        else => skFitEach(a, s, kind, want, &make, &held),
    };
    f catch return .{ .make = want, .held = &.{} };
    return .{ .make = make.items, .held = held.items };
}

fn skFitEach(a: std.mem.Allocator, s: *const skl.Sketch, kind: SkKind, want: []const skl.Constraint, make: *std.ArrayList(skl.Constraint), held: *std.ArrayList(skl.ConstraintId)) !void {
    for (want) |w| {
        const has: ?skl.ConstraintId = if (w.isDimension() and w.kind != .joint_angle)
            skDimAlready(w, kind == .distance)
        else for (s.constraints.items, 0..) |c, i| {
            if (c.driving and skSame(w, c)) break @intCast(i);
        } else null;
        if (has) |c| try held.append(a, c) else try make.append(a, w);
    }
}

/// Whether two constraints without a value say the same.
fn skSame(w: skl.Constraint, c: skl.Constraint) bool {
    const eq = std.meta.eql;
    return switch (w.kind) {
        inline .perpendicular, .tangent => |x, tag| if (c.kind == tag) blk: {
            const y = @field(c.kind, @tagName(tag));
            break :blk (x.a == y.a and x.b == y.b) or (x.a == y.b and x.b == y.a);
        } else false,
        inline .horizontal, .vertical => |x, tag| if (c.kind == tag) blk: {
            const y = @field(c.kind, @tagName(tag));
            break :blk switch (x) {
                .geom => |g| switch (y) {
                    .geom => |h| g == h,
                    .points => |q| q[0].geom == g and q[1].geom == g,
                },
                .points => |p| y == .points and ((eq(p[0], y.points[0]) and eq(p[1], y.points[1])) or (eq(p[0], y.points[1]) and eq(p[1], y.points[0]))),
            };
        } else false,
        .joint_angle => |x| if (c.kind == .joint_angle) blk: {
            const y = c.kind.joint_angle;
            break :blk x.value == y.value and ((eq(x.a, y.a) and eq(x.b, y.b)) or (eq(x.a, y.b) and eq(x.b, y.a)));
        } else false,
        .point_on => |x| c.kind == .point_on and eq(x.p, c.kind.point_on.p) and x.on == c.kind.point_on.on,
        .fixed => |x| c.kind == .fixed and eq(x.p, c.kind.fixed.p),
        .symmetric => |x| if (c.kind == .symmetric) blk: {
            const y = c.kind.symmetric;
            break :blk eq(x.line, y.line) and eq(x.point, y.point) and ((eq(x.p, y.p) and eq(x.q, y.q)) or (eq(x.p, y.q) and eq(x.q, y.p)));
        } else false,
        else => false,
    };
}

/// The two a constraint makes one of a kind (joined, parallel, equal); a
/// curve as its geometry's own reference.
fn skTwo(c: skl.Constraint) ?[2]skl.PointRef {
    return switch (c.kind) {
        .coincident => |x| x,
        inline .parallel, .equal => |x| .{ .{ .geom = x.a, .role = .point }, .{ .geom = x.b, .role = .point } },
        else => null,
    };
}

fn skFitTogether(a: std.mem.Allocator, s: *const skl.Sketch, want: []const skl.Constraint, make: *std.ArrayList(skl.Constraint), held: *std.ArrayList(skl.ConstraintId)) !void {
    // Each of the selection, and which set it is in so far.
    var at: std.AutoHashMapUnmanaged(skl.PointRef, usize) = .empty;
    const set = try a.alloc(usize, want.len + 1);
    for (set, 0..) |*x, i| x.* = i;
    try at.put(a, skTwo(want[0]).?[0], 0);
    for (want, 1..) |w, i| try at.put(a, skTwo(w).?[1], i);
    const root = struct {
        fn f(xs: []usize, from: usize) usize {
            var i = from;
            while (xs[i] != i) {
                xs[i] = xs[xs[i]];
                i = xs[i];
            }
            return i;
        }
    }.f;
    for (s.constraints.items, 0..) |c, ci| {
        if (!c.driving or std.meta.activeTag(c.kind) != std.meta.activeTag(want[0].kind)) continue;
        const two = skTwo(c).?;
        const i = at.get(two[0]) orelse continue;
        const j = at.get(two[1]) orelse continue;
        set[root(set, i)] = root(set, j);
        try held.append(a, @intCast(ci));
    }
    for (want, 1..) |w, i| {
        const x = root(set, 0);
        const y = root(set, i);
        if (x == y) continue;
        set[y] = x;
        try make.append(a, w);
    }
}

/// What constraint kind `kind` is called when it is offered.
pub fn skOffer(kind: SkKind) ?tools.Offer {
    return switch (kind) {
        .coincident => .join,
        .point_on => .lie_on,
        .horizontal => .across,
        .vertical => .upright,
        .parallel => .parallel,
        .perpendicular => .square,
        .tangent => .tangent,
        .equal => .equal,
        else => null,
    };
}

/// Adds the constraints `kind` makes from the selection; a dimension then
/// opens for its value.
pub fn skConstrain(kind: SkKind, area: dvui.Rect.Physical) void {
    // Offered of what is being drawn: accepted.
    if (skOffer(kind)) |w| if (sketch_run.accept(w)) return;
    // H or V on one segment toggles (its key or its ribbon button).
    if ((kind == .horizontal or kind == .vertical) and @import("place.zig").skToggleLevel(kind == .vertical)) return;
    // O with only sigils and dimensions chosen: back to their default places (Mnemopyx
    // 2026-12-22); with geometry chosen, On object as before.
    if (kind == .point_on and sketch_annotate.skRestoreSigils()) return;
    if (skConstraintsFor(kind).len == 0) {
        app.tell("That constraint does not fit what is selected. ");
        return;
    }
    // However many it makes or takes off: one undo step.
    const was_merge = sketch_session.sk_edit_merge;
    sketch_session.sk_edit_merge = app.mergeKey(.{ "constrain", platform.monotonicNs() });
    defer sketch_session.sk_edit_merge = was_merge;
    // Crossings chosen become points first, then the constraint names them.
    skMakeCrossings();
    const fit = skFit(kind) orelse {
        app.tell("That constraint does not fit what is selected. ");
        return;
    };
    const sized = switch (kind) {
        .distance, .distance_x, .distance_y, .radius, .diameter, .angle => true,
        else => false,
    };
    if (!sized) {
        // Held already: taken off (Mnemopyx, 2026-12-22, of H and V), last
        // first, so the indices hold. What is chosen stays so, for the next
        // constraint on it.
        if (fit.on()) {
            const ids = dvui.currentWindow().arena().dupe(skl.ConstraintId, fit.held) catch return;
            std.mem.sort(skl.ConstraintId, ids, {}, std.sort.desc(skl.ConstraintId));
            for (ids) |c| _ = sketch_session.skEdit(.{ .unconstrain = c });
        } else for (fit.make) |c| {
            if (c.kind == .joint_angle) skJointHandleFirst(c.kind.joint_angle);
            _ = sketch_session.skEdit(.{ .constrain = c });
        }
        return;
    }
    // A dimension: the one it has already opens, no second one is added
    // (Mnemopyx 2026-12-22).
    var last: ?u32 = null;
    for (fit.make) |c| {
        if (c.kind == .joint_angle) skJointHandleFirst(c.kind.joint_angle);
        last = sketch_session.skEdit(.{ .constrain = c }) orelse last;
    }
    doc.sk_sel.clearRetainingCapacity();
    if (last) |id| skTurnClearOfOthers(id);
    if (last orelse if (fit.held.len > 0) fit.held[fit.held.len - 1] else null) |id| skOpenDim(id, area);
}

/// The driving dimension the sketch already has of what `c` would measure.
/// `either_round`: a radius stands for a diameter (D takes either).
fn skDimAlready(c: skl.Constraint, either_round: bool) ?skl.ConstraintId {
    const it = sketch_session.skItem() orelse return null;
    const eq = std.meta.eql;
    for (it.sketch.constraints.items, 0..) |o, ci| {
        if (!o.driving) continue;
        const same = switch (c.kind) {
            inline .distance, .distance_x, .distance_y => |d, tag| if (o.kind == tag) blk: {
                const x = @field(o.kind, @tagName(tag));
                break :blk (eq(x.a, d.a) and eq(x.b, d.b)) or (eq(x.a, d.b) and eq(x.b, d.a));
            } else false,
            .line_distance => |d| if (o.kind == .line_distance) eq(o.kind.line_distance.p, d.p) and o.kind.line_distance.line == d.line else false,
            .angle => |d| if (o.kind == .angle) (o.kind.angle.a == d.a and o.kind.angle.b == d.b) or (o.kind.angle.a == d.b and o.kind.angle.b == d.a) else false,
            inline .radius, .diameter => |d, tag| switch (o.kind) {
                inline .radius, .diameter => |x, otag| x.g == d.g and (either_round or tag == otag),
                else => false,
            },
            else => false,
        };
        if (same) return @intCast(ci);
    }
    return null;
}

/// Opens dimension `ci`'s value for editing, beside it.
pub fn skOpenDim(ci: skl.ConstraintId, area: dvui.Rect.Physical) void {
    const at = sketch_annotate.skDimAnchor(area, ci) orelse dvui.Point.Physical{ .x = area.x + area.w / 2, .y = area.y + area.h / 2 };
    doc.sk_dim = .{ .c = ci, .at = at };
}

/// D: a distance or diameter as the selection takes one; else, a divided
/// path chosen, or curves making one path (a Bézier, a run of pieces),
/// its length held (the owner, 2026-11-30).
pub fn skDistanceOrPathLength(area: dvui.Rect.Physical) void {
    const it = sketch_session.skItem() orelse return;
    const wire_chosen = sketch_paths.skSelectedWire(it.sketch) != null;
    if (!wire_chosen and skConstraintsFor(.distance).len > 0) return skConstrain(.distance, area);
    const w = sketch_paths.skPathToHold() orelse return skConstrain(.distance, area);
    sketch_paths.sk_last_area = area;
    sketch_paths.skHoldWireLength(w, false);
}

/// A new radius or diameter on a curve that has one already: turned a
/// quarter turn from it, so the two do not lie on one another.
fn skTurnClearOfOthers(id: skl.ConstraintId) void {
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    if (id >= s.constraints.items.len) return;
    const c = s.constraints.items[id];
    const m = marks.round(s, c) orelse return;
    const g = switch (c.kind) {
        inline .radius, .diameter => |r| r.g,
        else => return,
    };
    var n: f64 = 0;
    for (s.constraints.items, 0..) |o, oi| {
        if (oi == id) continue;
        switch (o.kind) {
            inline .radius, .diameter => |r| if (r.g == g) {
                n += 1;
            },
            else => {},
        }
    }
    if (n == 0) return;
    var pl = c.place;
    pl.angle = m.default_angle - n * std.math.pi / 2.0;
    _ = sketch_session.skEdit(.{ .place = .{ .c = id, .place = pl } });
}

/// A dimension's value being entered, by the dimension: Enter sets it,
/// Esc leaves it as it is.
pub fn skDimEntry(area: dvui.Rect.Physical) void {
    const d = &(doc.sk_dim orelse return);
    const it = sketch_session.skItem() orelse return;
    if (d.c >= it.sketch.constraints.items.len) {
        doc.sk_dim = null;
        return;
    }
    const c = it.sketch.constraints.items[d.c];
    const ns = dvui.windowNaturalScale();
    // A plain widget in the canvas, by the dimension: in the main window,
    // so it takes the keyboard as the expression line does.
    var holder = dvui.box(@src(), .{}, .{ .rect = .{ .x = (d.at.x - area.x) / ns + 8, .y = (d.at.y - area.y) / ns - 42, .w = 150, .h = 40 }, .background = true, .border = .all(1), .corners = .all(4), .padding = .all(2), .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } });
    defer holder.deinit();
    // Enter and Esc, taken before the entry sees them (it would keep
    // Enter for itself).
    var enter = false;
    var close = false;
    if (sketch_draw.sk_dim_id) |id| if (id == dvui.focusedWidgetId()) for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => enter = true,
            kact("dialog.cancel") => close = true,
            else => continue,
        }
        e.handle(@src(), holder.data());
    };
    var te = dvui.textEntry(@src(), .{}, .{ .expand = .horizontal, .font = .theme(.mono) });
    sketch_draw.sk_dim_id = te.data().id;
    if (d.fresh) {
        var buf: [32]u8 = undefined;
        const v = sketch_annotate.skShownValue(c) orelse 0;
        const shown = if (c.expr.len > 0) c.expr else std.fmt.bufPrint(&buf, "{d:.3}", .{if (sketch_annotate.skIsAngle(c)) v else @abs(v)}) catch "";
        te.textSet(shown, true);
        d.fresh = false;
    }
    // Asked for over a few frames: a new entry takes focus once it exists.
    if (d.focus_tries > 0) {
        if (te.data().id == dvui.focusedWidgetId()) {
            d.focus_tries = 0;
        } else {
            d.focus_tries -= 1;
            dvui.focusSubwindow(null, null);
            dvui.focusWidget(te.data().id, null, null);
            dvui.refresh(null, @src(), null);
        }
    }
    if (enter) {
        const text = std.mem.trim(u8, te.textGet(), " ");
        // An expression of the parameters (mm, or degrees), kept with the
        // dimension; a plain number, in the document's units, is a value.
        if (!skl.expr.isNumber(text) and text.len > 0) {
            _ = sketch_session.skEdit(.{ .expr = .{ .c = d.c, .text = text } });
            if (sketch_session.skItem()) |it2| if (it2.sketch.exprError(d.c)) |err| {
                doc.state.status = switch (err) {
                    error.UnknownName => "That expression names a parameter the sketch does not have. ",
                    error.Syntax => "That expression cannot be read. ",
                    error.Cycle => "Those parameters refer to each other in a circle. ",
                    error.Domain => "That expression has no value (a division by zero, say). ",
                };
            };
        } else if (std.fmt.parseFloat(f64, text)) |v| {
            // No distance is negative (the owner, 2026-11-24); its side is
            // the constraint's own.
            if (v < 0 and !sketch_annotate.skIsAngle(c)) {
                app.tell("A distance is never negative: the side is kept as drawn. ");
            } else {
                if (c.expr.len > 0) _ = sketch_session.skEdit(.{ .expr = .{ .c = d.c, .text = "" } });
                _ = sketch_session.skEdit(.{ .value = .{ .c = d.c, .value = sketch_annotate.skFromShown(c, v) } });
            }
        } else |_| app.tell("Not a number. ");
        close = true;
    }
    te.deinit();
    if (close) {
        doc.sk_dim = null;
        if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    }
}
