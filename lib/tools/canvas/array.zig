//! An array: cells over the box dragged out, or round a centre, out to the
//! distance dragged. Its points are its cells' middles.

const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "add_array",
    .next = next,
    .count = count,
    .make = make,
    .after = .leave,
    .drags = true,
    .example = &.{ .{ .at = .{ .x = 20, .y = 120 } }, .{ .at = .{ .x = 60, .y = 150 } } },
};

fn next(given: []const canvas.Answer, o: *const canvas.Options) ?canvas.Question {
    return switch (given.len) {
        0 => .{ .kind = .place, .ask = if (o.polar) "Drag from the array's center out to its edge, or click both. " else "Drag out the array's area, or click two opposite corners. " },
        1 => .{ .kind = .place, .ask = if (o.polar) "Its outer edge. " else "Its opposite corner. ", .size = if (o.polar) .far else .box },
        else => null,
    };
}

fn count(o: *canvas.Options, by: i32) ?canvas.Counted {
    return if (o.polar) canvas.counts("Cells round", .{.around}, 1, 360)(o, by) else canvas.counts("Columns", .{.cols}, 1, 360)(o, by);
}

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const o = m.options;
    const parent = o.parent(m.doc);
    const gi = if (o.polar) blk: {
        const r = canvas.dist(c[0].at, c[1].at);
        if (!(r > 0.5)) return m.refuse("The array was too small: drag from its center out to its edge. ");
        // Its first border: column 0 straight up, the sweep either side.
        const sweep = @min(360, @max(1, o.sweep));
        const first = 90 + if (sweep >= 360) 180.0 / @as(f64, @floatFromInt(o.around)) else sweep / 2;
        break :blk try m.doOr(.addArray, .{ parent, c[0].at, true, o.around, o.rings, .{ .x = r, .y = first }, sweep }, "The array was not added. ");
    } else blk: {
        const b = canvas.between(c[0].at, c[1].at);
        if (!(b.width() > 0.5 and b.height() > 0.5)) return m.refuse("The array was too small: drag out its area. ");
        break :blk try m.doOr(.addArray, .{ parent, .{ .x = b.x0, .y = b.y1 }, false, o.cols, o.rows, .{ .x = b.width(), .y = b.height() }, 0 }, "The array was not added. ");
    };
    m.choose = .{ .grid = .{ .parent = parent, .index = gi } };
}
