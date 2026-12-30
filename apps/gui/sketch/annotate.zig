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
const curves = @import("../curves.zig");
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

    fn join(e: *EqualSets, i: usize, j: usize) void {
        const ri = e.find(i);
        const rj = e.find(j);
        if (ri != rj) e.parent.items[rj] = ri;
    }

    /// A set's member of one size or angle with the rest.
    fn ofSet(c: skl.Constraint, s: *const skl.Sketch) ?Member {
        if (c.kind != .member) return null;
        const m = c.kind.member;
        return switch (m.who) {
            .geom => |g| if (m.rel != .equal or g >= s.geometry.items.len) null else .{ .kind = if (s.geometry.items[g].kind == .segment) .len else .radius, .a = g },
            .angle => |w| .{ .kind = .angle, .a = w.a, .b = w.b },
            .span => null,
        };
    }

    pub fn build(e: *EqualSets, ar: std.mem.Allocator, s: *const skl.Sketch) void {
        for (s.constraints.items, 0..) |c, ci| {
            if (skConstraintTucked(s, @intCast(ci))) continue;
            const pr = pair(c, s) orelse continue;
            const i = e.add(ar, pr[0]);
            const j = e.add(ar, pr[1]);
            if (i >= e.parent.items.len or j >= e.parent.items.len) continue;
            e.join(i, j);
        }
        // Sets proper: each member with the first of its set.
        for (s.constraints.items, 0..) |c, ci| {
            const m = ofSet(c, s) orelse continue;
            if (skConstraintTucked(s, @intCast(ci))) continue;
            const i = e.add(ar, m);
            for (s.constraints.items[0..ci]) |o| if (o.kind == .member and o.kind.member.set == c.kind.member.set) {
                const j = e.add(ar, ofSet(o, s) orelse continue);
                if (i < e.parent.items.len and j < e.parent.items.len) e.join(j, i);
                break;
            };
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
        .angle => marks.cornerAnchor(s, m.a, m.b),
        .len => switch (s.geometry.items[m.a].kind) {
            .segment => |sg| marks.mid(sketch_pick.skVal(s, sg.a), sketch_pick.skVal(s, sg.b)),
            else => null,
        },
        .radius => switch (s.geometry.items[m.a].kind) {
            .circle => |ci| blk: {
                const cc = sketch_pick.skVal(s, ci.c);
                const r = s.vars.items[ci.r];
                break :blk .{ .x = cc.x + r * 0.7071, .y = cc.y + r * 0.7071 };
            },
            .arc => |a| marks.arcMid(sketch_pick.skVal(s, a.c), sketch_pick.skVal(s, a.a), sketch_pick.skVal(s, a.b)),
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

/// Set `k`'s note (its name and what it comes to), and the middle of its
/// members; `sigils.zig` finds it a clear place by that.
pub fn skSetNote(ar: std.mem.Allocator, s: *const skl.Sketch, e: *const EqualSets, k: usize) ?struct { []const u8, geom.Point } {
    var sum: geom.Point = .{ .x = 0, .y = 0 };
    var n: f64 = 0;
    for (e.members.items, 0..) |m, i| {
        if (e.set_of[i] != k) continue;
        const at = skMemberAt(s, m) orelse continue;
        sum.x += at.x;
        sum.y += at.y;
        n += 1;
    }
    if (n == 0) return null;
    const m = e.members.items[e.first.items[k]];
    const v = skMemberValue(s, m) orelse return null;
    const name = e.names.items[k];
    const text = (if (m.kind == .angle)
        std.fmt.allocPrint(ar, "{s} = {d:.3}{s}", .{ name, v * app.angPerDeg(), app.angSymbol() })
    else
        std.fmt.allocPrint(ar, "{s} = {d:.2}", .{ name, v })) catch return null;
    return .{ text, .{ .x = sum.x / n, .y = sum.y / n } };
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
        .member => |m| switch (m.rel) {
            .parallel => if (m.leads) "Parallel, leader" else "Parallel",
            .equal => if (m.leads) "Equal, leader" else "Equal",
            .angle => if (m.leads) "Equal angles, leader" else "Equal angles",
            .perpendicular => if (m.leads) "Perpendicular, leader" else "Perpendicular",
        },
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

// Sigils (Mnemopyx 2026-12-22) -----------------------------------------------------

/// A dimension's placement as drawn in this view (`marks.placeOf`).
pub fn skPlaceOf(c: skl.Constraint) cdim.Placement {
    return marks.placeOf(c, skStandOff());
}

/// How far a length dimension not yet placed stands off what it measures,
/// mm.
pub fn skStandOff() f64 {
    return dim_stand_off * dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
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
        .constraint => |ci| if (ci >= s.constraints.items.len or !marks.placeable(s, s.constraints.items[ci])) return false,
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

/// An angle as it is drawn in this view, null when its lines meet nowhere.
pub fn skAngled(s: *const skl.Sketch, c: skl.Constraint) ?cdim.Angled {
    const m = marks.corner(s, c) orelse return null;
    var tb: [64]u8 = undefined;
    const w = strokefont.width(skDimLabel(&tb, c)) * canvas_dims.dim_cap;
    return cdim.angular(m, c.place, cdim.Style.screen(doc.state.view.ppm / dvui.windowNaturalScale(), w));
}

/// An angle drawn after drafting practice (`zparades_constraint`'s
/// `angular`): its arc, extension lines and arrowheads, the value level.
pub fn drawAngle(area: dvui.Rect.Physical, at: geom.Point, d: cdim.Angled, text: []const u8, colour: dvui.Color, hot: bool) void {
    const it = struct {
        at: geom.Point,
    }{ .at = at };
    const px = dvui.windowNaturalScale();
    const thin: dvui.ColorOrGradient = .{ .color = colour.opacity(0.7) };
    for (d.ext) |e| if (e) |pts| {
        dvui.Path.stroke(.{ .points = &.{ sketch_session.skPx(area, it, pts[0]), sketch_session.skPx(area, it, pts[1]) } }, .{ .thickness = px, .color = thin });
    };
    const ar = dvui.currentWindow().arena();
    const round = curves.run(ar, &.{.{ .arc = .circle(d.centre, d.r, d.from, d.sweep) }}, curves.view(area, at)) catch return;
    const arc = ar.alloc(dvui.Point.Physical, round.len) catch return;
    for (round, arc) |q, *p| p.* = sketch_session.skPx(area, it, q);
    dvui.Path.stroke(.{ .points = arc }, .{ .thickness = if (hot) 2 * px else px, .color = thin });
    for (d.arrows) |a| {
        const pts = [_]dvui.Point.Physical{ sketch_session.skPx(area, it, a.tip), sketch_session.skPx(area, it, a.wings[0]), sketch_session.skPx(area, it, a.wings[1]) };
        dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = colour } });
    }
    const q = sketch_session.skPx(area, it, d.text_at);
    canvas_dims.strokeText(text, .{ .at = .{ .x = q.x, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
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

/// Length `c`, which measures `m`, as it is drawn: a value that does not
/// fit between its arrows is beside them, and is picked there.
pub fn skLinear(m: cdim.Measure, c: skl.Constraint) cdim.Drawn {
    var tb: [64]u8 = undefined;
    const w = strokefont.width(skDimLabel(&tb, c)) * canvas_dims.dim_cap;
    return cdim.linear(m, skPlaceOf(c), cdim.Style.screen(doc.state.view.ppm / dvui.windowNaturalScale(), w));
}

/// A constraint's anchor in the sketch's frame.
pub fn skAnchor(s: *const skl.Sketch, c: skl.Constraint) ?geom.Point {
    const px = dvui.windowNaturalScale();
    return switch (c.kind) {
        .distance, .distance_x, .distance_y, .line_distance => blk: {
            const ms = marks.measure(s, c) orelse break :blk null;
            break :blk skLinear(ms, c).text_at;
        },
        .radius, .diameter => blk: {
            const m = marks.round(s, c) orelse break :blk null;
            var tb: [64]u8 = undefined;
            const w = strokefont.width(skDimLabel(&tb, c)) * canvas_dims.dim_cap;
            break :blk cdim.radial(m, c.place, cdim.Style.screen(doc.state.view.ppm / px, w)).text_at;
        },
        .angle => if (skAngled(s, c)) |d| d.text_at else marks.contact(s, c),
        else => marks.contact(s, c),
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
