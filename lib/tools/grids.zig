//! Arrays and dials: round a centre, from a first side turned to a last;
//! or between two corners. Their counts are as last set, changed after in
//! Properties.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;
const Answers = tools.Answers;

const full = 2 * std.math.pi;

const example = [_]tools.Answer{
    .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } },
    .{ .at = .{ .x = 50, .y = 10 } },
    .{ .at = .{ .x = 40, .y = 30 } },
};

pub const polar: tools.Tool = .{
    .name = "polar_grid",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click the grid's center. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click its first side: its angle, and one radius. ", .size = .last, .radius = true, .offers = .{ .on = .held } },
        .{ .kind = .turn, .ask = "Go round to its last side, and click the other radius. ", .offers = .{ .on = .held } },
    }),
    .stand = standRound,
    .make = makePolar,
    .count = tools.counts("Sectors", .{.sectors}, 1, 360),
    .after = .stay,
    .example = &example,
};

pub const dial: tools.Tool = .{
    .name = "dial",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click the dial's center. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where it starts, on its rim. ", .size = .last, .radius = true, .offers = .{ .on = .held } },
        .{ .kind = .turn, .ask = "Go round, either way, to where it ends, and click. " },
    }),
    .stand = standRound,
    .make = makeDial,
    .count = tools.counts("Large divisions", .{.large}, 1, 360),
    .after = .stay,
    .example = &example,
};

pub const rect: tools.Tool = .{
    .name = "rect_array",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click one corner of the array. " }, .{ .kind = .place, .ask = "Click the opposite corner. ", .size = .box } }),
    .stand = tools.standHere,
    .make = makeRect,
    .count = tools.counts("Columns", .{.cols}, 1, 360),
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 50, .y = 0 } }, .{ .at = .{ .x = 80, .y = 20 } } },
};

/// Not turned yet: all the way round, in to the centre.
fn standRound(c: *Answers, n: usize) void {
    if (n == 1) c[2] = .{ .at = c[0].at, .turn = .{ .from = tools.angle(c[0].at, c[1].at), .by = full } };
}

/// From where to where the third answer went round; all the way when it is
/// nearly that. Null: it did not.
fn sweep(c: Answers) ?[2]f64 {
    const t = c[2].turn orelse return null;
    if (@abs(t.by) < 1e-6) return null;
    const by = if (@abs(t.by) > full - std.math.degreesToRadians(4)) std.math.copysign(@as(f64, full), t.by) else t.by;
    return .{ t.from, t.from + by };
}

/// How far `p` is from the centre: nothing, when it is all but on it.
fn radius(m: *const Maker, c: Answers, p: tools.Point) f64 {
    const r = tools.dist(c[0].at, p);
    return if (r <= m.options.zero) 0 else r;
}

fn makePolar(m: *Maker, c: Answers) Maker.Error!void {
    const r: [2]f64 = .{ radius(m, c, c[1].at), radius(m, c, c[2].at) };
    const t = sweep(c);
    if (t == null or @abs(r[0] - r[1]) < 1e-9) return m.refuse("A polar grid needs a radius and an angle between its two sides. ");
    const g = try m.do(.{ .polar_grid = .{ .c = c[0].at, .r = r, .t = t.?, .cols = m.options.sectors, .rings = m.options.rings } });
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    try m.join(.{ .geom = g, .role = .node }, c[1]);
    try m.join(.{ .geom = g, .role = .node, .i = skl.geometry.last, .j = skl.geometry.last }, c[2]);
}

fn makeDial(m: *Maker, c: Answers) Maker.Error!void {
    const r = radius(m, c, c[1].at);
    const t = sweep(c);
    if (t == null or r == 0) return m.refuse("A dial needs a radius and an angle between its ends. ");
    const g = try m.do(.{ .dial = .{ .c = c[0].at, .radii = dialRadii(r), .t = t.?, .large = m.options.large, .small = m.options.small } });
    m.choose = g;
    m.note = "Dial made: its counts, direction and labels are in Properties. ";
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    try m.join(.{ .geom = g, .role = .node }, c[1]);
}

/// A dial's radii from its rim's: its large ticks a tenth in, its small
/// ones half that, its labels a quarter in.
pub fn dialRadii(r: f64) [4]f64 {
    return .{ r, 0.9 * r, 0.95 * r, 0.75 * r };
}

fn makeRect(m: *Maker, c: Answers) Maker.Error!void {
    const a = c[0].at;
    const b = c[1].at;
    if (!(@abs(a.x - b.x) > 1e-9 and @abs(a.y - b.y) > 1e-9)) return m.refuse("An array needs a width and a height. ");
    _ = try m.do(.{ .array = .{ .polar = false, .at = a, .to = b, .cols = m.options.cols, .rows = m.options.rows } });
}
