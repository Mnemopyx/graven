//! What is in a box chosen: every point inside it, and every curve that is
//! inside whole. The press is one corner, the release the other.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const marks = tools.marks;

pub const tool: tools.Tool = .{
    .name = "box",
    .next = tools.asks(&.{
        .{ .kind = .free, .ask = "" },
        .{ .kind = .free, .ask = "Let go at the box's other corner. " },
    }),
    .stand = tools.standHere,
    .make = make,
    .after = .leave,
    .held = true,
    .only_chooses = true,
    .example = &.{
        .{ .at = .{ .x = -5, .y = 5 } },
        .{ .at = .{ .x = 45, .y = 35 } },
    },
};

const Box = struct {
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,

    fn holds(b: Box, p: tools.Point) bool {
        return p.x >= b.x0 and p.x <= b.x1 and p.y >= b.y0 and p.y <= b.y1;
    }
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const s = m.sketch;
    const p = c[0].at;
    const q = c[1].at;
    const b: Box = .{ .x0 = @min(p.x, q.x), .y0 = @min(p.y, q.y), .x1 = @max(p.x, q.x), .y1 = @max(p.y, q.y) };
    var in: std.ArrayList(tools.On) = .empty;
    const buf = try m.a.create([marks.most_points]skl.PointRef);
    for (s.geometry.items, 0..) |g, i| {
        if (s.stop) |x| if (x.asked(x.ctx)) return error.Canceled;
        if (g.removed or g.reference) continue;
        const id: skl.GeomId = @intCast(i);
        const pts = marks.pointsOf(s, g, buf, id, m.a);
        var whole = pts.len > 0 and g.kind != .ray;
        for (pts) |r| {
            const at = s.point(r) catch continue;
            if (b.holds(at)) try in.append(m.a, .{ .point = r }) else whole = false;
        }
        if (g.kind == .circle) {
            const o = marks.val(s, g.kind.circle.c);
            const r = s.vars.items[g.kind.circle.r];
            whole = b.holds(.{ .x = o.x - r, .y = o.y - r }) and b.holds(.{ .x = o.x + r, .y = o.y + r });
        }
        if (whole and g.kind != .point) {
            try in.append(m.a, .{ .curve = id });
            try m.lit.append(m.a, id);
        }
    }
    m.chooses = in.items;
}
