//! Track slots in 3D (the owner, 2026-12-09: "Key tiles with track
//! 'slots' for placed content are the 2D canvas representation. The DSA
//! 3D keycaps form the 3D representation. The 2D track slots need
//! corresponding 3D track slots. This is done by establishing reference
//! planes on the 3D 'tile' tangent to top and potentially front key faces.
//! Slot tracks are then placed on these planes and project onto their
//! respective faces.").
//!
//! Generic: any prototype's track, any 3D reference's plane. A tile size's
//! `TileSolid.slots` sets tracks on planes of its reference
//! (`Reference3d.planes`, in the reference's own frame). The track's text,
//! as set on the tile's face, is laid on the plane (the face's centre at
//! the plane's origin, or the text's own centre there) and projected
//! against the plane's normal onto the reference's first surface below:
//! drawn there in the track's colour (`Decal`). Shown in 3D only for now.
//! The tile's face centre goes to the plane's origin and the track keeps
//! its place on the face (the owner: "make the plane origin be on the
//! normal from face center and then use the plane as the reference").
const std = @import("std");
const layout = @import("graven_layout");
const geom = layout.geom;
const model = layout.model;
const RefPlane = model.RefPlane;

/// A track's text on a plane, to be projected: triangles in the plane's
/// own (u, v), mm, small enough to follow a curved surface.
pub const Decal = struct {
    plane: RefPlane,
    tris: []const [3][2]f32,
    colour: model.FabColour,
};

/// The colour name projected text is drawn under (`isDecal`).
pub const decal_name: []const u8 = "Projected text";

pub fn isDecal(c: model.FabColour) bool {
    return c.name.ptr == decal_name.ptr;
}

/// Longest edge a projected triangle keeps, mm: finer follows a curved
/// face better.
const max_edge = 0.6;

/// How far projected text stands off the surface, mm (no flicker against
/// it in a depth buffer).
const stand_off = 0.03;

/// The decals tile `pt` carries for its size's 3D reference `so` (its
/// slots): each slot's track's text, from `placed`, laid on its plane,
/// the face's centre at the plane's origin.
/// `turn`: the reference's turn on the tile, degrees (the text keeps its
/// way up as on the 2D face).
pub fn tileDecals(a: std.mem.Allocator, m: *const model.Model, placed: *const layout.place.Placed, pt: layout.place.PlacedTile, proto: model.TilePrototype, so: model.TileSolid, faces: anytype) ![]const Decal {
    if (so.slots.len == 0) return &.{};
    const ri = m.reference3dIndex(layout.model.refId(so.reference)) orelse return &.{};
    const ref = m.references3d.items[ri].*;
    var out: std.ArrayList(Decal) = .empty;
    for (so.slots) |sl| {
        const plane = for (ref.planes.items) |p| {
            if (p.id == layout.model.refId(sl.plane)) break p;
        } else continue;
        const track = for (proto.tracks.items, 0..) |t, k| {
            if (t.id == layout.model.refId(sl.track)) break k;
        } else continue;
        // The track's text as set on the face (panel frame).
        var regions: std.ArrayList(geom.Region) = .empty;
        var colour: ?layout.art.Color = null;
        for (placed.labels) |l| {
            if (l.annotation) continue;
            const lt = l.tile orelse continue;
            if (lt != pt.id or l.slot != track) continue;
            if (l.color) |c| colour = c;
            for (try l.render.outlines(a, faces)) |g| {
                if (g.wires.len == 0) continue;
                try regions.append(a, try g.transformed(a, l.frame()));
            }
        }
        if (regions.items.len == 0) continue;
        var box = geom.Box.empty;
        for (regions.items) |r| box = box.join(r.bounds());
        const centre: geom.Point = if (sl.centred) .{ .x = (box.x0 + box.x1) / 2, .y = (box.y0 + box.y1) / 2 } else .{ .x = (pt.face.x0 + pt.face.x1) / 2, .y = (pt.face.y0 + pt.face.y1) / 2 };
        const t = -std.math.degreesToRadians(so.turn);
        const ct = @cos(t);
        const st = @sin(t);
        var tris: std.ArrayList([3][2]f32) = .empty;
        for (regions.items) |r| try regionTris(a, r, centre, ct, st, &tris);
        const c = colour orelse layout.art.Color{ .r = 0x1c, .g = 0x1d, .b = 0x21 };
        try out.append(a, .{ .plane = plane.*, .tris = tris.items, .colour = .{ .name = decal_name, .color = c, .look = .{ .gloss = 0.15 } } });
    }
    return out.items;
}

/// Region `r` (panel frame) triangulated into `out` in plane (u, v):
/// moved so `centre` is at 0, turned by (`ct`, `st`), each triangle split
/// until no edge is longer than `max_edge`.
fn regionTris(a: std.mem.Allocator, r: geom.Region, centre: geom.Point, ct: f64, st: f64, out: *std.ArrayList([3][2]f32)) !void {
    var rings: std.ArrayList([]const geom.Point) = .empty;
    var areas: std.ArrayList(f64) = .empty;
    for (r.wires) |w| {
        if (w.segments.len == 0) continue;
        const pts = try geom.grow.flatten(a, w, 0.01);
        var ring: std.ArrayList(geom.Point) = .empty;
        for (pts) |p| {
            const q: geom.Point = .{ .x = p.x - centre.x, .y = p.y - centre.y };
            const rq: geom.Point = .{ .x = q.x * ct - q.y * st, .y = q.x * st + q.y * ct };
            if (ring.items.len > 0) {
                const l = ring.items[ring.items.len - 1];
                if (@abs(l.x - rq.x) < 1e-7 and @abs(l.y - rq.y) < 1e-7) continue;
            }
            try ring.append(a, rq);
        }
        while (ring.items.len > 1 and @abs(ring.items[0].x - ring.items[ring.items.len - 1].x) < 1e-7 and @abs(ring.items[0].y - ring.items[ring.items.len - 1].y) < 1e-7) ring.items.len -= 1;
        if (ring.items.len < 3) continue;
        try rings.append(a, ring.items);
        try areas.append(a, ringArea(ring.items));
    }
    if (rings.items.len == 0) return;
    // Outer rings turn the way the largest does; the others are holes,
    // each in the smallest outer ring around it.
    var big: usize = 0;
    for (areas.items, 0..) |ar, k| if (@abs(ar) > @abs(areas.items[big])) {
        big = k;
    };
    const outer_sign = std.math.sign(areas.items[big]);
    for (rings.items, areas.items, 0..) |outer, ar, k| {
        if (std.math.sign(ar) != outer_sign) continue;
        var holes: std.ArrayList([]const geom.Point) = .empty;
        var pts: std.ArrayList(geom.Point) = .empty;
        try pts.appendSlice(a, outer);
        for (rings.items, areas.items) |ring, hr| {
            if (std.math.sign(hr) == outer_sign or !inRing(outer, ring[0])) continue;
            // In the smallest outer ring around it.
            var smallest = true;
            for (rings.items, areas.items, 0..) |o2, a2, k2| if (k2 != k and std.math.sign(a2) == outer_sign and @abs(a2) < @abs(ar) and inRing(o2, ring[0])) {
                smallest = false;
            };
            if (!smallest) continue;
            try holes.append(a, ring);
            try pts.appendSlice(a, ring);
        }
        for (try geom.earcut.triangulate(a, outer, holes.items)) |tr| {
            const p = pts.items[tr[0]];
            const q = pts.items[tr[1]];
            const s = pts.items[tr[2]];
            try split(a, .{ .{ p.x, p.y }, .{ q.x, q.y }, .{ s.x, s.y } }, out, 0);
        }
    }
}

fn split(a: std.mem.Allocator, t: [3][2]f64, out: *std.ArrayList([3][2]f32), depth: u32) !void {
    var longest: usize = 0;
    var len: f64 = 0;
    for (0..3) |k| {
        const p = t[k];
        const q = t[(k + 1) % 3];
        const l = std.math.hypot(q[0] - p[0], q[1] - p[1]);
        if (l > len) {
            len = l;
            longest = k;
        }
    }
    if (len <= max_edge or depth > 12) {
        try out.append(a, .{ .{ @floatCast(t[0][0]), @floatCast(t[0][1]) }, .{ @floatCast(t[1][0]), @floatCast(t[1][1]) }, .{ @floatCast(t[2][0]), @floatCast(t[2][1]) } });
        return;
    }
    const i = longest;
    const j = (i + 1) % 3;
    const k = (i + 2) % 3;
    const mid: [2]f64 = .{ (t[i][0] + t[j][0]) / 2, (t[i][1] + t[j][1]) / 2 };
    try split(a, .{ t[i], mid, t[k] }, out, depth + 1);
    try split(a, .{ mid, t[j], t[k] }, out, depth + 1);
}

fn ringArea(r: []const geom.Point) f64 {
    var s: f64 = 0;
    for (r, 0..) |p, i| {
        const q = r[(i + 1) % r.len];
        s += p.x * q.y - q.x * p.y;
    }
    return s / 2;
}

fn inRing(r: []const geom.Point, p: geom.Point) bool {
    var inside = false;
    var j = r.len - 1;
    for (r, 0..) |a, i| {
        const b = r[j];
        if ((a.y > p.y) != (b.y > p.y) and p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) inside = !inside;
        j = i;
    }
    return inside;
}

/// A reference's triangles bucketed by where they fall on a plane, for
/// rays cast against its normal.
const Grid = struct {
    plane: RefPlane,
    lo: [2]f64,
    cell: f64,
    nx: usize,
    ny: usize,
    /// Per cell, its triangles' indices.
    cells: []std.ArrayList(u32),

    fn init(a: std.mem.Allocator, pos: []const [3]f64, tris: []const [3]u32, p: RefPlane) !Grid {
        var lo: [2]f64 = .{ std.math.inf(f64), std.math.inf(f64) };
        var hi: [2]f64 = .{ -std.math.inf(f64), -std.math.inf(f64) };
        for (pos) |q| {
            const uv = onPlane(p, q);
            for (0..2) |k| {
                lo[k] = @min(lo[k], uv[k]);
                hi[k] = @max(hi[k], uv[k]);
            }
        }
        const cell = @max(0.5, @max(hi[0] - lo[0], hi[1] - lo[1]) / 256);
        const nx: usize = @intFromFloat(@floor((hi[0] - lo[0]) / cell) + 1);
        const ny: usize = @intFromFloat(@floor((hi[1] - lo[1]) / cell) + 1);
        const cells = try a.alloc(std.ArrayList(u32), nx * ny);
        @memset(cells, .empty);
        var g: Grid = .{ .plane = p, .lo = lo, .cell = cell, .nx = nx, .ny = ny, .cells = cells };
        for (tris, 0..) |t, k| {
            var tlo: [2]f64 = .{ std.math.inf(f64), std.math.inf(f64) };
            var thi: [2]f64 = .{ -std.math.inf(f64), -std.math.inf(f64) };
            for (t) |vi| {
                const uv = onPlane(p, pos[vi]);
                for (0..2) |j| {
                    tlo[j] = @min(tlo[j], uv[j]);
                    thi[j] = @max(thi[j], uv[j]);
                }
            }
            const x0 = g.at(tlo[0], 0);
            const x1 = g.at(thi[0], 0);
            const y0 = g.at(tlo[1], 1);
            const y1 = g.at(thi[1], 1);
            for (y0..y1 + 1) |y| for (x0..x1 + 1) |x| try g.cells[y * nx + x].append(a, @intCast(k));
        }
        return g;
    }

    fn at(g: Grid, v: f64, k: usize) usize {
        const n = if (k == 0) g.nx else g.ny;
        const c = @floor((v - g.lo[k]) / g.cell);
        if (!(c >= 0)) return 0;
        return @min(n - 1, @as(usize, @intFromFloat(c)));
    }
};

fn onPlane(p: RefPlane, q: [3]f64) [2]f64 {
    const d: [3]f64 = .{ q[0] - p.origin[0], q[1] - p.origin[1], q[2] - p.origin[2] };
    return .{ dot(d, p.x), dot(d, p.y) };
}

fn dot(a: [3]f64, b: [3]f64) f64 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

fn sub(a: [3]f64, b: [3]f64) [3]f64 {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}

fn cross(a: [3]f64, b: [3]f64) [3]f64 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

/// Decals `ds` projected onto a reference's surface (`pos`, `tris`, in
/// its own frame): their triangles, in that frame, appended to `out_pos`
/// and `out_tris` (indices from `base`), each with its decal's colour in
/// `out_colour`. A triangle any corner of which misses the surface is
/// left out.
pub fn drape(a: std.mem.Allocator, pos: []const [3]f64, tris: []const [3]u32, ds: []const Decal, out_pos: *std.ArrayList([3]f64), out_tris: *std.ArrayList([3]u32), out_colour: *std.ArrayList(model.FabColour)) !void {
    var grids: std.ArrayList(Grid) = .empty;
    for (ds) |d| {
        const g = for (grids.items) |*g| {
            if (g.plane.id == d.plane.id) break g;
        } else blk: {
            try grids.append(a, try Grid.init(a, pos, tris, d.plane));
            break :blk &grids.items[grids.items.len - 1];
        };
        const n = d.plane.normal();
        for (d.tris) |t| {
            var corner: [3][3]f64 = undefined;
            const ok = for (t, 0..) |uv, k| {
                corner[k] = hit(g.*, pos, tris, n, uv) orelse break false;
            } else true;
            if (!ok) continue;
            // Facing out of the surface, towards the plane.
            const fn_ = cross(sub(corner[1], corner[0]), sub(corner[2], corner[0]));
            const flip = dot(fn_, n) < 0;
            const base: u32 = @intCast(out_pos.items.len);
            for (corner) |q| try out_pos.append(a, q);
            try out_tris.append(a, if (flip) .{ base, base + 2, base + 1 } else .{ base, base + 1, base + 2 });
            try out_colour.append(a, d.colour);
        }
    }
}

/// Where the ray from plane point (u, v) against normal `n` first meets
/// the surface, stood off it towards the plane; null if it misses.
fn hit(g: Grid, pos: []const [3]f64, tris: []const [3]u32, n: [3]f64, uv: [2]f32) ?[3]f64 {
    const p = g.plane;
    const u: f64 = uv[0];
    const v: f64 = uv[1];
    // From a little above the plane (a surface may touch it).
    var o: [3]f64 = undefined;
    for (0..3) |k| o[k] = p.origin[k] + u * p.x[k] + v * p.y[k] + n[k] * 0.5;
    const d: [3]f64 = .{ -n[0], -n[1], -n[2] };
    const cell = g.cells[g.at(v, 1) * g.nx + g.at(u, 0)];
    var best: ?f64 = null;
    for (cell.items) |ti| {
        const t = tris[ti];
        const e1 = sub(pos[t[1]], pos[t[0]]);
        const e2 = sub(pos[t[2]], pos[t[0]]);
        const pv = cross(d, e2);
        const det = dot(e1, pv);
        if (@abs(det) < 1e-12) continue;
        const inv = 1 / det;
        const tv = sub(o, pos[t[0]]);
        const bu = dot(tv, pv) * inv;
        if (bu < -1e-9 or bu > 1 + 1e-9) continue;
        const qv = cross(tv, e1);
        const bv = dot(d, qv) * inv;
        if (bv < -1e-9 or bu + bv > 1 + 1e-9) continue;
        const tt = dot(e2, qv) * inv;
        if (tt < 0) continue;
        if (best == null or tt < best.?) best = tt;
    }
    const tt = best orelse return null;
    const s = tt - stand_off;
    return .{ o[0] + d[0] * s, o[1] + d[1] * s, o[2] + d[2] * s };
}
