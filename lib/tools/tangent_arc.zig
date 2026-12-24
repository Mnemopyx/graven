//! An arc that goes on from the end of a line or an arc the way it runs
//! there, to a second place; joined to it and kept tangent. The example to
//! copy for a new tool.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;

const from_an_end = "Start a tangent arc on the end of a line or an arc. ";

pub const tool: tools.Tool = .{
    .name = "arc_tangent",
    .next = tools.asks(&.{
        .{ .kind = .curve_end, .ask = from_an_end },
        .{ .kind = .place, .ask = "Click where the arc ends. ", .offers = .{ .on = .held } },
    }),
    .stand = tools.standHere,
    .make = make,
    .after = .stay,
    .example = &.{
        .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } },
        .{ .at = .{ .x = 55, .y = 28 } },
    },
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const end = c[0].on.point;
    const leaves = heading(m.sketch, end) orelse return m.refuse(from_an_end);
    const arc = skl.library.tangentArc(leaves.p, leaves.t, c[1].at) orelse
        return m.refuse("The end is in line with where the arc leaves: no arc turns there. ");
    const g = try m.draw(.{ .arc = .{ .c = arc.c, .a = arc.a, .b = arc.b, .by = .tangent, .construction = m.construction, .object = true } });
    const at: skl.PointRef = .{ .geom = g, .role = if (arc.from_p) .start else .end };
    try m.join(at, c[0]);
    // To a line, its radius square to it there; to an arc, tangent.
    _ = try m.do(.{ .constrain = .{ .kind = if (leaves.line)
        .{ .normal = .{ .from = .{ .geom = g, .role = .centre }, .to = at, .line = end.geom } }
    else
        .{ .tangent = .{ .a = end.geom, .b = g } } } });
    try m.join(.{ .geom = g, .role = if (arc.from_p) .end else .start }, c[1]);
}

/// Where end `r` of a line or an arc is, and the way the curve runs out of
/// it there (unit).
fn heading(s: *const skl.Sketch, r: skl.PointRef) ?struct { p: tools.Point, t: tools.Point, line: bool } {
    const p = s.point(r) catch return null;
    const out: f64 = if (r.role == .end) 1 else -1;
    const d: tools.Point, const line = switch (s.geometry.items[r.geom].kind) {
        .segment => |sg| blk: {
            const a = s.val(sg.a);
            const b = s.val(sg.b);
            break :blk .{ .{ .x = b.x - a.x, .y = b.y - a.y }, true };
        },
        // Arcs run counter-clockwise.
        .arc => |ar| blk: {
            const o = s.val(ar.c);
            break :blk .{ .{ .x = -(p.y - o.y), .y = p.x - o.x }, false };
        },
        else => return null,
    };
    const l = std.math.hypot(d.x, d.y);
    if (!(l > 1e-12)) return null;
    return .{ .p = p, .t = .{ .x = d.x / l * out, .y = d.y / l * out }, .line = line };
}
