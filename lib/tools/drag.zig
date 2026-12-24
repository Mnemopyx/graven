//! What is there moved, as far as its constraints let it: a point; a
//! straight line; a Bézier curve pulled by the point of it that was
//! pressed; an offset's parallel, which sets its distance; or, pressed on
//! one of several curves chosen, all of them; and a constraint's mark (a
//! dimension's value, a sigil), which only its place is changed by. The
//! press says what, the release where to. A point let go on another, or on
//! a curve, can be held there.

const std = @import("std");
const layout = @import("graven_layout");
const tools = @import("root.zig");
const geom = layout.geom;
const skl = tools.skl;

pub const tool: tools.Tool = .{
    .name = "drag",
    .next = next,
    .stand = tools.standHere,
    .make = make,
    .after = .leave,
    .held = true,
    .holds = holds,
    .example = &.{
        .{ .at = .{ .x = 0, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .start } } },
        .{ .at = .{ .x = 3, .y = 14 } },
    },
};

fn next(given: []const tools.Answer, _: *const tools.Options) ?tools.Question {
    return switch (given.len) {
        0 => .{ .kind = .grip, .ask = "" },
        // (A mark is not geometry: it lands on nothing.)
        1 => .{
            .kind = if (given[0].on == .constraint) .free else .place,
            .ask = "Let go where it goes. ",
            .offers = if (given[0].on == .point) .{ .on = .held } else .{},
        },
        else => null,
    };
}

/// Whether a press on `on` can move something.
pub fn grips(s: *const skl.Sketch, chosen: []const skl.GeomId, on: tools.On) bool {
    switch (on) {
        .point => return true,
        .curve => |g| {
            if (g >= s.geometry.items.len) return false;
            if (together(chosen, g)) return true;
            const x = s.geometry.items[g];
            return x.kind == .bezier or (x.kind == .segment and !x.reference);
        },
        .constraint => |c| return c < s.constraints.items.len and tools.marks.placeable(s, s.constraints.items[c]),
        else => return false,
    }
}

/// Whether curve `g` moves with others chosen.
fn together(chosen: []const skl.GeomId, g: skl.GeomId) bool {
    return chosen.len >= 2 and std.mem.indexOfScalar(skl.GeomId, chosen, g) != null;
}

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const s = m.sketch;
    const to = c[1].at;
    const held = c[1].kept.on and holds(s, c[0..1], c[1]);
    const by: tools.Point = .{ .x = to.x - c[0].at.x, .y = to.y - c[0].at.y };
    _ = try m.do(switch (c[0].on) {
        .point => |p| point(s, p, to),
        .curve => |g| if (try parallel(m, g, to)) |e|
            e
        else if (together(m.chosen, g))
            .{ .drag_geoms = .{ .gs = m.chosen, .by = by } }
        else switch (s.geometry.items[g].kind) {
            .bezier => |bz| blk: {
                const q = s.bezierPoints(bz);
                const t = geom.cubicNearest(q, c[0].at);
                const at = geom.cubicAt(q, t);
                break :blk .{ .bezier_pull = .{ .g = g, .t = t, .to = .{ .x = at.x + by.x, .y = at.y + by.y } } };
            },
            else => .{ .drag_segment = .{ .g = g, .by = across(s, g, by) } },
        },
        .constraint => |i| .{ .place = .{
            .c = i,
            .place = tools.marks.draggedTo(s, s.constraints.items[i], to, m.options.stand_off, m.options.reach) orelse return m.refuse("That is not placed by dragging it. "),
        } },
        else => return m.refuse("There is nothing there to move. "),
    });
    if (held) try m.join(c[0].on.point, c[1]);
}

/// Whether the point held can be joined to, or held on, what `a` is on: not
/// what it is part of or joined to already (that would shut a line up on
/// itself), nor the rest of its object; and not a point that sets a
/// parameter (it goes nowhere of its own).
fn holds(s: *const skl.Sketch, given: []const tools.Answer, a: tools.Answer) bool {
    const p = if (given[0].on == .point) given[0].on.point else return false;
    const o = skl.composite.objectOf(s, p.geom);
    if (o) |x| if (skl.library.dragParam(s, x, p, a.at) != null) return false;
    // Shut up on its own other end.
    for ([_]@FieldType(skl.PointRef, "role"){ .start, .end }) |r| if (r != p.role) {
        if (s.point(.{ .geom = p.geom, .role = r }) catch null) |q| if (tools.dist(q, a.at) < 1e-6) return false;
    };
    const mine: Joined = .of(s, p);
    switch (a.on) {
        .nothing, .constraint => return false,
        .point => |r| {
            if (o != null and skl.composite.objectOf(s, r.geom) == o) return false;
            const its: Joined = .of(s, r);
            for (its.points()) |x| if (mine.has(x.geom)) return false;
            return true;
        },
        .curve => |g| return free(s, &mine, o, g),
        .crossing => |x| return free(s, &mine, o, x.a) and free(s, &mine, o, x.b),
    }
}

/// Whether curve `g` has nothing of `mine` on it.
fn free(s: *const skl.Sketch, mine: *const Joined, o: ?skl.GroupId, g: skl.GeomId) bool {
    if (mine.has(g) or (o != null and skl.composite.objectOf(s, g) == o)) return false;
    for (s.constraints.items) |c| if (c.kind == .point_on and c.kind.point_on.on == g) {
        for (mine.points()) |x| if (std.meta.eql(x, c.kind.point_on.p)) return false;
    };
    return true;
}

/// A point and those joined to it (the first so many).
const Joined = struct {
    at: [32]skl.PointRef = undefined,
    n: usize = 1,

    fn of(s: *const skl.Sketch, p: skl.PointRef) Joined {
        var j: Joined = .{};
        j.at[0] = p;
        var i: usize = 0;
        while (i < j.n) : (i += 1) for (s.constraints.items) |c| if (c.kind == .coincident) {
            const x, const y = c.kind.coincident;
            if (std.meta.eql(x, j.at[i])) j.add(y) else if (std.meta.eql(y, j.at[i])) j.add(x);
        };
        return j;
    }

    fn add(j: *Joined, p: skl.PointRef) void {
        for (j.points()) |x| if (std.meta.eql(x, p)) return;
        if (j.n == j.at.len) return;
        j.at[j.n] = p;
        j.n += 1;
    }

    fn points(j: *const Joined) []const skl.PointRef {
        return j.at[0..j.n];
    }

    /// Whether one of them is of geometry `g`.
    fn has(j: *const Joined, g: skl.GeomId) bool {
        for (j.points()) |x| if (x.geom == g) return true;
        return false;
    }
};

/// A point goes there; one that shows its object's parameter (a
/// round-rect's corner centre: its radius) sets that.
fn point(s: *const skl.Sketch, p: skl.PointRef, to: tools.Point) tools.SketchEdit {
    if (skl.composite.objectOf(s, p.geom)) |o| if (skl.library.dragParam(s, o, p, to)) |d|
        return .{ .param_apply = .{ .object = o, .param = d.param, .value = d.value } };
    return .{ .drag = .{ .p = p, .to = to } };
}

/// An offset's parallel (alone, or its offset whole): its distance, so
/// that it goes through `to`.
fn parallel(m: *tools.Maker, g: skl.GeomId, to: tools.Point) error{OutOfMemory}!?tools.SketchEdit {
    const s = m.sketch;
    const o = s.geometry.items[g].group;
    const y = skl.offset.ofGroup(s, o) orelse return null;
    if (together(m.chosen, g)) for (m.chosen) |x| if (s.geometry.items[x].group != o) return null;
    const path = skl.offset.pathOf(y.*, m.a) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
    const ring: f64 = @floatFromInt(skl.offset.ringOf(y.*, g));
    return .{ .object_prop = .{ .object = o, .name = "to", .value = skl.offset.reach(s, path, to) / ring } };
}

/// How far line `g` goes when moved by `by`: a side of an object only
/// across itself (sides dragged out or in, the object's shape kept), a free
/// one anywhere.
fn across(s: *const skl.Sketch, g: skl.GeomId, by: tools.Point) tools.Point {
    if (skl.composite.objectOf(s, g) == null) return by;
    const a = s.point(.{ .geom = g, .role = .start }) catch return by;
    const b = s.point(.{ .geom = g, .role = .end }) catch return by;
    const l = tools.dist(a, b);
    if (!(l > 0)) return by;
    const n: tools.Point = .{ .x = -(b.y - a.y) / l, .y = (b.x - a.x) / l };
    const k = by.x * n.x + by.y * n.y;
    return .{ .x = n.x * k, .y = n.y * k };
}
