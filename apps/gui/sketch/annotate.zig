const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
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
const sketch_draw = @import("draw.zig");
const sketch_pick = @import("pick.zig");
const sketch_select = @import("select.zig");
const sketch_paths = @import("paths.zig");
const cdim = skl.constraint.dimension;

/// A constraint's value as shown: lengths and angles in the shown
/// space's units (the sketch's own).
pub fn skShownValue(c: skl.Constraint) ?f64 {
    return switch (c.kind) {
        inline .distance, .distance_x, .distance_y => |d| d.value * app.lenPerMm(),
        .line_distance => |d| d.value * app.lenPerMm(),
        inline .radius, .diameter => |r| r.value * app.lenPerMm(),
        .path_length => |pl| pl.value * app.lenPerMm(),
        .angle => |a| a.value * 180 / std.math.pi * app.angPerDeg(),
        .joint_angle => |j| j.value * 180 / std.math.pi * app.angPerDeg(),
        else => null,
    };
}

/// Where an angle between two segments is marked: inside the corner
/// where their nearest ends meet, a little way towards their middles.
fn skCornerAnchor(s: *const skl.Sketch, a: skl.GeomId, b: skl.GeomId) ?geom.Point {
    if (a >= s.geometry.items.len or b >= s.geometry.items.len) return null;
    const sa = switch (s.geometry.items[a].kind) {
        .segment => |sg| [2]geom.Point{ sketch_pick.skVal(s, sg.a), sketch_pick.skVal(s, sg.b) },
        else => return null,
    };
    const sb = switch (s.geometry.items[b].kind) {
        .segment => |sg| [2]geom.Point{ sketch_pick.skVal(s, sg.a), sketch_pick.skVal(s, sg.b) },
        else => return null,
    };
    var q = skMid(sa[0], sb[0]);
    var bd: f64 = std.math.inf(f64);
    for (sa) |pa| for (sb) |pb| {
        const d = sketch_pick.skDist(pa, pb);
        if (d < bd) {
            bd = d;
            q = skMid(pa, pb);
        }
    };
    const m = skMid(skMid(sa[0], sa[1]), skMid(sb[0], sb[1]));
    return .{ .x = q.x + 0.9 * (m.x - q.x), .y = q.y + 0.9 * (m.y - q.y) };
}

/// Sets of equal sizes and angles in a sketch (the owner, 2026-11-24:
/// where a number of values are equal, one annotation: θ = 108°, s =
/// 10.48): the equal and equal-angle constraints joined into sets by what
/// they share, each set named (s, s′, s″ for lengths; r … for radii; θ …
/// for angles), each member marked with the equal symbol (= for sizes, ≅ for angles; the
/// owner: the user will know what θ and s mean), the value noted once.
pub const EqualSets = struct {
    pub const Member = struct { kind: enum { len, radius, angle }, a: skl.GeomId, b: skl.GeomId = 0 };
    members: std.ArrayList(Member) = .empty,
    parent: std.ArrayList(usize) = .empty,
    /// Each member's set (its root's index into `names`).
    set_of: []usize = &.{},
    names: std.ArrayList([]const u8) = .empty,
    /// Per set: its kind's member, for the value.
    first: std.ArrayList(usize) = .empty,

    fn find(e: *EqualSets, i: usize) usize {
        var x = i;
        while (e.parent.items[x] != x) x = e.parent.items[x];
        return x;
    }

    fn add(e: *EqualSets, ar: std.mem.Allocator, m: Member) usize {
        for (e.members.items, 0..) |x, i| if (std.meta.eql(x, m)) return i;
        e.members.append(ar, m) catch return 0;
        e.parent.append(ar, e.members.items.len - 1) catch {};
        return e.members.items.len - 1;
    }

    pub fn pair(c: skl.Constraint, s: *const skl.Sketch) ?[2]Member {
        return switch (c.kind) {
            .equal => |q| blk: {
                const round = q.a < s.geometry.items.len and s.geometry.items[q.a].kind != .segment;
                const k: @FieldType(Member, "kind") = if (round) .radius else .len;
                break :blk .{ .{ .kind = k, .a = q.a }, .{ .kind = k, .a = q.b } };
            },
            .equal_angle => |q| .{ .{ .kind = .angle, .a = q.a, .b = q.b }, .{ .kind = .angle, .a = q.c, .b = q.d } },
            else => null,
        };
    }

    pub fn build(e: *EqualSets, ar: std.mem.Allocator, s: *const skl.Sketch) void {
        for (s.constraints.items, 0..) |c, ci| {
            if (skConstraintTucked(s, @intCast(ci))) continue;
            const pr = pair(c, s) orelse continue;
            const i = e.add(ar, pr[0]);
            const j = e.add(ar, pr[1]);
            if (i >= e.parent.items.len or j >= e.parent.items.len) continue;
            const ri = e.find(i);
            const rj = e.find(j);
            if (ri != rj) e.parent.items[rj] = ri;
        }
        e.set_of = ar.alloc(usize, e.members.items.len) catch return;
        var roots: std.ArrayList(usize) = .empty;
        var counts = [3]usize{ 0, 0, 0 };
        for (e.members.items, 0..) |m, i| {
            const r = e.find(i);
            const k = for (roots.items, 0..) |x, n| {
                if (x == r) break n;
            } else blk: {
                roots.append(ar, r) catch return;
                const base: []const u8 = switch (m.kind) {
                    .len => "s",
                    .radius => "r",
                    .angle => "θ",
                };
                const n = counts[@backingInt(m.kind)];
                counts[@backingInt(m.kind)] += 1;
                const name = switch (n) {
                    0 => base,
                    1 => std.fmt.allocPrint(ar, "{s}′", .{base}) catch base,
                    2 => std.fmt.allocPrint(ar, "{s}″", .{base}) catch base,
                    else => std.fmt.allocPrint(ar, "{s}{d}", .{ base, n + 1 }) catch base,
                };
                e.names.append(ar, name) catch return;
                e.first.append(ar, i) catch return;
                break :blk roots.items.len - 1;
            };
            e.set_of[i] = k;
        }
    }
};

/// Where a set member is marked, in the sketch's frame.
pub fn skMemberAt(s: *const skl.Sketch, m: EqualSets.Member) ?geom.Point {
    if (m.a >= s.geometry.items.len) return null;
    return switch (m.kind) {
        .angle => skCornerAnchor(s, m.a, m.b),
        .len => switch (s.geometry.items[m.a].kind) {
            .segment => |sg| skMid(sketch_pick.skVal(s, sg.a), sketch_pick.skVal(s, sg.b)),
            else => null,
        },
        .radius => switch (s.geometry.items[m.a].kind) {
            .circle => |ci| blk: {
                const cc = sketch_pick.skVal(s, ci.c);
                const r = s.vars.items[ci.r];
                break :blk .{ .x = cc.x + r * 0.7071, .y = cc.y + r * 0.7071 };
            },
            .arc => |a| skArcMid(sketch_pick.skVal(s, a.c), sketch_pick.skVal(s, a.a), sketch_pick.skVal(s, a.b)),
            else => null,
        },
    };
}

/// A set's value now: a length or radius (document units), or an angle
/// (degrees, 0 to 180).
fn skMemberValue(s: *const skl.Sketch, m: EqualSets.Member) ?f64 {
    if (m.a >= s.geometry.items.len) return null;
    return switch (m.kind) {
        .angle => blk: {
            var v = s.measure(.{ .kind = .{ .angle = .{ .a = m.a, .b = m.b, .value = 0 } } }) orelse return null;
            if (v < 0) v += std.math.pi;
            break :blk v * 180 / std.math.pi;
        },
        .len => switch (s.geometry.items[m.a].kind) {
            .segment => |sg| sketch_pick.skDist(sketch_pick.skVal(s, sg.a), sketch_pick.skVal(s, sg.b)) * app.lenPerMm(),
            else => null,
        },
        .radius => switch (s.geometry.items[m.a].kind) {
            .circle => |ci| s.vars.items[ci.r] * app.lenPerMm(),
            .arc => |a| sketch_pick.skDist(sketch_pick.skVal(s, a.c), sketch_pick.skVal(s, a.a)) * app.lenPerMm(),
            else => null,
        },
    };
}

/// Each equal set's members marked with its name, and its value noted
/// once, at the middle of its members (sets meeting there stacked).
/// An object's own constraints (its shape's contract: a round-rect's
/// perpendicular sides, a polygon's equal sides) are not marked unless
/// the object is being worked inside (a second click into it), or one of
/// them is in trouble (the owner, 2026-11-29: they say nothing while the
/// object is used whole). Its parameters are in Properties.
pub fn skConstraintTucked(s: *const skl.Sketch, ci: skl.ConstraintId) bool {
    if (!skl.composite.sealedConstraint(s, ci)) return false;
    const o = s.groups.objectOf(s.constraints.items[ci].group);
    if (sketch_select.skInside(s)) |in| if (in == o) return false;
    if (doc.sk_an) |an| {
        for (an.conflicting) |k| if (k == ci) return false;
        for (an.redundant) |k| if (k == ci) return false;
    }
    return true;
}

pub fn skDrawEqualSets(area: dvui.Rect.Physical, it: sketch_session.SkPlace, e: *const EqualSets) void {
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const colour = app.colors.guide;
    for (e.members.items) |m| {
        const at = skMemberAt(s, m) orelse continue;
        const q = sketch_session.skPx(area, it, at);
        // The equal constraint's own symbol; the note names the set.
        const mark: []const u8 = if (m.kind == .angle) "≅" else "=";
        canvas_dims.strokeText(mark, .{ .at = .{ .x = q.x, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
    }
    var placed: std.ArrayList(dvui.Point.Physical) = .empty;
    const ar = dvui.currentWindow().arena();
    for (e.names.items, 0..) |name, k| {
        var sum: geom.Point = .{ .x = 0, .y = 0 };
        var n: f64 = 0;
        for (e.members.items, 0..) |m, i| {
            if (e.set_of[i] != k) continue;
            const at = skMemberAt(s, m) orelse continue;
            sum.x += at.x;
            sum.y += at.y;
            n += 1;
        }
        if (n == 0) continue;
        var q = sketch_session.skPx(area, it, .{ .x = sum.x / n, .y = sum.y / n });
        // Below the middle (a centre point is often there), clear of any
        // note already there.
        q.y += 2 * canvas_dims.dim_cap * px;
        for (placed.items) |o| if (@abs(o.x - q.x) < 40 * px and @abs(o.y - q.y) < 1.8 * canvas_dims.dim_cap * px) {
            q.y = o.y + 1.8 * canvas_dims.dim_cap * px;
        };
        placed.append(ar, q) catch {};
        const m = e.members.items[e.first.items[k]];
        const v = skMemberValue(s, m) orelse continue;
        var buf: [48]u8 = undefined;
        const text = if (m.kind == .angle)
            std.fmt.bufPrint(&buf, "{s} = {d:.3}{s}", .{ name, v * app.angPerDeg(), app.angSymbol() }) catch name
        else
            std.fmt.bufPrint(&buf, "{s} = {d:.2}", .{ name, v }) catch name;
        canvas_dims.strokeText(text, .{ .at = .{ .x = q.x, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
    }
}

/// What equal angles come to now (degrees, 0 to 180): the second
/// angle's reading, as lines (modulo a half turn).
fn skEqualAngle(c: skl.Constraint) ?f64 {
    const e = switch (c.kind) {
        .equal_angle => |x| x,
        else => return null,
    };
    const it = sketch_session.skItem() orelse return null;
    var v = it.sketch.measure(.{ .kind = .{ .angle = .{ .a = e.c, .b = e.d, .value = 0 } } }) orelse return null;
    if (v < 0) v += std.math.pi;
    return v * 180 / std.math.pi;
}

/// Whether a constraint's value is an angle (shown in degrees, and may
/// be negative).
pub fn skIsAngle(c: skl.Constraint) bool {
    return c.kind == .angle or c.kind == .joint_angle;
}

pub fn skFromShown(c: skl.Constraint, v: f64) f64 {
    return switch (c.kind) {
        .angle, .joint_angle => v / app.angPerDeg() * std.math.pi / 180,
        else => v / app.lenPerMm(),
    };
}

pub fn skConstraintText(buf: []u8, c: skl.Constraint) []const u8 {
    const unit = app.lenSymbol();
    const name: []const u8 = switch (c.kind) {
        .coincident => "Coincident",
        .horizontal => "Horizontal",
        .vertical => "Vertical",
        .point_on => "On object",
        .fixed => "Locked",
        .distance => "Distance",
        .distance_x => "Horizontal distance",
        .distance_y => "Vertical distance",
        .line_distance => "Distance to line",
        .radius => "Radius",
        .diameter => "Diameter",
        .angle => "Angle",
        .parallel => "Parallel",
        .perpendicular => "Perpendicular",
        .tangent => "Tangent",
        .equal => "Equal",
        .symmetric => "Symmetric",
        .normal => "Normal",
        .direction => "Direction",
        .equal_distance => "Equal distance",
        .equal_angle => "Equal angles",
        .path_length => |pl| if (pl.per_part) "Path part length" else "Path length",
        .joint_angle => |j| if (j.value == 0) "Smooth joint" else "Joint angle",
    };
    // Implied: shown, not solved (it follows from the rest).
    if (!c.driving and !c.isDimension()) {
        if (c.kind == .equal_angle) if (skEqualAngle(c)) |v| return std.fmt.bufPrint(buf, "{s}, implied ({d:.3}{s})", .{ name, v * app.angPerDeg(), app.angSymbol() }) catch name;
        return std.fmt.bufPrint(buf, "{s}, implied", .{name}) catch name;
    }
    // Equal angles: what they come to, followed (in parentheses).
    if (c.kind == .equal_angle) if (skEqualAngle(c)) |v| return std.fmt.bufPrint(buf, "{s} ({d:.3}{s})", .{ name, v * app.angPerDeg(), app.angSymbol() }) catch name;
    if (skShownValue(c)) |v| {
        const u = if (skIsAngle(c)) app.angSymbol() else unit;
        // A reference dimension in parentheses; an expression before what
        // it comes to.
        const open: []const u8 = if (c.driving) "" else "(";
        const close: []const u8 = if (c.driving) "" else ")";
        if (c.expr.len > 0) return std.fmt.bufPrint(buf, "{s}{s} = {s}  ({d:.3}{s}){s}", .{ open, name, c.expr, v, u, close }) catch name;
        return std.fmt.bufPrint(buf, "{s}{s} {d:.3}{s}{s}", .{ open, name, v, u, close }) catch name;
    }
    return name;
}

/// Where a constraint's glyph or value is drawn, on the screen.
pub fn skDimAnchor(area: dvui.Rect.Physical, id: skl.ConstraintId) ?dvui.Point.Physical {
    const it = sketch_session.skItem() orelse return null;
    const p = skAnchor(it.sketch, it.sketch.constraints.items[id]) orelse return null;
    return sketch_session.skPx(area, it, p);
}

pub fn skMid(a: geom.Point, b: geom.Point) geom.Point {
    return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
}

/// A constraint's anchor in the sketch's frame.
/// A radius's leader: the centre of circle or arc `g` and the point of the
/// curve it passes through (a circle's at 45°, an arc's middle).
fn skRadiusLeader(s: *const skl.Sketch, g: skl.GeomId) ?struct { centre: geom.Point, on: geom.Point } {
    if (g >= s.geometry.items.len) return null;
    switch (s.geometry.items[g].kind) {
        .circle => |ci| {
            const cc = sketch_pick.skVal(s, ci.c);
            const r = s.vars.items[ci.r];
            return .{ .centre = cc, .on = .{ .x = cc.x + r * 0.7071, .y = cc.y + r * 0.7071 } };
        },
        .arc => |ar| {
            const cc = sketch_pick.skVal(s, ar.c);
            return .{ .centre = cc, .on = skArcMid(cc, sketch_pick.skVal(s, ar.a), sketch_pick.skVal(s, ar.b)) };
        },
        else => return null,
    }
}

/// The middle of the arc about `c` from `a` to `b` (anticlockwise).
fn skArcMid(c: geom.Point, a: geom.Point, b: geom.Point) geom.Point {
    const r = sketch_pick.skDist(c, a);
    const t0 = std.math.atan2(a.y - c.y, a.x - c.x);
    var sweep = std.math.atan2(b.y - c.y, b.x - c.x) - t0;
    if (sweep <= 0) sweep += 2 * std.math.pi;
    const t = t0 + sweep / 2;
    return .{ .x = c.x + r * @cos(t), .y = c.y + r * @sin(t) };
}

/// What a radius or diameter measures: its circle, and the way its line
/// points by default (a circle's 45°, an arc's middle).
pub fn skRound(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Round {
    const g, const full = switch (c.kind) {
        .radius => |r| .{ r.g, false },
        .diameter => |r| .{ r.g, true },
        else => return null,
    };
    const ld = skRadiusLeader(s, g) orelse return null;
    const r = sketch_pick.skDist(ld.centre, ld.on);
    const sweep: ?[2]f64 = switch (s.geometry.items[g].kind) {
        .arc => |ar| blk: {
            const cc = sketch_pick.skVal(s, ar.c);
            const pa = sketch_pick.skVal(s, ar.a);
            const pb = sketch_pick.skVal(s, ar.b);
            const t0 = std.math.atan2(pa.y - cc.y, pa.x - cc.x);
            var sw = std.math.atan2(pb.y - cc.y, pb.x - cc.x) - t0;
            if (sw <= 0) sw += 2 * std.math.pi;
            break :blk .{ t0, sw };
        },
        else => null,
    };
    return .{ .centre = ld.centre, .r = r, .diameter = full, .default_angle = std.math.atan2(ld.on.y - ld.centre.y, ld.on.x - ld.centre.x), .sweep = sweep };
}

/// Whether a dimension is drawn after drafting practice, and so is placed
/// by dragging it (a distance, radius or diameter).
pub fn skDimPlaceable(s: *const skl.Sketch, c: skl.Constraint) bool {
    return skDimMeasure(s, c) != null or skRound(s, c) != null or skIsSigil(s, c);
}

// Sigils (Mnemopyx 2026-12-22) -----------------------------------------------------

/// Whether a constraint is drawn as a sigil: a mark showing a binding
/// (horizontal, vertical, tangent, parallel …), movable, joined to its
/// natural point of contact by a thin line. Not a dimension, a
/// coincidence (a ring on its point) or an equal one (its set's marks).
pub fn skIsSigil(s: *const skl.Sketch, c: skl.Constraint) bool {
    return switch (c.kind) {
        .coincident, .equal, .equal_angle => false,
        .distance, .distance_x, .distance_y, .line_distance => skDimMeasure(s, c) == null,
        .radius, .diameter => skRound(s, c) == null,
        .angle, .path_length, .joint_angle => false,
        else => true,
    };
}

/// A sigil's half width and height (mm at the view's zoom): H and V are
/// strokes, the rest their text.
pub fn skSigilSize(c: skl.Constraint) struct { hw: f64, hh: f64 } {
    const px = dvui.windowNaturalScale();
    const ppm = @max(doc.state.view.ppm, 1e-6);
    return switch (c.kind) {
        .horizontal => .{ .hw = sigil_stroke / 2 * px / ppm, .hh = 2.5 * px / ppm },
        .vertical => .{ .hw = 2.5 * px / ppm, .hh = sigil_stroke / 2 * px / ppm },
        else => blk: {
            var tb: [64]u8 = undefined;
            const text = sketch_pick.skMarkText(&tb, c);
            break :blk .{ .hw = strokefont.width(text) * canvas_dims.dim_cap * px / 2 / ppm, .hh = canvas_dims.dim_cap * px / 2 / ppm };
        },
    };
}

/// A dimension's placement as drawn: a length (a distance, across or up)
/// not yet placed stands off what it measures by default, its extension
/// lines the connectors back to it (Mnemopyx 2026-12-22), on the side its
/// measure's normal points to; placed, where the user put it.
pub fn skPlaceOf(c: skl.Constraint) cdim.Placement {
    var pl = c.place;
    switch (c.kind) {
        .distance, .distance_x, .distance_y => if (pl.offset == 0 and pl.text == 0) {
            pl.offset = dim_stand_off * dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
        },
        else => {},
    }
    return pl;
}

/// How far a length dimension stands off what it measures by default,
/// pixels.
pub const dim_stand_off: f64 = 18;

/// O with only sigils and dimensions chosen: each put back in its default
/// place (a sigil's offset dropped; a dimension's line and value back
/// where they start). False when anything else is chosen.
pub fn skRestoreSigils() bool {
    const it = sketch_session.skItem() orelse return false;
    const s = it.sketch;
    if (doc.sk_sel.items.len == 0) return false;
    for (doc.sk_sel.items) |p| switch (p) {
        .constraint => |ci| if (ci >= s.constraints.items.len or !skDimPlaceable(s, s.constraints.items[ci])) return false,
        else => return false,
    };
    var ids: [64]skl.ConstraintId = undefined;
    var n: usize = 0;
    for (doc.sk_sel.items) |p| if (n < ids.len and !s.constraints.items[p.constraint].place.eql(.{ .hidden = s.constraints.items[p.constraint].place.hidden })) {
        ids[n] = p.constraint;
        n += 1;
    };
    for (ids[0..n]) |ci| {
        const cur = (sketch_session.skItem() orelse return true).sketch;
        const pl: cdim.Placement = .{ .hidden = cur.constraints.items[ci].place.hidden };
        _ = sketch_session.skEdit(.{ .place = .{ .c = ci, .place = pl } });
    }
    return true;
}

/// An H or V sigil's stroke length, pixels.
pub const sigil_stroke: f64 = 12;

/// Where a sigil's centre is: its point of contact (`skAnchor`) moved by
/// its placed offset, else beside it (right of it, a little below).
pub fn skSigilAt(s: *const skl.Sketch, c: skl.Constraint) ?geom.Point {
    const contact = skAnchor(s, c) orelse return null;
    if (c.place.sigil) |o| return .{ .x = contact.x + o.x, .y = contact.y + o.y };
    const sz = skSigilSize(c);
    const gap = 6 * dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
    return .{ .x = contact.x + gap + sz.hw, .y = contact.y - gap - sz.hh };
}

/// A dimension's value as drawn: R or ⌀ before a radius or diameter, a
/// reference's in parentheses, an expression before what it comes to.
pub fn skDimLabel(tb: []u8, c: skl.Constraint) []const u8 {
    const v = skShownValue(c) orelse return "";
    const u: []const u8 = if (skIsAngle(c)) app.angSymbol() else "";
    const pre: []const u8 = switch (c.kind) {
        .radius => "R",
        .diameter => "⌀",
        .distance_x => "↔",
        .distance_y => "↕",
        // Along a path: its whole length, or a part's times its parts.
        .path_length => |pl| if (pl.per_part) "part " else "L ",
        .joint_angle => "∠",
        else => "",
    };
    if (!c.driving) return std.fmt.bufPrint(tb, "({s}{d:.2}{s})", .{ pre, @abs(v), u }) catch "";
    if (c.expr.len > 0) return std.fmt.bufPrint(tb, "{s}{s} = {d:.2}{s}", .{ pre, c.expr, @abs(v), u }) catch "";
    return std.fmt.bufPrint(tb, "{s}{d:.2}{s}", .{ pre, @abs(v), u }) catch "";
}

/// A radius or diameter drawn after drafting practice
/// (`zparades_constraint`'s `radial`), in screen sizes: its line through or
/// from the centre, arrowheads on the curve, the value along it.
pub fn drawRound(area: dvui.Rect.Physical, at: geom.Point, m: cdim.Round, place: cdim.Placement, text: []const u8, colour: dvui.Color, hot: bool) void {
    const it = struct {
        at: geom.Point,
    }{ .at = at };
    const px = dvui.windowNaturalScale();
    const w = strokefont.width(text) * canvas_dims.dim_cap * px;
    const d = cdim.radial(m, place, cdim.Style.screen(doc.state.view.ppm / px, w / px));
    const thin: dvui.ColorOrGradient = .{ .color = colour.opacity(0.7) };
    dvui.Path.stroke(.{ .points = &.{ sketch_session.skPx(area, it, d.line[0]), sketch_session.skPx(area, it, d.line[1]) } }, .{ .thickness = if (hot) 2 * px else px, .color = thin });
    // A diameter's centre marked where its line crosses it.
    if (m.diameter) sketch_draw.skRing(sketch_session.skPx(area, it, m.centre), 1.5 * px, colour, px);
    for (d.arrows) |ao| if (ao) |a| {
        const pts = [_]dvui.Point.Physical{ sketch_session.skPx(area, it, a.tip), sketch_session.skPx(area, it, a.wings[0]), sketch_session.skPx(area, it, a.wings[1]) };
        dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
    };
    const q0 = sketch_session.skPx(area, it, d.text_at);
    const q1 = sketch_session.skPx(area, it, .{ .x = d.text_at.x + d.text_dir.x, .y = d.text_at.y + d.text_dir.y });
    var pl = canvas_dims.alongPlace(q0, q1, 0);
    pl.at = .{ .x = q0.x, .y = q0.y };
    canvas_dims.strokeText(text, pl, colour);
}

/// What a sketch distance measures, for drawing it after drafting practice
/// (`zparades_constraint`'s dimensions): a horizontal or vertical distance
/// along its axis, its line placed up or left; an aligned one along the
/// points' join, placed to its left.
pub fn skDimMeasure(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Measure {
    switch (c.kind) {
        inline .distance, .distance_x, .distance_y => |d| {
            const pa = s.point(d.a) catch return null;
            const pb = s.point(d.b) catch return null;
            return switch (c.kind) {
                .distance_x => .{ .p0 = pa, .p1 = pb, .dir = .{ .x = 1, .y = 0 }, .normal = .{ .x = 0, .y = 1 } },
                .distance_y => .{ .p0 = pa, .p1 = pb, .dir = .{ .x = 0, .y = 1 }, .normal = .{ .x = -1, .y = 0 } },
                else => blk: {
                    const len = sketch_pick.skDist(pa, pb);
                    const u: geom.Point = if (len > 1e-12) .{ .x = (pb.x - pa.x) / len, .y = (pb.y - pa.y) / len } else .{ .x = 1, .y = 0 };
                    break :blk .{ .p0 = pa, .p1 = pb, .dir = u, .normal = .{ .x = -u.y, .y = u.x } };
                },
            };
        },
        .line_distance => |d| return skLineDistMeasure(s, d.p, d.line),
        else => return null,
    }
}

/// A distance from a point to a line, drawn as a dimension across the
/// line: from the point to its foot on the line. When the point is on a
/// segment parallel to the line (two parallel sides, Mnemopyx 2026-12-21),
/// it measures between the two: placed by default in the middle of where
/// they run side by side, its line moved along them by a drag and kept
/// within that stretch (`skDimClamp`), with no extension lines while it is.
fn skLineDistMeasure(s: *const skl.Sketch, p: skl.PointRef, line: skl.GeomId) ?cdim.Measure {
    if (line >= s.geometry.items.len) return null;
    const l = sketch_pick.skLineOf(s, s.geometry.items[line]) orelse return null;
    // Along the line (unit), and its extent along it where it ends.
    const u = l.d;
    const ext_b: ?[2]f64 = switch (s.geometry.items[line].kind) {
        .segment => |sg| .{ dotp(sketch_pick.skVal(s, sg.a), u), dotp(sketch_pick.skVal(s, sg.b), u) },
        else => null,
    };
    var q = s.point(p) catch return null;
    // The point's own segment, when parallel to the line: its extent.
    var ext_a: ?[2]f64 = null;
    if (p.geom < s.geometry.items.len) switch (s.geometry.items[p.geom].kind) {
        .segment => |sg| {
            const a = sketch_pick.skVal(s, sg.a);
            const b = sketch_pick.skVal(s, sg.b);
            const len = sketch_pick.skDist(a, b);
            if (len > 1e-12 and @abs((b.x - a.x) * u.y - (b.y - a.y) * u.x) / len < 1e-6) {
                ext_a = .{ dotp(a, u), dotp(b, u) };
                // Its middle where the two run side by side (the whole of
                // it when they do not).
                var lo = @min(ext_a.?[0], ext_a.?[1]);
                var hi = @max(ext_a.?[0], ext_a.?[1]);
                if (ext_b) |r| {
                    const lo2 = @max(lo, @min(r[0], r[1]));
                    const hi2 = @min(hi, @max(r[0], r[1]));
                    if (lo2 <= hi2) {
                        lo = lo2;
                        hi = hi2;
                    }
                }
                const t = (lo + hi) / 2;
                q = .{ .x = q.x + u.x * (t - dotp(q, u)), .y = q.y + u.y * (t - dotp(q, u)) };
            }
        },
        else => {},
    };
    // Its foot on the line.
    const t = dotp(.{ .x = q.x - l.p.x, .y = q.y - l.p.y }, u);
    const foot: geom.Point = .{ .x = l.p.x + u.x * t, .y = l.p.y + u.y * t };
    const len = sketch_pick.skDist(q, foot);
    const dir: geom.Point = if (len > 1e-12) .{ .x = (foot.x - q.x) / len, .y = (foot.y - q.y) / len } else .{ .x = -u.y, .y = u.x };
    // `normal` is along the line: its extents are measured on it.
    const n: geom.Point = .{ .x = -dir.y, .y = dir.x };
    const sgn: f64 = if (dotp(n, u) >= 0) 1 else -1;
    const flip = struct {
        fn f(e: ?[2]f64, k: f64) ?[2]f64 {
            const r = e orelse return null;
            return .{ r[0] * k, r[1] * k };
        }
    }.f;
    return .{ .p0 = q, .p1 = foot, .dir = dir, .normal = n, .extent = .{ flip(ext_a, sgn), flip(ext_b, sgn) } };
}

fn dotp(a: geom.Point, b: geom.Point) f64 {
    return a.x * b.x + a.y * b.y;
}

/// A dimension's place kept to what it measures: one between edges
/// (`Measure.extent`) stays where they run side by side (or along the one
/// edge it has), so it is always drawn across them: `raw` (as dragged)
/// moved there, its value kept within reach as `reached` has it; one
/// between points stays `reached`.
pub fn skDimClamp(ms: cdim.Measure, raw: cdim.Placement, reached: cdim.Placement) cdim.Placement {
    var lo: f64 = -std.math.inf(f64);
    var hi: f64 = std.math.inf(f64);
    var any = false;
    for (ms.extent) |e| if (e) |r| {
        lo = @max(lo, @min(r[0], r[1]));
        hi = @min(hi, @max(r[0], r[1]));
        any = true;
    };
    if (!any or lo > hi) return reached;
    const mid = dotp(.{ .x = (ms.p0.x + ms.p1.x) / 2, .y = (ms.p0.y + ms.p1.y) / 2 }, ms.normal);
    var p = reached;
    p.offset = std.math.clamp(raw.offset, lo - mid, hi - mid);
    return p;
}

/// A dimension drawn after drafting practice: extension lines, the
/// dimension line, filled arrowheads and its value, in screen sizes.
/// The measure's frame is the workspace's moved by `at` (a sketch's
/// origin; 0 for a layout's).
pub fn drawDimension(area: dvui.Rect.Physical, at: geom.Point, ms: cdim.Measure, place: cdim.Placement, text: []const u8, colour: dvui.Color, hot: bool) void {
    const it = struct {
        at: geom.Point,
    }{ .at = at };
    const px = dvui.windowNaturalScale();
    const w = strokefont.width(text) * canvas_dims.dim_cap * px;
    const d = cdim.linear(ms, place, cdim.Style.screen(doc.state.view.ppm / px, w / px));
    const thin: dvui.ColorOrGradient = .{ .color = colour.opacity(0.7) };
    for (d.ext) |e| if (e) |pts| {
        dvui.Path.stroke(.{ .points = &.{ sketch_session.skPx(area, it, pts[0]), sketch_session.skPx(area, it, pts[1]) } }, .{ .thickness = px, .color = thin });
    };
    dvui.Path.stroke(.{ .points = &.{ sketch_session.skPx(area, it, d.line[0]), sketch_session.skPx(area, it, d.line[1]) } }, .{ .thickness = if (hot) 2 * px else px, .color = thin });
    if (d.arrows) |arrows| for (arrows) |a| {
        const pts = [_]dvui.Point.Physical{ sketch_session.skPx(area, it, a.tip), sketch_session.skPx(area, it, a.wings[0]), sketch_session.skPx(area, it, a.wings[1]) };
        dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
    };
    // The value on its line, upright, at its place.
    const q0 = sketch_session.skPx(area, it, d.text_at);
    const q1 = sketch_session.skPx(area, it, .{ .x = d.text_at.x + d.text_dir.x, .y = d.text_at.y + d.text_dir.y });
    var pl = canvas_dims.alongPlace(q0, q1, 0);
    pl.at = .{ .x = q0.x, .y = q0.y };
    canvas_dims.strokeText(text, pl, colour);
}

pub fn skAnchor(s: *const skl.Sketch, c: skl.Constraint) ?geom.Point {
    const curveMid = struct {
        fn f(sk_: *const skl.Sketch, g: skl.GeomId) ?geom.Point {
            if (g >= sk_.geometry.items.len) return null;
            const geo = sk_.geometry.items[g];
            return switch (geo.kind) {
                .segment => |sg| skMid(sketch_pick.skVal(sk_, sg.a), sketch_pick.skVal(sk_, sg.b)),
                .circle => |ci| blk: {
                    const cc = sketch_pick.skVal(sk_, ci.c);
                    break :blk .{ .x = cc.x + sk_.vars.items[ci.r] * 0.7071, .y = cc.y + sk_.vars.items[ci.r] * 0.7071 };
                },
                .arc => |ar| skArcMid(sketch_pick.skVal(sk_, ar.c), sketch_pick.skVal(sk_, ar.a), sketch_pick.skVal(sk_, ar.b)),
                .ellipse => |e| blk: {
                    const k = sk_.ellipseFrame(e);
                    const t = k.t0 + k.sweep / 2;
                    break :blk .{ .x = k.c.x + k.u.x * @cos(t) + k.v.x * @sin(t), .y = k.c.y + k.u.y * @cos(t) + k.v.y * @sin(t) };
                },
                .bezier => |bz| geom.cubicAt(sk_.bezierPoints(bz), 0.5),
                .ray => |ry| sketch_pick.skVal(sk_, ry.o),
                .line => |ln| blk: {
                    const th = sk_.vars.items[ln.theta];
                    const rho = sk_.vars.items[ln.rho];
                    break :blk .{ .x = rho * @cos(th), .y = rho * @sin(th) };
                },
                .point => |pp| sketch_pick.skVal(sk_, pp),
                .affine => .{ .x = 0, .y = 0 },
                .polar_grid => |pg| sketch_pick.skVal(sk_, pg.c),
                .tessellation => |t| sketch_pick.skVal(sk_, t.c),
            };
        }
    }.f;
    return switch (c.kind) {
        .coincident => |ps| s.point(ps[0]) catch null,
        .horizontal, .vertical => |l| switch (l) {
            .geom => |g| curveMid(s, g),
            .points => |ps| skMid(s.point(ps[0]) catch return null, s.point(ps[1]) catch return null),
        },
        .point_on => |po| s.point(po.p) catch null,
        .fixed => |f| s.point(f.p) catch null,
        .distance, .distance_x, .distance_y, .line_distance => blk: {
            const ms = skDimMeasure(s, c) orelse break :blk null;
            // Where its value sits, as placed (the drafting rules may move a
            // value that does not fit; this is where it is picked).
            const d = cdim.linear(ms, skPlaceOf(c), cdim.Style.screen(doc.state.view.ppm / dvui.windowNaturalScale(), 0));
            break :blk d.text_at;
        },
        .radius, .diameter => blk: {
            const m = skRound(s, c) orelse break :blk null;
            var tb: [64]u8 = undefined;
            const w = strokefont.width(skDimLabel(&tb, c)) * canvas_dims.dim_cap;
            break :blk cdim.radial(m, c.place, cdim.Style.screen(doc.state.view.ppm / dvui.windowNaturalScale(), w)).text_at;
        },
        .angle => |a| curveMid(s, a.b),
        inline .parallel, .perpendicular, .tangent, .equal => |a| curveMid(s, a.b),
        // Within the corner of its second angle.
        .equal_angle => |e| skCornerAnchor(s, e.c, e.d),
        .symmetric => |sy| skMid(s.point(sy.p) catch return null, s.point(sy.q) catch return null),
        .normal => |nm| s.point(nm.to) catch null,
        .direction => |d| s.point(d.b) catch null,
        // Beside its joint.
        .joint_angle => |j| blk: {
            const q = s.point(j.a) catch break :blk null;
            const off = 7 * dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
            break :blk .{ .x = q.x + off, .y = q.y + off };
        },
        // Halfway along its path.
        .path_length => |pl| sketch_paths.skWireMiddle(s, pl.wire),
        .equal_distance => |e| switch (e.b) {
            .points, .x, .y => |ps| skMid(s.point(ps[0]) catch return null, s.point(ps[1]) catch return null),
            .to_line => |t| s.point(t.p) catch null,
        },
    };
}

// Events ----------------------------------------------------------------------------

/// A constraint's tag: a dimension's (its value shown) or a mark's.
pub fn skConstraintTag(c: skl.Constraint) layout.tags.Tag {
    return switch (c.kind) {
        .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length => .dimensions,
        else => .constraints,
    };
}
