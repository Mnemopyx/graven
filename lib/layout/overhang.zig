//! What a filament printer would lay on air (Mnemopyx, 2026-12-28): the
//! undersides of a part, as a triangle mesh standing on its bed, that lean
//! further than its process holds and have nothing under them. It takes any
//! mesh: a plan's panels, a STEP file's surface, a generated object.
//!
//! Up is z, away from the bed, and the bed is at the mesh's lowest point.
//! A face is measured from the vertical: a wall is 0°, a ceiling 90°.
//!
//! How it goes:
//! 1. Triangles facing down past the steepest angle are gathered into
//!    patches, those sharing an edge together. What lies on the bed (within
//!    the first layer) is held by it.
//! 2. A part is several closed bodies, one a colour, touching: a flat patch
//!    loses what rests on another body's top (exactly, as polygons), and a
//!    sloped triangle with material right under it is left out.
//! 3. A patch's edge is held where there is material beside it one layer
//!    down. With no held edge it starts in mid-air (`floating`).
//! 4. What reaches no more than a line's width from a held edge prints, as
//!    any step does. So does a bridge: a direction in which every line laid
//!    across the patch is held at both ends and is short enough. Where all
//!    are held but some too long, it is a `bridge`; else an `overhang`.

const std = @import("std");
const geom = @import("graven_geom");
const Allocator = std.mem.Allocator;
const Point = geom.Point;
const Box = geom.Box;
const v3 = geom.v3;

pub const Stop = @import("place.zig").Stop;

/// A process's settings it is judged by, mm and degrees.
pub const Limits = struct {
    /// The furthest a face may lean from the vertical, held by the layer
    /// under it.
    steepest: f64 = 45,
    /// The longest line laid across a gap, held at both ends.
    bridge: f64 = 10,
    line_width: f64 = 0.42,
    layer: f64 = 0.2,
    first_layer: f64 = 0.2,
};

pub const Kind = enum {
    overhang,
    bridge,
    floating,

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .overhang => "Unsupported overhangs",
            .bridge => "Bridges too long",
            .floating => "Pieces starting in the air",
        };
    }
};

/// One place that would be laid on air.
pub const Place = struct {
    kind: Kind,
    /// Where, from above, and between which heights.
    box: Box,
    z: [2]f64,
    /// Its area seen from above, mm².
    area: f64,
    /// How far it reaches from what holds it; a bridge's longest line; the
    /// height an island starts at. mm.
    value: f64,
    /// The steepest it leans, degrees from the vertical.
    lean: f64,
    /// Its faces, to be shown: just under the part's own, facing as they do.
    tris: []const [3][3]f32,
};

fn plus(p: Point, q: Point) Point {
    return .{ .x = p.x + q.x, .y = p.y + q.y };
}

fn minus(p: Point, q: Point) Point {
    return .{ .x = p.x - q.x, .y = p.y - q.y };
}

fn times(p: Point, f: f64) Point {
    return .{ .x = p.x * f, .y = p.y * f };
}

fn dot(p: Point, q: Point) f64 {
    return p.x * q.x + p.y * q.y;
}

fn length(p: Point) f64 {
    return @sqrt(dot(p, p));
}

/// The middle of a triangle seen from above.
fn middle(t: [3]Point) Point {
    return times(plus(plus(t[0], t[1]), t[2]), 1.0 / 3.0);
}

/// How far past the steepest angle a triangle may lean, degrees.
const slack = 2;

/// How far under a face the triangles that show it are, mm.
const lift = 0.02;

/// Heights and corners closer than this are the same, mm.
const same = 1e-3;

const Tri = struct {
    p: [3][3]f64,
    n: [3]f64,

    fn mid(t: Tri) [3]f64 {
        var m: [3]f64 = undefined;
        for (&m, 0..) |*c, k| c.* = (t.p[0][k] + t.p[1][k] + t.p[2][k]) / 3;
        return m;
    }

    fn top(t: Tri) f64 {
        return @max(t.p[0][2], t.p[1][2], t.p[2][2]);
    }

    fn flat(t: Tri) bool {
        return @abs(t.n[2]) > 0.99995;
    }

    /// Its plane's height at `x`, `y`.
    fn heightAt(t: Tri, x: f64, y: f64) f64 {
        return t.p[0][2] - (t.n[0] * (x - t.p[0][0]) + t.n[1] * (y - t.p[0][1])) / t.n[2];
    }

    /// Whether it covers `x`, `y` seen from above. Two triangles sharing an
    /// edge never both do, nor neither.
    fn covers(t: Tri, x: f64, y: f64) bool {
        var in = false;
        for (0..3) |k| {
            var a = t.p[k];
            var b = t.p[(k + 1) % 3];
            if ((a[1] <= y) == (b[1] <= y)) continue;
            // (Worked out alike whichever way round the edge goes.)
            if (a[1] > b[1] or (a[1] == b[1] and a[0] > b[0])) std.mem.swap([3]f64, &a, &b);
            if (x < a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1])) in = !in;
        }
        return in;
    }
};

/// Triangles by where they are seen from above, for asking what a point is in.
const Columns = struct {
    tris: []const Tri,
    box: Box,
    size: f64,
    nx: usize,
    ny: usize,
    cells: []std.ArrayList(u32),

    fn make(s: Allocator, tris: []const Tri, box: Box) !Columns {
        const across = @max(box.width(), box.height(), 1e-6);
        const n: f64 = std.math.clamp(@sqrt(@as(f64, @floatFromInt(tris.len))), 8, 256);
        const size = across / n;
        const nx: usize = @as(usize, @trunc(box.width() / size)) + 1;
        const ny: usize = @as(usize, @trunc(box.height() / size)) + 1;
        var c: Columns = .{ .tris = tris, .box = box, .size = size, .nx = nx, .ny = ny, .cells = try s.alloc(std.ArrayList(u32), nx * ny) };
        @memset(c.cells, .empty);
        for (tris, 0..) |t, i| {
            // (An upright one covers nothing.)
            if (@abs(t.n[2]) < 1e-9) continue;
            const lo = c.cellOf(@min(t.p[0][0], t.p[1][0], t.p[2][0]), @min(t.p[0][1], t.p[1][1], t.p[2][1]));
            const hi = c.cellOf(@max(t.p[0][0], t.p[1][0], t.p[2][0]), @max(t.p[0][1], t.p[1][1], t.p[2][1]));
            for (lo[1]..hi[1] + 1) |y| for (lo[0]..hi[0] + 1) |x| try c.cells[y * nx + x].append(s, @intCast(i));
        }
        return c;
    }

    fn cellOf(c: *const Columns, x: f64, y: f64) [2]usize {
        const fx = std.math.clamp((x - c.box.x0) / c.size, 0, @as(f64, @floatFromInt(c.nx - 1)));
        const fy = std.math.clamp((y - c.box.y0) / c.size, 0, @as(f64, @floatFromInt(c.ny - 1)));
        return .{ @trunc(fx), @trunc(fy) };
    }

    fn at(c: *const Columns, x: f64, y: f64) []const u32 {
        if (x < c.box.x0 or x > c.box.x1 or y < c.box.y0 or y > c.box.y1) return &.{};
        const k = c.cellOf(x, y);
        return c.cells[k[1] * c.nx + k[0]].items;
    }

    /// Whether there is material at a point: inside any of the bodies, going
    /// up from it out of one more often than into one.
    fn solid(c: *const Columns, x: f64, y: f64, z: f64) bool {
        var out: i32 = 0;
        for (c.at(x, y)) |i| {
            const t = c.tris[i];
            if (!t.covers(x, y) or t.heightAt(x, y) <= z) continue;
            out += if (t.n[2] > 0) 1 else -1;
        }
        return out > 0;
    }
};

/// Corners as numbers, the same place the same number.
const Welds = struct {
    map: std.AutoHashMapUnmanaged([3]i64, u32) = .empty,
    pos: std.ArrayList([3]f64) = .empty,

    fn of(w: *Welds, s: Allocator, p: [3]f64) !u32 {
        var key: [3]i64 = undefined;
        for (&key, p) |*k, c| k.* = @round(c / same);
        const g = try w.map.getOrPut(s, key);
        if (!g.found_existing) {
            g.value_ptr.* = @intCast(w.pos.items.len);
            try w.pos.append(s, p);
        }
        return g.value_ptr.*;
    }
};

/// The places `mesh` would be laid on air, the largest first, in `a`.
pub fn find(gpa: Allocator, a: Allocator, mesh: geom.TriMesh, limits: Limits, stop: ?Stop) (Allocator.Error || error{Canceled})![]const Place {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const s = arena.allocator();

    var tris: std.ArrayList(Tri) = .empty;
    var box: Box = .empty;
    var bed = std.math.inf(f64);
    for (mesh.tris) |t| {
        var x: Tri = undefined;
        for (t, &x.p) |vi, *p| p.* = v3.from32(mesh.pos[vi]);
        const n = v3.cross(v3.sub(x.p[1], x.p[0]), v3.sub(x.p[2], x.p[0]));
        if (@sqrt(v3.dot(n, n)) < 1e-9) continue;
        x.n = v3.unit(n);
        try tris.append(s, x);
        for (x.p) |p| {
            box = box.addPoint(.{ .x = p[0], .y = p[1] });
            bed = @min(bed, p[2]);
        }
    }
    if (tris.items.len == 0) return &.{};
    try Stop.check(stop);
    const columns: Columns = try .make(s, tris.items, box);
    try Stop.check(stop);

    // The faces that lean too far, and the flat tops one may rest on.
    // (A face designed at the limit, a 90° countersink at 45° say, is held:
    // meshed, its triangles lean a degree or so either way.)
    const least = @sin(std.math.degreesToRadians(@min(limits.steepest + slack, 89.9)));
    var leaning: std.ArrayList(u32) = .empty;
    var tops: std.AutoHashMapUnmanaged(i64, std.ArrayList(u32)) = .empty;
    for (tris.items, 0..) |t, i| {
        if (t.n[2] > 0 and t.flat()) {
            const g = try tops.getOrPutValue(s, level(t.p[0][2]), .empty);
            try g.value_ptr.append(s, @intCast(i));
        }
        if (-t.n[2] < least or t.top() <= bed + limits.first_layer + same) continue;
        if (!t.flat()) {
            const m = t.mid();
            if (columns.solid(m[0] + 1.3e-5, m[1] + 0.7e-5, m[2] - 0.01)) continue;
        }
        try leaning.append(s, @intCast(i));
    }

    var out: std.ArrayList(Place) = .empty;
    var look: Look = .{ .s = s, .a = a, .tris = tris.items, .columns = &columns, .limits = limits, .bed = bed };
    for (try joined(s, tris.items, leaning.items)) |patch| {
        try Stop.check(stop);
        try look.patch(patch, &tops, &out);
    }
    std.mem.sort(Place, out.items, {}, struct {
        fn larger(_: void, x: Place, y: Place) bool {
            return x.area > y.area;
        }
    }.larger);
    return out.items;
}

fn level(z: f64) i64 {
    return @round(z / same);
}

/// `which` of `tris` in groups, those sharing an edge together.
fn joined(s: Allocator, tris: []const Tri, which: []const u32) ![]const []const u32 {
    var welds: Welds = .{};
    const root = try s.alloc(u32, which.len);
    for (root, 0..) |*r, k| r.* = @intCast(k);
    const Find = struct {
        fn of(r: []u32, k0: u32) u32 {
            var k = k0;
            while (r[k] != k) : (k = r[k]) r[k] = r[r[k]];
            return k;
        }
    };
    var edges: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    for (which, 0..) |ti, k| {
        var w: [3]u32 = undefined;
        for (tris[ti].p, &w) |p, *q| q.* = try welds.of(s, p);
        for (0..3) |j| {
            const e: [2]u32 = .{ @min(w[j], w[(j + 1) % 3]), @max(w[j], w[(j + 1) % 3]) };
            const g = try edges.getOrPutValue(s, e, @intCast(k));
            root[Find.of(root, @intCast(k))] = Find.of(root, g.value_ptr.*);
        }
    }
    var groups: std.AutoArrayHashMapUnmanaged(u32, std.ArrayList(u32)) = .empty;
    for (which, 0..) |ti, k| {
        const g = try groups.getOrPutValue(s, Find.of(root, @intCast(k)), .empty);
        try g.value_ptr.append(s, ti);
    }
    const out = try s.alloc([]const u32, groups.count());
    for (out, groups.values()) |*o, g| o.* = g.items;
    return out;
}

/// The outline of `which` of `tris` seen from above: closed loops, those
/// round it counter-clockwise, its holes clockwise.
fn outline(s: Allocator, tris: []const Tri, which: []const u32) ![]const []const Point {
    var welds: Welds = .{};
    var edges: std.AutoArrayHashMapUnmanaged([2]u32, void) = .empty;
    for (which) |ti| {
        var w: [3]u32 = undefined;
        for (tris[ti].p, &w) |p, *q| q.* = try welds.of(s, p);
        if (tris[ti].n[2] < 0) std.mem.swap(u32, &w[1], &w[2]);
        for (0..3) |j| {
            const e: [2]u32 = .{ w[j], w[(j + 1) % 3] };
            if (e[0] == e[1]) continue;
            if (!edges.swapRemove(.{ e[1], e[0] })) try edges.put(s, e, {});
        }
    }
    var next: std.AutoHashMapUnmanaged(u32, std.ArrayList(u32)) = .empty;
    for (edges.keys()) |e| {
        const g = try next.getOrPutValue(s, e[0], .empty);
        try g.value_ptr.append(s, e[1]);
    }
    var out: std.ArrayList([]const Point) = .empty;
    for (edges.keys()) |e| {
        var loop: std.ArrayList(Point) = .empty;
        var at = e[0];
        while (next.getPtr(at)) |to| {
            const p = welds.pos.items[at];
            const went = to.pop() orelse break;
            try loop.append(s, .{ .x = p[0], .y = p[1] });
            at = went;
        }
        if (loop.items.len >= 3) try out.append(s, loop.items);
    }
    return out.items;
}

fn regionOf(s: Allocator, loops: []const []const Point) !geom.Region {
    const wires = try s.alloc(geom.Wire, loops.len);
    for (loops, wires) |l, *w| {
        const segs = try s.alloc(geom.Segment, l.len);
        for (segs, 0..) |*g, k| g.* = .{ .line = .{ l[k], l[(k + 1) % l.len] } };
        w.* = .{ .segments = segs };
    }
    return .{ .wires = wires };
}

fn boundsOf(loops: []const []const Point) Box {
    var b: Box = .empty;
    for (loops) |l| for (l) |p| {
        b = b.addPoint(p);
    };
    return b;
}

fn signedArea(l: []const Point) f64 {
    var sum: f64 = 0;
    for (l, 0..) |p, k| sum += p.cross(l[(k + 1) % l.len]);
    return sum / 2;
}

fn within(loops: []const []const Point, p: Point) bool {
    var in = false;
    for (loops) |l| for (l, 0..) |q, k| {
        const r = l[(k + 1) % l.len];
        if ((q.y <= p.y) == (r.y <= p.y)) continue;
        if (p.x < q.x + (p.y - q.y) * (r.x - q.x) / (r.y - q.y)) in = !in;
    };
    return in;
}

/// A piece of a patch's edge, and whether what is beside it holds it.
const Side = struct { p: [2]Point, held: bool };

/// Judges patches.
const Look = struct {
    /// What goes when all are judged, and what is kept.
    s: Allocator,
    a: Allocator,
    tris: []const Tri,
    columns: *const Columns,
    limits: Limits,
    bed: f64,

    fn patch(k: *Look, which: []const u32, tops: *const std.AutoHashMapUnmanaged(i64, std.ArrayList(u32)), out: *std.ArrayList(Place)) !void {
        const s = k.s;
        var loops = try outline(s, k.tris, which);
        const box = boundsOf(loops);
        // The tops at its flat faces' heights that it may rest on.
        var under: std.ArrayList(u32) = .empty;
        var levels: std.AutoHashMapUnmanaged(i64, void) = .empty;
        for (which) |ti| {
            const t = k.tris[ti];
            if (!t.flat()) continue;
            const l = level(t.p[0][2]);
            if ((try levels.getOrPut(s, l)).found_existing) continue;
            for ([_]i64{ l - 1, l, l + 1 }) |q| if (tops.get(q)) |have| for (have.items) |ui| {
                const u = k.tris[ui];
                var b: Box = .empty;
                for (u.p) |p| b = b.addPoint(.{ .x = p[0], .y = p[1] });
                if (b.x0 < box.x1 and b.x1 > box.x0 and b.y0 < box.y1 and b.y1 > box.y0) try under.append(s, ui);
            };
        }
        if (under.items.len > 0) {
            const Free = struct {
                fn inside(_: *const anyopaque, in: []const bool) bool {
                    return in[0] and !in[1];
                }
            };
            const resting = try outline(s, k.tris, under.items);
            const inputs = [_]geom.Region{ try regionOf(s, loops), try regionOf(s, resting) };
            if (geom.boolean.combine(s, &inputs, .{ .ctx = undefined, .inside = Free.inside })) |free| {
                var left: std.ArrayList([]const Point) = .empty;
                for (free.wires) |w| {
                    const l = try s.alloc(Point, w.segments.len);
                    for (w.segments, l) |g, *p| p.* = g.start();
                    if (l.len >= 3) try left.append(s, l);
                }
                loops = left.items;
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                // (Outlines that would not join: triangle by triangle.)
                else => {
                    var free: std.ArrayList(u32) = .empty;
                    for (which) |ti| {
                        const m = k.tris[ti].mid();
                        if (!k.columns.solid(m[0] + 1.3e-5, m[1] + 0.7e-5, m[2] - 0.01)) try free.append(s, ti);
                    }
                    loops = try outline(s, k.tris, free.items);
                },
            }
        }
        // As simple loops, then each piece on its own: a loop round it and
        // the holes in it.
        const whole = try geom.fill.nonzero(s, loops, 1e-4);
        for (whole.loops) |outer| {
            if (signedArea(outer) <= 0) continue;
            var piece: std.ArrayList([]const Point) = .empty;
            try piece.append(s, outer);
            for (whole.loops) |hole| {
                if (signedArea(hole) >= 0 or !within(&.{outer}, hole[0])) continue;
                // (In this one, not in another inside it.)
                const nearer = for (whole.loops) |o| {
                    if (o.ptr != outer.ptr and signedArea(o) > 0 and signedArea(o) < signedArea(outer) and within(&.{o}, hole[0])) break true;
                } else false;
                if (!nearer) try piece.append(s, hole);
            }
            if (try k.judge(which, piece.items, whole.triangles)) |p| try out.append(k.a, p);
        }
    }

    /// The patch's height at a point on it (on its edge, the nearest's).
    fn heightAt(k: *const Look, mine: *const std.AutoHashMapUnmanaged(u32, void), x: f64, y: f64) ?f64 {
        for (k.columns.at(x, y)) |i| if (mine.contains(i) and k.tris[i].covers(x, y)) return k.tris[i].heightAt(x, y);
        return null;
    }

    fn judge(k: *const Look, which: []const u32, loops: []const []const Point, cut: []const [3]Point) !?Place {
        const s = k.s;
        const line = k.limits.line_width;
        var area: f64 = 0;
        var round: f64 = 0;
        for (loops) |l| {
            area += signedArea(l);
            for (l, 0..) |p, j| round += length(minus(p, l[(j + 1) % l.len]));
        }
        // Slivers: two bodies' curves flattened apart, or less than half a
        // line wide throughout; or a speck, smaller than a line is wide.
        if (area < line * line or 2 * area / round < line / 4) return null;

        var mine: std.AutoHashMapUnmanaged(u32, void) = .empty;
        var z: [2]f64 = .{ std.math.inf(f64), -std.math.inf(f64) };
        var least: f64 = 0;
        for (which) |ti| {
            try mine.put(s, ti, {});
            const t = k.tris[ti];
            for (t.p) |p| z = .{ @min(z[0], p[2]), @max(z[1], p[2]) };
            least = @min(least, t.n[2]);
        }

        // Its edge in short pieces, each held or not.
        var sides: std.ArrayList(Side) = .empty;
        const step = @max(line, round / 4000);
        for (loops) |l| for (l, 0..) |p, j| {
            const q = l[(j + 1) % l.len];
            const d = minus(q, p);
            const len = length(d);
            if (len < 1e-9) continue;
            const out: Point = .{ .x = d.y / len, .y = -d.x / len };
            const n: usize = @max(1, @as(usize, @ceil(len / step)));
            for (0..n) |i| {
                const f0 = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
                const f1 = @as(f64, @floatFromInt(i + 1)) / @as(f64, @floatFromInt(n));
                const m = plus(p, times(d, (f0 + f1) / 2));
                const at = k.heightAt(&mine, m.x - out.x * 1e-3, m.y - out.y * 1e-3) orelse z[0];
                // One layer down, no lower than halfway up the first.
                const down = @max(at - k.limits.layer, k.bed + k.limits.first_layer / 2);
                const held = for ([_]f64{ line / 2, 2 * line }) |by| {
                    if (k.columns.solid(m.x + out.x * by, m.y + out.y * by, down)) break true;
                } else false;
                try sides.append(s, .{ .p = .{ plus(p, times(d, f0)), plus(p, times(d, f1)) }, .held = held });
            }
        };

        var kind: Kind = .overhang;
        var value = try k.reach(sides.items, loops, cut);
        if (std.math.isInf(value)) {
            kind = .floating;
            value = z[0] - k.bed;
        } else {
            if (value <= line) return null;
            if (try k.bridged(sides.items, loops)) |span| {
                if (span <= k.limits.bridge) return null;
                kind = .bridge;
                value = span;
            }
        }
        return .{
            .kind = kind,
            .box = boundsOf(loops),
            .z = z,
            .area = area,
            .value = value,
            .lean = std.math.radiansToDegrees(std.math.asin(std.math.clamp(-least, 0, 1))),
            .tris = try k.shown(which, loops, cut),
        };
    }

    /// How far the patch reaches from its nearest held edge; infinite with
    /// none.
    fn reach(k: *const Look, sides: []const Side, loops: []const []const Point, cut: []const [3]Point) !f64 {
        var held: std.ArrayList(Point) = .empty;
        var far: std.ArrayList(Point) = .empty;
        for (sides) |sd| {
            const m = times(plus(sd.p[0], sd.p[1]), 0.5);
            try (if (sd.held) &held else &far).append(k.s, m);
        }
        if (held.items.len == 0) return std.math.inf(f64);
        // Points inside it, a grid of some forty across.
        const b = boundsOf(loops);
        const n = 40;
        for (0..n) |i| for (0..n) |j| {
            const p: Point = .{
                .x = b.x0 + b.width() * (@as(f64, @floatFromInt(i)) + 0.503) / n,
                .y = b.y0 + b.height() * (@as(f64, @floatFromInt(j)) + 0.497) / n,
            };
            if (within(loops, p)) try far.append(k.s, p);
        };
        // (A narrow one may have no grid point in it.)
        if (cut.len < 2000) for (cut) |t| {
            const m = middle(t);
            if (within(loops, m)) try far.append(k.s, m);
        };
        var most: f64 = 0;
        for (far.items) |p| {
            var near = std.math.inf(f64);
            for (held.items) |h| {
                near = @min(near, length(minus(p, h)));
                if (near <= most) break;
            }
            most = @max(most, near);
        }
        return most;
    }

    /// The longest line laid across it in the best direction for a bridge:
    /// null when in none is every line held at both ends (but for a line's
    /// width of them, and a fiftieth of the whole).
    fn bridged(k: *const Look, sides: []const Side, loops: []const []const Point) !?f64 {
        const line = k.limits.line_width;
        const Cross = struct { u: f64, held: bool };
        var best: ?f64 = null;
        // Every 7.5°, and across its longest edges.
        var ways: std.ArrayList(f64) = .empty;
        for (0..24) |i| try ways.append(k.s, @as(f64, @floatFromInt(i)) * std.math.pi / 24.0);
        for (loops) |l| for (l, 0..) |p, j| {
            const d = minus(l[(j + 1) % l.len], p);
            if (length(d) > 4 * line and ways.items.len < 48) try ways.append(k.s, std.math.atan2(d.x, -d.y));
        };
        for (ways.items) |way| {
            const u: Point = .{ .x = @cos(way), .y = @sin(way) };
            const v: Point = .{ .x = -u.y, .y = u.x };
            var lo = std.math.inf(f64);
            var hi = -std.math.inf(f64);
            for (sides) |sd| for (sd.p) |p| {
                lo = @min(lo, dot(p, v));
                hi = @max(hi, dot(p, v));
            };
            const n: usize = @trunc(std.math.clamp(@ceil((hi - lo) / line), 4, 300));
            const apart = (hi - lo) / @as(f64, @floatFromInt(n));
            const rows = try k.s.alloc(std.ArrayList(Cross), n);
            @memset(rows, .empty);
            for (sides) |sd| {
                const a = sd.p[0];
                const b = sd.p[1];
                const va = (dot(a, v) - lo) / apart - 0.5;
                const vb = (dot(b, v) - lo) / apart - 0.5;
                const from: usize = @trunc(std.math.clamp(@ceil(@min(va, vb)), 0, @as(f64, @floatFromInt(n))));
                var r = from;
                while (r < n and @as(f64, @floatFromInt(r)) < @max(va, vb)) : (r += 1) {
                    const f = (@as(f64, @floatFromInt(r)) - va) / (vb - va);
                    try rows[r].append(k.s, .{ .u = dot(a, u) + (dot(b, u) - dot(a, u)) * f, .held = sd.held });
                }
            }
            var all: f64 = 0;
            var loose: f64 = 0;
            var longest: f64 = 0;
            for (rows) |row| {
                std.mem.sort(Cross, row.items, {}, struct {
                    fn lt(_: void, x: Cross, y: Cross) bool {
                        return x.u < y.u;
                    }
                }.lt);
                var i: usize = 0;
                while (i + 1 < row.items.len) : (i += 2) {
                    const x = row.items[i];
                    const y = row.items[i + 1];
                    const len = y.u - x.u;
                    all += len;
                    if (x.held and y.held) {
                        longest = @max(longest, len);
                    } else if (len > line or !(x.held or y.held)) loose += len;
                }
            }
            if (loose > 0.02 * all or longest == 0) continue;
            if (best == null or longest < best.?) best = longest;
        }
        return best;
    }

    /// The patch's faces within `loops`, just under the part's.
    fn shown(k: *const Look, which: []const u32, loops: []const []const Point, cut: []const [3]Point) ![]const [3][3]f32 {
        var out: std.ArrayList([3][3]f32) = .empty;
        // All flat at one height: as it was cut. Else the faces themselves.
        const z = k.tris[which[0]].p[0][2];
        const flat = for (which) |ti| {
            const t = k.tris[ti];
            if (!t.flat() or @abs(t.p[0][2] - z) > same) break false;
        } else true;
        if (flat) {
            for (cut) |t| {
                const m = middle(t);
                if (!within(loops, m)) continue;
                // (They come facing up.)
                var o: [3][3]f32 = undefined;
                for ([_]usize{ 0, 2, 1 }, &o) |j, *q| q.* = .{ @floatCast(t[j].x), @floatCast(t[j].y), @floatCast(z - lift) };
                try out.append(k.a, o);
            }
        } else for (which) |ti| {
            const t = k.tris[ti];
            const m = t.mid();
            if (!within(loops, .{ .x = m[0], .y = m[1] })) continue;
            var o: [3][3]f32 = undefined;
            for (t.p, &o) |p, *q| {
                for (q, p, t.n) |*c, pc, n| c.* = @floatCast(pc + n * lift);
            }
            try out.append(k.a, o);
        }
        return out.items;
    }
};

/// Prisms put together for the tests, each a closed body of its own.
const Blocks = struct {
    a: Allocator,
    pos: std.ArrayList([3]f32) = .empty,
    tris: std.ArrayList([3]u32) = .empty,

    /// The quadrilateral `base` at `z0`, `top` at `z1`, both going round
    /// counter-clockwise seen from above.
    fn add(b: *Blocks, base: [4][2]f32, z0: f32, top: [4][2]f32, z1: f32) !void {
        const n: u32 = @intCast(b.pos.items.len);
        for (base) |p| try b.pos.append(b.a, .{ p[0], p[1], z0 });
        for (top) |p| try b.pos.append(b.a, .{ p[0], p[1], z1 });
        for ([_][3]u32{ .{ 0, 2, 1 }, .{ 0, 3, 2 }, .{ 4, 5, 6 }, .{ 4, 6, 7 } }) |t| try b.tris.append(b.a, .{ n + t[0], n + t[1], n + t[2] });
        for (0..4) |i| {
            const j: u32 = @intCast(i);
            const k: u32 = @intCast((i + 1) % 4);
            try b.tris.append(b.a, .{ n + j, n + k, n + 4 + k });
            try b.tris.append(b.a, .{ n + j, n + 4 + k, n + 4 + j });
        }
    }

    fn box(b: *Blocks, x0: f32, y0: f32, x1: f32, y1: f32, z0: f32, z1: f32) !void {
        const q: [4][2]f32 = .{ .{ x0, y0 }, .{ x1, y0 }, .{ x1, y1 }, .{ x0, y1 } };
        try b.add(q, z0, q, z1);
    }

    fn found(b: *Blocks) ![]const Place {
        return find(std.testing.allocator, b.a, .{ .pos = b.pos.items, .tris = b.tris.items }, .{}, null);
    }
};

test "overhang: a plate on two posts: a short bridge prints, a long one is flagged" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_]f32{ 8, 30 }) |gap| {
        var b: Blocks = .{ .a = arena.allocator() };
        try b.box(0, 0, 5, 20, 0, 10);
        try b.box(5 + gap, 0, 10 + gap, 20, 0, 10);
        try b.box(0, 0, 10 + gap, 20, 10, 12);
        const got = try b.found();
        if (gap < 10) {
            try std.testing.expectEqual(0, got.len);
            continue;
        }
        try std.testing.expectEqual(1, got.len);
        try std.testing.expectEqual(Kind.bridge, got[0].kind);
        try std.testing.expectApproxEqAbs(30, got[0].value, 0.01);
        // Only what is between the posts.
        try std.testing.expectApproxEqAbs(600, got[0].area, 0.1);
        try std.testing.expectApproxEqAbs(5, got[0].box.x0, 1e-3);
    }
}

test "overhang: a ledge held at one end is an overhang, a plate over nothing floats, an inlay rests" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var b: Blocks = .{ .a = arena.allocator() };
    try b.box(0, 0, 20, 20, 0, 5);
    // On its top, past its side by 4 mm; and past it by less than a line.
    try b.box(10, 5, 24, 15, 5, 7);
    try b.box(-0.3, 5, 5, 15, 5, 7);
    // Wholly on it.
    try b.box(6, 6, 9, 9, 5, 5.4);
    // Apart, in the air.
    try b.box(40, 0, 45, 5, 3, 4);
    const got = try b.found();
    try std.testing.expectEqual(2, got.len);
    try std.testing.expectEqual(Kind.overhang, got[0].kind);
    try std.testing.expectApproxEqAbs(4, got[0].value, 0.05);
    try std.testing.expectApproxEqAbs(40, got[0].area, 0.1);
    try std.testing.expectEqual(Kind.floating, got[1].kind);
    try std.testing.expectApproxEqAbs(3, got[1].value, 1e-3);
}

test "overhang: a side leaning 40 degrees prints, one leaning 60 does not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_]f32{ 40, 60 }) |lean| {
        const out = 5 * @tan(std.math.degreesToRadians(lean));
        var b: Blocks = .{ .a = arena.allocator() };
        try b.add(.{ .{ 0, 0 }, .{ 10, 0 }, .{ 10, 10 }, .{ 0, 10 } }, 0, .{ .{ 0, 0 }, .{ 10 + out, 0 }, .{ 10 + out, 10 }, .{ 0, 10 } }, 5);
        const got = try b.found();
        try std.testing.expectEqual(@as(usize, if (lean > 45) 1 else 0), got.len);
        if (got.len > 0) {
            try std.testing.expectEqual(Kind.overhang, got[0].kind);
            try std.testing.expectApproxEqAbs(60, got[0].lean, 0.01);
        }
    }
}
