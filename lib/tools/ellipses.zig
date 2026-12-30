//! Ellipses: by their centre or by an axis, then a place they pass
//! through; and the arcs of one, counter-clockwise.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Point = tools.Point;
const Maker = tools.Maker;
const Answers = tools.Answers;

const passes = "Click a place the ellipse passes through. ";

pub const centre: tools.Tool = .{
    .name = "ellipse_centre",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click the ellipse's center. ", .offers = .{ .on = .held } }, .{ .kind = .place, .ask = "Click the end of its first axis. ", .size = .last, .offers = .{ .on = .held } }, .{ .kind = .place, .ask = passes, .offers = .{ .on = .passes } } }),
    .stand = standCentre,
    .make = makeCentre,
    .after = .stay,
    .centred = struct {
        fn f(g: *const skl.guide.Frame, c: *Answers, _: *const tools.Options) ?[]const u8 {
            if (g.turns() > 2) return "An ellipse about this guide's center needs 1 or 2 sections. Begin it off the center to have it copied. ";
            c[1].at = tools.guides.toMirror(g, c[1].at, 4);
            return null;
        }
    }.f,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 14 } }, .{ .at = .{ .x = 42, .y = 20 } } },
};

/// Half as wide as long until its width is given.
fn standCentre(c: *Answers, n: usize) void {
    if (n == 1) c[2] = .{ .at = half(c[0].at, c[1].at) };
}

fn half(o: Point, end: Point) Point {
    return .{ .x = o.x - (end.y - o.y) / 2, .y = o.y + (end.x - o.x) / 2 };
}

fn makeCentre(m: *Maker, c: Answers) Maker.Error!void {
    const g = try draw(m, c[0].at, c[1].at, c[2].at, false);
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    try m.join(.{ .geom = g, .role = .major }, c[1]);
    try m.through(g, c[2]);
}

pub const axis: tools.Tool = .{
    .name = "ellipse_axis",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click one end of the ellipse's first axis. ", .offers = .{ .on = .passes } }, .{ .kind = .place, .ask = "Click its other end. ", .size = .last, .offers = .{ .on = .held } }, .{ .kind = .place, .ask = passes, .offers = .{ .on = .passes } } }),
    .stand = standAxis,
    .make = makeAxis,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 80, .y = 14 } }, .{ .at = .{ .x = 60, .y = 24 } } },
};

fn standAxis(c: *Answers, n: usize) void {
    if (n == 1) c[2] = .{ .at = half(tools.middle(c[0].at, c[1].at), c[1].at) };
}

fn makeAxis(m: *Maker, c: Answers) Maker.Error!void {
    const g = try draw(m, tools.middle(c[0].at, c[1].at), c[1].at, c[2].at, true);
    try m.through(g, c[0]);
    try m.join(.{ .geom = g, .role = .major }, c[1]);
    try m.through(g, c[2]);
}

pub const arc: tools.Tool = .{
    .name = "ellipse_arc",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click the ellipse's center. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click the end of its first axis. ", .size = .last, .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where the arc starts. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click where the arc ends, counter-clockwise. ", .offers = .{ .on = .held } },
    }),
    .stand = standArc,
    .make = makeArc,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 14 } }, .{ .at = .{ .x = 42, .y = 20 } }, .{ .at = .{ .x = 25, .y = 5 } } },
};

fn standArc(c: *Answers, n: usize) void {
    standCentre(c, n);
    if (n <= 2) c[3] = .{ .at = tools.turned(c[0].at, c[2].at, -1e-3) };
}

fn makeArc(m: *Maker, c: Answers) Maker.Error!void {
    const o = c[0].at;
    const b = minor(o, c[1].at, c[2].at) orelse return m.refuse("The start is on its axis: no ellipse passes through it there. ");
    const u: Point = .{ .x = c[1].at.x - o.x, .y = c[1].at.y - o.y };
    const k = b / std.math.hypot(u.x, u.y);
    const v: Point = .{ .x = -u.y * k, .y = u.x * k };
    const g = try m.draw(.{ .ellipse = .{ .c = o, .major = c[1].at, .b = b, .ends = .{ skl.ellipseParam(o, u, v, c[2].at), skl.ellipseParam(o, u, v, c[3].at) }, .construction = m.construction } });
    for ([_]@FieldType(skl.PointRef, "role"){ .centre, .major, .start, .end }, c) |r, x| try m.join(.{ .geom = g, .role = r }, x);
}

fn draw(m: *Maker, o: Point, major: Point, p: Point, through: bool) Maker.Error!skl.GeomId {
    const b = minor(o, major, p) orelse return m.refuse("The point is on its axis: no ellipse passes through it there. ");
    return m.draw(.{ .ellipse = .{ .c = o, .major = major, .b = b, .construction = m.construction, .through = through } });
}

/// The second half-axis of the ellipse about `c` whose first runs to
/// `major` and which passes through `p` (or, `p` as far along as `major`,
/// how far `p` is off the axis); null when `p` is on the axis.
fn minor(c: Point, major: Point, p: Point) ?f64 {
    const a = tools.dist(c, major);
    if (!(a > 1e-9)) return null;
    const ux = (major.x - c.x) / a;
    const uy = (major.y - c.y) / a;
    const x = (p.x - c.x) * ux + (p.y - c.y) * uy;
    const y = @abs((p.y - c.y) * ux - (p.x - c.x) * uy);
    if (!(y > 1e-9)) return null;
    const k = 1 - (x / a) * (x / a);
    return if (k > 1e-6) y / @sqrt(k) else y;
}
