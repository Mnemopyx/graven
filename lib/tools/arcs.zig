//! Arcs: about a centre, from one place round to another; or between two
//! places, through a third.

const std = @import("std");
const tools = @import("root.zig");
const Maker = tools.Maker;
const Answers = tools.Answers;

pub const centre: tools.Tool = .{
    .name = "arc_centre",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click the arc's center. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where the arc starts. ", .size = .last, .radius = true, .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where the arc ends, counter-clockwise. " },
    }),
    .stand = standCentre,
    .make = makeCentre,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 50, .y = 10 } }, .{ .at = .{ .x = 40, .y = 21 } } },
};

/// Its end not given yet: nearly the whole way round.
fn standCentre(c: *Answers, n: usize) void {
    if (n == 1) c[2] = .{ .at = tools.turned(c[0].at, c[1].at, -1e-3) };
}

fn makeCentre(m: *Maker, c: Answers) Maker.Error!void {
    if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("An arc needs a radius. ");
    const g = try m.draw(.{ .arc = .{ .c = c[0].at, .a = c[1].at, .b = c[2].at, .construction = m.construction, .object = true } });
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    try m.join(.{ .geom = g, .role = .start }, c[1]);
}

/// A three-point arc it stays (Mnemopyx, 2026-12-02): the third place is a
/// handle of it, like its ends.
pub const three_points: tools.Tool = .{
    .name = "arc_3pt",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click where the arc starts. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where the arc ends. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click a place it passes through. ", .offers = .{ .on = .held } },
    }),
    .stand = tools.standHere,
    .make = makeThree,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 10 } }, .{ .at = .{ .x = 50, .y = 14 } } },
};

fn makeThree(m: *Maker, c: Answers) Maker.Error!void {
    const o = tools.circleThrough(c[0].at, c[2].at, c[1].at) orelse return m.refuse("The three points are in line: no arc passes through them. ");
    // Arcs run counter-clockwise: from whichever end that way passes it.
    const from = tools.angle(o, c[0].at);
    const forward = tools.positive(tools.angle(o, c[2].at) - from) < tools.positive(tools.angle(o, c[1].at) - from);
    const a, const b = if (forward) .{ c[0], c[1] } else .{ c[1], c[0] };
    const g = try m.draw(.{ .arc = .{ .c = o, .a = a.at, .b = b.at, .by = .three_points, .through = c[2].at, .construction = m.construction, .object = true } });
    try m.join(.{ .geom = g, .role = .start }, a);
    try m.join(.{ .geom = g, .role = .end }, b);
    try m.join(.{ .geom = g, .role = .through }, c[2]);
}
