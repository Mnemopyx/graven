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
    const gs = m.drawn.items;
    _ = try m.do(c.of(gs));
    if (c.distance != 0 and tight(m.sketch, m.a, gs)) m.note = too_tight;
}
