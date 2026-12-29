//! Fillet and chamfer: a corner, by the point two edges share or by one
//! edge and then the other (each keeping the side its answer is on), then
//! its size, from how far off the answer is.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Point = tools.Point;
const Maker = tools.Maker;
const Answer = tools.Answer;
const Kind = skl.fillet.Kind;

const what = "Click a corner where two edges meet, or an edge and then the other. ";

pub const fillet: tools.Tool = tool(.fillet);
pub const chamfer: tools.Tool = tool(.chamfer);

fn tool(comptime kind: Kind) tools.Tool {
    return .{
        .name = @tagName(kind),
        .next = next,
        .check = check,
        .stand = tools.standHere,
        .make = struct {
            fn f(m: *Maker, c: tools.Answers) Maker.Error!void {
                return make(m, c, kind);
            }
        }.f,
        .after = .stay,
        .example = &.{
            .{ .at = .{ .x = 30, .y = 10 }, .on = .{ .curve = 3 } },
            .{ .at = .{ .x = 20, .y = 25 }, .on = .{ .curve = 4 } },
            .{ .at = .{ .x = 23, .y = 13 } },
        },
    };
}

fn next(given: []const Answer, _: *const tools.Options) ?tools.Question {
    const size: tools.Question = .{ .kind = .place, .ask = "Click how far from the corner it runs. ", .size = .made };
    const by_edges = given.len > 0 and given[0].on == .curve;
    return switch (given.len) {
        0 => .{ .kind = .touch, .ask = what },
        1 => if (by_edges) .{ .kind = .touch, .ask = "Click the other edge. " } else size,
        2 => if (by_edges) size else null,
        else => null,
    };
}

fn check(s: *const skl.Sketch, given: []Answer) ?[]const u8 {
    if (given.len == 1) switch (given[0].on) {
        // The end of one edge alone: that edge.
        .point => |r| _ = skl.fillet.cornerAt(s, r) catch {
            if (s.geometry.items[r.geom].kind != .segment) return what;
            given[0].on = .{ .curve = r.geom };
        },
        .curve => |g| if (s.geometry.items[g].kind != .segment) return refusal(error.NotStraight),
        else => return what,
    } else if (given.len == 2 and given[0].on == .curve) {
        _ = byEdges(s, given[0], given[1]) catch |err| return refusal(err);
    }
    return null;
}

fn byEdges(s: *const skl.Sketch, a: Answer, b: Answer) skl.fillet.Error!skl.fillet.Corner {
    return skl.fillet.corner(s, .{ .g = a.on.curve, .keep = a.at }, .{ .g = tools.curveOf(b) orelse return error.NotACorner, .keep = b.at });
}

fn refusal(err: skl.fillet.Error) []const u8 {
    return switch (err) {
        error.Parallel => "Those edges are parallel: they meet at no corner. ",
        error.NotStraight => "Fillet and Chamfer work on straight edges. ",
        error.TooLarge => "Too large for that corner: an edge would be trimmed away. ",
        else => what,
    };
}

fn make(m: *Maker, c: tools.Answers, kind: Kind) Maker.Error!void {
    const by_edges = c[0].on == .curve;
    const k = (if (by_edges) byEdges(m.sketch, c[0], c[1]) else skl.fillet.cornerAt(m.sketch, c[0].on.point)) catch |err| return m.refuse(refusal(err));
    const a = c[if (by_edges) 2 else 1];
    const size = if (a.typed) |t| @abs(t) else k.sizeThrough(kind, a.at);
    if (!(size > 0)) return m.refuse("Move away from the corner to give it a size. ");
    m.size = size;
    m.joining = true;
    const here: Edges = .{ .a = k.a.g, .keep_a = far(k.k, k.a), .b = k.b.g, .keep_b = far(k.k, k.b) };
    const others = try alike(m, here);
    const g = try m.draw(here.edit(kind, size, m.construction));
    // (Kept of one size with it.)
    for (others) |o| {
        const h = try m.draw(o.edit(kind, size, m.construction));
        _ = try m.do(.{ .constrain = .{ .kind = .{ .equal = .{ .a = g, .b = h } } } });
    }
    m.choose = g;
    m.note = if (m.final and try conflicts(m)) switch (kind) {
        .fillet => "Fillet made, but it conflicts with constraints at the corner: marked in the list; Ctrl+Z takes it back. ",
        .chamfer => "Chamfer made, but it conflicts with constraints at the corner: marked in the list; Ctrl+Z takes it back. ",
    } else switch (kind) {
        .fillet => "Fillet made, the corner kept as a construction point with its constraints; its radius is in Properties. ",
        .chamfer => "Chamfer made, the corner kept as a construction point with its constraints; its distance is in Properties. ",
    };
}

/// A corner's two edges, and the side of it each keeps.
const Edges = struct {
    a: skl.GeomId,
    keep_a: Point,
    b: skl.GeomId,
    keep_b: Point,

    fn edit(e: Edges, kind: Kind, size: f64, construction: bool) tools.SketchEdit {
        return .{ .fillet = .{ .kind = kind, .a = e.a, .keep_a = e.keep_a, .b = e.b, .keep_b = e.keep_b, .size = size, .construction = construction } };
    }
};

/// The corners that corner `e` is in the other sections of a guide, both of
/// its edges being of a shape about the guide's centre: that shape stays
/// symmetric.
fn alike(m: *Maker, e: Edges) Maker.Error![]const Edges {
    const s = m.sketch;
    var out: std.ArrayList(Edges) = .empty;
    const y = skl.guide.ofDrawing(s, e.a) orelse return &.{};
    const f = skl.guide.frame(s, y) orelse return &.{};
    for (0..f.turns()) |t| for ([_]bool{ false, true }) |flip| {
        if ((t == 0 and !flip) or (flip and !f.mirrored)) continue;
        const turn: u32 = @intCast(t);
        const a = skl.guide.twin(s, y, e.a, turn, flip) orelse continue;
        const b = skl.guide.twin(s, y, e.b, turn, flip) orelse continue;
        const mat = skl.symmetry.matrix(s, y.*, turn, flip);
        for (out.items) |o| {
            if ((o.a == a and o.b == b) or (o.a == b and o.b == a)) break;
        } else if (!((a == e.a and b == e.b) or (a == e.b and b == e.a)))
            try out.append(m.a, .{ .a = a, .keep_a = mat.apply(e.keep_a), .b = b, .keep_b = mat.apply(e.keep_b) });
    };
    return out.items;
}

fn far(k: Point, s: skl.fillet.Corner.Side) Point {
    return .{ .x = k.x + s.u.x * s.reach, .y = k.y + s.u.y * s.reach };
}

fn conflicts(m: *Maker) Maker.Error!bool {
    const an = m.sketch.analyse(m.a, m.a) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        else => return false,
    };
    return an.conflicting.len > 0;
}
