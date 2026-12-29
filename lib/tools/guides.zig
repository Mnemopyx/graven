//! Drawing in a guide (`skl.guide`; Mnemopyx, 2026-12-29). A modifier, as
//! `copies.zig` is, which no tool knows of but by what it says of itself
//! (`Tool.centred`): what a tool draws, begun inside a guide, is copied into
//! its other sections, wherever it reaches; a shape begun on the guide's
//! centre is held to the symmetry and has no copies.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Frame = skl.guide.Frame;

/// The guide that takes what a run draws.
pub const Use = struct {
    id: skl.GroupId,
    /// Its line, whose start is its centre.
    line: skl.GeomId,
    frame: Frame,
    /// The shape is about its centre.
    centred: bool = false,
};

/// By where the run begins: what goes on from something drawn in a guide is
/// that guide's too, inside it or not.
pub fn of(s: *const skl.Sketch, t: *const tools.Tool, first: tools.Answer) ?Use {
    const y = (if (first.on == .point) skl.guide.ofDrawing(s, first.on.point.geom) else null) orelse skl.guide.at(s, first.at) orelse return null;
    const f = skl.guide.frame(s, y) orelse return null;
    if (!f.on) return null;
    return .{ .id = y.group, .line = y.guide.?, .frame = f, .centred = t.centred != null and tools.dist(first.at, f.c) < 1e-6 };
}

/// Whether a square about the centre is its own image; a rectangle.
pub fn squares(f: *const Frame) bool {
    const n = f.turns();
    return (n == 1 or n == 2 or n == 4) and (!f.mirrored or level(f, 4));
}

pub fn oblongs(f: *const Frame) bool {
    return f.turns() <= 2 and (!f.mirrored or level(f, 2));
}

/// Whether the mirror line lies along a `per`th part of a half turn from
/// level.
fn level(f: *const Frame, per: f64) bool {
    const x = (f.dir + f.angle) / (std.math.pi / per);
    return @abs(x - @round(x)) < 1e-7;
}

pub const no_square = "A rectangle about this guide's center can't repeat that way: it needs 1, 2 or 4 sections, its mirror line level, upright or at 45°. Begin it off the center to have it copied. ";

/// The answers of a rectangle about the centre: its corner brought onto the
/// diagonal when only a square will do.
pub fn square(f: *const Frame, c: *tools.Answers, _: *const tools.Options) ?[]const u8 {
    if (oblongs(f)) return null;
    if (!squares(f)) return no_square;
    const dx = c[1].at.x - c[0].at.x;
    const dy = c[1].at.y - c[0].at.y;
    const d = @max(@abs(dx), @abs(dy));
    c[1].at = .{ .x = c[0].at.x + std.math.copysign(d, dx), .y = c[0].at.y + std.math.copysign(d, dy) };
    return null;
}

/// `at`, about `f`'s centre, brought to the nearest of `per` directions a
/// turn from the mirror line, when there is one.
pub fn toMirror(f: *const Frame, at: tools.Point, per: f64) tools.Point {
    if (!f.mirrored) return at;
    const step = 2 * std.math.pi / per;
    const m = f.dir + f.angle;
    return f.at(tools.dist(f.c, at), m + @round((tools.angle(f.c, at) - m) / step) * step);
}
