//! A point; a line between two places, alone or one after another; and
//! lines and rays without end, which only guide.

const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;
const Answers = tools.Answers;

const from_to = tools.asks(&.{
    .{ .kind = .place, .ask = "Click where the line starts. ", .offers = .{ .on = .held } },
    .{ .kind = .place, .ask = "Click where the line ends. ", .size = .last, .offers = .{ .on = .held, .lie = .any, .like = .length } },
});
const then: tools.Question = .{ .kind = .place, .ask = "Click another place it runs through. ", .size = .last, .offers = .{ .on = .passes } };
const along = tools.asks(&.{ .{ .kind = .place, .ask = "Click a place it runs through. ", .offers = .{ .on = .passes } }, then });
const out_from = tools.asks(&.{ .{ .kind = .place, .ask = "Click where the ray starts. ", .offers = .{ .on = .held } }, then });
const example = &.{ tools.Answer{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, tools.Answer{ .at = .{ .x = 60, .y = 10 }, .lie = .across } };

pub const point: tools.Tool = .{
    .name = "point",
    .next = tools.asks(&.{.{ .kind = .place, .ask = "Click where the point goes. ", .offers = .{ .on = .held } }}),
    .stand = tools.standHere,
    .make = makePoint,
    .after = .stay,
    .example = &.{.{ .at = .{ .x = 30, .y = 10 }, .on = .{ .curve = 3 } }},
};

fn makePoint(m: *Maker, c: Answers) Maker.Error!void {
    const g = try m.draw(.{ .point = .{ .at = c[0].at, .construction = m.construction } });
    try m.join(.{ .geom = g, .role = .point }, c[0]);
}

pub const segment: tools.Tool = .{ .name = "segment", .next = from_to, .stand = tools.standHere, .make = makeSegment, .after = .stay, .example = example };

fn makeSegment(m: *Maker, c: Answers) Maker.Error!void {
    _ = try drawSegment(m, c);
}

fn drawSegment(m: *Maker, c: Answers) Maker.Error!skl.GeomId {
    try apart(m, c);
    const g = try m.draw(.{ .segment = .{ .a = c[0].at, .b = c[1].at, .construction = m.construction } });
    try m.join(.{ .geom = g, .role = .start }, c[0]);
    try m.join(.{ .geom = g, .role = .end }, c[1]);
    try m.lie(g, c[0], c[1]);
    try m.like(g, c[1]);
    return g;
}

/// Goes on from its last place, joined to it.
pub const polyline: tools.Tool = .{ .name = "polyline", .next = from_to, .stand = tools.standHere, .make = makePolyline, .after = .stay, .example = example };

fn makePolyline(m: *Maker, c: Answers) Maker.Error!void {
    const g = try drawSegment(m, c);
    const end: skl.PointRef = .{ .geom = g, .role = .end };
    m.next = .{ .at = m.sketch.point(end) catch c[1].at, .on = .{ .point = end }, .kept = .{ .on = true } };
}

pub const line: tools.Tool = .{ .name = "line", .next = along, .stand = tools.standHere, .make = makeLine, .after = .stay, .example = example };

fn makeLine(m: *Maker, c: Answers) Maker.Error!void {
    try apart(m, c);
    const g = try m.draw(.{ .line = .{ .through = c[0].at, .angle = tools.angle(c[0].at, c[1].at) } });
    try m.through(g, c[0]);
    try m.through(g, c[1]);
}

pub const ray: tools.Tool = .{ .name = "ray", .next = out_from, .stand = tools.standHere, .make = makeRay, .after = .stay, .example = example };

fn makeRay(m: *Maker, c: Answers) Maker.Error!void {
    try apart(m, c);
    const g = try m.draw(.{ .ray = .{ .o = c[0].at, .angle = tools.angle(c[0].at, c[1].at) } });
    try m.join(.{ .geom = g, .role = .origin }, c[0]);
    try m.through(g, c[1]);
}

fn apart(m: *Maker, c: Answers) error{Refused}!void {
    if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("A line needs two places apart. ");
}
