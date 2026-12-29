//! A guide for symmetric drawing (Mnemopyx, 2026-12-29): its centre, then
//! the middle of its first section's side, which says how far out it
//! reaches and which way it is turned. What is drawn in it is `guides.zig`'s.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;

pub const tool: tools.Tool = .{
    .name = "guide",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click the center of the symmetry. ", .offers = .{ .on = .held } },
        .{ .kind = .side, .size = .made, .ask = "Click how far out it reaches: the middle of its first section's side (Alt: any angle). Tab types it. ", .turns = true },
    }),
    .stand = tools.standHere,
    .make = make,
    .count = tools.counts("Sections", .{ .guide, .sections }, 1, skl.guide.max_sections),
    .after = .leave,
    .example = &.{ .{ .at = .{ .x = 60, .y = 10 } }, .{ .at = .{ .x = 75, .y = 10 } } },
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    if (m.n < 2) return m.refuse("Click the center of the symmetry. ");
    const r = if (c[1].typed) |t| @abs(t) else tools.dist(c[0].at, c[1].at);
    if (!(r > m.options.zero) or !(r > 1e-9)) return m.refuse("It needs a size: move out from its center. ");
    const step = std.math.degreesToRadians(15.0);
    const raw = tools.angle(c[0].at, c[1].at);
    const way = if (c[1].typed_way) |d| std.math.degreesToRadians(d) else if (c[1].free or c[1].on == .point or c[1].on == .crossing) raw else @round(raw / step) * step;
    const to: tools.Point = .{ .x = c[0].at.x + r * @cos(way), .y = c[0].at.y + r * @sin(way) };
    m.size = r;
    m.way = std.math.radiansToDegrees(way);
    const o = &m.options.guide;
    const g = try m.do(.{ .guide = .{ .c = c[0].at, .to = to, .spec = o.* } });
    try m.join(.{ .geom = g, .role = .start }, c[0]);
    m.choose = g;
    m.note = "Guide made: what you start inside it is repeated round its center. Its sections and mirror are in Properties. ";
}
