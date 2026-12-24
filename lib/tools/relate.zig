//! How what is being drawn nearly lies to what is there: level, parallel,
//! square, tangent, of one size. Worked out for the pointer (`hints`), on
//! the event thread, over the few curves that matter: those where the line
//! starts, and the one the pointer touched last. Accepted, `place` puts the
//! answer where the relation has it.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Point = tools.Point;

/// Which way a line drawn to an answer lies.
pub const Lie = union(enum) {
    across,
    upright,
    parallel: skl.GeomId,
    square: skl.GeomId,
    /// Touching a circle or an arc.
    tangent: skl.GeomId,

    pub fn to(l: Lie) ?skl.GeomId {
        return switch (l) {
            .across, .upright => null,
            .parallel, .square, .tangent => |g| g,
        };
    }
};

/// What an answer is near enough to, each to be offered.
pub const Hints = struct {
    level: ?Lie = null,
    /// Parallel or square.
    turned: ?Lie = null,
    tangent: ?Lie = null,
    /// As long as this line; as round as this circle or arc.
    like: ?skl.GeomId = null,

    pub fn lies(h: *const Hints) [3]?Lie {
        return .{ h.level, h.turned, h.tangent };
    }
};

pub const Near = struct {
    /// How far off counts, as a slope (and of a length).
    slope: f64,
    level: bool = true,
    others: bool = true,
    /// The curve the pointer touched last, or is on.
    touched: ?skl.GeomId = null,
};

/// What a line (or a radius) from answer `from` to `at` nearly is, of what
/// a question offering `o` takes.
pub fn hints(s: *const skl.Sketch, o: tools.Offers, from: tools.Answer, at: Point, n: Near) Hints {
    var h: Hints = .{};
    const d = less(at, from.at);
    const l = length(d);
    if (!(l > 1e-9)) return h;
    if (o.lie != .nothing and n.level) {
        if (@abs(d.y) <= n.slope * @abs(d.x)) h.level = .across else if (@abs(d.x) <= n.slope * @abs(d.y)) h.level = .upright;
    }
    if (!n.others) return h;
    var refs: Refs = .{};
    refs.start(s, from);
    if (n.touched) |g| refs.add(g);
    for (refs.at[0..refs.n]) |g| {
        if (o.lie != .nothing and h.turned == null) if (along(s, g)) |u| {
            const c = @abs(d.x * u.y - d.y * u.x);
            const k = @abs(d.x * u.x + d.y * u.y);
            if (c <= n.slope * k) {
                if (!over(s, g, from, d)) h.turned = .{ .parallel = g };
            } else if (k <= n.slope * c) h.turned = .{ .square = g };
        };
        if (o.lie == .any and h.tangent == null) if (heading(s, .{ .tangent = g }, from, at)) |u| {
            if (@abs(d.x * u.x + d.y * u.y) > 0 and @abs(d.x * u.y - d.y * u.x) <= n.slope * (d.x * u.x + d.y * u.y)) h.tangent = .{ .tangent = g };
        };
        if (h.like == null) if (size(s, o.like, g)) |r| {
            if (@abs(l - r) <= n.slope * r) h.like = g;
        };
    }
    return h;
}

/// `at`, moved to where the line from `from` lies as `lie` says and is
/// `long` (else as far as `at` is along it). A tangent coming within
/// `reach` of where it touches ends there.
pub fn place(s: *const skl.Sketch, lie: ?Lie, from: tools.Answer, at: Point, long: ?f64, reach: f64) Point {
    const d = less(at, from.at);
    const u = if (lie) |x| heading(s, x, from, at) orelse return at else blk: {
        const l = length(d);
        break :blk if (l > 1e-9) Point{ .x = d.x / l, .y = d.y / l } else return at;
    };
    var k = d.x * u.x + d.y * u.y;
    if (long) |l| k = std.math.copysign(l, k) else if (lie) |x| if (x == .tangent) if (touches(s, x.tangent, from, at)) |t| {
        if (tools.dist(t, .{ .x = from.at.x + u.x * k, .y = from.at.y + u.y * k }) <= reach) return t;
    };
    return .{ .x = from.at.x + u.x * k, .y = from.at.y + u.y * k };
}

/// How long line `g` is, or how round circle or arc `g`, as `what` asks.
pub fn size(s: *const skl.Sketch, what: @FieldType(tools.Offers, "like"), g: skl.GeomId) ?f64 {
    switch (what) {
        .nothing => return null,
        .length => {
            const e = ends(s, g) orelse return null;
            const l = tools.dist(e[0], e[1]);
            return if (l > 1e-9) l else null;
        },
        .radius => return if (round(s, g)) |c| c.r else null,
    }
}

/// The direction (unit) of a line from `from` lying as `lie` says, the way
/// `at` is; null: it can't.
pub fn heading(s: *const skl.Sketch, lie: Lie, from: tools.Answer, at: Point) ?Point {
    const u: Point = switch (lie) {
        .across => .{ .x = 1, .y = 0 },
        .upright => .{ .x = 0, .y = 1 },
        .parallel => |g| along(s, g) orelse return null,
        .square => |g| blk: {
            const u = along(s, g) orelse return null;
            break :blk .{ .x = -u.y, .y = u.x };
        },
        .tangent => |g| blk: {
            const c = round(s, g) orelse return null;
            const v = less(from.at, c.c);
            const l = length(v);
            // From a place on it, square to the radius there.
            if (@abs(l - c.r) <= 1e-6 * @max(1, c.r)) break :blk .{ .x = -v.y / l, .y = v.x / l };
            const t = touches(s, g, from, at) orelse return null;
            const d = less(t, from.at);
            const k = length(d);
            break :blk .{ .x = d.x / k, .y = d.y / k };
        },
    };
    const d = less(at, from.at);
    return if (d.x * u.x + d.y * u.y < 0) .{ .x = -u.x, .y = -u.y } else u;
}

/// Where a line from `from`, off circle or arc `g`, touches it: of the two
/// places, the one more the way `at` is.
fn touches(s: *const skl.Sketch, g: skl.GeomId, from: tools.Answer, at: Point) ?Point {
    const c = round(s, g) orelse return null;
    const v = less(from.at, c.c);
    const l = length(v);
    if (!(l > c.r * (1 + 1e-6)) or !(l > 1e-9)) return null;
    const cos = c.r / l;
    const sin = @sqrt(1 - cos * cos);
    const d = less(at, from.at);
    var best: ?Point = null;
    var most: f64 = -std.math.inf(f64);
    for ([_]f64{ 1, -1 }) |way| {
        const w: Point = .{ .x = (v.x * cos - way * v.y * sin) / l, .y = (way * v.x * sin + v.y * cos) / l };
        const p: Point = .{ .x = c.c.x + w.x * c.r, .y = c.c.y + w.y * c.r };
        if (c.arc) |a| if (tools.positive(std.math.atan2(w.y, w.x) - a[0]) > a[1] + 1e-9) continue;
        const e = less(p, from.at);
        const k = (e.x * d.x + e.y * d.y) / length(e);
        if (k > most) {
            most = k;
            best = p;
        }
    }
    return best;
}

/// Whether a line leaving `from` by `d` would run back over line `g`.
fn over(s: *const skl.Sketch, g: skl.GeomId, from: tools.Answer, d: Point) bool {
    const e = ends(s, g) orelse return false;
    for (e, 0..) |p, i| if (tools.dist(p, from.at) < 1e-6) {
        const o = less(e[1 - i], from.at);
        return o.x * d.x + o.y * d.y > 0;
    };
    return from.on == .curve and from.on.curve == g;
}

/// Whether answer `a` is on curve `g`, by itself or by a point joined to a
/// point of it.
pub fn isOn(s: *const skl.Sketch, a: tools.Answer, g: skl.GeomId) bool {
    return switch (a.on) {
        .curve => |x| x == g,
        .point => |p| Joined.of(s, p).has(g),
        else => false,
    };
}

/// The curves a line may be drawn by.
const Refs = struct {
    at: [8]skl.GeomId = undefined,
    n: usize = 0,

    fn add(r: *Refs, g: skl.GeomId) void {
        if (r.n < r.at.len and std.mem.indexOfScalar(skl.GeomId, r.at[0..r.n], g) == null) {
            r.at[r.n] = g;
            r.n += 1;
        }
    }

    fn start(r: *Refs, s: *const skl.Sketch, from: tools.Answer) void {
        switch (from.on) {
            .curve => |g| r.add(g),
            .point => |p| for (Joined.of(s, p).points()) |x| r.add(x.geom),
            .crossing => |x| {
                r.add(x.a);
                r.add(x.b);
            },
            .nothing, .constraint => {},
        }
    }
};

fn there(s: *const skl.Sketch, g: skl.GeomId) bool {
    // (The origin's axes are what level is of.)
    return g >= 3 and g < s.geometry.items.len and !s.geometry.items[g].removed;
}

fn ends(s: *const skl.Sketch, g: skl.GeomId) ?[2]Point {
    if (!there(s, g) or s.geometry.items[g].kind != .segment) return null;
    return .{ s.point(.{ .geom = g, .role = .start }) catch return null, s.point(.{ .geom = g, .role = .end }) catch return null };
}

fn along(s: *const skl.Sketch, g: skl.GeomId) ?Point {
    const e = ends(s, g) orelse return null;
    const d = less(e[1], e[0]);
    const l = length(d);
    return if (l > 1e-9) .{ .x = d.x / l, .y = d.y / l } else null;
}

/// A circle or an arc: an arc's start, and how far round it goes, too.
fn round(s: *const skl.Sketch, g: skl.GeomId) ?struct { c: Point, r: f64, arc: ?[2]f64 } {
    if (!there(s, g)) return null;
    const x = s.geometry.items[g];
    // One stretched by its object is no circle.
    if (s.groups.transformed and !std.meta.eql(s.groups.matrix(x.group), .identity)) return null;
    switch (x.kind) {
        .circle => |c| return .{ .c = s.val(c.c), .r = s.vars.items[c.r], .arc = null },
        .arc => |c| {
            const o = s.val(c.c);
            const from = tools.angle(o, s.val(c.a));
            return .{ .c = o, .r = tools.dist(o, s.val(c.a)), .arc = .{ from, tools.positive(tools.angle(o, s.val(c.b)) - from) } };
        },
        else => return null,
    }
}

fn less(p: Point, q: Point) Point {
    return .{ .x = p.x - q.x, .y = p.y - q.y };
}

fn length(p: Point) f64 {
    return std.math.hypot(p.x, p.y);
}

/// A point and those joined to it (the first so many).
pub const Joined = struct {
    at: [32]skl.PointRef = undefined,
    n: usize = 1,

    pub fn of(s: *const skl.Sketch, p: skl.PointRef) Joined {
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

    pub fn points(j: *const Joined) []const skl.PointRef {
        return j.at[0..j.n];
    }

    /// Whether one of them is of geometry `g`.
    pub fn has(j: *const Joined, g: skl.GeomId) bool {
        for (j.points()) |x| if (x.geom == g) return true;
        return false;
    }
};
