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
pub fn after(m: *tools.Maker, c: Copies) tools.Maker.Error!void {
    if (!c.any() or m.drawn.items.len == 0) return;
    const gs = try drawnBy(m);
    // A point has no parallel.
    if (gs.len == 0 or (c.symmetry == null and m.sketch.geometry.items[gs[0]].kind == .point)) return;
    _ = try m.do(c.of(gs));
    if (c.distance != 0 and tight(m.sketch, m.a, gs)) m.note = too_tight;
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
    for (s.symmetries.items) |y| if (!y.removed) for (y.members.items) |m| if (meets(s, m, mine)) return true;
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
