//! A regular polygon: its centre, then a corner.

const tools = @import("root.zig");

pub const tool: tools.Tool = .{
    .name = "polygon",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click the polygon's centre. " }, .{ .kind = .place, .ask = "Click one of its corners. " } }),
    .stand = tools.standHere,
    .make = make,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 60, .y = 10 } }, .{ .at = .{ .x = 70, .y = 13 } } },
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("A polygon needs a size. ");
    _ = try m.draw(.{ .polygon = .{ .c = c[0].at, .corner = c[1].at, .sides = m.options.sides, .construction = m.construction } });
}
