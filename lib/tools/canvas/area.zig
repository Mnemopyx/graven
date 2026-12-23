//! What lies whole in a box chosen: as a tool, or by a drag over nothing
//! with Ctrl.

const canvas = @import("root.zig");

const next = canvas.asks(&.{
    .{ .kind = .free, .ask = "Drag out the area, or click two opposite corners. " },
    .{ .kind = .free, .ask = "Its opposite corner. " },
});
const example = [_]canvas.Answer{ .{ .at = .{ .x = -5, .y = -5 } }, .{ .at = .{ .x = 100, .y = 100 } } };

pub const tool: canvas.Tool = .{
    .name = "select_area",
    .next = next,
    .make = make,
    .after = .leave,
    .drags = true,
    .only_chooses = true,
    .example = &example,
};

pub const box: canvas.Tool = .{
    .name = "box",
    .next = next,
    .make = make,
    .after = .leave,
    .held = true,
    .only_chooses = true,
    .example = &example,
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    m.choose = .{ .area = canvas.between(c[0].at, c[1].at) };
}
