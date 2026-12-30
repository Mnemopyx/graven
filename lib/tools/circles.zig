//! Circles: about a centre; on a diameter; through three places; or
//! touching a curve.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Point = tools.Point;
const Maker = tools.Maker;
const Answers = tools.Answers;

/// `through`: by places on it, not about its centre.
fn draw(m: *Maker, c: Point, r: f64, through: bool) Maker.Error!skl.GeomId {
    if (!(r > 1e-9)) return m.refuse("A circle needs a radius. ");
    return m.draw(.{ .circle = .{ .c = c, .r = r, .construction = m.construction, .object = true, .through = through } });
}

pub const centre: tools.Tool = .{
    .name = "circle",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click the circle's center. ", .offers = .{ .on = .held } }, .{ .kind = .place, .ask = "Click a place it passes through. ", .size = .last, .radius = true, .offers = .{ .on = .passes, .like = .radius } } }),
    .stand = tools.standHere,
    .make = makeCentre,
    .after = .stay,
    // Round about its centre, whatever the symmetry.
    .centred = struct {
        fn f(_: *const skl.guide.Frame, _: *Answers, _: *const tools.Options) ?[]const u8 {
            return null;
        }
    }.f,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 47, .y = 12 } } },
};

fn makeCentre(m: *Maker, c: Answers) Maker.Error!void {
    const g = try draw(m, c[0].at, tools.dist(c[0].at, c[1].at), false);
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    try m.through(g, c[1]);
    try m.like(g, c[1]);
}

pub const two_points: tools.Tool = .{
    .name = "circle_2pt",
    .next = tools.asks(&.{ .{ .kind = .place, .ask = "Click one end of a diameter. ", .offers = .{ .on = .passes } }, .{ .kind = .place, .ask = "Click its other end. ", .size = .last, .offers = .{ .on = .passes } } }),
    .stand = tools.standHere,
    .make = makeTwo,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 14 } } },
};

fn makeTwo(m: *Maker, c: Answers) Maker.Error!void {
    const g = try draw(m, tools.middle(c[0].at, c[1].at), tools.dist(c[0].at, c[1].at) / 2, true);
    try m.through(g, c[0]);
    try m.through(g, c[1]);
}

pub const three_points: tools.Tool = .{
    .name = "circle_3pt",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click a place the circle passes through. ", .offers = .{ .on = .passes } },
        .{ .kind = .place, .ask = "Click a second place it passes through. ", .offers = .{ .on = .passes } },
        .{ .kind = .place, .ask = "Click a third place it passes through. ", .offers = .{ .on = .passes } },
    }),
    .stand = tools.standHere,
    .make = makeThree,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 10 } }, .{ .at = .{ .x = 50, .y = 22 } } },
};

fn makeThree(m: *Maker, c: Answers) Maker.Error!void {
    const o = tools.circleThrough(c[0].at, c[1].at, c[2].at) orelse return m.refuse("The three points are in line: no circle passes through them. ");
    const g = try draw(m, o, tools.dist(o, c[0].at), true);
    for (c[0..3]) |x| try m.through(g, x);
}

const on_a_curve = "Start a tangent circle on a line, an arc or a circle. ";

/// Touching a curve where the first answer is, through the second; kept
/// tangent.
pub const tangent: tools.Tool = .{
    .name = "circle_tangent",
    .next = tools.asks(&.{ .{ .kind = .touch, .ask = on_a_curve }, .{ .kind = .place, .ask = "Click a place the circle passes through. ", .offers = .{ .on = .passes } } }),
    .check = checkTangent,
    .stand = tools.standHere,
    .make = makeTangent,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 30, .y = 10 }, .on = .{ .curve = 3 } }, .{ .at = .{ .x = 33, .y = 20 } } },
};

fn checkTangent(s: *const skl.Sketch, given: []tools.Answer) ?[]const u8 {
    if (given.len == 1 and touching(s, given[0]) == null) return on_a_curve;
    return null;
}

fn makeTangent(m: *Maker, c: Answers) Maker.Error!void {
    const at = touching(m.sketch, c[0]) orelse return m.refuse(on_a_curve);
    const o = skl.library.tangentCircle(at.p, at.n, c[1].at) orelse return m.refuse("That point is on the tangent line: no circle touches there and passes through it. ");
    const g = try draw(m, o.c, o.r, true);
    _ = try m.do(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = at.curve, .b = g } } } });
    try m.through(g, c[1]);
}

/// Where a circle would touch the curve that answer `a` is on: the place
/// on it nearest, and its normal there (unit, either way).
fn touching(s: *const skl.Sketch, a: tools.Answer) ?struct { curve: skl.GeomId, p: Point, n: Point } {
    const g = tools.curveOf(a) orelse return null;
    if (g >= s.geometry.items.len) return null;
    const p = a.at;
    const vars = s.vars.items;
    const o: Point, const d: Point = switch (s.geometry.items[g].kind) {
        .segment => |x| blk: {
            const q = s.val(x.a);
            const r = s.val(x.b);
            break :blk .{ q, unit(r.x - q.x, r.y - q.y) orelse return null };
        },
        .ray => |x| .{ s.val(x.o), .{ .x = @cos(vars[x.angle]), .y = @sin(vars[x.angle]) } },
        .line => |x| blk: {
            const n: Point = .{ .x = @cos(vars[x.theta]), .y = @sin(vars[x.theta]) };
            break :blk .{ .{ .x = vars[x.rho] * n.x, .y = vars[x.rho] * n.y }, .{ .x = -n.y, .y = n.x } };
        },
        .circle, .arc => {
            const c: Point, const r: f64 = switch (s.geometry.items[g].kind) {
                .circle => |x| .{ s.val(x.c), vars[x.r] },
                .arc => |x| .{ s.val(x.c), tools.dist(s.val(x.c), s.val(x.a)) },
                else => unreachable,
            };
            const n = unit(p.x - c.x, p.y - c.y) orelse return null;
            return .{ .curve = g, .p = .{ .x = c.x + n.x * r, .y = c.y + n.y * r }, .n = n };
        },
        else => return null,
    };
    const k = (p.x - o.x) * d.x + (p.y - o.y) * d.y;
    return .{ .curve = g, .p = .{ .x = o.x + k * d.x, .y = o.y + k * d.y }, .n = .{ .x = -d.y, .y = d.x } };
}

fn unit(x: f64, y: f64) ?Point {
    const l = std.math.hypot(x, y);
    return if (l > 1e-12) .{ .x = x / l, .y = y / l } else null;
}
