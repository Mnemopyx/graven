//! A tab dragged by its label: along its window's tabs, to another
//! window's, or to one half of a window, split for it.

const views = @import("root.zig");

pub const tool: views.Tool = .{
    .name = "move_tab",
    .next = views.asks(&.{
        .{ .kind = .tab, .ask = "" },
        .{ .kind = .goes, .ask = "Let go where the tab goes. " },
    }),
    .make = make,
    .after = .leave,
    .held = true,
    .example = &.{
        .{ .at = .{ .x = 20, .y = 10 }, .view = 0 },
        .{ .at = .{ .x = 300, .y = 200 }, .to = .{ .side = .{ .of = 1, .dir = .across, .first = false } } },
    },
};

fn make(m: *views.Maker, c: views.Answers) views.Maker.Error!void {
    try m.do(.{ .place = .{ .view = c[0].view.?, .to = c[1].to.? } });
}
