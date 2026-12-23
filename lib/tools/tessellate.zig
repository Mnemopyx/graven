//! The area round a place filled with tiles; or that area joined to a
//! tessellation there is (`Options.joins`), or taken out of it.

const tools = @import("root.zig");

pub const tool: tools.Tool = .{
    .name = "tessellate",
    .next = tools.asks(&.{.{ .kind = .place, .ask = "Click inside a closed path to fill it. " }}),
    .stand = tools.standHere,
    .make = make,
    .after = .stay,
    .example = &.{.{ .at = .{ .x = 85, .y = 10 } }},
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const o = &m.options;
    if (o.joins) |g| {
        _ = try m.doOr(.{ .tessellate_area = .{ .g = g, .at = c[0].at, .level = o.area } }, "That area cannot be joined to the tessellation. ");
        m.note = "Tessellation changed: the area joined to it, or taken out of it. ";
        return;
    }
    m.choose = try m.doOr(.{ .tessellate = .{ .at = c[0].at, .sides = o.tile, .whole = o.whole, .level = o.area } }, "No closed path round that place to fill. ");
    m.note = "Tessellation made: Ctrl+click adds more areas to it; drag its center to move the pattern; its spacing, turn and margin are in Properties. ";
}
