//! Faces of what a 3D view shows, picked and named the same way for every
//! object in it (the owner, 2026-12-09: "Face selection in 3D needs a
//! general implementation, and projection should use that code as well").
//!
//! A built mesh (`mesh_jobs`) records which object each run of its
//! triangles came from (`Owned`: a panel, a generated object, a 3D
//! reference on a tile, the canvas's plane). A face is a run's triangles
//! joined through shared vertices: OCCT meshes every face with vertices of
//! its own, so that is its faces exactly; a mesh file (STL, 3MF) shares
//! them across the body, so there a face is a region of facets turning
//! less than a degree from one to the next. A face is named by its object
//! and its number among that object's faces (`FaceRef`), which holds while
//! the object's shape does. The pick, the face's triangles, its measures
//! and its tint are here; the click that chooses one, the Project plane
//! onto surface tool and anything else that takes a face use them.
const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const v3 = layout.geom.v3;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const camera3d = @import("camera3d.zig");
const mesh_jobs = @import("mesh_jobs.zig");
const doc = @import("../doc.zig");
const ref_planes = @import("ref_planes.zig");
const canvas_paint = @import("../canvas/paint.zig");

/// What a run of a mesh's triangles was made from.
pub const Owner = union(enum) {
    panel: ObjectId,
    generated: ObjectId,
    /// A 3D model placed in a space (`PlacedModel`).
    model: ObjectId,
    /// A 3D reference as a tile carries it.
    reference: struct { reference: ObjectId, tile: ObjectId },
    /// A 3D piece laid out on a bed, by its tile.
    piece: ObjectId,
    /// The sheet a plan cuts parts from (`sheet_cut`), by its operation.
    sheet: usize,
    /// The canvas's plane under everything.
    plane,
};

/// A run of a mesh's triangles and what made them. `by_normal`: its
/// vertices are shared across faces (a mesh file), so faces are told
/// apart by how the facets turn.
pub const Owned = struct { owner: Owner, tris: [2]usize, by_normal: bool = false };

/// A face: its object, and its number among that object's faces (in the
/// order the mesh holds them).
pub const FaceRef = struct { owner: Owner, face: u32 };

/// A face under a point: which, the triangle hit, the point and the
/// triangle's normal (unit, outward).
pub const Hit = struct { face: FaceRef, tri: usize, p: [3]f64, n: [3]f64 };

/// What a pick may land on.
pub const Filter = struct {
    plane: bool = false,
    panels: bool = true,
    generated: bool = true,
    references: bool = true,

    fn takes(f: Filter, o: Owner) bool {
        return switch (o) {
            .panel => f.panels,
            .generated => f.generated,
            .reference, .model, .piece => f.references,
            .plane, .sheet => f.plane,
        };
    }
};

/// A built mesh with its owners: what every function here reads.
pub const Shown = struct { mesh: occt3d.Mesh, owners: []const Owned, frames: []const mesh_jobs.Frame = &.{} };

/// The faces of a shown mesh: each triangle's face number within its
/// owner, and its owner's index. Kept for the last few meshes.
const Faces = struct { key: [3]usize = .{ 0, 0, 0 }, face_of: []u32 = &.{}, owner_of: []u32 = &.{} };
var face_cache: [4]Faces = @splat(.{});
var face_next: usize = 0;

fn keyOf(s: Shown) [3]usize {
    return .{ @intFromPtr(s.mesh.tris.ptr), s.mesh.tris.len, @intFromPtr(s.owners.ptr) };
}

fn find(parent: []u32, i: u32) u32 {
    var x = i;
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

fn join(parent: []u32, a: u32, b: u32) void {
    const ra = find(parent, a);
    const rb = find(parent, b);
    if (ra != rb) parent[@max(ra, rb)] = @min(ra, rb);
}

fn triNormal(ms: occt3d.Mesh, t: [3]u32) [3]f64 {
    const p0 = v3.from32(ms.pos[t[0]]);
    return v3.unit(v3.cross(v3.sub(v3.from32(ms.pos[t[1]]), p0), v3.sub(v3.from32(ms.pos[t[2]]), p0)));
}

/// The faces of `s` (worked out once a mesh).
fn facesOf(s: Shown) ?*const Faces {
    const key = keyOf(s);
    for (&face_cache) |*f| if (std.mem.eql(usize, &f.key, &key)) return f;
    const gpa = std.heap.c_allocator;
    const ms = s.mesh;
    const face_of = gpa.alloc(u32, ms.tris.len) catch return null;
    const owner_of = gpa.alloc(u32, ms.tris.len) catch {
        gpa.free(face_of);
        return null;
    };
    @memset(owner_of, std.math.maxInt(u32));
    @memset(face_of, std.math.maxInt(u32));
    const parent = gpa.alloc(u32, ms.tris.len) catch {
        gpa.free(face_of);
        gpa.free(owner_of);
        return null;
    };
    defer gpa.free(parent);
    for (parent, 0..) |*p, i| p.* = @intCast(i);
    // Triangles joined by a vertex they share (by_normal: by an edge, the
    // two turning less than a degree).
    var first_at: std.AutoHashMapUnmanaged(u32, u32) = .empty;
    defer first_at.deinit(gpa);
    var edge_at: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    defer edge_at.deinit(gpa);
    const cos1 = @cos(std.math.degreesToRadians(1.0));
    for (s.owners, 0..) |ow, oi| {
        first_at.clearRetainingCapacity();
        edge_at.clearRetainingCapacity();
        const hi = @min(ow.tris[1], ms.tris.len);
        var ti = ow.tris[0];
        while (ti < hi) : (ti += 1) {
            owner_of[ti] = @intCast(oi);
            const t = ms.tris[ti];
            if (ow.by_normal) {
                for (0..3) |q| {
                    const a = t[q];
                    const b = t[(q + 1) % 3];
                    const e: [2]u32 = .{ @min(a, b), @max(a, b) };
                    const got = edge_at.getOrPut(gpa, e) catch continue;
                    if (got.found_existing) {
                        if (v3.dot(triNormal(ms, t), triNormal(ms, ms.tris[got.value_ptr.*])) > cos1) join(parent, @intCast(ti), got.value_ptr.*);
                    } else got.value_ptr.* = @intCast(ti);
                }
            } else for (t) |vi| {
                const got = first_at.getOrPut(gpa, vi) catch continue;
                if (got.found_existing) join(parent, @intCast(ti), got.value_ptr.*) else got.value_ptr.* = @intCast(ti);
            }
        }
        joinIslands(gpa, ms, parent, ow.tris[0], hi);
        // Numbered in the order the mesh holds them.
        var number: std.AutoHashMapUnmanaged(u32, u32) = .empty;
        defer number.deinit(gpa);
        ti = ow.tris[0];
        while (ti < hi) : (ti += 1) {
            const r = find(parent, @intCast(ti));
            const got = number.getOrPut(gpa, r) catch continue;
            if (!got.found_existing) got.value_ptr.* = number.count() - 1;
            face_of[ti] = got.value_ptr.*;
        }
    }
    const slot = &face_cache[face_next];
    face_next = (face_next + 1) % face_cache.len;
    if (slot.face_of.len > 0) gpa.free(slot.face_of);
    if (slot.owner_of.len > 0) gpa.free(slot.owner_of);
    slot.* = .{ .key = key, .face_of = face_of, .owner_of = owner_of };
    return slot;
}

/// A flat face's islands made part of it: faces of the same object in the
/// same plane that lie inside its outer boundary (a letter's counter left
/// standing by an engraving round it, the panel's surface inside a ring).
/// The mesh keeps them apart (OCCT makes each its own face), but they are
/// one surface to whoever points at it: hovered, chosen and measured whole.
/// `parent`: the union-find over triangles `lo..hi`, joined further.
fn joinIslands(gpa: std.mem.Allocator, ms: occt3d.Mesh, parent: []u32, lo: usize, hi: usize) void {
    const Comp = struct {
        root: u32,
        n: [3]f64,
        d: f64,
        flat: bool = true,
        /// The plane's two in-plane axes (indices into x, y, z).
        ax: [2]u8 = .{ 0, 1 },
        box: [4]f64 = .{ std.math.inf(f64), std.math.inf(f64), -std.math.inf(f64), -std.math.inf(f64) },
        /// The outer boundary's edges (vertex pairs), its box.
        outer: []const [2]u32 = &.{},
        obox: [4]f64 = .{ 0, 0, 0, 0 },
        tris: std.ArrayList(u32) = .empty,
    };
    var comps: std.ArrayList(Comp) = .empty;
    defer {
        for (comps.items) |*c| {
            c.tris.deinit(gpa);
            gpa.free(c.outer);
        }
        comps.deinit(gpa);
    }
    var at: std.AutoHashMapUnmanaged(u32, u32) = .empty;
    defer at.deinit(gpa);
    var ti = lo;
    while (ti < hi) : (ti += 1) {
        const t = ms.tris[ti];
        const n = triNormal(ms, t);
        if (!std.math.isFinite(n[0])) continue;
        const r = find(parent, @intCast(ti));
        const got = at.getOrPut(gpa, r) catch return;
        if (!got.found_existing) {
            got.value_ptr.* = @intCast(comps.items.len);
            comps.append(gpa, .{ .root = r, .n = n, .d = v3.dot(n, v3.from32(ms.pos[t[0]])) }) catch return;
        }
        const c = &comps.items[got.value_ptr.*];
        c.tris.append(gpa, @intCast(ti)) catch return;
        if (v3.dot(n, c.n) < 1 - 1e-6) c.flat = false;
        for (t) |vi| if (@abs(v3.dot(c.n, v3.from32(ms.pos[vi])) - c.d) > 1e-4) {
            c.flat = false;
        };
    }
    // Flat faces sharing a plane with another: only those can join.
    var flat: std.ArrayList(u32) = .empty;
    defer flat.deinit(gpa);
    for (comps.items, 0..) |*c, i| {
        if (!c.flat) continue;
        var shares = false;
        for (comps.items, 0..) |o, j| if (j != i and o.flat and v3.dot(o.n, c.n) > 1 - 1e-6 and @abs(o.d - c.d) < 1e-4) {
            shares = true;
            break;
        };
        if (!shares) continue;
        flat.append(gpa, @intCast(i)) catch return;
        // In-plane axes: drop the normal's largest component.
        const a = [3]f64{ @abs(c.n[0]), @abs(c.n[1]), @abs(c.n[2]) };
        c.ax = if (a[2] >= a[0] and a[2] >= a[1]) .{ 0, 1 } else if (a[1] >= a[0]) .{ 0, 2 } else .{ 1, 2 };
        outerOf(gpa, ms, c.tris.items, c.ax, &c.outer, &c.obox, &c.box);
    }
    for (flat.items) |i| {
        const a = &comps.items[i];
        if (a.tris.items.len == 0) continue;
        const pv = ms.pos[ms.tris[a.tris.items[0]][0]];
        const px: f64 = pv[a.ax[0]];
        const py: f64 = pv[a.ax[1]];
        for (flat.items) |j| {
            if (j == i) continue;
            const b = &comps.items[j];
            if (v3.dot(a.n, b.n) < 1 - 1e-6 or @abs(a.d - b.d) >= 1e-4) continue;
            // a's box inside b's outer boundary's box, then a point of a.
            if (!(a.box[0] >= b.obox[0] and a.box[1] >= b.obox[1] and a.box[2] <= b.obox[2] and a.box[3] <= b.obox[3])) continue;
            if (a.box[0] == b.obox[0] and a.box[1] == b.obox[1] and a.box[2] == b.obox[2] and a.box[3] == b.obox[3]) continue;
            var inside = false;
            for (b.outer) |e| {
                const p0 = ms.pos[e[0]];
                const p1 = ms.pos[e[1]];
                const x0: f64 = p0[b.ax[0]];
                const y0: f64 = p0[b.ax[1]];
                const x1: f64 = p1[b.ax[0]];
                const y1: f64 = p1[b.ax[1]];
                if ((y0 > py) != (y1 > py) and px < x0 + (py - y0) * (x1 - x0) / (y1 - y0)) inside = !inside;
            }
            if (inside) {
                join(parent, a.root, b.root);
                break;
            }
        }
    }
}

/// The outer boundary of a face (triangles `tris`, projected on axes
/// `ax`): its boundary edges (used by one triangle) split into loops, the
/// loop with the largest box; `box` the whole face's box.
fn outerOf(gpa: std.mem.Allocator, ms: occt3d.Mesh, tris: []const u32, ax: [2]u8, outer: *[]const [2]u32, obox: *[4]f64, box: *[4]f64) void {
    var uses: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    defer uses.deinit(gpa);
    for (tris) |ti| {
        const t = ms.tris[ti];
        for (0..3) |q| {
            const a = t[q];
            const b = t[(q + 1) % 3];
            const got = uses.getOrPut(gpa, .{ @min(a, b), @max(a, b) }) catch return;
            got.value_ptr.* = if (got.found_existing) got.value_ptr.* + 1 else 1;
            const p = ms.pos[a];
            box[0] = @min(box[0], p[ax[0]]);
            box[1] = @min(box[1], p[ax[1]]);
            box[2] = @max(box[2], p[ax[0]]);
            box[3] = @max(box[3], p[ax[1]]);
        }
    }
    // Loops: boundary edges joined through their vertices.
    var vp: std.AutoHashMapUnmanaged(u32, u32) = .empty;
    defer vp.deinit(gpa);
    const Root = struct {
        fn of(m: *std.AutoHashMapUnmanaged(u32, u32), v: u32) u32 {
            var x = v;
            while (m.get(x)) |p| {
                if (p == x) break;
                x = p;
            }
            return x;
        }
    };
    var edges: std.ArrayList([2]u32) = .empty;
    defer edges.deinit(gpa);
    var it = uses.iterator();
    while (it.next()) |kv| if (kv.value_ptr.* == 1) {
        const e = kv.key_ptr.*;
        edges.append(gpa, e) catch return;
        for (e) |v| _ = vp.getOrPutValue(gpa, v, v) catch return;
        const ra = Root.of(&vp, e[0]);
        const rb = Root.of(&vp, e[1]);
        if (ra != rb) vp.put(gpa, @max(ra, rb), @min(ra, rb)) catch return;
    };
    var boxes: std.AutoHashMapUnmanaged(u32, [4]f64) = .empty;
    defer boxes.deinit(gpa);
    for (edges.items) |e| {
        const r = Root.of(&vp, e[0]);
        const got = boxes.getOrPut(gpa, r) catch return;
        if (!got.found_existing) got.value_ptr.* = .{ std.math.inf(f64), std.math.inf(f64), -std.math.inf(f64), -std.math.inf(f64) };
        for (e) |v| {
            const p = ms.pos[v];
            got.value_ptr[0] = @min(got.value_ptr[0], p[ax[0]]);
            got.value_ptr[1] = @min(got.value_ptr[1], p[ax[1]]);
            got.value_ptr[2] = @max(got.value_ptr[2], p[ax[0]]);
            got.value_ptr[3] = @max(got.value_ptr[3], p[ax[1]]);
        }
    }
    var best: ?u32 = null;
    var best_a: f64 = -1;
    var bi = boxes.iterator();
    while (bi.next()) |kv| {
        const b = kv.value_ptr.*;
        const a = (b[2] - b[0]) * (b[3] - b[1]);
        if (a > best_a) {
            best_a = a;
            best = kv.key_ptr.*;
            obox.* = b;
        }
    }
    const r = best orelse return;
    var out: std.ArrayList([2]u32) = .empty;
    for (edges.items) |e| if (Root.of(&vp, e[0]) == r) out.append(gpa, e) catch break;
    outer.* = out.toOwnedSlice(gpa) catch &.{};
}

/// The face triangle `ti` of `s` belongs to.
pub fn faceAt(s: Shown, ti: usize) ?FaceRef {
    const f = facesOf(s) orelse return null;
    if (ti >= f.face_of.len or f.owner_of[ti] >= s.owners.len) return null;
    return .{ .owner = s.owners[f.owner_of[ti]].owner, .face = f.face_of[ti] };
}

/// The canvas's mesh in depth for space `si` as last built, with its
/// owners: what a face of it is looked up in.
pub fn shownFor(si: usize) ?Shown {
    if (si >= doc.state.model.spaces.items.len) return null;
    const sl = mesh_jobs.sourceMesh(.{ .space = app.spaceId(si) }, mesh_jobs.depth_tolerance, null) orelse return null;
    if (sl.failed != null) return null;
    return .{ .mesh = sl.mesh, .owners = sl.owners, .frames = sl.frames };
}

/// The screen ray through point `sp` of a 3D view (`area`, `cam`): its
/// start, far behind the camera, and direction.
pub fn ray(area: dvui.Rect.Physical, cam: camera3d.Cam3d, sp: dvui.Point.Physical) struct { o: [3]f64, d: [3]f64 } {
    const ax = camera3d.camAxes(cam);
    const cx: f64 = area.x + area.w / 2;
    const cy: f64 = area.y + area.h / 2;
    var o: [3]f64 = undefined;
    for (0..3) |k| o[k] = cam.target[k] + ax[0][k] * (sp.x - cx) / cam.ppm - ax[1][k] * (sp.y - cy) / cam.ppm - ax[2][k] * 1e5;
    return .{ .o = o, .d = ax[2] };
}

/// The face of `s` under screen point `sp` in a 3D view (`area`, `cam`):
/// the nearest triangle facing the camera, if `filter` takes it (the plane
/// from either side).
pub fn pick(s: Shown, area: dvui.Rect.Physical, cam: camera3d.Cam3d, sp: dvui.Point.Physical, filter: Filter) ?Hit {
    const f = facesOf(s) orelse return null;
    const r = ray(area, cam, sp);
    const o = r.o;
    const d = r.d;
    const ms = s.mesh;
    var best: ?Hit = null;
    var best_t = std.math.inf(f64);
    for (ms.tris, 0..) |t, ti| {
        const oi = f.owner_of[ti];
        if (oi >= s.owners.len) continue;
        const owner = s.owners[oi].owner;
        // What the filter leaves out still hides what is behind it (not
        // the plane, which is seen through).
        if (!filter.takes(owner) and owner == .plane) continue;
        const v0 = v3.from32(ms.pos[t[0]]);
        const e1 = v3.sub(v3.from32(ms.pos[t[1]]), v0);
        const e2 = v3.sub(v3.from32(ms.pos[t[2]]), v0);
        const n = v3.cross(e1, e2);
        if (v3.dot(n, d) >= 0 and owner != .plane) continue;
        // Möller–Trumbore.
        const pv = v3.cross(d, e2);
        const det = v3.dot(e1, pv);
        if (@abs(det) < 1e-12) continue;
        const tv = v3.sub(o, v0);
        const u = v3.dot(tv, pv) / det;
        if (u < 0 or u > 1) continue;
        const qv = v3.cross(tv, e1);
        const w = v3.dot(d, qv) / det;
        if (w < 0 or u + w > 1) continue;
        const tt = v3.dot(e2, qv) / det;
        if (tt <= 0 or tt >= best_t) continue;
        best_t = tt;
        var un = v3.unit(n);
        if (owner == .plane and v3.dot(un, d) > 0) un = .{ -un[0], -un[1], -un[2] };
        best = .{ .face = .{ .owner = owner, .face = f.face_of[ti] }, .tri = ti, .p = .{ o[0] + d[0] * tt, o[1] + d[1] * tt, o[2] + d[2] * tt }, .n = un };
    }
    // Something nearer that the filter leaves out hides what is behind.
    if (best) |b| if (!filter.takes(b.face.owner)) return null;
    return best;
}

/// Face `ref`'s triangles in `s` (in `a`).
pub fn faceTris(a: std.mem.Allocator, s: Shown, ref: FaceRef) []const u32 {
    const f = facesOf(s) orelse return &.{};
    var out: std.ArrayList(u32) = .empty;
    for (s.owners, 0..) |ow, oi| {
        if (!std.meta.eql(ow.owner, ref.owner)) continue;
        var ti = ow.tris[0];
        while (ti < @min(ow.tris[1], s.mesh.tris.len)) : (ti += 1) {
            if (f.owner_of[ti] == oi and f.face_of[ti] == ref.face) out.append(a, @intCast(ti)) catch break;
        }
    }
    return out.items;
}

/// A face's measures: its area (mm²), centroid, mean normal (unit,
/// outward), whether it is flat (every facet within a hair of that
/// normal), its triangles and bounds.
pub const Measure = struct { area: f64, centroid: [3]f64, normal: [3]f64, flat: bool, tris: usize, lo: [3]f64, hi: [3]f64 };

pub fn measure(a: std.mem.Allocator, s: Shown, ref: FaceRef) ?Measure {
    const tris = faceTris(a, s, ref);
    if (tris.len == 0) return null;
    const ms = s.mesh;
    var area: f64 = 0;
    var c: [3]f64 = .{ 0, 0, 0 };
    var n: [3]f64 = .{ 0, 0, 0 };
    var lo: [3]f64 = @splat(std.math.inf(f64));
    var hi: [3]f64 = @splat(-std.math.inf(f64));
    for (tris) |ti| {
        const t = ms.tris[ti];
        const p0 = v3.from32(ms.pos[t[0]]);
        const p1 = v3.from32(ms.pos[t[1]]);
        const p2 = v3.from32(ms.pos[t[2]]);
        const cr = v3.cross(v3.sub(p1, p0), v3.sub(p2, p0));
        const ar = @sqrt(v3.dot(cr, cr)) / 2;
        area += ar;
        for (0..3) |k| {
            c[k] += ar * (p0[k] + p1[k] + p2[k]) / 3;
            n[k] += cr[k];
            for ([_][3]f64{ p0, p1, p2 }) |p| {
                lo[k] = @min(lo[k], p[k]);
                hi[k] = @max(hi[k], p[k]);
            }
        }
    }
    if (area > 0) for (&c) |*x| {
        x.* /= area;
    };
    const un = v3.unit(n);
    var flat = true;
    for (tris) |ti| if (v3.dot(triNormal(ms, ms.tris[ti]), un) < 1 - 1e-6) {
        flat = false;
        break;
    };
    return .{ .area = area, .centroid = c, .normal = un, .flat = flat, .tris = tris.len, .lo = lo, .hi = hi };
}

/// A plane at point `p` of a face with normal `n`: its origin, x (level
/// where it can be) and normal (an axis's exactly when within a hair of
/// one).
pub const Plane = struct { o: [3]f64, x: [3]f64, n: [3]f64 };

pub fn planeAt(p: [3]f64, n_in: [3]f64) Plane {
    var n = n_in;
    for (0..3) |k| if (@abs(@abs(n[k]) - 1) < 1e-6) {
        n = .{ 0, 0, 0 };
        n[k] = if (n_in[k] > 0) 1 else -1;
    };
    var x: [3]f64 = if (@abs(n[2]) > 0.9) .{ 1, 0, 0 } else v3.cross(.{ 0, 0, 1 }, n);
    if (@abs(n[2]) > 0.9) {
        // Level x, made square to a tilted normal.
        const k = v3.dot(x, n);
        x = .{ x[0] - k * n[0], x[1] - k * n[1], x[2] - k * n[2] };
    }
    return .{ .o = p, .x = v3.unit(x), .n = n };
}

/// The tint of the face under the pointer.
pub const hover_tint: dvui.Color = (dvui.Color{ .r = 0xb8, .g = 0xdc, .b = 0xff }).opacity(0.5);
/// The tint of a chosen face.
pub const chosen_tint: dvui.Color = (dvui.Color{ .r = 0x2b, .g = 0x7f, .b = 0xd9 }).opacity(0.55);

/// The tint of faces with something of their own to be told by (a finish).
pub const marked_tint: dvui.Color = (dvui.Color{ .r = 0xd9, .g = 0x8a, .b = 0x2b }).opacity(0.55);

/// Face `ref` of `s` tinted `tint` over a 3D view (`area`, `cam`): its
/// triangles that face the camera.
pub fn drawFace(s: Shown, ref: FaceRef, area: dvui.Rect.Physical, cam: camera3d.Cam3d, tint: dvui.Color) void {
    const ar = dvui.currentWindow().arena();
    const tris = faceTris(ar, s, ref);
    if (tris.len == 0) return;
    const ms = s.mesh;
    const ax = camera3d.camAxes(cam);
    const cx: f64 = area.x + area.w / 2;
    const cy: f64 = area.y + area.h / 2;
    var b = dvui.Triangles.Builder.init(ar, 3 * tris.len, 3 * tris.len) catch return;
    var k: usize = 0;
    for (tris) |ti| {
        const t = ms.tris[ti];
        if (ref.owner != .plane and v3.dot(triNormal(ms, t), ax[2]) >= 0) continue;
        var v: [3]dvui.Point.Physical = undefined;
        for (t, &v) |vi, *o| {
            const q = v3.sub(v3.from32(ms.pos[vi]), cam.target);
            o.* = .{ .x = @floatCast(cx + v3.dot(q, ax[0]) * cam.ppm), .y = @floatCast(cy - v3.dot(q, ax[1]) * cam.ppm) };
            b.appendVertex(.{ .pos = o.*, .col = .fromColor(tint) });
        }
        const i: dvui.Vertex.Index = @intCast(3 * k);
        b.appendTriangles(&canvas_paint.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
        k += 1;
    }
    if (k == 0) return;
    dvui.renderTriangles(b.build_unowned(), null) catch {};
}

/// What owns a face, in words: its kind and name.
pub fn ownerName(buf: []u8, o: Owner) []const u8 {
    const m = &doc.state.model;
    return switch (o) {
        .panel => |id| blk: {
            for (m.panels.items) |pn| if (pn.id == id) break :blk std.fmt.bufPrint(buf, "Panel {s}", .{doc.state.model.nameOf(pn)}) catch "Panel";
            break :blk "A panel no longer there";
        },
        .generated => |id| if (m.generatedPtr(id)) |g| std.fmt.bufPrint(buf, "Generated object {s}", .{doc.state.model.nameOf(g)}) catch "Generated object" else "A generated object no longer there",
        .reference => |r| if (m.reference3dIndex(r.reference)) |ri| std.fmt.bufPrint(buf, "3D reference {s}, on a tile", .{m.references3d.items[ri].name}) catch "3D reference" else "A 3D reference no longer there",
        .model => |id| if (m.placedModelPtr(id)) |pm| std.fmt.bufPrint(buf, "Placed 3D model {s}", .{doc.state.model.nameOf(pm)}) catch "Placed 3D model" else "A placed 3D model no longer there",
        .piece => "A piece on a bed",
        .plane => "The canvas's plane",
        .sheet => "The sheet parts are cut from",
    };
}

/// The Properties of chosen face `ref` in space `si`'s depth: what owns
/// it, which face, whether flat, its area, centre and normal.
pub fn faceProperties(ref: FaceRef) void {
    const si = if (app.openCanvas() and doc.shown_space < doc.state.model.spaces.items.len) doc.shown_space else return;
    var nb: [160]u8 = undefined;
    app.propText("Of", "{s}", .{ownerName(&nb, ref.owner)}, 1);
    app.propText("Face", "{d}", .{ref.face + 1}, 2);
    const s = shownFor(si) orelse return;
    const mz = measure(dvui.currentWindow().arena(), s, ref) orelse {
        app.propText("Shape", "not in the shown depth (changed since it was chosen)", .{}, 3);
        return;
    };
    app.propText("Shape", "{s}, {d} triangles", .{ if (mz.flat) "flat" else "curved", mz.tris }, 3);
    app.propText("Area", "{d:.2} mm²", .{mz.area}, 4);
    app.propText("Centre", "{d:.3}, {d:.3}, {d:.3} mm", .{ mz.centroid[0], mz.centroid[1], mz.centroid[2] }, 5);
    app.propText(if (mz.flat) "Normal" else "Mean normal", "{d:.4}, {d:.4}, {d:.4}", .{ mz.normal[0], mz.normal[1], mz.normal[2] }, 6);
    app.propText("Extent", "{d:.2} × {d:.2} × {d:.2} mm", .{ mz.hi[0] - mz.lo[0], mz.hi[1] - mz.lo[1], mz.hi[2] - mz.lo[2] }, 7);
}

/// The face under the pointer in a 3D view of the canvas, and that view.
pub var hover: ?struct { view: u8, hit: Hit } = null;

var press_at: ?dvui.Point.Physical = null;

/// What a click in a 3D view picks as a face: every object, not the plane.
pub const choose_filter: Filter = .{};

/// A 3D view's pointer events (view `v`, box `wd` over `area`, camera
/// `cam`, space `si`), seen before it turns the camera: the face under the
/// pointer found as it moves; a click (not a drag) on one chooses it (the
/// context), a click on nothing chooses the space. Takes no event.
pub fn chooseEvent(e: *dvui.Event, wd: *dvui.WidgetData, v: u8, area: dvui.Rect.Physical, cam: camera3d.Cam3d, si: usize) void {
    const me = e.evt.mouse;
    switch (me.action) {
        .position, .motion => if (!dvui.captured(wd.id)) {
            const s = shownFor(si) orelse return;
            const h = pick(s, area, cam, me.p, choose_filter);
            const was = if (hover) |hv| (hv.view == v and h != null and std.meta.eql(hv.hit.face, h.?.face)) else h == null;
            hover = if (h) |x| .{ .view = v, .hit = x } else null;
            if (!was) redraw.ask();
        },
        .press => if (me.button == .left and dvui.eventMatchSimple(e, wd)) {
            press_at = me.p;
        },
        .release => if (me.button == .left) if (press_at) |pd| {
            press_at = null;
            const moved = @abs(me.p.x - pd.x) + @abs(me.p.y - pd.y);
            if (moved > 4 * dvui.windowNaturalScale()) return;
            if (camera3d.view_cube.rect(area).contains(me.p)) return;
            const s = shownFor(si) orelse return;
            const h = pick(s, area, cam, me.p, choose_filter);
            // A reference plane in front of the face (or over nothing).
            if (ref_planes.pick(si, area, cam, me.p)) |rp| {
                const r = ray(area, cam, me.p);
                const face_t = if (h) |x| v3.dot(v3.sub(x.p, r.o), r.d) else std.math.inf(f64);
                if (rp.t <= face_t + 1e-6) {
                    doc.state.context = .{ .ref_plane = rp.id };
                    redraw.ask();
                    return;
                }
            }
            if (h) |x| {
                doc.state.context = .{ .face = x.face };
                // A 3D reference's planes show on the tile last chosen.
                switch (x.face.owner) {
                    .reference => |r| ref_planes.plane_tile = r.tile,
                    else => {},
                }
            } else doc.state.context = .{ .space = si };
            redraw.ask();
        },
        else => {},
    }
}

/// Faces tinted in the mesh being drawn now: by triangle, 1 under the
/// pointer, 2 chosen, 3 marked. Set by `tintFaces` before a view's mesh is drawn,
/// cleared after, so the tint is shaded and hidden as the faces are.
var tints: std.AutoHashMapUnmanaged(u32, u8) = .empty;
/// A hash of what is tinted (for a mesh kept on the GPU).
pub var tint_key: u64 = 0;

/// Face triangle `k`'s colour `base` with its tint, if it has one.
pub fn tinted(k: usize, base: dvui.Color) dvui.Color {
    if (tints.count() == 0) return base;
    const t = tints.get(@intCast(k)) orelse return base;
    const c = switch (t) {
        2 => chosen_tint,
        3 => marked_tint,
        else => hover_tint,
    };
    const f: f32 = if (t == 1) 0.45 else 0.6;
    const mix = struct {
        fn m(x: u8, y: u8, w: f32) u8 {
            return @intFromFloat(@round(@as(f32, @floatFromInt(x)) * (1 - w) + @as(f32, @floatFromInt(y)) * w));
        }
    }.m;
    return .{ .r = mix(base.r, c.r, f), .g = mix(base.g, c.g, f), .b = mix(base.b, c.b, f), .a = base.a };
}

/// The faces view `v` tints (`s`): the chosen one and the one under the
/// pointer (`under`, else the hover a click would choose).
pub fn tintFaces(v: u8, s: Shown, under: ?FaceRef, area: dvui.Rect.Physical) void {
    tintThese(v, s, under, if (doc.state.context == .face) doc.state.context.face else null, &.{}, area);
}

/// The same with the chosen face said, and `marked` faces.
pub fn tintThese(v: u8, s: Shown, under: ?FaceRef, chosen: ?FaceRef, marked: []const FaceRef, area: dvui.Rect.Physical) void {
    tints.clearRetainingCapacity();
    // The pointer gone from the view (over a pane, say): nothing under it.
    if (hover != null and hover.?.view == v and !area.contains(dvui.currentWindow().mouse_pt)) hover = null;
    const ar = dvui.currentWindow().arena();
    var h = std.hash.Wyhash.init(0);
    for (marked) |f| {
        for (faceTris(ar, s, f)) |ti| tints.put(std.heap.c_allocator, ti, 3) catch {};
        h.update(std.mem.asBytes(&f));
        h.update("marked");
    }
    const hv: ?FaceRef = under orelse if (hover) |x| (if (x.view == v) x.hit.face else null) else null;
    if (hv) |f| {
        for (faceTris(ar, s, f)) |ti| tints.put(std.heap.c_allocator, ti, 1) catch {};
        h.update(std.mem.asBytes(&f));
    }
    if (chosen) |f| {
        for (faceTris(ar, s, f)) |ti| tints.put(std.heap.c_allocator, ti, 2) catch {};
        h.update(std.mem.asBytes(&f));
        h.update("chosen");
    }
    tint_key = if (tints.count() == 0) 0 else h.final();
}

/// No faces tinted (once the view is drawn).
pub fn untint() void {
    tints.clearRetainingCapacity();
    tint_key = 0;
}
