//! A shape drawn out as a box: a container on the canvas, or on the panel
//! chosen.

const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "add_art",
    .next = canvas.asks(&.{
        .{ .kind = .place, .ask = "Drag out the shape, or click two opposite corners. " },
        .{ .kind = .place, .ask = "Its opposite corner. " },
    }),
    .make = make,
    .after = .leave,
    .drags = true,
    .example = &.{ .{ .at = .{ .x = 20, .y = 120 } }, .{ .at = .{ .x = 60, .y = 150 } } },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const o = m.options;
    const b = canvas.between(c[0].at, c[1].at);
    if (!(b.width() >= 1 and b.height() >= 1)) return m.refuse("Too small for a shape: 1 mm at least, each way. ");
    const pi = try m.doOr(.addShape, .{ o.space, o.on, o.shape, b, o.sides }, "The shape was not made. ");
    if (o.layer != .none) _ = try m.do(.setPanelLayer, .{ pi, o.layer });
    m.choose = .{ .panel = pi };
}
