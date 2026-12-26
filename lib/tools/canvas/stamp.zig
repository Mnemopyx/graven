//! Panel editing: a stamp's tile put at a point of a panel's grid, or
//! across the points a drag spans; a click on one that is there chooses
//! it.

const layout = @import("graven_layout");
const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "stamp",
    .next = canvas.asks(&.{
        .{ .kind = .node, .ask = "Click a point of the grid, or drag across several. " },
        .{ .kind = .node, .ask = "Let go on a point of the grid. " },
    }),
    .make = make,
    .after = .stay,
    .drags = true,
    .click = .both,
    .example = &.{
        .{ .at = .{ .x = 0, .y = 0 }, .on = .{ .node = .{ .col = 0, .row = 0 } } },
        .{ .at = .{ .x = 10, .y = 0 }, .on = .{ .node = .{ .col = 1, .row = 0 } } },
    },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const s = m.options.stamp orelse return m.refuse("Choose a grid and a stamp to place. ");
    const a = c[0].on.node;
    const b = c[1].on.node;
    const grids = m.doc.gridsIn(s.parent);
    if (s.grid >= grids.len or s.stamp >= grids[s.grid].stamps.items.len) return m.refuse("Choose a grid and a stamp to place. ");
    const g = grids[s.grid];
    if (a.col == b.col and a.row == b.row) if (m.doc.instanceAt(s.parent, s.grid, g.stamps.items[s.stamp].id, a.col, a.row)) |i| {
        m.choose = .{ .tile = layout.model.refId(g.instances.items[i].tile) };
        return;
    };
    const col = @min(a.col, b.col);
    const row = @min(a.row, b.row);
    m.choose = .{ .tile = try m.doOr(.placeInstance, .{ s.parent, s.grid, s.stamp, col, row, @max(a.col, b.col) - col + 1, @max(a.row, b.row) - row + 1 }, "It could not be placed there. ") };
}
