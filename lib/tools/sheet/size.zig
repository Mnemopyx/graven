//! A column's width by its right edge, a row's height by its lower one.

const std = @import("std");
const sheet = @import("root.zig");

/// The least either may be, points.
const least = 6;

pub const tool: sheet.Tool = .{
    .name = "size",
    .next = sheet.asks(&.{
        .{ .kind = .grip, .ask = "" },
        .{ .kind = .goes, .ask = "Let go where the edge goes. " },
    }),
    .make = make,
    .after = .leave,
    .held = true,
    .example = &.{
        .{ .at = .{ .x = 64, .y = 5 }, .on = .{ .edge = .{ .axis = .column, .index = 1, .pt = 64 } } },
        .{ .at = .{ .x = 100, .y = 5 } },
    },
};

fn make(m: *sheet.Maker, c: sheet.Answers) sheet.Maker.Error!void {
    const e = switch (c[0].on) {
        .edge => |e| e,
        else => return m.refuse("There is no edge there. "),
    };
    const by = switch (e.axis) {
        .column => c[1].at.x - c[0].at.x,
        .row => c[1].at.y - c[0].at.y,
    };
    const pt = @round(@max(least, e.pt + by) * 10) / 10;
    m.size = .{ .axis = e.axis, .index = e.index, .pt = pt };
    const i: u32 = @intCast(e.index);
    const v = try std.fmt.allocPrint(m.a, "{d}", .{pt});
    switch (e.axis) {
        .column => try m.edits.setStyle(.{ .col = i, .cols = 1 }, "width", v),
        .row => try m.edits.setStyle(.{ .row = i, .rows = 1 }, "height", v),
    }
}
