//! A constraint between two features. Measuring, it is made, and moves
//! nothing; else its value is asked for, as it is now.

const layout = @import("graven_layout");
const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "constrain",
    .next = canvas.asks(&.{
        .{ .kind = .feature, .ask = "Click an edge, a middle or an origin. " },
        .{ .kind = .feature, .ask = "Click what it keeps to. " },
    }),
    .check = check,
    .make = make,
    .after = .leave,
    .example = &.{
        .{ .at = .{ .x = 0, .y = 0 }, .on = .{ .feature = .{ .object = .by(@fromBackingInt(1)), .feature = .left } } },
        .{ .at = .{ .x = 0, .y = 0 }, .on = .{ .feature = .{ .object = .by(@fromBackingInt(2)), .feature = .left } } },
    },
};

fn check(_: *const canvas.Model, given: []canvas.Answer) ?[]const u8 {
    const a = given[0].on.feature;
    if (given.len == 1) return if (a.object == .none) "Start with an object's edge, not the canvas's. " else null;
    if (a.feature.vertical() == given[1].on.feature.feature.vertical()) return null;
    return if (a.feature.vertical()) "Pick a horizontal feature: a line, an edge, a top or bottom. " else "Pick a vertical feature: a line, an edge, a left or right. ";
}

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const a = c[0].on.feature;
    const b = c[1].on.feature;
    const measured = layout.constrain.measure(m.doc, .{ .a = a, .b = b });
    if (!m.options.measure) {
        // (Its value is a person's to give: `ask`.)
        m.ask = .{ .a = a, .b = b, .value = measured orelse 0 };
        return;
    }
    const v = measured orelse return m.refuse("Those two cannot be measured. ");
    _ = try m.doOr(.addConstraint, .{.{ .a = a, .b = b, .value = @abs(v), .side = if (v < 0) -1 else 1, .driving = false }}, "That dimension could not be added. ");
    m.note = "Reference dimension: it follows what it measures. ";
}
