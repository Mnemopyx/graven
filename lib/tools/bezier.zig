//! A cubic Bézier curve (Mnemopyx, 2026-12-03, for the order): where it
//! starts, where it ends, then the start's handle (it leaves toward it) and
//! the end's (it arrives from it).

const tools = @import("root.zig");

pub const tool: tools.Tool = .{
    .name = "bezier",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click where the curve starts. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where the curve ends. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where it heads from its start. " },
        .{ .kind = .place, .ask = "Click where it arrives from at its end. " },
    }),
    .stand = stand,
    .make = make,
    .after = .stay,
    .example = &.{
        .{ .at = .{ .x = 0, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .start } } },
        .{ .at = .{ .x = -30, .y = 40 } },
        .{ .at = .{ .x = -10, .y = 12 } },
        .{ .at = .{ .x = -30, .y = 20 } },
    },
};

/// Handles not given yet lie on their ends.
fn stand(c: *tools.Answers, n: usize) void {
    if (n == 0) c[1] = c[0];
    if (n <= 1) c[2] = c[0];
    if (n <= 2) c[3] = c[1];
}

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("A curve needs its ends apart. ");
    const g = try m.draw(.{ .bezier = .{ .p = .{ c[0].at, c[2].at, c[3].at, c[1].at }, .construction = m.construction } });
    try m.join(.{ .geom = g, .role = .start }, c[0]);
    try m.join(.{ .geom = g, .role = .end }, c[1]);
}
