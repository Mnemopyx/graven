//! Sigils: the marks showing a sketch's bindings (level, upright,
//! parallel, tangent, equal …). Each is a stroked drawing of what its
//! constraint says, never text (Mnemopyx 2026-12-23). They are collected
//! first, then drawn after everything else of the sketch: those not moved
//! that belong at one place stand in a row there, in a natural order by
//! type, and a click finds them where the row put them.
//!
//! Nothing not placed by hand lands on another mark (Mnemopyx 2026-12-23):
//! a row, then an equal set's note, takes the first clear place round its
//! point, clear of dimensions' values and of each other before all, then
//! of dimension lines and curves (`Crowd`).
//!
//! The values with no dimension line of their own (an angle's, a path
//! length's) stand in the same rows, after the sigils: text, as values.

const std = @import("std");
const dvui = @import("dvui");
const in_view = @import("../in_view.zig");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const geom = layout.geom;
const strokefont = geom.strokefont;
const cdim = skl.constraint.dimension;
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;

const app = @import("../main.zig");
const doc = @import("../doc.zig");
const canvas_dims = @import("../canvas/dims.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const elements = @import("../elements.zig");
const i18n = @import("../i18n.zig");
const canvas_theme = @import("../canvas/theme.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_run = @import("run.zig");
const sketch_paths = @import("paths.zig");
const sketch_pick = @import("pick.zig");
const sketch_select = @import("select.zig");
const sketch_session = @import("session.zig");
const colours = @import("colours.zig");

const skRing = @import("draw.zig").skRing;

const Kind = std.meta.Tag(@FieldType(skl.Constraint, "kind"));
const Stroke = []const [2]f32;

/// A sigil's box, pixels: its strokes run from -1 to 1 in it, y up.
const size: f32 = 12;
/// A leader's ring's radius, pixels.
const ring: f32 = 10;
/// Between a point of contact and its row, and between two in a row,
/// pixels.
const stand_off: f32 = 6;
const spacing: f32 = 6;

/// The most points a stroke has.
const most_points = 33;

/// An arc about `c` from `from` to `to` degrees, as a stroke.
fn arc(comptime c: [2]f32, comptime r: f32, comptime from: f32, comptime to: f32, comptime n: usize) Stroke {
    const pts = comptime blk: {
        @setEvalBranchQuota(20000);
        var out: [n + 1][2]f32 = undefined;
        for (&out, 0..) |*p, i| {
            const t = (from + (to - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n))) * std.math.pi / 180.0;
            // (Enough of them at its size: not drawn larger.)
            p.* = .{ c[0] + r * @cos(t), c[1] + r * @sin(t) };
        }
        break :blk out;
    };
    return &pts;
}

/// The strokes drawing constraint kind `k`; none for a kind that is not a
/// sigil (a coincidence is a ring on its point; the rest show values).
fn strokes(k: Kind) []const Stroke {
    return switch (k) {
        // A level stroke; an upright one.
        .horizontal => &.{&.{ .{ -1, 0 }, .{ 1, 0 } }},
        .vertical => &.{&.{ .{ 0, -1 }, .{ 0, 1 } }},
        // Two strokes side by side, slanted (not two verticals).
        .parallel => &.{ &.{ .{ -0.9, -0.85 }, .{ -0.1, 0.85 } }, &.{ .{ 0.1, -0.85 }, .{ 0.9, 0.85 } } },
        // One line standing square on another.
        .perpendicular => &.{ &.{ .{ -1, -0.85 }, .{ 1, -0.85 } }, &.{ .{ 0, -0.85 }, .{ 0, 0.95 } } },
        // A line touching a circle.
        .tangent => &.{ &.{ .{ -1, 0.5 }, .{ 1, 0.5 } }, comptime arc(.{ 0, -0.2 }, 0.7, 0, 360, 32) },
        // A curve met squarely: its normal, the right angle marked.
        .normal => &.{ comptime arc(.{ 0, -2.45 }, 1.7, 58, 122, 10), &.{ .{ 0, -0.75 }, .{ 0, 1 } }, &.{ .{ 0, 0 }, .{ 0.65, 0 }, .{ 0.65, -0.85 } } },
        // A point (a small ring) on a curve.
        .point_on => &.{ comptime arc(.{ 0, 0 }, 0.4, 0, 360, 24), comptime arc(.{ 0, -1.4 }, 1.4, 107, 138, 6), comptime arc(.{ 0, -1.4 }, 1.4, 73, 42, 6) },
        // Two shapes mirrored about an axis.
        .symmetric => &.{ &.{ .{ 0, -1 }, .{ 0, 1 } }, &.{ .{ -1, -0.6 }, .{ -0.4, 0 }, .{ -1, 0.6 } }, &.{ .{ 1, -0.6 }, .{ 0.4, 0 }, .{ 1, 0.6 } } },
        // Two strokes of one length.
        .equal => &.{ &.{ .{ -0.85, 0.32 }, .{ 0.85, 0.32 } }, &.{ .{ -0.85, -0.32 }, .{ 0.85, -0.32 } } },
        // An angle, its two arcs the drafting mark for equal angles.
        .equal_angle => &.{ &.{ .{ 0.5, 0.95 }, .{ -0.95, -0.8 }, .{ 1, -0.8 } }, comptime arc(.{ -0.95, -0.8 }, 0.85, 0, 50, 6), comptime arc(.{ -0.95, -0.8 }, 1.35, 0, 50, 8) },
        // Two spans of one length, their ends marked.
        .equal_distance => &.{
            &.{ .{ -0.9, 0.5 }, .{ 0.9, 0.5 } },   &.{ .{ -0.9, 0.2 }, .{ -0.9, 0.8 } },   &.{ .{ 0.9, 0.2 }, .{ 0.9, 0.8 } },
            &.{ .{ -0.9, -0.5 }, .{ 0.9, -0.5 } }, &.{ .{ -0.9, -0.8 }, .{ -0.9, -0.2 } }, &.{ .{ 0.9, -0.8 }, .{ 0.9, -0.2 } },
        },
        // An arrow turned up from level.
        .direction => &.{ &.{ .{ 1, -0.8 }, .{ -0.95, -0.8 }, .{ 0.7, 0.8 } }, &.{ .{ 0.05, 0.75 }, .{ 0.7, 0.8 }, .{ 0.7, 0.1 } } },
        // A support standing on the ground.
        .fixed => &.{ &.{ .{ 0, 0.9 }, .{ -0.7, -0.4 }, .{ 0.7, -0.4 }, .{ 0, 0.9 } }, &.{ .{ -0.6, -0.4 }, .{ -0.95, -0.95 } }, &.{ .{ 0.05, -0.4 }, .{ -0.3, -0.95 } }, &.{ .{ 0.7, -0.4 }, .{ 0.35, -0.95 } } },
        .coincident, .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length, .joint_angle, .member => &.{},
    };
}

/// The kind a constraint is drawn as: a set's member as what it is held by,
/// a smooth joint as tangent (no angle to show).
fn drawnAs(c: skl.Constraint) Kind {
    return switch (c.kind) {
        .member => |m| switch (m.rel) {
            .parallel => .parallel,
            .equal => .equal,
            .angle => .equal_angle,
            .perpendicular => .perpendicular,
        },
        .joint_angle => |j| if (j.value == 0 and c.driving and c.expr.len == 0) .tangent else .joint_angle,
        else => c.kind,
    };
}

/// A kind's place in a row: directions, then how curves meet, then what
/// lies on what, then sizes, then what is pinned; values last.
fn order(k: Kind) u8 {
    return switch (k) {
        .horizontal => 0,
        .vertical => 1,
        .direction => 2,
        .parallel => 3,
        .perpendicular => 4,
        .normal => 5,
        .tangent => 6,
        .point_on => 7,
        .symmetric => 8,
        .equal => 9,
        .equal_angle => 10,
        .equal_distance => 11,
        .fixed => 12,
        .joint_angle, .angle => 13,
        .path_length => 14,
        .coincident, .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .member => 15,
    };
}

/// A sigil (or a value in its row) as it is drawn, in the sketch's frame.
pub const Sigil = struct {
    /// The constraint it stands for (a click picks it).
    c: skl.ConstraintId,
    kind: Kind,
    /// An equal set's member it marks: every equal constraint naming that
    /// lights it.
    member: ?sketch_annotate.EqualSets.Member = null,
    /// It leads its set: ringed.
    leads: bool = false,
    /// Which of the sets alike in kind it is in, by as many ticks under
    /// it (none where there is one such set).
    ticks: u32 = 0,
    /// Its natural point of contact.
    contact: geom.Point,
    /// Its middle, and half its width and height (mm at the view's zoom).
    at: geom.Point,
    hw: f64,
    hh: f64,
    /// Joined to its point of contact by a thin line: a moved one, and
    /// the nearest of a row (one line for the row).
    joined: bool = true,
};

/// An equal set's value, noted once: `s = 10.48`, about its middle.
pub const Note = struct { text: []const u8, at: geom.Point };

pub const Marks = struct { sigils: []Sigil, notes: []Note };

/// What is on the sketch already, for finding a clear place.
const Crowd = struct {
    /// A band `r` either side of `a` to `b`, and what lying on it costs.
    const Band = struct { a: geom.Point, b: geom.Point, r: f64 = 0, cost: f64 };
    /// Costs: another mark (or a value) is not to be covered; a
    /// dimension's lines and the curves rather not. A place's own cost
    /// (`near`) is well under a mark's.
    const mark = 1000;
    const thin = 3;
    const curve = 4;

    ar: std.mem.Allocator,
    bands: std.ArrayList(Band) = .empty,

    fn add(k: *Crowd, b: Band) void {
        k.bands.append(k.ar, b) catch {};
    }

    /// A mark's box: its middle, half its width and height.
    fn addBox(k: *Crowd, at: geom.Point, hw: f64, hh: f64) void {
        const w = @max(hw - hh, 0);
        k.add(.{ .a = .{ .x = at.x - w, .y = at.y }, .b = .{ .x = at.x + w, .y = at.y }, .r = hh, .cost = mark });
    }

    /// What a box at `at` would lie on.
    fn cost(k: *const Crowd, at: geom.Point, hw: f64, hh: f64) f64 {
        var sum: f64 = 0;
        for (k.bands.items) |b| if (crosses(b, at, hw + b.r, hh + b.r)) {
            sum += b.cost;
        };
        return sum;
    }

    /// Whether the band's line passes through the box.
    fn crosses(b: Band, at: geom.Point, hw: f64, hh: f64) bool {
        var t0: f64 = 0;
        var t1: f64 = 1;
        for ([2]f64{ b.a.x - at.x, b.a.y - at.y }, [2]f64{ b.b.x - b.a.x, b.b.y - b.a.y }, [2]f64{ hw, hh }) |p, d, h| {
            if (@abs(d) < 1e-12) {
                if (@abs(p) >= h) return false;
                continue;
            }
            const u = (-h - p) / d;
            const v = (h - p) / d;
            t0 = @max(t0, @min(u, v));
            t1 = @min(t1, @max(u, v));
        }
        return t0 < t1 or (t0 == t1 and b.a.x == b.b.x and b.a.y == b.b.y);
    }

    /// Dimension `c` as drawn: its lines, and its value.
    fn addDimension(k: *Crowd, s: *const skl.Sketch, c: skl.Constraint, mm: f64) void {
        var tb: [64]u8 = undefined;
        const w = strokefont.width(sketch_annotate.skDimLabel(&tb, c)) * canvas_dims.dim_cap;
        const style = cdim.Style.screen(1 / mm, w);
        const line, const at, var dir = if (layout.sketch_marks.measure(s, c)) |ms| blk: {
            const d = cdim.linear(ms, sketch_annotate.skPlaceOf(c), style);
            for (d.ext) |e| if (e) |x| k.add(.{ .a = x[0], .b = x[1], .cost = Crowd.thin });
            break :blk .{ d.line, d.text_at, d.text_dir };
        } else if (layout.sketch_marks.round(s, c)) |m| blk: {
            const d = cdim.radial(m, c.place, style);
            break :blk .{ d.line, d.text_at, d.text_dir };
        } else if (sketch_annotate.skAngled(s, c)) |d| {
            for (d.ext) |e| if (e) |x| k.add(.{ .a = x[0], .b = x[1], .cost = Crowd.thin });
            for (0..8) |i| {
                const t = @as(f64, @floatFromInt(i)) / 8;
                k.add(.{ .a = d.at(t), .b = d.at(t + 0.125), .cost = Crowd.thin });
            }
            // Its value level, about its middle.
            const h = @max(w - canvas_dims.dim_cap, 0) / 2 * mm;
            k.add(.{ .a = .{ .x = d.text_at.x - h, .y = d.text_at.y }, .b = .{ .x = d.text_at.x + h, .y = d.text_at.y }, .r = canvas_dims.dim_cap / 2 * mm + mm, .cost = Crowd.mark });
            return;
        } else return;
        k.add(.{ .a = line[0], .b = line[1], .cost = Crowd.thin });
        // The value above its line, as `canvas_dims.alongPlace` turns it.
        const len = @max(@sqrt(dir.x * dir.x + dir.y * dir.y), 1e-12);
        const turn: f64 = if (dir.x / len < -1e-3 or (@abs(dir.x / len) <= 1e-3 and dir.y < 0)) -1 else 1;
        dir = .{ .x = turn * dir.x / len, .y = turn * dir.y / len };
        const cap = canvas_dims.dim_cap * mm;
        const mid: geom.Point = .{ .x = at.x - dir.y * 0.95 * cap, .y = at.y + dir.x * 0.95 * cap };
        const h = @max(w * mm - cap, 0) / 2;
        k.add(.{ .a = .{ .x = mid.x - dir.x * h, .y = mid.y - dir.y * h }, .b = .{ .x = mid.x + dir.x * h, .y = mid.y + dir.y * h }, .r = cap / 2 + mm, .cost = Crowd.mark });
    }

    /// What dimension `d`, as the bands it is drawn in, would lie on: its
    /// value on anything, its lines on another's value.
    fn under(k: *const Crowd, d: Crowd) f64 {
        var sum: f64 = 0;
        for (k.bands.items) |b| {
            var most: f64 = 0;
            for (d.bands.items) |o| {
                if (o.cost != mark and b.cost != mark) continue;
                if (apart(o, b) < o.r + b.r) most = @max(most, if (o.cost == mark) b.cost else thin);
            }
            sum += most;
        }
        return sum;
    }

    /// How far apart two bands' lines are.
    fn apart(a: Band, b: Band) f64 {
        const turn = struct {
            fn f(p: geom.Point, q: geom.Point, r: geom.Point) f64 {
                return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
            }
        }.f;
        if (turn(a.a, a.b, b.a) * turn(a.a, a.b, b.b) < 0 and turn(b.a, b.b, a.a) * turn(b.a, b.b, a.b) < 0) return 0;
        const far = sketch_pick.segPointDist;
        return @min(@min(far(a.a, a.b, b.a), far(a.a, a.b, b.b)), @min(far(b.a, b.b, a.a), far(b.a, b.b, a.b)));
    }

    /// The best of places about `p` for a box, the nearest preferred:
    /// `offsets` are to its middle, in order of preference.
    fn place(k: *const Crowd, p: geom.Point, hw: f64, hh: f64, offsets: []const [2]f64, mm: f64) geom.Point {
        var best = p;
        var least = std.math.inf(f64);
        for (offsets, 0..) |o, i| {
            const at: geom.Point = .{ .x = p.x + o[0], .y = p.y + o[1] };
            const near = @as(f64, @floatFromInt(i)) * 0.01 + @sqrt(o[0] * o[0] + o[1] * o[1]) / mm * 0.05;
            if (near >= least) continue;
            const c = near + k.cost(at, hw, hh);
            if (c < least) {
                least = c;
                best = at;
            }
        }
        return best;
    }
};

/// The curves and dimensions about `view` (null: all), as a crowd, without
/// constraint `but`.
fn crowdOf(ar: std.mem.Allocator, s: *const skl.Sketch, hidden: Tags, view: ?geom.Box, mm: f64, but: ?skl.ConstraintId) Crowd {
    var k: Crowd = .{ .ar = ar };
    const inView = struct {
        fn f(v: ?geom.Box, a: geom.Point, b: geom.Point) bool {
            const x = v orelse return true;
            return @max(a.x, b.x) >= x.x0 and @min(a.x, b.x) <= x.x1 and @max(a.y, b.y) >= x.y0 and @min(a.y, b.y) <= x.y1;
        }
    }.f;
    for (s.geometry.items) |g| {
        if (g.removed or g.reference or !hidden.shows(layout.tags.ofGeometry(g))) continue;
        // A centre: a press there takes the point, not what is over it.
        switch (g.kind) {
            inline .circle, .arc, .ellipse => |c| {
                const o = sketch_pick.skVal(s, c.c);
                if (inView(view, o, o)) k.add(.{ .a = o, .b = o, .r = 4 * mm, .cost = Crowd.curve });
            },
            else => {},
        }
        var pts: [25]geom.Point = undefined;
        const n: usize = switch (g.kind) {
            .segment => 1,
            .circle, .arc, .ellipse => 24,
            .bezier => 12,
            else => continue,
        };
        for (pts[0 .. n + 1], 0..) |*p, i| {
            const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
            p.* = switch (g.kind) {
                .segment => |sg| sketch_pick.skVal(s, if (i == 0) sg.a else sg.b),
                .circle => |c| blk: {
                    const o = sketch_pick.skVal(s, c.c);
                    const r = s.vars.items[c.r];
                    break :blk .{ .x = o.x + r * @cos(t * 2 * std.math.pi), .y = o.y + r * @sin(t * 2 * std.math.pi) };
                },
                .arc => |c| blk: {
                    const o = sketch_pick.skVal(s, c.c);
                    const a = sketch_pick.skVal(s, c.a);
                    const b = sketch_pick.skVal(s, c.b);
                    const a0 = std.math.atan2(a.y - o.y, a.x - o.x);
                    const w = a0 + t * sketch_pick.normAngle(std.math.atan2(b.y - o.y, b.x - o.x) - a0);
                    const r = sketch_pick.skDist(o, a);
                    break :blk .{ .x = o.x + r * @cos(w), .y = o.y + r * @sin(w) };
                },
                .ellipse => |e| blk: {
                    const f = s.ellipseFrame(e);
                    const w = f.t0 + f.sweep * t;
                    break :blk .{ .x = f.c.x + f.u.x * @cos(w) + f.v.x * @sin(w), .y = f.c.y + f.u.y * @cos(w) + f.v.y * @sin(w) };
                },
                .bezier => |b| geom.cubicAt(s.bezierPoints(b), t),
                else => unreachable,
            };
        }
        for (pts[0..n], pts[1 .. n + 1]) |a, b| if (inView(view, a, b)) k.add(.{ .a = a, .b = b, .cost = Crowd.curve });
    }
    if (!hidden.showsTag(.dimensions)) return k;
    for (s.constraints.items, 0..) |c, ci| {
        if (but == @as(skl.ConstraintId, @intCast(ci))) continue;
        if (c.place.hidden or sketch_annotate.skConstraintTucked(s, @intCast(ci))) continue;
        // One being dragged pushes nothing about until it is let go.
        if (sketch_run.holdsMark(@intCast(ci))) continue;
        k.addDimension(s, c, mm);
    }
    return k;
}

/// Which set constraint `c` is in, counted from 1 among those held the
/// same way; 0 when it is the only one, or in none.
fn ticksOf(s: *const skl.Sketch, c: skl.Constraint) u32 {
    if (c.kind != .member) return 0;
    const mine = c.kind.member;
    var before: u32 = 0;
    var others = false;
    for (s.constraints.items, 0..) |o, i| {
        if (o.kind != .member) continue;
        const m = o.kind.member;
        if (m.rel != mine.rel or m.set == mine.set) continue;
        others = true;
        if (m.set > mine.set) continue;
        // Each set once, at its first member.
        for (s.constraints.items[0..i]) |p| {
            if (p.kind == .member and p.kind.member.set == m.set) break;
        } else before += 1;
    }
    return if (others) before + 1 else 0;
}

/// The first of `places` for new dimension `id` whose value and lines keep
/// clear of what is there, else the one that covers least. Each further on
/// is a little less liked. Nothing there already moves for it: a dimension's
/// value, a mark put by hand, a path's length and a joint's angle as they
/// stood without it.
pub fn clearPlace(ar: std.mem.Allocator, s: *const skl.Sketch, id: skl.ConstraintId, hidden: Tags, places: []const cdim.Placement) cdim.Placement {
    const mm = dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
    var k = crowdOf(ar, s, hidden, null, mm, id);
    for (collectBut(ar, s, hidden, id).sigils) |g| {
        const c = s.constraints.items[g.c];
        if (c.place.sigil != null or c.kind == .path_length or c.kind == .joint_angle) k.addBox(g.at, g.hw, g.hh);
    }
    var best = places[0];
    var least = std.math.inf(f64);
    for (places, 0..) |p, i| {
        var c = s.constraints.items[id];
        c.place = p;
        var own: Crowd = .{ .ar = ar };
        own.addDimension(s, c, mm);
        const cost = k.under(own) + @as(f64, @floatFromInt(i)) * 0.25;
        if (cost < least) {
            least = cost;
            best = p;
        }
    }
    return best;
}

/// Every sigil and set's note shown, where it stands, from `ar`.
pub fn collect(ar: std.mem.Allocator, s: *const skl.Sketch, hidden: Tags) Marks {
    return collectBut(ar, s, hidden, null);
}

/// `collect`, as if constraint `but` were not there.
fn collectBut(ar: std.mem.Allocator, s: *const skl.Sketch, hidden: Tags, but: ?skl.ConstraintId) Marks {
    const mm = dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
    var sets: sketch_annotate.EqualSets = .{};
    sets.build(ar, s);
    var out: std.ArrayList(Sigil) = .empty;
    for (s.constraints.items, 0..) |c, i| {
        const ci: skl.ConstraintId = @intCast(i);
        if (but == ci) continue;
        switch (c.kind) {
            // Marked by their sets' members, below.
            .equal, .equal_angle => continue,
            // Drawn as a dimension, but for one whose lines meet nowhere.
            .angle => if (layout.sketch_marks.corner(s, c) != null) continue,
            .path_length, .joint_angle => {},
            else => if (!layout.sketch_marks.isSigil(c)) continue,
        }
        if (!hidden.showsTag(sketch_annotate.skConstraintTag(c))) continue;
        if (sketch_annotate.skConstraintTucked(s, ci)) continue;
        const contact = sketch_annotate.skAnchor(s, c) orelse continue;
        var hw: f64 = size / 2;
        const kind = drawnAs(c);
        const leads = c.kind == .member and c.kind.member.leads;
        if (leads) hw = ring;
        if (strokes(kind).len == 0) {
            var tb: [64]u8 = undefined;
            hw = strokefont.width(sketch_annotate.skDimLabel(&tb, c)) * canvas_dims.dim_cap / 2;
        }
        out.append(ar, .{ .c = ci, .kind = kind, .leads = leads, .ticks = ticksOf(s, c), .contact = contact, .at = contact, .hw = hw * mm, .hh = size / 2 * mm }) catch break;
    }
    const marks_shown = hidden.showsTag(.constraints);
    if (marks_shown) for (sets.members.items) |m| {
        const ci = sketch_pick.skEqualMemberConstraint(s, m) orelse continue;
        const contact = sketch_annotate.skMemberAt(s, m) orelse continue;
        out.append(ar, .{ .c = ci, .kind = if (m.kind == .angle) .equal_angle else .equal, .member = m, .contact = contact, .at = contact, .hw = size / 2 * mm, .hh = size / 2 * mm }) catch break;
    };
    const none: Marks = .{ .sigils = out.items, .notes = &.{} };
    if (out.items.len == 0) return none;
    std.sort.block(Sigil, out.items, {}, struct {
        fn less(_: void, a: Sigil, b: Sigil) bool {
            return order(a.kind) < order(b.kind);
        }
    }.less);
    // What is in the view, and a little round it: a row out of sight is
    // not worth finding a place for.
    const view: ?geom.Box = if (sketch_session.skItem()) |it| blk: {
        const area = sketch_paths.sk_last_area;
        if (!(area.w > 0 and area.h > 0)) break :blk null;
        const x = doc.state.view.cx - it.at.x;
        const y = doc.state.view.cy - it.at.y;
        const hw = area.w / 2 / doc.state.view.ppm + 100 * mm;
        const hh = area.h / 2 / doc.state.view.ppm + 100 * mm;
        break :blk .{ .x0 = x - hw, .y0 = y - hh, .x1 = x + hw, .y1 = y + hh };
    } else null;
    var crowd = crowdOf(ar, s, hidden, view, mm, but);
    // The moved ones where they were put; the rest in rows by point of
    // contact (to a ten-thousandth of a millimetre).
    const Row = struct { first: skl.ConstraintId, of: std.ArrayList(usize) = .empty };
    var rows: std.AutoArrayHashMapUnmanaged([2]i64, Row) = .empty;
    for (out.items, 0..) |*g, i| {
        if (g.member == null) if (s.constraints.items[g.c].place.sigil) |o| {
            g.at = .{ .x = g.contact.x + o.x, .y = g.contact.y + o.y };
            if (!sketch_run.holdsMark(g.c)) crowd.addBox(g.at, g.hw, g.hh);
            continue;
        };
        const row = rows.getOrPut(ar, .{ std.math.lossyCast(i64, @round(g.contact.x * 1e4)), std.math.lossyCast(i64, @round(g.contact.y * 1e4)) }) catch return none;
        if (!row.found_existing) row.value_ptr.* = .{ .first = g.c };
        row.value_ptr.first = @min(row.value_ptr.first, g.c);
        row.value_ptr.of.append(ar, i) catch return none;
    }
    // The oldest first, so a new constraint's row makes way for them.
    const by_age = ar.dupe(Row, rows.values()) catch return none;
    std.sort.block(Row, by_age, {}, struct {
        fn less(_: void, a: Row, b: Row) bool {
            return a.first < b.first;
        }
    }.less);
    for (by_age) |row| {
        const contact = out.items[row.of.items[0]].contact;
        var hw: f64 = -spacing / 2 * mm;
        for (row.of.items) |i| hw += out.items[i].hw + spacing / 2 * mm;
        const hh = size / 2 * mm;
        var offsets: [36][2]f64 = undefined;
        var n: usize = 0;
        // Right and below first; then the other corners, then farther.
        for ([_]f64{ 0, 16, 32 }) |out_y| for ([_]f64{ 0, 24, 48 }) |out_x| for ([_][2]f64{ .{ 1, -1 }, .{ 1, 1 }, .{ -1, -1 }, .{ -1, 1 } }) |side| {
            offsets[n] = .{ side[0] * ((stand_off + out_x) * mm + hw), side[1] * ((stand_off + out_y) * mm + hh) };
            n += 1;
        };
        const seen = if (view) |v| contact.x >= v.x0 and contact.x <= v.x1 and contact.y >= v.y0 and contact.y <= v.y1 else true;
        const at = crowd.place(contact, hw, hh, if (seen) &offsets else offsets[0..1], mm);
        crowd.addBox(at, hw, hh);
        var left = at.x - hw;
        for (row.of.items, 0..) |i, k| {
            const g = &out.items[i];
            g.at = .{ .x = left + g.hw, .y = at.y };
            left += 2 * g.hw + spacing * mm;
            g.joined = k == (if (at.x > contact.x) 0 else row.of.items.len - 1);
        }
    }
    var notes: std.ArrayList(Note) = .empty;
    if (marks_shown) for (0..sets.names.items.len) |k| {
        const text, const middle = sketch_annotate.skSetNote(ar, s, &sets, k) orelse continue;
        const hw = strokefont.width(text) * canvas_dims.dim_cap / 2 * mm;
        const hh = canvas_dims.dim_cap / 2 * mm;
        var offsets: [30][2]f64 = undefined;
        var n: usize = 0;
        for ([_]f64{ -18, 18, -32, 32, -46, 46 }) |dy| for ([_]f64{ 0, 0.5, -0.5, 1.2, -1.2 }) |dx| {
            offsets[n] = .{ dx * 2 * hw, dy * mm };
            n += 1;
        };
        const at = crowd.place(middle, hw + 2 * mm, hh + 2 * mm, &offsets, mm);
        crowd.addBox(at, hw, hh);
        notes.append(ar, .{ .text = text, .at = at }) catch break;
    };
    return .{ .sigils = out.items, .notes = notes.items };
}

/// Whether `ci` is one the sigil stands for.
fn standsFor(s: *const skl.Sketch, g: Sigil, ci: skl.ConstraintId) bool {
    if (ci >= s.constraints.items.len) return false;
    const m = g.member orelse return g.c == ci or skl.sets.together(s.constraints.items, g.c, ci);
    const pr = sketch_annotate.EqualSets.pair(s.constraints.items[ci], s) orelse return false;
    return std.meta.eql(pr[0], m) or std.meta.eql(pr[1], m);
}

/// Beside place `q`, above and to its right: a mark for each constraint
/// offered there, its name as on the ribbon and the key that accepts it, an outline while it
/// is only offered, filled once it will be made. (Named, as the pointer
/// carries them: none can be pointed at to ask.)
pub fn drawOffers(area: dvui.Rect.Physical, q: dvui.Point.Physical) void {
    const px = dvui.windowNaturalScale();
    const font = words.font(.small);
    const h = 22 * px;
    const step = h + 3 * px;
    const gap = 16 * px;
    const Mark = struct { kind: Kind, name: []const u8, key: []const u8, kept: bool };
    var marks: [5]Mark = undefined;
    var n: usize = 0;
    var name_w: f32 = 0;
    for (sketch_run.offers()) |offered| if (offered) |o| {
        const kind: Kind, const name: []const u8, const key: []const u8 = switch (o.what) {
            .join => .{ .coincident, comptime elements.get("sketch.constrain.coincident").label, "C" },
            .lie_on => .{ .point_on, comptime elements.get("sketch.constrain.on-object").label, "O" },
            .across => .{ .horizontal, comptime elements.get("sketch.constrain.horizontal").label, "H" },
            .upright => .{ .vertical, comptime elements.get("sketch.constrain.vertical").label, "V" },
            .parallel => .{ .parallel, comptime elements.get("sketch.constrain.parallel").label, "P" },
            .square => .{ .perpendicular, comptime elements.get("sketch.constrain.perpendicular").label, "N" },
            .tangent => .{ .tangent, comptime elements.get("sketch.constrain.tangent").label, "T" },
            .equal => .{ .equal, comptime elements.get("sketch.constrain.equal").label, "E" },
        };
        marks[n] = .{ .kind = kind, .name = i18n.text(name), .key = key, .kept = o.kept };
        name_w = @max(name_w, font.textSize(marks[n].name).w * px);
        n += 1;
    };
    if (n == 0) return;
    const w = 24 * px + name_w + 24 * px;
    const tall = @as(f32, @floatFromInt(n)) * step - 3 * px;
    const x = if (q.x + gap + w > area.x + area.w) q.x - gap - w else q.x + gap;
    var y = if (q.y - gap - tall < area.y) q.y + gap else q.y - gap - tall;
    const paper = colours.now.page;
    for (marks[0..n]) |o| {
        const box: dvui.Rect.Physical = .{ .x = x, .y = y, .w = w, .h = h };
        const ink = if (o.kept) paper else colours.now.offer;
        const round: dvui.CornerRect.Physical = .round(6 * px);
        box.fill(round, .{ .color = .{ .color = if (o.kept) colours.now.offer else paper.opacity(0.85) } });
        box.stroke(round, .{ .thickness = px, .color = .{ .color = colours.now.offer.opacity(if (o.kept) 1 else 0.6) } });
        strokeSigil(if (o.kind == .coincident) &joined else strokes(o.kind), .{ .x = x + 13 * px, .y = y + h / 2 }, 1.5 * px, ink);
        const t = font.textSize(o.name);
        const ty = y + (h - t.h * px) / 2;
        dvui.renderText(.{ .font = font, .text = o.name, .rs = .{ .r = .{ .x = x + 25 * px, .y = ty, .w = t.w * px, .h = t.h * px }, .s = px }, .color = ink }) catch {};
        const kw = font.textSize(o.key).w * px;
        dvui.renderText(.{ .font = font, .text = o.key, .rs = .{ .r = .{ .x = x + w - 8 * px - kw, .y = ty, .w = kw, .h = t.h * px }, .s = px }, .color = ink.opacity(0.7) }) catch {};
        y += step;
    }
}

/// A join offered: a point in its ring (made, it is the ring on the point).
const joined = [_]Stroke{ arc(.{ 0, 0 }, 0.9, 0, 360, 32), arc(.{ 0, 0 }, 0.25, 0, 360, 16) };

fn strokeSigil(drawn: []const Stroke, m: dvui.Point.Physical, thick: f32, colour: dvui.Color) void {
    const px = dvui.windowNaturalScale();
    for (drawn) |line| {
        var pts: [most_points]dvui.Point.Physical = undefined;
        for (line, pts[0..line.len]) |p, *o| o.* = .{ .x = m.x + p[0] * size / 2 * px, .y = m.y - p[1] * size / 2 * px };
        dvui.Path.stroke(.{ .points = pts[0..line.len] }, .{ .thickness = thick, .color = .{ .color = colour } });
    }
}

/// Every sigil and note shown, drawn: over the sketch and its dimensions.
pub fn draw(area: dvui.Rect.Physical, it: sketch_session.SkPlace, an: ?skl.solver.Analysis) void {
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    const target: ?skl.ConstraintId = if (doc.sk_lock == null and !canvas_tracks.actionRunning()) if (sketch_pick.skTarget()) |t| switch (t.pick) {
        .constraint => |ci| ci,
        else => null,
    } else null else null;
    const marks = collect(ar, s, it.hidden);
    for (marks.notes) |n| {
        const q = sketch_session.skPx(area, it, n.at);
        canvas_dims.strokeText(n.text, .{ .at = .{ .x = q.x, .y = q.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colours.now.constraint);
    }
    for (marks.sigils) |g| {
        const c = s.constraints.items[g.c];
        // A value (an angle, a path's length) is a dimension's.
        var colour = if (c.isDimension() and strokes(g.kind).len == 0) colours.now.dimension else colours.now.constraint;
        if (an) |x| {
            for (x.redundant) |k| if (k == g.c or (g.member != null and standsFor(s, g, k))) {
                colour = colours.now.redundant;
            };
            for (x.conflicting) |k| if (k == g.c or (g.member != null and standsFor(s, g, k))) {
                colour = colours.now.problem;
            };
        }
        // The one pointed at or chosen, and fainter the rest of its set.
        const hover = if (target) |ci| standsFor(s, g, ci) else false;
        const one = target != null and target.? == g.c;
        var chosen = false;
        // Implied (not solved: it follows from the rest) or a reference
        // value, fainter.
        if (!c.driving and !hover) colour = colour.opacity(0.55);
        if (hover) colour = colours.now.hover.opacity(0.7);
        for (doc.sk_sel.items) |p| if (p == .constraint and standsFor(s, g, p.constraint)) {
            colour = colours.now.selected;
            chosen = chosen or p.constraint == g.c;
        };
        const thick: f32 = if (one or chosen or (hover and g.member != null)) 2.25 * px else 1.5 * px;
        const m = sketch_session.skPx(area, it, g.at);
        // To its middle; to the edge of one written out, not through it.
        const from = sketch_session.skPx(area, it, g.contact);
        var to = m;
        var past: f32 = 1;
        if (strokes(g.kind).len == 0) {
            const x = @abs(from.x - m.x);
            const y = @abs(from.y - m.y);
            const ppm: f32 = @floatCast(doc.state.view.ppm);
            const hw = @as(f32, @floatCast(g.hw)) * ppm + 3 * px;
            const hh = canvas_dims.dim_cap / 2 * px + 3 * px;
            past = @max(x / hw, y / hh);
            if (past > 1) to = .{ .x = m.x + (from.x - m.x) / past, .y = m.y + (from.y - m.y) / past };
        }
        if (g.joined and past >= 1) in_view.stroke(&.{ sketch_session.skAt(area, it, g.contact), .{ .x = to.x, .y = to.y } }, .{ .thickness = 0.75 * px, .color = .{ .color = colour.opacity(0.5) } });
        const drawn = strokes(g.kind);
        if (drawn.len == 0) {
            var tb: [64]u8 = undefined;
            canvas_dims.strokeText(sketch_annotate.skDimLabel(&tb, c), .{ .at = .{ .x = m.x, .y = m.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
            continue;
        }
        strokeSigil(drawn, m, thick, colour);
        if (g.leads) skRing(m, ring * px, colour, thick * 0.75);
        const under = m.y + (if (g.leads) ring + 2 else size / 2 + 2) * px;
        const shown = @min(g.ticks, 5);
        for (0..shown) |i| {
            const x = m.x + (@as(f32, @floatFromInt(i)) - @as(f32, @floatFromInt(shown - 1)) / 2) * 3 * px;
            dvui.Path.stroke(.{ .points = &.{ .{ .x = x, .y = under }, .{ .x = x, .y = under + 4 * px } } }, .{ .thickness = 1.25 * px, .color = .{ .color = colour } });
        }
    }
}

test "a sigil for every binding, inside its box; an order for every kind" {
    for (std.enums.values(Kind)) |k| {
        const shown = strokes(k).len > 0;
        try std.testing.expectEqual(order(k) <= 12, shown);
        for (strokes(k)) |line| {
            try std.testing.expect(line.len >= 2 and line.len <= most_points);
            for (line) |p| try std.testing.expect(@abs(p[0]) <= 1.05 and @abs(p[1]) <= 1.05);
        }
    }
}

test "a crowd: the first place clear of a mark, whatever curve it lies on" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var k: Crowd = .{ .ar = arena.allocator() };
    const offsets = [_][2]f64{ .{ 10, 0 }, .{ -10, 0 }, .{ 0, 10 } };
    const o: geom.Point = .{ .x = 0, .y = 0 };
    try std.testing.expectEqual(10, k.place(o, 2, 2, &offsets, 1).x);
    k.addBox(.{ .x = 13, .y = 1 }, 4, 2);
    try std.testing.expectEqual(-10, k.place(o, 2, 2, &offsets, 1).x);
    k.add(.{ .a = .{ .x = -10, .y = -9 }, .b = .{ .x = -10, .y = 9 }, .cost = Crowd.curve });
    try std.testing.expectEqual(10, k.place(o, 2, 2, &offsets, 1).y);
    // Every place taken: a curve sooner than a mark.
    k.addBox(.{ .x = 0, .y = 10 }, 3, 3);
    try std.testing.expectEqual(-10, k.place(o, 2, 2, &offsets, 1).x);
}
