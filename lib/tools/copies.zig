//! Linked copies made as you draw (Mnemopyx, 2026-12-23): what a tool drew
//! given its parallels, then it and they reflected and turned. A modifier:
//! sub-actions after the tool's own, which no tool knows of.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;

pub const Copies = struct {
    /// To the left of what is drawn, mm; negative: to its right; 0: none.
    distance: f64 = 0,
    copies: u32 = 1,
    both: bool = false,
    symmetry: ?skl.symmetry.Spec = null,

    pub fn any(c: Copies) bool {
        return c.distance != 0 or c.symmetry != null;
    }

    /// The sub-action copying `gs`.
    pub fn of(c: Copies, gs: []const skl.GeomId) tools.SketchEdit {
        return .{ .as_drawn = .{ .gs = gs, .distance = c.distance, .copies = c.copies, .both = c.both, .symmetry = c.symmetry } };
    }
};

pub const too_tight = "Too tight: a parallel, in red, has no room at that turn. Move it, or make the distance less. ";

/// Whether a parallel of one of `gs` has no room at a turn.
pub fn tight(s: *const skl.Sketch, a: std.mem.Allocator, gs: []const skl.GeomId) bool {
    const bad = skl.offset.tight(s, a) catch return false;
    for (s.offsets.items) |y| if (!y.removed) for (y.members.items) |m| {
        if (bad[m.g] and std.mem.indexOfScalar(skl.GeomId, gs, m.of) != null) return true;
    };
    return false;
}

/// After a tool has made what it makes: the copies of what it drew.
pub fn after(m: *tools.Maker, as: Copies) tools.Maker.Error!void {
    if (m.drawn.items.len == 0) return;
    var c = as;
    // In a guide, its symmetry is the one.
    if (m.about != null) c.symmetry = null;
    if (!c.any() and m.about == null and !m.joining) return;
    if (m.joining) return joined(m, c);
    const gs = try drawnBy(m);
    if (gs.len == 0) return;
    const point = m.sketch.geometry.items[gs[0]].kind == .point;
    if (m.about) |u| {
        if (u.centred and !skl.guide.fits(m.sketch, skl.guide.ofLine(m.sketch, u.line).?, gs))
            return m.refuse("That doesn't repeat about this guide's center. Change the guide's sections or mirror, or begin it off the center to have it copied. ");
        const copied = for (gs) |g| {
            if (skl.symmetry.canCopy(m.sketch, g)) break true;
        } else false;
        if (!copied) {
            m.note = "Made once: arrays, dials and lines without end are not repeated in a guide. ";
            return;
        }
        var e = c.of(gs);
        if (point) e.as_drawn.distance = 0;
        e.as_drawn.guide = u.id;
        e.as_drawn.whole = u.centred;
        _ = try m.do(e);
    } else {
        // A point has no parallel.
        if (c.symmetry == null and point) return;
        _ = try m.do(c.of(gs));
    }
    if (c.distance != 0 and tight(m.sketch, m.a, gs)) m.note = too_tight;
}

/// A fillet, or the like, on what has copies: it has the same.
fn joined(m: *tools.Maker, c: Copies) tools.Maker.Error!void {
    const gs = try drawnBy(m);
    if (gs.len == 0) return;
    if (c.any()) _ = try m.do(c.of(gs));
    for (m.sketch.symmetries.items) |y| {
        if (y.removed or y.guide == null) continue;
        for ([_][]const skl.GeomId{ y.members.items, y.whole.items }, 0..) |list, whole| {
            var of: std.ArrayList(skl.GeomId) = .empty;
            for (gs) |g| {
                const mine = ends(m.sketch, g) orelse continue;
                for (list) |x| if (meets(m.sketch, x, mine)) {
                    try of.append(m.a, g);
                    break;
                };
            }
            if (of.items.len == 0) continue;
            _ = try m.do(.{ .as_drawn = .{ .gs = of.items, .guide = y.group, .whole = whole == 1 } });
            return;
        }
    }
}

/// What is copied of what the tool made: a point it drew, or else every
/// curve that is output (or, drawing construction, any).
fn drawnBy(m: *tools.Maker) error{OutOfMemory}![]const skl.GeomId {
    const s = m.sketch;
    if (s.geometry.items[m.drawn.items[0]].kind == .point) return m.drawn.items;
    var out: std.ArrayList(skl.GeomId) = .empty;
    for (s.geometry.items[m.first_new..], m.first_new..) |g, i| {
        if (g.removed or g.reference or g.kind == .point or g.isFill() or (g.construction and !m.construction)) continue;
        if (m.joining and !joinsCopied(s, @intCast(i))) continue;
        try out.append(m.a, @intCast(i));
    }
    return out.items;
}

/// Whether curve `g` ends where one with linked copies does.
fn joinsCopied(s: *const skl.Sketch, g: skl.GeomId) bool {
    const mine = ends(s, g) orelse return false;
    for (s.offsets.items) |y| if (!y.removed) for (y.members.items) |m| if (meets(s, m.of, mine)) return true;
    for (s.symmetries.items) |y| if (!y.removed) {
        for ([_][]const skl.GeomId{ y.members.items, y.whole.items }) |list| for (list) |m| if (meets(s, m, mine)) return true;
    };
    return false;
}

fn ends(s: *const skl.Sketch, g: skl.GeomId) ?[2]tools.Point {
    return .{
        s.point(.{ .geom = g, .role = .start }) catch return null,
        s.point(.{ .geom = g, .role = .end }) catch return null,
    };
}

fn meets(s: *const skl.Sketch, g: skl.GeomId, at: [2]tools.Point) bool {
    const e = ends(s, g) orelse return false;
    for (e) |p| for (at) |q| if (tools.dist(p, q) < 1e-6) return true;
    return false;
}
