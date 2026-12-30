//! Sizes typed while drawing, kept as dimensions of what was made
//! (Mnemopyx, 2026-12-30: Shift+Enter). Done here once, for every tool: what
//! an answer sized is found in what was drawn, by where its answers are.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;

const near = 1e-6;

/// Constraints for every size that `given` says to hold, after all the
/// rest is made. One with nothing to measure in the drawing is said, not
/// refused: the shape is made to its size either way.
pub fn keep(m: *Maker, t: *const tools.Tool, given: *const tools.Answers) Maker.Error!void {
    if (!m.final) return;
    const out = m.out;
    defer m.out = out;
    var missed = false;
    for (given[0..@min(m.n, given.len)], 0..) |a, i| {
        const size, const way = a.held;
        if (i == 0 or (size == null and way == null)) continue;
        const q = t.question(given[0..i], &m.options) orelse continue;
        switch (q.size) {
            .none => {},
            .box => {
                if (size) |v| missed = !try hold(m, across(m, false, v)) or missed;
                if (way) |v| missed = !try hold(m, across(m, true, v)) or missed;
            },
            .last, .far, .way => {
                if (size) |v| missed = !try hold(m, between(m, given[i - 1].at, a.at, v)) or missed;
                if (way) |v| missed = !try hold(m, lying(m, given[i - 1].at, a.at, v)) or missed;
            },
            .made => {
                if (size) |v| missed = !try hold(m, sized(m, @abs(v))) or missed;
                if (way != null) missed = true;
            },
        }
    }
    if (missed) m.note = "Made to the size typed, but this shape takes no dimension for it. ";
}

/// Makes `c`, only shown where the rest decides that size already (it could
/// only repeat it).
fn hold(m: *Maker, c: ?skl.Constraint) Maker.Error!bool {
    var k = c orelse return false;
    if (k.isDimension()) k.driving = !(decided(m, k) catch false);
    _ = m.do(.{ .constrain = k }) catch |err| return if (err == error.Refused) false else err;
    m.kept += 1;
    return true;
}

fn decided(m: *Maker, c: skl.Constraint) !bool {
    var s = try m.sketch.clone(m.a);
    const id = try s.addConstraint(m.a, c);
    try s.setDriving(id, false);
    const without = try s.analyse(m.a, m.a);
    try s.setDriving(id, true);
    return (try s.analyse(m.a, m.a)).dof >= without.dof;
}

/// What the tool drew, not what was copied of it.
fn drew(m: *const Maker, g: usize) bool {
    if (m.sketch.geometry.items[g].removed) return false;
    for (m.drawn.items) |d| {
        if (d == g) return true;
        const o = skl.composite.objectOf(m.sketch, d) orelse continue;
        if (skl.composite.objectOf(m.sketch, @intCast(g)) == o) return true;
    }
    return false;
}

const Found = struct { g: skl.GeomId, a: tools.Point, b: tools.Point };

/// The segments drawn.
fn segments(m: *const Maker, out: []Found) []const Found {
    var n: usize = 0;
    for (m.sketch.geometry.items[m.first_new..], m.first_new..) |g, i| {
        if (n == out.len) break;
        if (g.kind != .segment or !drew(m, i)) continue;
        out[n] = .{ .g = @intCast(i), .a = m.sketch.val(g.kind.segment.a), .b = m.sketch.val(g.kind.segment.b) };
        n += 1;
    }
    return out[0..n];
}

/// How wide a box is, or how high: a side of it that long, as its dimension
/// is made of; else what its object says its `w` or `h` is.
fn across(m: *const Maker, up: bool, v: f64) ?skl.Constraint {
    var buf: [256]Found = undefined;
    for (segments(m, &buf)) |s| {
        const along, const off = if (up) .{ s.b.y - s.a.y, s.b.x - s.a.x } else .{ s.b.x - s.a.x, s.b.y - s.a.y };
        if (@abs(off) < near and @abs(@abs(along) - @abs(v)) < near) return .{ .kind = .{ .distance = .{ .a = .{ .geom = s.g, .role = .start }, .b = .{ .geom = s.g, .role = .end }, .value = @abs(v) } } };
    }
    return parameter(m, if (up) "h" else "w", @abs(v));
}

/// How far `q` is from `p`: a circle's or an arc's radius or diameter, a
/// line's length, or between points of what was drawn that are there.
fn between(m: *const Maker, p: tools.Point, q: tools.Point, v: f64) ?skl.Constraint {
    const s = m.sketch;
    const d = @abs(v);
    for (s.geometry.items[m.first_new..], m.first_new..) |g, i| {
        if (!drew(m, i)) continue;
        const c, const r = round(s, g) orelse continue;
        if (tools.dist(c, p) < near and @abs(r - d) < near) return .{ .kind = .{ .radius = .{ .g = @intCast(i), .value = d } } };
        if (tools.dist(c, tools.middle(p, q)) < near and @abs(2 * r - d) < near) return .{ .kind = .{ .diameter = .{ .g = @intCast(i), .value = d } } };
    }
    const a = pointAt(m, p) orelse return parameter(m, null, d);
    const b = pointAt(m, q) orelse return parameter(m, null, d);
    var buf: [256]Found = undefined;
    for (segments(m, &buf)) |x| if (joins(x, p, q)) return .{ .kind = .{ .distance = .{ .a = .{ .geom = x.g, .role = .start }, .b = .{ .geom = x.g, .role = .end }, .value = d } } };
    return .{ .kind = .{ .distance = .{ .a = a, .b = b, .value = d } } };
}

/// The line from `p` to `q` held `deg` round: level or upright where that is
/// what it says.
fn lying(m: *const Maker, p: tools.Point, q: tools.Point, deg: f64) ?skl.Constraint {
    var buf: [256]Found = undefined;
    for (segments(m, &buf)) |x| if (joins(x, p, q)) {
        const quarter = @mod(deg, 180);
        if (quarter == 0) return .{ .kind = .{ .horizontal = .{ .geom = x.g } } };
        if (quarter == 90) return .{ .kind = .{ .vertical = .{ .geom = x.g } } };
        const on = if (tools.dist(x.a, p) < near) deg else deg + 180;
        const back = std.math.degreesToRadians(on - 360 * @round(on / 360));
        return tools.marks.asCorner(m.sketch, .{ .kind = .{ .angle = .{ .a = skl.h_axis, .b = x.g, .value = back } } });
    };
    return null;
}

/// What the tool itself measured (`Maker.size`): a radius, or whatever of
/// its object is that size.
fn sized(m: *const Maker, v: f64) ?skl.Constraint {
    for (m.sketch.geometry.items[m.first_new..], m.first_new..) |g, i| {
        if (!drew(m, i)) continue;
        _, const r = round(m.sketch, g) orelse continue;
        if (@abs(r - v) < near) return .{ .kind = .{ .radius = .{ .g = @intCast(i), .value = v } } };
    }
    return parameter(m, null, v);
}

/// The object's parameter called `name` (null: any) that is `v` now.
fn parameter(m: *const Maker, name: ?[]const u8, v: f64) ?skl.Constraint {
    for (m.drawn.items) |d| {
        const o = skl.composite.objectOf(m.sketch, d) orelse continue;
        const g = m.sketch.groups.get(o) catch continue;
        for (g.paramList()) |p| {
            if (p.dimension != .length) continue;
            if (name) |n| if (!std.mem.eql(u8, p.name, n)) continue;
            const now = m.sketch.measure(p.measure) orelse continue;
            if (@abs(@abs(now) - v) > near) continue;
            var c: skl.Constraint = .{ .kind = p.measure.kind };
            switch (c.kind) {
                inline .distance, .radius, .diameter, .line_distance => |*x| x.value = now,
                else => continue,
            }
            return c;
        }
    }
    return null;
}

fn joins(x: Found, p: tools.Point, q: tools.Point) bool {
    return (tools.dist(x.a, p) < near and tools.dist(x.b, q) < near) or (tools.dist(x.a, q) < near and tools.dist(x.b, p) < near);
}

fn round(s: *const skl.Sketch, g: skl.Geometry) ?struct { tools.Point, f64 } {
    return switch (g.kind) {
        .circle => |c| .{ s.val(c.c), s.vars.items[c.r] },
        .arc => |c| .{ s.val(c.c), tools.dist(s.val(c.c), s.val(c.a)) },
        else => null,
    };
}

/// A point of what was drawn that is at `p`.
fn pointAt(m: *const Maker, p: tools.Point) ?skl.PointRef {
    for (m.first_new..m.sketch.geometry.items.len) |i| {
        if (!drew(m, i)) continue;
        for (std.enums.values(@FieldType(skl.PointRef, "role"))) |role| {
            const r: skl.PointRef = .{ .geom = @intCast(i), .role = role };
            const q = m.sketch.point(r) catch continue;
            if (tools.dist(p, q) < near) return r;
        }
    }
    return null;
}
