//! The chosen object turned, skewed or scaled about its pivot, its geometry
//! kept as made. Begun by a press while Transform is on; one let go where
//! it was is a click, which chooses the pivot. The canvas's Transform does
//! the same arithmetic (`canvas/transform.zig`).

const tools = @import("root.zig");
const skl = tools.skl;
const canvas = tools.canvas;

pub const tool: tools.Tool = .{
    .name = "transform",
    .next = tools.asks(&.{
        .{ .kind = .free, .ask = "" },
        .{ .kind = .free, .ask = "Let go when it is right. " },
    }),
    .make = make,
    .after = .leave,
    .held = true,
    .example = &.{ .{ .at = .{ .x = 220, .y = 200 } }, .{ .at = .{ .x = 200, .y = 221 } } },
    .example_chosen = &.{8},
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const none = "Transform: choose an object first (a click on it). ";
    const s = m.sketch;
    const o = m.options.object orelse (if (m.chosen.len > 0) skl.composite.objectOf(s, m.chosen[0]) else null) orelse return m.refuse(none);
    const g = s.groups.get(o) catch return m.refuse(none);
    const p = skl.library.pivotOf(s, m.a, o) catch return m.refuse(none);
    const h: canvas.transform.Held = .{ .xf = g.xf, .pivot = s.groups.matrix(o).apply(p), .axes = canvas.transform.axesOf(g.xf.rotate) };
    const xf = canvas.transform.dragged(m.options.turns, h, c[0].at, c[1].at, m.options.steps) orelse return m.refuse("It cannot be transformed that way from there. ");
    _ = try m.do(.{ .object_transform = .{ .object = o, .xf = xf } });
}
