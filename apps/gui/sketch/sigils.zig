//! Sigils: the marks showing a sketch's bindings (level, upright,
//! parallel, tangent, equal …). Each is a stroked drawing of what its
//! constraint says, never text (Mnemopyx 2026-12-23). They are collected
//! first, then drawn after everything else of the sketch: those not moved
//! that belong at one place stand in a row there, in a natural order by
//! type, and a click finds them where the row put them.
//!
//! The values with no dimension line of their own (an angle's, a path
//! length's) stand in the same rows, after the sigils: text, as values.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const strokefont = geom.strokefont;
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;

const app = @import("../main.zig");
const doc = @import("../doc.zig");
const canvas_dims = @import("../canvas/dims.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_pick = @import("pick.zig");
const sketch_select = @import("select.zig");
const sketch_session = @import("session.zig");

const Kind = std.meta.Tag(@FieldType(skl.Constraint, "kind"));
const Stroke = []const [2]f32;

/// A sigil's box, pixels: its strokes run from -1 to 1 in it, y up.
const size: f32 = 12;
/// Between a point of contact and its row, and between two in a row,
/// pixels.
const stand_off: f32 = 6;
const spacing: f32 = 6;

/// An arc about `c` from `from` to `to` degrees, as a stroke.
fn arc(comptime c: [2]f32, comptime r: f32, comptime from: f32, comptime to: f32, comptime n: usize) Stroke {
    const pts = comptime blk: {
        @setEvalBranchQuota(20000);
        var out: [n + 1][2]f32 = undefined;
        for (&out, 0..) |*p, i| {
            const t = (from + (to - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n))) * std.math.pi / 180.0;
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
        .tangent => &.{ &.{ .{ -1, 0.5 }, .{ 1, 0.5 } }, comptime arc(.{ 0, -0.2 }, 0.7, 0, 360, 20) },
        // A curve met squarely: its normal, the right angle marked.
        .normal => &.{ comptime arc(.{ 0, -2.45 }, 1.7, 58, 122, 10), &.{ .{ 0, -0.75 }, .{ 0, 1 } }, &.{ .{ 0, 0 }, .{ 0.65, 0 }, .{ 0.65, -0.85 } } },
        // A point (a small ring) on a curve.
        .point_on => &.{ comptime arc(.{ 0, 0 }, 0.4, 0, 360, 14), comptime arc(.{ 0, -1.4 }, 1.4, 107, 138, 6), comptime arc(.{ 0, -1.4 }, 1.4, 73, 42, 6) },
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
        .coincident, .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter, .angle, .path_length, .joint_angle => &.{},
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
        .coincident, .distance, .distance_x, .distance_y, .line_distance, .radius, .diameter => 15,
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
    /// Its natural point of contact.
    contact: geom.Point,
    /// Its middle, and half its width and height (mm at the view's zoom).
    at: geom.Point,
    hw: f64,
    hh: f64,
    /// Joined to its point of contact by a thin line: a moved one, and
    /// the first of a row (one line for the row).
    joined: bool = true,
};

/// Every sigil shown, where it stands, from `ar`.
pub fn collect(ar: std.mem.Allocator, s: *const skl.Sketch, hidden: Tags, sets: *const sketch_annotate.EqualSets) []Sigil {
    const mm = dvui.windowNaturalScale() / @max(doc.state.view.ppm, 1e-6);
    var out: std.ArrayList(Sigil) = .empty;
    for (s.constraints.items, 0..) |c, i| {
        const ci: skl.ConstraintId = @intCast(i);
        switch (c.kind) {
            // Marked by their sets' members, below.
            .equal, .equal_angle => continue,
            .angle, .path_length, .joint_angle => {},
            else => if (!sketch_annotate.skIsSigil(c)) continue,
        }
        if (!hidden.showsTag(sketch_annotate.skConstraintTag(c))) continue;
        if (sketch_annotate.skConstraintTucked(s, ci)) continue;
        const contact = sketch_annotate.skAnchor(s, c) orelse continue;
        var hw: f64 = size / 2;
        if (strokes(c.kind).len == 0) {
            var tb: [64]u8 = undefined;
            hw = strokefont.width(sketch_annotate.skDimLabel(&tb, c)) * canvas_dims.dim_cap / 2;
        }
        out.append(ar, .{ .c = ci, .kind = c.kind, .contact = contact, .at = contact, .hw = hw * mm, .hh = size / 2 * mm }) catch return out.items;
    }
    if (hidden.showsTag(.constraints)) for (sets.members.items) |m| {
        const ci = sketch_pick.skEqualMemberConstraint(s, m) orelse continue;
        const contact = sketch_annotate.skMemberAt(s, m) orelse continue;
        out.append(ar, .{ .c = ci, .kind = if (m.kind == .angle) .equal_angle else .equal, .member = m, .contact = contact, .at = contact, .hw = size / 2 * mm, .hh = size / 2 * mm }) catch return out.items;
    };
    std.sort.block(Sigil, out.items, {}, struct {
        fn less(_: void, a: Sigil, b: Sigil) bool {
            return order(a.kind) < order(b.kind);
        }
    }.less);
    // Rows by point of contact (to a ten-thousandth of a millimetre):
    // where each ends so far.
    var rows: std.AutoHashMapUnmanaged([2]i64, f64) = .empty;
    for (out.items) |*g| {
        if (g.member == null) if (s.constraints.items[g.c].place.sigil) |o| {
            g.at = .{ .x = g.contact.x + o.x, .y = g.contact.y + o.y };
            continue;
        };
        g.at.y = g.contact.y - (stand_off + size / 2) * mm;
        const row = rows.getOrPut(ar, .{ std.math.lossyCast(i64, @round(g.contact.x * 1e4)), std.math.lossyCast(i64, @round(g.contact.y * 1e4)) }) catch continue;
        g.joined = !row.found_existing;
        const left = if (row.found_existing) row.value_ptr.* + spacing * mm else g.contact.x + stand_off * mm;
        g.at.x = left + g.hw;
        row.value_ptr.* = left + 2 * g.hw;
    }
    return out.items;
}

/// Whether `ci` is one the sigil stands for.
fn standsFor(s: *const skl.Sketch, g: Sigil, ci: skl.ConstraintId) bool {
    const m = g.member orelse return g.c == ci;
    if (ci >= s.constraints.items.len) return false;
    const pr = sketch_annotate.EqualSets.pair(s.constraints.items[ci], s) orelse return false;
    return std.meta.eql(pr[0], m) or std.meta.eql(pr[1], m);
}

/// Every sigil shown, drawn: over the sketch and its dimensions.
pub fn draw(area: dvui.Rect.Physical, it: sketch_session.SkPlace, an: ?skl.solver.Analysis) void {
    const s = it.sketch;
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    var sets: sketch_annotate.EqualSets = .{};
    sets.build(ar, s);
    const target: ?skl.ConstraintId = if (doc.sk_lock == null and !canvas_tracks.actionRunning()) if (sketch_pick.skTarget()) |t| switch (t.pick) {
        .constraint => |ci| ci,
        else => null,
    } else null else null;
    for (collect(ar, s, it.hidden, &sets)) |g| {
        const c = s.constraints.items[g.c];
        var colour = app.colors.guide;
        if (an) |x| {
            for (x.redundant) |k| if (standsFor(s, g, k)) {
                colour = app.colors.overflow.opacity(0.6);
            };
            for (x.conflicting) |k| if (standsFor(s, g, k)) {
                colour = app.colors.overflow;
            };
        }
        const hover = if (target) |ci| standsFor(s, g, ci) else false;
        // Implied (not solved: it follows from the rest) or a reference
        // value, fainter.
        if (!c.driving and !hover) colour = colour.opacity(0.55);
        if (hover) colour = app.colors.select.opacity(0.7);
        for (doc.sk_sel.items) |p| if (p == .constraint and standsFor(s, g, p.constraint)) {
            colour = app.colors.select;
        };
        const m = sketch_session.skPx(area, it, g.at);
        if (g.joined) dvui.Path.stroke(.{ .points = &.{ sketch_session.skPx(area, it, g.contact), m } }, .{ .thickness = 0.75 * px, .color = .{ .color = colour.opacity(0.5) } });
        const drawn = strokes(g.kind);
        if (drawn.len == 0) {
            var tb: [64]u8 = undefined;
            canvas_dims.strokeText(sketch_annotate.skDimLabel(&tb, c), .{ .at = .{ .x = m.x, .y = m.y }, .size = canvas_dims.dim_cap * px, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, colour);
            continue;
        }
        for (drawn) |line| {
            var pts: [24]dvui.Point.Physical = undefined;
            for (line, pts[0..line.len]) |p, *o| o.* = .{ .x = m.x + p[0] * size / 2 * px, .y = m.y - p[1] * size / 2 * px };
            dvui.Path.stroke(.{ .points = pts[0..line.len] }, .{ .thickness = if (hover) 2.25 * px else 1.5 * px, .color = .{ .color = colour } });
        }
    }
}

test "a sigil for every binding, inside its box; an order for every kind" {
    for (std.enums.values(Kind)) |k| {
        const shown = strokes(k).len > 0;
        try std.testing.expectEqual(order(k) <= 12, shown);
        for (strokes(k)) |line| {
            try std.testing.expect(line.len >= 2 and line.len <= 24);
            for (line) |p| try std.testing.expect(@abs(p[0]) <= 1.05 and @abs(p[1]) <= 1.05);
        }
    }
}
