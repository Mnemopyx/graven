//! 3MF output for multi-colour 3D printing, straight from a part's
//! fabrication slabs (fab.slabs): each colour region of each slab becomes a
//! closed prism mesh (its faces triangulated by geom.fill, its walls from
//! the same boundary loops, so every edge is shared by exactly two
//! triangles), one mesh per colour (or per colour and slab). A part made of
//! several pieces apart from each other (tiles laid out on a sheet, say)
//! gives one object per piece, its colours the components inside it, so a
//! slicer can arrange the pieces on its plate; a part in one piece is one
//! object. The colours are 3MF base materials. No OCCT, and no 3D
//! booleans: the slabs' regions do not overlap.
//!
//! The package is a ZIP stored without compression: [Content_Types].xml,
//! _rels/.rels and 3D/3dmodel.model (3MF core specification, 2015/02).

const std = @import("std");
const zip = @import("graven_format_zip");

const fab = @import("graven_layout").fab;
const print_finish = @import("graven_layout").print_finish;
pub const finish = @import("finish.zig");
const art = @import("graven_layout").art;
const geom = @import("graven_geom");
const Allocator = std.mem.Allocator;

pub const Mesh = struct {
    vertices: []const [3]f64,
    triangles: []const [3]u32,
};

/// Curves are flattened to within this of the exact outline, mm.
pub const default_tolerance = 0.05;

/// A region swept from `z0` up to `z1` as a closed mesh, outward-facing:
/// each face (an outer contour, counter-clockwise, with the holes inside
/// it, clockwise, as geom.boolean gives them) triangulated by earcut, and
/// walls along the same rings, so faces and walls share every edge.
pub fn prism(a: Allocator, outline: geom.Region, z0: f64, z1: f64, tol: f64) Allocator.Error!Mesh {
    var b: Builder = .{ .a = a, .tol = tol };
    try b.face(outline, z1, .up);
    try b.face(outline, z0, .down);
    try b.walls(outline, z0, z1);
    return b.mesh();
}

/// A region of one colour over a height range.
pub const Band = struct { outline: geom.Region, z0: f64, z1: f64 };

/// The union of `bands` (one colour's, in order up, not overlapping in z)
/// as one closed mesh: each band's walls; at each height where bands meet,
/// faces only where one reaches past the other (the rest is inside). The
/// regions there come from exact 2D booleans over all the bands' outlines
/// at once, so every call cuts them into the same pieces and the faces meet
/// the walls edge to edge.
pub fn solid(a: Allocator, bands: []const Band, tol: f64) !Mesh {
    var b: Builder = .{ .a = a, .tol = tol };
    const inputs = try a.alloc(geom.Region, bands.len);
    for (bands, inputs) |bd, *o| o.* = bd.outline;
    const Rule = struct {
        /// Inside `in_` and (when `out` is set) outside `out`.
        in_: usize,
        out: ?usize,
        fn inside(ctx: *const anyopaque, in: []const bool) bool {
            const r: *const @This() = @ptrCast(@alignCast(ctx));
            return in[r.in_] and !(if (r.out) |o| in[o] else false);
        }
    };
    // Every region the union needs, from one pass over the bands: each
    // band's walls (its outline cut where the others' cross it), and its
    // faces below and above (what it covers that the band meeting it there
    // does not).
    var rules: std.ArrayList(Rule) = .empty;
    var heights: std.ArrayList(struct { z0: f64, z1: f64, side: ?Side }) = .empty;
    for (bands, 0..) |bd, k| {
        try rules.append(a, .{ .in_ = k, .out = null });
        try heights.append(a, .{ .z0 = bd.z0, .z1 = bd.z1, .side = null });
        const below: ?usize = if (k > 0 and @abs(bands[k - 1].z1 - bd.z0) < 1e-9) k - 1 else null;
        try rules.append(a, .{ .in_ = k, .out = below });
        try heights.append(a, .{ .z0 = bd.z0, .z1 = bd.z0, .side = .down });
        const above: ?usize = if (k + 1 < bands.len and @abs(bands[k + 1].z0 - bd.z1) < 1e-9) k + 1 else null;
        try rules.append(a, .{ .in_ = k, .out = above });
        try heights.append(a, .{ .z0 = bd.z1, .z1 = bd.z1, .side = .up });
    }
    const gen = try a.alloc(geom.boolean.Rule, rules.items.len);
    for (rules.items, gen) |*r, *g| g.* = .{ .ctx = r, .inside = Rule.inside };
    const regions = try geom.boolean.combineMany(a, inputs, gen);
    for (regions, heights.items) |reg, h| {
        if (h.side) |side| try b.face(reg, h.z0, side) else try b.walls(reg, h.z0, h.z1);
    }
    return b.mesh();
}

const Side = enum { up, down };

/// Builds a mesh from faces and walls on shared vertices.
const Builder = struct {
    a: Allocator,
    tol: f64,
    verts: std.ArrayList([3]f64) = .empty,
    index: std.AutoHashMapUnmanaged([3]u64, u32) = .empty,
    tris: std.ArrayList([3]u32) = .empty,

    fn vertex(b: *Builder, p: geom.Point, z: f64) Allocator.Error!u32 {
        const v = [3]f64{ p.x + 0.0, p.y + 0.0, z + 0.0 };
        const key = [3]u64{ @bitCast(v[0]), @bitCast(v[1]), @bitCast(v[2]) };
        const g = try b.index.getOrPut(b.a, key);
        if (!g.found_existing) {
            g.value_ptr.* = @intCast(b.verts.items.len);
            try b.verts.append(b.a, v);
        }
        return g.value_ptr.*;
    }

    fn mesh(b: *Builder) Mesh {
        return .{ .vertices = b.verts.items, .triangles = b.tris.items };
    }

    /// A region's faces at height `z`, facing up or down.
    fn face(b: *Builder, outline: geom.Region, z: f64, side: Side) Allocator.Error!void {
        const rs = try rings(b.a, outline, b.tol);
        for (rs.rings, rs.areas, 0..) |outer, ar, k| {
            if (ar <= 0) continue;
            var holes: std.ArrayList([]const geom.Point) = .empty;
            var pts: std.ArrayList(geom.Point) = .empty;
            try pts.appendSlice(b.a, outer);
            for (rs.rings, rs.owner) |ring, o| if (o == k) {
                try holes.append(b.a, ring);
                try pts.appendSlice(b.a, ring);
            };
            // Earcut can run a triangle's edge through vertices lying
            // exactly on it (its ears are tested against reflex vertices
            // only, and it drops collinear ones): split such triangles
            // there, so faces meet the walls vertex to vertex.
            const grid = try Grid.of(b.a, pts.items);
            var tris: std.ArrayList([3]geom.Point) = .empty;
            for (try geom.earcut.triangulate(b.a, outer, holes.items)) |t| {
                try splitAt(b.a, &tris, &grid, .{ pts.items[t[0]], pts.items[t[1]], pts.items[t[2]] }, 0);
            }
            for (tris.items) |tri| {
                var p = tri;
                const cross = (p[1].x - p[0].x) * (p[2].y - p[0].y) - (p[1].y - p[0].y) * (p[2].x - p[0].x);
                if (cross == 0) continue;
                if ((cross < 0) == (side == .up)) std.mem.swap(geom.Point, &p[1], &p[2]);
                try b.tris.append(b.a, .{ try b.vertex(p[0], z), try b.vertex(p[1], z), try b.vertex(p[2], z) });
            }
        }
    }

    /// A region's walls from `z0` up to `z1`: every ring has the region on
    /// its left (outer rings counter-clockwise, holes clockwise), so its
    /// right is outward.
    fn walls(b: *Builder, outline: geom.Region, z0: f64, z1: f64) Allocator.Error!void {
        const rs = try rings(b.a, outline, b.tol);
        for (rs.rings, rs.areas, rs.owner) |ring, ar, o| {
            if (ar < 0 and o == null) continue; // a hole in nothing
            for (ring, 0..) |p, i| {
                const q = ring[(i + 1) % ring.len];
                const p0 = try b.vertex(p, z0);
                const q0 = try b.vertex(q, z0);
                const q1 = try b.vertex(q, z1);
                const p1 = try b.vertex(p, z1);
                try b.tris.append(b.a, .{ p0, q0, q1 });
                try b.tris.append(b.a, .{ p0, q1, p1 });
            }
        }
    }
};

const Rings = struct {
    rings: []const []const geom.Point,
    areas: []const f64,
    /// For each hole, the smallest outer ring around it.
    owner: []const ?usize,
};

/// An outline's contours flattened into rings: each segment in a fixed
/// direction (so a piece shared by two regions gives the same points
/// either way round), repeats dropped, holes given their outer ring.
fn rings(a: Allocator, outline: geom.Region, tol: f64) Allocator.Error!Rings {
    var rs: std.ArrayList([]const geom.Point) = .empty;
    var areas: std.ArrayList(f64) = .empty;
    for (outline.wires) |ct| {
        if (ct.segments.len == 0) continue;
        var pts: std.ArrayList(geom.Point) = .empty;
        try pts.append(a, ct.segments[0].start());
        for (ct.segments) |sg| try flattenCanonical(a, &pts, sg, tol);
        var ring: std.ArrayList(geom.Point) = .empty;
        for (pts.items) |q| {
            if (ring.items.len > 0 and near(ring.items[ring.items.len - 1], q)) continue;
            try ring.append(a, q);
        }
        while (ring.items.len > 1 and near(ring.items[0], ring.items[ring.items.len - 1])) ring.items.len -= 1;
        if (ring.items.len < 3) continue;
        try rs.append(a, ring.items);
        try areas.append(a, ringArea(ring.items));
    }
    const owner = try a.alloc(?usize, rs.items.len);
    for (rs.items, areas.items, owner) |ring, ar, *o| {
        o.* = null;
        if (ar >= 0) continue;
        for (rs.items, areas.items, 0..) |other, oa, k| {
            if (oa <= 0 or !inRing(other, ring[0])) continue;
            if (o.* == null or oa < areas.items[o.*.?]) o.* = k;
        }
    }
    return .{ .rings = rs.items, .areas = areas.items, .owner = owner };
}

/// As `flatten`, but always sampled from the lesser end (by x, then y), so
/// a segment and its reverse give exactly the same points.
fn flattenCanonical(a: Allocator, pts: *std.ArrayList(geom.Point), s: geom.Segment, tol: f64) Allocator.Error!void {
    const p = s.start();
    const q = s.end();
    // (A whole circle has no lesser end: it goes counter-clockwise.)
    const forward = if (p.eql(q) and s == .arc) s.arc.sweep > 0 else p.x < q.x or (p.x == q.x and p.y <= q.y);
    if (forward) return flatten(a, pts, s, tol);
    var tmp: std.ArrayList(geom.Point) = .empty;
    try tmp.append(a, q);
    try flatten(a, &tmp, s.reversed(), tol);
    // tmp runs q .. p: append it backwards, without q (already there as the
    // previous point) and ending on p's exact value.
    var k = tmp.items.len - 1;
    while (k > 0) {
        k -= 1;
        try pts.append(a, tmp.items[k]);
    }
}

/// A face's vertices in a grid of cells, to find those on an edge.
const Grid = struct {
    cells: std.AutoHashMapUnmanaged([2]i64, std.ArrayList(geom.Point)),
    size: f64,

    fn of(a: Allocator, pts: []const geom.Point) Allocator.Error!Grid {
        var b = geom.Box.empty;
        for (pts) |p| b = b.addPoint(p);
        // About one vertex per cell on average.
        const size = @max(1e-6, @sqrt(@max(b.width() * b.height(), 1e-12) / @as(f64, @floatFromInt(@max(pts.len, 1)))) * 2);
        var g: Grid = .{ .cells = .empty, .size = size };
        for (pts) |p| {
            const e = try g.cells.getOrPut(a, g.cell(p));
            if (!e.found_existing) e.value_ptr.* = .empty;
            try e.value_ptr.append(a, p);
        }
        return g;
    }

    fn cell(g: Grid, p: geom.Point) [2]i64 {
        return .{ @intFromFloat(@floor(p.x / g.size)), @intFromFloat(@floor(p.y / g.size)) };
    }

    /// A vertex strictly inside segment p-q and on it, if any.
    fn onEdge(g: Grid, p: geom.Point, q: geom.Point) ?geom.Point {
        const c0 = g.cell(.{ .x = @min(p.x, q.x), .y = @min(p.y, q.y) });
        const c1 = g.cell(.{ .x = @max(p.x, q.x), .y = @max(p.y, q.y) });
        const dx = q.x - p.x;
        const dy = q.y - p.y;
        const len2 = dx * dx + dy * dy;
        if (len2 == 0) return null;
        var cx = c0[0];
        while (cx <= c1[0]) : (cx += 1) {
            var cy = c0[1];
            while (cy <= c1[1]) : (cy += 1) {
                const list = g.cells.get(.{ cx, cy }) orelse continue;
                for (list.items) |v| {
                    if (v.eql(p) or v.eql(q)) continue;
                    const cross = (v.x - p.x) * dy - (v.y - p.y) * dx;
                    if (@abs(cross) > 1e-12 * len2) continue;
                    const t = ((v.x - p.x) * dx + (v.y - p.y) * dy) / len2;
                    if (t > 0 and t < 1) return v;
                }
            }
        }
        return null;
    }
};

/// Appends `t`, split wherever a vertex lies on one of its edges.
/// A triangle with no area (its corners in a line) is dropped: it covers
/// nothing, and each of its corners lies on its opposite edge, so splitting
/// it would only make more of the same (two at every level, without end:
/// a pen's dashes, flattened finely, gave such slivers).
fn splitAt(a: Allocator, out: *std.ArrayList([3]geom.Point), g: *const Grid, t: [3]geom.Point, depth: usize) Allocator.Error!void {
    if (flat(t)) return;
    if (depth < 64) for (0..3) |k| {
        const p = t[k];
        const q = t[(k + 1) % 3];
        const r = t[(k + 2) % 3];
        if (g.onEdge(p, q)) |m| {
            try splitAt(a, out, g, .{ p, m, r }, depth + 1);
            try splitAt(a, out, g, .{ m, q, r }, depth + 1);
            return;
        }
    };
    try out.append(a, t);
}

/// Whether triangle `t` has no area, to rounding: twice its area within
/// 1e-12 of its longest edge's square.
fn flat(t: [3]geom.Point) bool {
    const cross = (t[1].x - t[0].x) * (t[2].y - t[0].y) - (t[1].y - t[0].y) * (t[2].x - t[0].x);
    var l2: f64 = 0;
    for (0..3) |k| {
        const dx = t[(k + 1) % 3].x - t[k].x;
        const dy = t[(k + 1) % 3].y - t[k].y;
        l2 = @max(l2, dx * dx + dy * dy);
    }
    return @abs(cross) <= 1e-12 * l2;
}

fn near(p: geom.Point, q: geom.Point) bool {
    return @abs(p.x - q.x) <= 1e-9 and @abs(p.y - q.y) <= 1e-9;
}

fn ringArea(ring: []const geom.Point) f64 {
    var s: f64 = 0;
    for (ring, 0..) |p, i| {
        const q = ring[(i + 1) % ring.len];
        s += p.x * q.y - q.x * p.y;
    }
    return s / 2;
}

fn inRing(ring: []const geom.Point, p: geom.Point) bool {
    var inside = false;
    var j = ring.len - 1;
    for (ring, 0..) |q, i| {
        const r = ring[j];
        if ((q.y > p.y) != (r.y > p.y) and q.x + (p.y - q.y) * (r.x - q.x) / (r.y - q.y) > p.x) inside = !inside;
        j = i;
    }
    return inside;
}

/// Triangles whose faces each have vertices of their own (`xyz` 3 numbers a
/// vertex, `idx` 3 a triangle: a CAD kernel's) as one mesh: vertices nearer
/// than `within` are one, and triangles that leaves without an area go.
pub fn weld(a: Allocator, xyz: []const f32, idx: []const u32, within: f64) Allocator.Error!Mesh {
    var vertices: std.ArrayList([3]f64) = .empty;
    const to = try a.alloc(u32, xyz.len / 3);
    // By cells of `within`: one as near is in the same or a neighbour.
    var cells: std.AutoHashMapUnmanaged([3]i64, std.ArrayList(u32)) = .empty;
    for (to, 0..) |*t, i| {
        const p: [3]f64 = .{ xyz[3 * i], xyz[3 * i + 1], xyz[3 * i + 2] };
        var c: [3]i64 = undefined;
        for (p, &c) |v, *k| k.* = @floor(v / within);
        t.* = found: {
            for (0..27) |n| {
                const at: [3]i64 = .{ c[0] + @as(i64, @intCast(n % 3)) - 1, c[1] + @as(i64, @intCast(n / 3 % 3)) - 1, c[2] + @as(i64, @intCast(n / 9)) - 1 };
                const there = cells.get(at) orelse continue;
                for (there.items) |k| {
                    const q = vertices.items[k];
                    if (std.math.hypot(std.math.hypot(p[0] - q[0], p[1] - q[1]), p[2] - q[2]) < within) break :found k;
                }
            }
            const k: u32 = @intCast(vertices.items.len);
            try vertices.append(a, p);
            const g = try cells.getOrPut(a, c);
            if (!g.found_existing) g.value_ptr.* = .empty;
            try g.value_ptr.append(a, k);
            break :found k;
        };
    }
    var triangles: std.ArrayList([3]u32) = .empty;
    for (0..idx.len / 3) |i| {
        const t: [3]u32 = .{ to[idx[3 * i]], to[idx[3 * i + 1]], to[idx[3 * i + 2]] };
        if (t[0] != t[1] and t[1] != t[2] and t[2] != t[0]) try triangles.append(a, t);
    }
    return .{ .vertices = vertices.items, .triangles = triangles.items };
}

/// Whether the mesh is closed and consistently oriented: every directed
/// edge appears once, and its reverse once.
pub fn closed(a: Allocator, m: Mesh) Allocator.Error!bool {
    var edges: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    defer edges.deinit(a);
    for (m.triangles) |t| for (0..3) |k| {
        const g = try edges.getOrPut(a, .{ t[k], t[(k + 1) % 3] });
        g.value_ptr.* = if (g.found_existing) g.value_ptr.* + 1 else 1;
    };
    var it = edges.iterator();
    while (it.next()) |e| {
        if (e.value_ptr.* != 1) return false;
        const back = edges.get(.{ e.key_ptr[1], e.key_ptr[0] }) orelse return false;
        if (back != 1) return false;
    }
    return true;
}

/// Its enclosed volume (divergence theorem).
pub fn volume(m: Mesh) f64 {
    var v: f64 = 0;
    for (m.triangles) |t| {
        const p = m.vertices[t[0]];
        const q = m.vertices[t[1]];
        const r = m.vertices[t[2]];
        v += p[0] * (q[1] * r[2] - q[2] * r[1]) - p[1] * (q[0] * r[2] - q[2] * r[0]) + p[2] * (q[0] * r[1] - q[1] * r[0]);
    }
    return v / 6;
}

pub const Part = struct {
    /// Its name, and its colour's name and colour.
    name: []const u8,
    colour: []const u8,
    color: art.Color,
    mesh: Mesh,
    /// The piece of the part it belongs to (`pieces`), from 0.
    piece: u32 = 0,
    /// Which of its triangles are marked fuzzy; empty: none.
    fuzzy: []const bool = &.{},
    /// Not printed: where the slicer goes by these settings instead.
    modifier: ?print_finish.Look = null,
};

/// How a part's meshes are grouped.
pub const Grouping = enum {
    /// One per colour and height band (the slabs' regions).
    bands,
    /// One per colour: the union of its bands.
    colours,
};

/// The part's meshes, grouped by `grouping`, within each of its pieces
/// (`pieces`): a mesh never spans two.
pub fn parts(a: Allocator, slabs: []const fab.Slab, tol: f64, grouping: Grouping) ![]const Part {
    const per = try pieces(a, slabs);
    var out: std.ArrayList(Part) = .empty;
    var k: u32 = 0;
    for (per) |sl| {
        const ps = try partsOf(a, sl, tol, grouping);
        if (ps.len == 0) continue;
        for (ps) |p| {
            var q = p;
            q.piece = k;
            try out.append(a, q);
        }
        k += 1;
    }
    return out.items;
}

/// The part's slabs split into its pieces: the parts of its footprint (the
/// union of every slab's regions) apart from one another, each an outer
/// contour with the holes in it, in the order the union gives them. Each
/// region's own pieces (an outer contour and its holes, exactly as they
/// are) go to the piece of the footprint holding a point inside them, so
/// the geometry is the same to the bit, only shared out. One piece: the
/// slabs as they are.
pub fn pieces(a: Allocator, slabs: []const fab.Slab) ![]const []const fab.Slab {
    var all: std.ArrayList(geom.Region) = .empty;
    for (slabs) |sl| for (sl.regions) |reg| try all.append(a, reg.outline);
    const one = try a.dupe([]const fab.Slab, &.{slabs});
    if (all.items.len == 0) return one;
    const Any = struct {
        fn inside(_: *const anyopaque, in: []const bool) bool {
            for (in) |x| if (x) return true;
            return false;
        }
    };
    const footprint = try geom.boolean.combine(a, all.items, .{ .ctx = undefined, .inside = Any.inside });
    const islands = try split(a, footprint);
    if (islands.len <= 1) return one;
    const boxes = try a.alloc(geom.Box, islands.len);
    for (islands, boxes) |isl, *b| b.* = isl.outline.bounds();
    // Each island's slabs: the same heights, each region cut down to the
    // pieces of it that lie there.
    const out = try a.alloc([]fab.Slab, islands.len);
    for (out) |*o| {
        o.* = try a.alloc(fab.Slab, slabs.len);
        for (o.*, slabs) |*d, sl| d.* = .{ .z0 = sl.z0, .z1 = sl.z1, .regions = &.{} };
    }
    const lists = try a.alloc(std.ArrayList(fab.Region), islands.len);
    for (slabs, 0..) |sl, si| {
        for (lists) |*l| l.* = .empty;
        for (sl.regions) |reg| {
            const contours = try a.alloc(std.ArrayList(geom.Wire), islands.len);
            for (contours) |*c| c.* = .empty;
            for (try split(a, reg.outline)) |pc| {
                const at = try interiorPoint(a, pc.outline);
                const k = for (islands, boxes, 0..) |isl, b, k| {
                    if (at.x < b.x0 or at.x > b.x1 or at.y < b.y0 or at.y > b.y1) continue;
                    if (geom.boolean.contains(isl.outline, at)) break k;
                } else nearest: {
                    // Not inside any (a sliver at an edge, to rounding):
                    // the island whose box is nearest.
                    var best: usize = 0;
                    var bd = std.math.inf(f64);
                    for (boxes, 0..) |b, k| {
                        const dx = @max(b.x0 - at.x, 0, at.x - b.x1);
                        const dy = @max(b.y0 - at.y, 0, at.y - b.y1);
                        if (dx * dx + dy * dy < bd) {
                            bd = dx * dx + dy * dy;
                            best = k;
                        }
                    }
                    break :nearest best;
                };
                try contours[k].appendSlice(a, pc.outline.wires);
            }
            for (contours, lists) |c, *l| if (c.items.len > 0) {
                try l.append(a, .{ .colour = reg.colour, .outline = .{ .wires = c.items } });
            };
        }
        for (lists, out) |l, o| o[si].regions = l.items;
    }
    const result = try a.alloc([]const fab.Slab, islands.len);
    for (out, result) |o, *r| r.* = o;
    return result;
}

/// An outer contour (counter-clockwise) with the holes in it.
const Island = struct { outline: geom.Region };

/// `o`'s contours grouped into islands: each outer contour with the holes
/// whose smallest outer contour around them it is (exact areas and tests).
fn split(a: Allocator, o: geom.Region) ![]const Island {
    const n = o.wires.len;
    const areas = try a.alloc(f64, n);
    const boxes = try a.alloc(geom.Box, n);
    for (o.wires, areas, boxes) |c, *ar, *b| {
        ar.* = if (c.segments.len == 0) 0 else c.signedArea();
        b.* = if (c.segments.len == 0) geom.Box.empty else c.bounds();
    }
    const index = try a.alloc(?usize, n);
    var outers: std.ArrayList(usize) = .empty;
    for (areas, index) |ar, *ix| {
        ix.* = null;
        if (ar > 0) {
            ix.* = outers.items.len;
            try outers.append(a, outers.items.len);
        }
    }
    const groups = try a.alloc(std.ArrayList(geom.Wire), outers.items.len);
    for (groups) |*g| g.* = .empty;
    for (o.wires, areas, index) |c, ar, ix| if (ix) |k| try groups[k].append(a, c) else if (ar < 0) {
        const p = c.segments[0].at(0.5);
        var owner: ?usize = null;
        var owner_area: f64 = 0;
        for (o.wires, areas, boxes, index) |oc, oa, b, oix| {
            const k = oix orelse continue;
            if (p.x < b.x0 or p.x > b.x1 or p.y < b.y0 or p.y > b.y1) continue;
            if (owner != null and oa >= owner_area) continue;
            if (!geom.boolean.contains(.{ .wires = &.{oc} }, p)) continue;
            owner = k;
            owner_area = oa;
        }
        if (owner) |k| try groups[k].append(a, c);
    };
    const out = try a.alloc(Island, groups.len);
    for (groups, out) |g, *isl| isl.* = .{ .outline = .{ .wires = g.items } };
    return out;
}

/// A point well inside `o` (an island): the centre of the largest triangle
/// of its face, flattened.
fn interiorPoint(a: Allocator, o: geom.Region) !geom.Point {
    const rs = try rings(a, o, default_tolerance);
    var best: ?geom.Point = null;
    var best_area: f64 = 0;
    for (rs.rings, rs.areas, 0..) |outer, ar, k| {
        if (ar <= 0) continue;
        var holes: std.ArrayList([]const geom.Point) = .empty;
        var pts: std.ArrayList(geom.Point) = .empty;
        try pts.appendSlice(a, outer);
        for (rs.rings, rs.owner) |ring, ow| if (ow == k) {
            try holes.append(a, ring);
            try pts.appendSlice(a, ring);
        };
        for (try geom.earcut.triangulate(a, outer, holes.items)) |t| {
            const p = pts.items[t[0]];
            const q = pts.items[t[1]];
            const r = pts.items[t[2]];
            const tri = @abs((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x));
            if (tri > best_area) {
                best_area = tri;
                best = .{ .x = (p.x + q.x + r.x) / 3, .y = (p.y + q.y + r.y) / 3 };
            }
        }
    }
    return best orelse o.wires[0].segments[0].start();
}

fn partsOf(a: Allocator, slabs: []const fab.Slab, tol: f64, grouping: Grouping) ![]const Part {
    if (grouping == .colours) return colourParts(a, slabs, tol);
    var out: std.ArrayList(Part) = .empty;
    for (slabs) |slab| for (slab.regions) |reg| {
        const mesh = try prism(a, reg.outline, slab.z0, slab.z1, tol);
        if (mesh.triangles.len == 0) continue;
        try out.append(a, .{
            .name = try std.fmt.allocPrint(a, "{s}, {d:.2} to {d:.2} mm", .{ reg.colour.name, slab.z0, slab.z1 }),
            .colour = reg.colour.name,
            .color = reg.colour.color,
            .mesh = mesh,
        });
    };
    return out.items;
}

fn colourParts(a: Allocator, slabs: []const fab.Slab, tol: f64) ![]const Part {
    var names: std.ArrayList(@import("graven_layout").model.FabColour) = .empty;
    for (slabs) |sl| for (sl.regions) |reg| {
        for (names.items) |n| {
            if (std.mem.eql(u8, n.name, reg.colour.name)) break;
        } else try names.append(a, reg.colour);
    };
    var out: std.ArrayList(Part) = .empty;
    for (names.items) |col| {
        var bands: std.ArrayList(Band) = .empty;
        for (slabs) |sl| for (sl.regions) |reg| if (std.mem.eql(u8, reg.colour.name, col.name)) {
            try bands.append(a, .{ .outline = reg.outline, .z0 = sl.z0, .z1 = sl.z1 });
        };
        const mesh = try solid(a, bands.items, tol);
        if (mesh.triangles.len == 0) continue;
        try out.append(a, .{ .name = col.name, .colour = col.name, .color = col.color, .mesh = mesh });
    }
    return out.items;
}

/// Which face of the part goes on the print bed.
pub const Bed = enum {
    /// Its lowest z, as built.
    bottom,
    /// Its highest z: turned over (half a turn about the y axis), so the
    /// top's text lies on the bed, reading mirrored from below.
    top,
};

/// `ps` turned so `bed` faces the print bed, standing on z = 0, in the same
/// place across. A rotation, not a reflection: the triangles keep their
/// facing.
pub fn orient(a: Allocator, ps: []const Part, bed: Bed) Allocator.Error![]const Part {
    var x0 = std.math.inf(f64);
    var x1 = -std.math.inf(f64);
    var z0 = std.math.inf(f64);
    var z1 = -std.math.inf(f64);
    for (ps) |p| for (p.mesh.vertices) |v| {
        x0 = @min(x0, v[0]);
        x1 = @max(x1, v[0]);
        z0 = @min(z0, v[2]);
        z1 = @max(z1, v[2]);
    };
    const out = try a.alloc(Part, ps.len);
    for (ps, out) |p, *o| {
        const vs = try a.alloc([3]f64, p.mesh.vertices.len);
        for (p.mesh.vertices, vs) |v, *w| w.* = switch (bed) {
            .bottom => .{ v[0], v[1], v[2] - z0 },
            .top => .{ x0 + x1 - v[0], v[1], z1 - v[2] },
        };
        o.* = p;
        o.mesh = .{ .vertices = vs, .triangles = p.mesh.triangles };
    }
    return out;
}

/// A 3MF package of `parts`: one object named `name` when they are one
/// piece; otherwise one object a piece, "`name` 1", "`name` 2" …, each
/// its own build item (a slicer arranges them apart).
pub fn package(a: Allocator, name: []const u8, ps: []const Part) ![]u8 {
    return packageNamed(a, name, ps, &.{});
}

/// A document's metadata in 3MF's standard names (empty: not written):
/// what slicers and printer sites read.
pub const Meta = struct {
    title: []const u8 = "",
    designer: []const u8 = "",
    description: []const u8 = "",
    copyright: []const u8 = "",
    license_terms: []const u8 = "",
    /// ISO 8601 dates (`2026-12-21`).
    creation_date: []const u8 = "",
    modification_date: []const u8 = "",
};

/// `package` with the document's metadata.
pub fn packageMeta(a: Allocator, name: []const u8, ps: []const Part, meta: Meta) ![]u8 {
    return packageNamedMeta(a, name, ps, &.{}, meta);
}

/// The same, each piece (`Part.piece`) named by `piece_names` where it
/// gives one (a bed's copies: plan 9).
pub fn packageNamed(a: Allocator, name: []const u8, ps: []const Part, piece_names: []const []const u8) ![]u8 {
    return packageNamedMeta(a, name, ps, piece_names, .{});
}

pub fn packageNamedMeta(a: Allocator, name: []const u8, ps: []const Part, piece_names: []const []const u8, meta: Meta) ![]u8 {
    const model_xml = try modelXml(a, name, ps, piece_names, meta, null);
    // (Stored: deflating a large mesh takes longer than making it.)
    return zip.write(a, &.{
        .{ .name = "[Content_Types].xml", .data = content_types, .deflate = false },
        .{ .name = "_rels/.rels", .data = rels, .deflate = false },
        .{ .name = "3D/3dmodel.model", .data = model_xml, .deflate = false },
    });
}

/// How a slicer is told which filament each mesh is printed in.
pub const Reads = enum {
    /// Bambu Studio and OrcaSlicer: by the mesh.
    parts,
    /// PrusaSlicer: by the triangles, counted through a piece's meshes.
    ranges,
};

fn filamentOf(p: Part, colours: []const []const u8) usize {
    for (colours, 1..) |c, n| if (std.mem.eql(u8, c, p.colour)) return n;
    return 1;
}

/// `packageFilaments` for PrusaSlicer (`Metadata/Slic3r_PE_model.config`),
/// which makes an object of its own of every mesh, a component too: so each
/// piece is one mesh here, and each of its parts a run of its triangles.
fn packageRanges(a: Allocator, name: []const u8, ps: []const Part, piece_names: []const []const u8, colours: []const []const u8, wholes: []const finish.Whole, meta: Meta) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<config>\n");
    var count: u32 = 0;
    for (ps) |p| count = @max(count, p.piece + 1);
    const whole = try a.alloc(Part, count);
    for (0..count) |k| {
        const title = if (k < piece_names.len) piece_names[k] else name;
        // (Numbered as `modelXml` numbers the meshes.)
        try w.print("<object id=\"{d}\" instances_count=\"1\">\n<metadata type=\"object\" key=\"name\" value=\"", .{k + 2});
        try xmlText(w, title);
        try w.writeAll("\"/>\n");
        if (k < wholes.len) try finish.object(w, .ranges, wholes[k]);
        const one = &whole[k];
        one.* = .{ .name = title, .colour = "", .color = .hex("#000000"), .mesh = undefined, .piece = @intCast(k) };
        var vertices: std.ArrayList([3]f64) = .empty;
        var triangles: std.ArrayList([3]u32) = .empty;
        var fuzzy: std.ArrayList(bool) = .empty;
        var any = false;
        for (ps) |p| if (p.piece == k) {
            any = any or p.fuzzy.len > 0;
            if (p.fuzzy.len > 0) try fuzzy.appendSlice(a, p.fuzzy) else try fuzzy.appendNTimes(a, false, p.mesh.triangles.len);
            if (vertices.items.len == 0) {
                one.colour = p.colour;
                one.color = p.color;
            }
            const base: u32 = @intCast(vertices.items.len);
            try vertices.appendSlice(a, p.mesh.vertices);
            for (p.mesh.triangles) |t| try triangles.append(a, .{ t[0] + base, t[1] + base, t[2] + base });
        };
        one.mesh = .{ .vertices = vertices.items, .triangles = triangles.items };
        if (any) one.fuzzy = fuzzy.items;
        var from: usize = 0;
        for (ps) |p| if (p.piece == k and p.mesh.triangles.len > 0) {
            try w.print("<volume firstid=\"{d}\" lastid=\"{d}\">\n<metadata type=\"volume\" key=\"name\" value=\"", .{ from, from + p.mesh.triangles.len - 1 });
            try xmlText(w, p.name);
            try w.print("\"/>\n<metadata type=\"volume\" key=\"volume_type\" value=\"{s}\"/>\n", .{if (p.modifier != null) "ParameterModifier" else "ModelPart"});
            if (p.modifier) |l| try finish.look(w, .ranges, "volume", l) else try w.print("<metadata type=\"volume\" key=\"extruder\" value=\"{d}\"/>\n", .{filamentOf(p, colours)});
            try w.writeAll("</volume>\n");
            from += p.mesh.triangles.len;
        };
        try w.writeAll("</object>\n");
    }
    try w.writeAll("</config>\n");
    return zip.write(a, &.{
        .{ .name = "[Content_Types].xml", .data = content_types, .deflate = false },
        .{ .name = "_rels/.rels", .data = rels, .deflate = false },
        .{ .name = "3D/3dmodel.model", .data = try modelXml(a, name, whole, piece_names, meta, .ranges), .deflate = false },
        .{ .name = "Metadata/Slic3r_PE_model.config", .data = out.written(), .deflate = false },
    });
}

/// The same for a slicer's command line: with `Metadata/model_settings.config`,
/// where Bambu Studio and OrcaSlicer read which filament each mesh is
/// printed in (they pass over 3MF's own colours there): the `n`th colour, in
/// the order of `colours`, by the `n`th filament. `wholes`: each piece's
/// finish, where it has one.
pub fn packageFilaments(a: Allocator, name: []const u8, ps: []const Part, piece_names: []const []const u8, colours: []const []const u8, wholes: []const finish.Whole, meta: Meta, for_: Reads) ![]u8 {
    if (for_ == .ranges) return packageRanges(a, name, ps, piece_names, colours, wholes, meta);
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<config>\n");
    var count: u32 = 0;
    for (ps) |p| count = @max(count, p.piece + 1);
    for (0..count) |k| {
        // (Numbered as `modelXml` numbers them.)
        try w.print("<object id=\"{d}\">\n<metadata key=\"name\" value=\"", .{ps.len + 2 + k});
        try xmlText(w, if (k < piece_names.len) piece_names[k] else name);
        try w.writeAll("\"/>\n<metadata key=\"extruder\" value=\"1\"/>\n");
        if (k < wholes.len) try finish.object(w, .parts, wholes[k]);
        for (ps, 0..) |p, i| if (p.piece == k) {
            try w.print("<part id=\"{d}\" subtype=\"{s}\">\n<metadata key=\"name\" value=\"", .{ i + 2, if (p.modifier != null) "modifier_part" else "normal_part" });
            try xmlText(w, p.name);
            try w.writeAll("\"/>\n");
            if (p.modifier) |l| try finish.look(w, .parts, "part", l) else try w.print("<metadata key=\"extruder\" value=\"{d}\"/>\n", .{filamentOf(p, colours)});
            try w.writeAll("</part>\n");
        };
        try w.writeAll("</object>\n");
    }
    try w.writeAll("</config>\n");
    return zip.write(a, &.{
        .{ .name = "[Content_Types].xml", .data = content_types, .deflate = false },
        .{ .name = "_rels/.rels", .data = rels, .deflate = false },
        .{ .name = "3D/3dmodel.model", .data = try modelXml(a, name, ps, piece_names, meta, .parts), .deflate = false },
        .{ .name = "Metadata/model_settings.config", .data = out.written(), .deflate = false },
    });
}

const content_types =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>
    \\
;

const rels =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>
    \\
;

/// `for_`: the slicer whose marks for fuzzy triangles it carries.
fn modelXml(a: Allocator, name: []const u8, ps: []const Part, piece_names: []const []const u8, meta: Meta, for_: ?Reads) ![]u8 {
    // A triangle marked whole, in the slicers' code for how one is divided.
    const mark: []const u8 = if (for_) |f| switch (f) {
        .parts => " paint_fuzzy_skin=\"4\"",
        .ranges => " slic3rpe:fuzzy_skin=\"4\"",
    } else "";
    const marks = for (ps) |p| {
        if (p.fuzzy.len > 0) break true;
    } else false;
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
    );
    if (marks and for_ == .ranges) {
        try w.writeAll(" xmlns:slic3rpe=\"http://schemas.slic3r.org/3mf/2017/06\">\n<metadata name=\"slic3rpe:FuzzySkinPaintingVersion\">1</metadata>\n");
    } else try w.writeAll(">\n");
    try w.writeAll("<metadata name=\"Application\">Graven</metadata>\n");
    inline for (.{ .{ "Title", "title" }, .{ "Designer", "designer" }, .{ "Description", "description" }, .{ "Copyright", "copyright" }, .{ "LicenseTerms", "license_terms" }, .{ "CreationDate", "creation_date" }, .{ "ModificationDate", "modification_date" } }) |f| {
        const v = @field(meta, f[1]);
        if (v.len > 0) {
            try w.writeAll("<metadata name=\"" ++ f[0] ++ "\">");
            try xmlText(w, v);
            try w.writeAll("</metadata>\n");
        }
    }
    try w.writeAll("<resources>\n");
    // The colours, in the order they first appear.
    var colours: std.ArrayList(Part) = .empty;
    for (ps) |p| {
        for (colours.items) |c| {
            if (std.mem.eql(u8, c.colour, p.colour)) break;
        } else try colours.append(a, p);
    }
    try w.writeAll("<basematerials id=\"1\">\n");
    for (colours.items) |c| {
        try w.writeAll("<base name=\"");
        try xmlText(w, c.colour);
        try w.print("\" displaycolor=\"#{X:0>2}{X:0>2}{X:0>2}FF\"/>\n", .{ c.color.r, c.color.g, c.color.b });
    }
    try w.writeAll("</basematerials>\n");
    for (ps, 0..) |p, i| {
        const pindex = for (colours.items, 0..) |c, k| {
            if (std.mem.eql(u8, c.colour, p.colour)) break k;
        } else 0;
        try w.print("<object id=\"{d}\" type=\"model\" pid=\"1\" pindex=\"{d}\" name=\"", .{ i + 2, pindex });
        try xmlText(w, p.name);
        try w.writeAll("\"><mesh><vertices>\n");
        for (p.mesh.vertices) |v| try w.print("<vertex x=\"{d:.6}\" y=\"{d:.6}\" z=\"{d:.6}\"/>\n", .{ v[0], v[1], v[2] });
        try w.writeAll("</vertices><triangles>\n");
        for (p.mesh.triangles, 0..) |t, n| try w.print("<triangle v1=\"{d}\" v2=\"{d}\" v3=\"{d}\"{s}/>\n", .{ t[0], t[1], t[2], if (n < p.fuzzy.len and p.fuzzy[n]) mark else "" });
        try w.writeAll("</triangles></mesh></object>\n");
    }
    var count: u32 = 0;
    for (ps) |p| count = @max(count, p.piece + 1);
    // One object a piece, its meshes its components.
    const first: usize = ps.len + 2;
    for (0..count) |k| {
        try w.print("<object id=\"{d}\" type=\"model\" name=\"", .{first + k});
        if (k < piece_names.len) {
            try xmlText(w, piece_names[k]);
        } else {
            try xmlText(w, name);
            if (count > 1) try w.print(" {d}", .{k + 1});
        }
        try w.writeAll("\"><components>\n");
        for (ps, 0..) |p, i| if (p.piece == k) try w.print("<component objectid=\"{d}\"/>\n", .{i + 2});
        try w.writeAll("</components></object>\n");
    }
    try w.writeAll("</resources>\n<build>\n");
    for (0..count) |k| try w.print("<item objectid=\"{d}\"/>\n", .{first + k});
    try w.writeAll("</build>\n</model>\n");
    return out.toOwnedSlice();
}

fn xmlText(w: *std.Io.Writer, s: []const u8) !void {
    for (s) |ch| switch (ch) {
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '"' => try w.writeAll("&quot;"),
        else => try w.writeByte(ch),
    };
}

/// Appends the points after `s`'s start, chords within `tol` of the curve.
fn flatten(a: Allocator, pts: *std.ArrayList(geom.Point), s: geom.Segment, tol: f64) !void {
    const n: usize = switch (s) {
        .line => 1,
        .arc => |ar| @max(2, ar.steps(tol)),
        .conic => |c| blk: {
            if (!(c.w > 0 and c.w < 1)) break :blk 16;
            const e = c.ellipse();
            const r = @max(@sqrt(e.a.x * e.a.x + e.a.y * e.a.y), @sqrt(e.b.x * e.b.x + e.b.y * e.b.y));
            const step = 2 * std.math.acos(@max(0, 1 - tol / @max(r, 1e-12)));
            break :blk @max(2, @min(256, @as(usize, @intFromFloat(@ceil(2 * e.half / @max(step, 1e-6))))));
        },
        .quad => |p| blk: {
            const dev = 0.25 * @sqrt(sq(p[0].x - 2 * p[1].x + p[2].x) + sq(p[0].y - 2 * p[1].y + p[2].y));
            break :blk @max(1, @min(256, @as(usize, @intFromFloat(@ceil(@sqrt(dev / tol))))));
        },
        .cubic => |p| blk: {
            const d1 = @sqrt(sq(p[0].x - 2 * p[1].x + p[2].x) + sq(p[0].y - 2 * p[1].y + p[2].y));
            const d2 = @sqrt(sq(p[1].x - 2 * p[2].x + p[3].x) + sq(p[1].y - 2 * p[2].y + p[3].y));
            break :blk @max(1, @min(256, @as(usize, @intFromFloat(@ceil(@sqrt(0.75 * @max(d1, d2) / tol))))));
        },
    };
    for (1..n) |i| try pts.append(a, s.at(@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
    // The end exactly, so contours close on their first point.
    try pts.append(a, s.end());
}

fn sq(x: f64) f64 {
    return x * x;
}

const testing = std.testing;

test "a region with a round hole as a closed prism: watertight, outward, its volume" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const square = [_]geom.Segment{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 20, .y = 0 } } },
        .{ .line = .{ .{ .x = 20, .y = 0 }, .{ .x = 20, .y = 10 } } },
        .{ .line = .{ .{ .x = 20, .y = 10 }, .{ .x = 0, .y = 10 } } },
        .{ .line = .{ .{ .x = 0, .y = 10 }, .{ .x = 0, .y = 0 } } },
    };
    var buf: [4]geom.Segment = undefined;
    const hole_ccw = geom.arc(.{ .x = 5, .y = 5 }, 2, 0, 2 * std.math.pi, &buf);
    var hole: [4]geom.Segment = undefined;
    for (hole_ccw, 0..) |s, i| hole[hole_ccw.len - 1 - i] = s.reversed();
    const contours = [_]geom.Wire{ .{ .segments = &square }, .{ .segments = hole[0..hole_ccw.len] } };
    const m = try prism(a, .{ .wires = &contours }, 0, 2, default_tolerance);
    try testing.expect(try closed(a, m));
    // Within the flattening of the circle (chords inside it).
    const exact = (200 - std.math.pi * 4) * 2;
    const v = volume(m);
    try testing.expect(v > exact and v - exact < 2 * std.math.pi * 2 * default_tolerance * 2);

    // And as a package: a ZIP with the three parts, stored.
    const ps = [_]Part{.{ .name = "plate, 0 to 2 mm", .colour = "black", .color = .hex("#1e1e1e"), .mesh = m }};
    const pkg = try package(a, "Plate", &ps);
    try testing.expectEqual(@as(u32, 0x04034b50), std.mem.readInt(u32, pkg[0..4], .little));
    try testing.expect(std.mem.indexOf(u8, pkg, "3D/3dmodel.model") != null);
    try testing.expect(std.mem.indexOf(u8, pkg, "displaycolor=\"#1E1E1EFF\"") != null);
    try testing.expectEqual(@as(u32, 0x06054b50), std.mem.readInt(u32, pkg[pkg.len - 22 ..][0..4], .little));
}



test "colours as runs of one mesh, for PrusaSlicer" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m: Mesh = .{ .vertices = &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } }, .triangles = &.{ .{ 0, 2, 1 }, .{ 0, 1, 3 }, .{ 1, 2, 3 }, .{ 0, 3, 2 } } };
    const pkg = try packageFilaments(a, "Bed", &.{
        .{ .name = "black", .colour = "black", .color = .hex("#000000"), .mesh = m },
        .{ .name = "gold", .colour = "gold", .color = .hex("#c8961e"), .mesh = m },
    }, &.{"Plate"}, &.{ "black", "gold" }, &.{}, .{}, .ranges);
    try testing.expectEqual(1, std.mem.count(u8, pkg, "<mesh>"));
    try testing.expect(std.mem.indexOf(u8, pkg, "v1=\"4\" v2=\"6\" v3=\"5\"") != null);
    try testing.expect(std.mem.indexOf(u8, pkg, "<object id=\"2\" instances_count") != null);
    try testing.expect(std.mem.indexOf(u8, pkg, "<volume firstid=\"4\" lastid=\"7\">") != null);
}

test "holes along one line (glyphs on a baseline): faces split there, the mesh closed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var contours: std.ArrayList(geom.Wire) = .empty;
    const Rect = struct {
        fn ring(al: Allocator, x0: f64, y0: f64, x1: f64, y1: f64, ccw: bool) ![]const geom.Segment {
            const pts = [4]geom.Point{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
            const segs = try al.alloc(geom.Segment, 4);
            for (0..4) |i| {
                const p = if (ccw) pts[i] else pts[(4 - i) % 4];
                const q = if (ccw) pts[(i + 1) % 4] else pts[(3 - i + 4) % 4];
                segs[i] = .{ .line = .{ p, q } };
            }
            return segs;
        }
    };
    try contours.append(a, .{ .segments = try Rect.ring(a, 0, 0, 40, 10, true) });
    // Six holes standing on y = 3, as letters on a baseline.
    for (0..6) |i| {
        const x: f64 = 3 + @as(f64, @floatFromInt(i)) * 6;
        try contours.append(a, .{ .segments = try Rect.ring(a, x, 3, x + 3, 3 + @as(f64, @floatFromInt(i % 3 + 2)), false) });
    }
    const m = try prism(a, .{ .wires = contours.items }, 1.4, 2, default_tolerance);
    try testing.expect(try closed(a, m));
    var holes: f64 = 0;
    for (0..6) |i| holes += 3 * @as(f64, @floatFromInt(i % 3 + 2));
    try testing.expectApproxEqAbs((400 - holes) * 0.6, volume(m), 1e-9);
}


test "one colour's bands as one closed solid, and turned over onto its top" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rect = struct {
        fn ring(al: Allocator, x0: f64, y0: f64, x1: f64, y1: f64, ccw: bool) ![]const geom.Segment {
            const c = [4]geom.Point{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
            const segs = try al.alloc(geom.Segment, 4);
            for (0..4) |i| segs[i] = if (ccw) .{ .line = .{ c[i], c[(i + 1) % 4] } } else .{ .line = .{ c[(4 - i) % 4], c[(3 - i + 4) % 4] } };
            return segs;
        }
    }.ring;
    // A plate 20 x 10, 0 to 1.4 whole; 1.4 to 2 with a pocket (an inlay's
    // place) and a round hole through both.
    var buf: [4]geom.Segment = undefined;
    const ccw = geom.arc(.{ .x = 15, .y = 5 }, 2, 0, 2 * std.math.pi, &buf);
    var hole: [4]geom.Segment = undefined;
    for (ccw, 0..) |sg, i| hole[ccw.len - 1 - i] = sg.reversed();
    const low = try a.dupe(geom.Wire, &.{ .{ .segments = try rect(a, 0, 0, 20, 10, true) }, .{ .segments = hole[0..ccw.len] } });
    const high = try a.dupe(geom.Wire, &.{ .{ .segments = try rect(a, 0, 0, 20, 10, true) }, .{ .segments = hole[0..ccw.len] }, .{ .segments = try rect(a, 3, 3, 8, 6, false) } });
    const bands = [_]Band{ .{ .outline = .{ .wires = low }, .z0 = 0, .z1 = 1.4 }, .{ .outline = .{ .wires = high }, .z0 = 1.4, .z1 = 2 } };
    const m = try solid(a, &bands, default_tolerance);
    try testing.expect(try closed(a, m));
    const lo = try prism(a, bands[0].outline, 0, 1.4, default_tolerance);
    const hi = try prism(a, bands[1].outline, 1.4, 2, default_tolerance);
    // The same within the curves' flattening (the union's arcs are cut
    // by the 2D booleans, so flattened at other points).
    try testing.expectApproxEqAbs(volume(lo) + volume(hi), volume(m), 2 * std.math.pi * 2 * default_tolerance * 2);
    // The true volume, the hole's circle flattened finely.
    try testing.expectApproxEqAbs((200 - std.math.pi * 4) * 2 - 15 * 0.6, volume(try solid(a, &bands, 0.001)), 0.05);

    // Turned over: still closed and facing out, standing on z = 0.
    const ps = [_]Part{.{ .name = "black", .colour = "black", .color = .hex("#000000"), .mesh = m }};
    const flipped = try orient(a, &ps, .top);
    try testing.expect(try closed(a, flipped[0].mesh));
    try testing.expectApproxEqAbs(volume(m), volume(flipped[0].mesh), 1e-9);
    var zmin = std.math.inf(f64);
    for (flipped[0].mesh.vertices) |v| zmin = @min(zmin, v[2]);
    try testing.expectEqual(@as(f64, 0), zmin);
}

test "a part in two pieces apart: one object a piece, its colours inside it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rect = struct {
        fn ring(al: Allocator, x0: f64, y0: f64, x1: f64, y1: f64, ccw: bool) !geom.Wire {
            const c = [4]geom.Point{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
            const segs = try al.alloc(geom.Segment, 4);
            for (0..4) |i| segs[i] = if (ccw) .{ .line = .{ c[i], c[(i + 1) % 4] } } else .{ .line = .{ c[(4 - i) % 4], c[(3 - i + 4) % 4] } };
            return .{ .segments = segs };
        }
    }.ring;
    // Two tiles 10 apart, each white with a black inlay on top: one region
    // of each colour spans both tiles, as a slab's boolean gives it.
    const black: @import("graven_layout").model.FabColour = .{ .name = "black", .color = .hex("#000000") };
    const white: @import("graven_layout").model.FabColour = .{ .name = "white", .color = .hex("#ffffff") };
    const base = geom.Region{ .wires = try a.dupe(geom.Wire, &.{ try rect(a, 0, 0, 10, 10, true), try rect(a, 20, 0, 30, 10, true) }) };
    const pocketed = geom.Region{ .wires = try a.dupe(geom.Wire, &.{ try rect(a, 0, 0, 10, 10, true), try rect(a, 3, 3, 7, 7, false), try rect(a, 20, 0, 30, 10, true), try rect(a, 23, 3, 27, 7, false) }) };
    const inlay = geom.Region{ .wires = try a.dupe(geom.Wire, &.{ try rect(a, 3, 3, 7, 7, true), try rect(a, 23, 3, 27, 7, true) }) };
    const slabs = [_]fab.Slab{
        .{ .z0 = 0, .z1 = 1, .regions = &.{.{ .colour = white, .outline = base }} },
        .{ .z0 = 1, .z1 = 2, .regions = &.{ .{ .colour = white, .outline = pocketed }, .{ .colour = black, .outline = inlay } } },
    };
    const ps = try parts(a, &slabs, default_tolerance, .colours);
    try testing.expectEqual(@as(usize, 4), ps.len);
    var vol = [2]f64{ 0, 0 };
    for (ps) |p| {
        try testing.expect(try closed(a, p.mesh));
        vol[p.piece] += volume(p.mesh);
        // Each mesh lies within its own tile.
        for (p.mesh.vertices) |v| try testing.expect((v[0] < 15) == (p.piece == 0));
    }
    try testing.expectApproxEqAbs(@as(f64, 200), vol[0], 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 200), vol[1], 1e-9);
    const pkg = try package(a, "Tiles", ps);
    try testing.expect(std.mem.indexOf(u8, pkg, "name=\"Tiles 1\"") != null);
    try testing.expect(std.mem.indexOf(u8, pkg, "name=\"Tiles 2\"") != null);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, pkg, "<item "));
}

test "a stepped hole: closed, its outline shared by every band and flattened once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Disc = struct {
        fn of(al: Allocator, r: f64) !geom.Region {
            const segs = try al.dupe(geom.Segment, &.{.{ .arc = geom.Arc.circle(.{ .x = 45, .y = 12 }, r, 0, 2 * std.math.pi) }});
            return .{ .wires = try al.dupe(geom.Wire, &.{.{ .segments = segs }}) };
        }
    };
    var bands: [8]Band = undefined;
    for (&bands, 0..) |*b, k| {
        const z: f64 = @floatFromInt(k);
        b.* = .{ .outline = try geom.boolean.cut(a, try Disc.of(a, 20), &.{try Disc.of(a, 2 + 0.1 * z)}), .z0 = z, .z1 = z + 1 };
    }
    const m = try solid(a, &bands, 0.05);
    try testing.expect(try closed(a, m));
    try testing.expect(m.triangles.len < 2000);
}
