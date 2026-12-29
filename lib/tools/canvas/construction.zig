//! A construction line through two points.

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "construction",
    .next = canvas.asks(&.{
        .{ .kind = .place, .ask = "Drag from a point to another, or click both. " },
        .{ .kind = .place, .ask = "Its second point (Shift: 15° steps). ", .size = .way },
    }),
    .make = make,
    .after = .stay,
    .drags = true,
    .example = &.{ .{ .at = .{ .x = 20, .y = 20 } }, .{ .at = .{ .x = 50, .y = 50 } } },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const p = c[0].at;
    const q = c[1].at;
    if (p.x == q.x and p.y == q.y) return m.refuse("The second point is where the first is. ");
    var angle = layout.model.lineAngle(p, q);
    angle = if (m.options.steps) @round(angle / 15) * 15 else @round(angle * 1000) / 1000;
    const i = try m.do(.addGuide, .{ m.options.space, p, angle });
    m.choose = .{ .guide = .{ .space = m.options.space, .index = i } };
    m.note = "Construction line added. ";
}
