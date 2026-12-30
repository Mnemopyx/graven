//! A regular polygon: its centre, then a corner.

const tools = @import("root.zig");

pub const tool: tools.Tool = .{
    .name = "polygon",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click the polygon's center. ", .offers = .{ .on = .held } }, .{ .kind = .place, .ask = "Click one of its corners. ", .size = .last, .radius = true } }),
    .stand = tools.standHere,
    .make = make,
    .centred = centred,
    .count = tools.counts("Sides", .{.sides}, 3, 360),
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 60, .y = 10 } }, .{ .at = .{ .x = 70, .y = 13 } } },
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("A polygon needs a size. ");
    const g = try m.draw(.{ .polygon = .{ .c = c[0].at, .corner = c[1].at, .sides = m.options.sides, .construction = m.construction } });
    const o = tools.skl.composite.objectOf(m.sketch, g) orelse return;
    const parts = (m.sketch.groups.get(o) catch return).geometry.items;
    try m.join(.{ .geom = parts[0], .role = .centre }, c[0]);
}

/// About a guide's centre: its sides shared out evenly among the sections,
/// a corner or a side's middle on the mirror line.
fn centred(f: *const tools.skl.guide.Frame, c: *tools.Answers, o: *const tools.Options) ?[]const u8 {
    if (o.sides % f.turns() != 0) return "A polygon about this guide's center needs a multiple of its sections for sides. Begin it off the center to have it copied. ";
    c[1].at = tools.guides.toMirror(f, c[1].at, @floatFromInt(2 * o.sides));
    return null;
}
