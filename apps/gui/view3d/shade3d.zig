const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const v3 = layout.geom.v3;
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const docviews = @import("graven_ui").views;
const ao3d = @import("../ao.zig");
const jobs = @import("graven_jobs");
const off_thread = @import("../off_thread.zig");
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const mesh_jobs = @import("mesh_jobs.zig");
const faces = @import("faces.zig");
const doc = @import("../doc.zig");

/// The lights fixed to a camera of axes `ax` (right, up, into the
/// screen), each a direction toward the light: a key from above left and
/// in front, a fill from the right, and a headlight from the eye. Fixed to
/// the camera, so no side of a part goes dark as it turns.
pub fn lightsFor(ax: [3][3]f64) [3][3]f64 {
    var key: [3]f64 = undefined;
    var fill: [3]f64 = undefined;
    var head: [3]f64 = undefined;
    for (0..3) |k| {
        key[k] = -ax[2][k] * 0.7 + ax[1][k] * 0.5 - ax[0][k] * 0.3;
        fill[k] = -ax[2][k] * 0.5 - ax[1][k] * 0.3 + ax[0][k] * 0.8;
        head[k] = -ax[2][k];
    }
    return .{ v3.unit(key), v3.unit(fill), head };
}

/// Colour `base` lit at a surface of normal `n` by `lights` (key, fill,
/// headlight): ambient 0.30, diffuse 0.50, 0.15 and 0.20, and a small
/// highlight where the key reflects toward the eye. The GPU's shader
/// (shaders/mesh.vert) does the same.
pub fn shade(base: dvui.Color, n: [3]f64, lights: [3][3]f64, look: layout.model.Look) dvui.Color {
    const metal: f64 = look.metallic;
    const gloss: f64 = look.gloss;
    // A metal's diffuse light dimmed, its highlight in its own colour.
    const d = (1 - 0.25 * metal) * (0.30 + 0.50 * @max(0, v3.dot(n, lights[0])) + 0.15 * @max(0, v3.dot(n, lights[1])) + 0.20 * @max(0, v3.dot(n, lights[2])));
    const h = v3.unit(.{ lights[0][0] + lights[2][0], lights[0][1] + lights[2][1], lights[0][2] + lights[2][2] });
    // Matte: a faint broad sheen; glossy: a strong tight one (at the
    // default, 0.35, about what every part had before finishes).
    const sp = (0.03 + 0.42 * gloss) * std.math.pow(f64, @max(0, v3.dot(n, h)), 6 + 100 * gloss);
    const ch = struct {
        fn f(x: u8, dd: f64, ss: f64, m: f64) u8 {
            const c = @as(f64, @floatFromInt(x)) / 255;
            const tint = (1 - m) + m * c * 1.6;
            return @intFromFloat(@round(255 * std.math.clamp(c * dd + ss * tint, 0, 1)));
        }
    }.f;
    return .{ .r = ch(base.r, d, sp, metal), .g = ch(base.g, d, sp, metal), .b = ch(base.b, d, sp, metal), .a = base.a };
}

/// Colour `c` darkened by `k` (0..1).
pub fn scaled(c: dvui.Color, k: f64) dvui.Color {
    return .{ .r = @intFromFloat(@round(@as(f64, @floatFromInt(c.r)) * k)), .g = @intFromFloat(@round(@as(f64, @floatFromInt(c.g)) * k)), .b = @intFromFloat(@round(@as(f64, @floatFromInt(c.b)) * k)), .a = c.a };
}

/// The colour a hovered face is tinted toward.
pub const hover_colour: dvui.Color = .{ .r = 0x2b, .g = 0x7f, .b = 0xd9 };

/// Smooth normals of mesh `ms`, one a vertex: its triangles' normals
/// summed (weighted by their area), so a face's facets blend while its
/// edges keep their crease (OCCT gives each face nodes of its own). Kept
/// per view while the mesh is the same; null when they cannot be made.
pub fn vertexNormals(view: usize, ms: occt3d.Mesh) ?[]const [3]f32 {
    const slot = &vertex_normals[view % vertex_normals.len];
    if (slot.ptr == @intFromPtr(ms.pos.ptr) and slot.len == ms.pos.len and slot.tris == ms.tris.len) return slot.nrm;
    doc.state.gpa.free(slot.nrm);
    slot.* = .{};
    const out = doc.state.gpa.alloc([3]f32, ms.pos.len) catch return null;
    var acc = doc.state.gpa.alloc([3]f64, ms.pos.len) catch {
        doc.state.gpa.free(out);
        return null;
    };
    defer doc.state.gpa.free(acc);
    @memset(acc, .{ 0, 0, 0 });
    for (ms.tris) |t| {
        const p0 = v3.from32(ms.pos[t[0]]);
        const n = v3.cross(v3.sub(v3.from32(ms.pos[t[1]]), p0), v3.sub(v3.from32(ms.pos[t[2]]), p0));
        for (t) |vi| for (0..3) |k| {
            acc[vi][k] += n[k];
        };
    }
    for (out, acc) |*o, a| {
        const u = v3.unit(a);
        o.* = .{ @floatCast(u[0]), @floatCast(u[1]), @floatCast(u[2]) };
    }
    slot.* = .{ .ptr = @intFromPtr(ms.pos.ptr), .len = ms.pos.len, .tris = ms.tris.len, .nrm = out };
    return out;
}

/// Ambient occlusion of a mesh shown (`ao3d`), worked out once from a copy
/// of it, a job on a lane (`lib/jobs`).
const AoWork = struct {
    pos: [][3]f32,
    tris: [][3]u32,
    nrm: [][3]f32,
    skip: []bool,

    pub const name = "3D shading";
    pub const order: jobs.Order = .all;
    pub const Result = []f32;

    /// (Meshes are large: not the debugging allocator's.)
    const gpa = std.heap.c_allocator;

    pub fn run(w: *AoWork, t: *jobs.Task) ![]f32 {
        try t.at("ambient occlusion");
        const r = try ao3d.compute(t, gpa, w.pos, w.tris, w.nrm, w.skip, ao_radius);
        if (platform.env("GRAVEN_FRAME_LOG") != null) {
            var lo: f32 = 1;
            var sum: f32 = 0;
            for (r) |x| {
                lo = @min(lo, x);
                sum += x;
            }
            std.log.info("ao: {d} vertices, least {d:.2}, mean {d:.2}", .{ r.len, lo, sum / @as(f32, @floatFromInt(r.len)) });
        }
        return r;
    }

    pub fn deinit(w: *AoWork) void {
        gpa.free(w.pos);
        gpa.free(w.tris);
        gpa.free(w.nrm);
        gpa.free(w.skip);
    }

    pub fn drop(r: *[]f32) void {
        gpa.free(r.*);
    }
};

/// How far round a point occlusion is looked for, mm.
const ao_radius: f32 = 4;

const AoLane = jobs.Lane(AoWork);
var ao_lane: ?AoLane = null;

/// The last few meshes' occlusion, by the mesh's memory.
const AoSlot = struct {
    key: [3]usize,
    ticket: AoLane.Ticket,
    state: union(enum) { under_way, failed, done: []f32 } = .under_way,
};
var ao_slots: [4]?AoSlot = @splat(null);
var ao_next: usize = 0;

/// Mesh `ms`'s openness per vertex, once worked out (null until then;
/// asking starts it). `nrm`: its vertex normals.
pub fn meshAo(ms: occt3d.Mesh, nrm: []const [3]f32) ?[]const f32 {
    if (ao_lane) |*l| while (l.take()) |d| for (&ao_slots) |*s| if (s.*) |*x| if (x.ticket == d.ticket) {
        x.state = if (d.result) |r| .{ .done = r } else |_| .failed;
    };
    const key: [3]usize = .{ @intFromPtr(ms.pos.ptr), ms.pos.len, ms.tris.len };
    for (ao_slots) |s| if (s) |x| if (std.mem.eql(usize, &x.key, &key)) return switch (x.state) {
        .done => |r| r,
        else => null,
    };
    if (ms.tris.len == 0 or nrm.len != ms.pos.len) return null;
    // A slot: the oldest finished one given up.
    const slot = &ao_slots[ao_next % ao_slots.len];
    if (slot.*) |old| {
        switch (old.state) {
            .under_way => return null,
            .failed => {},
            .done => |r| AoWork.gpa.free(r),
        }
        slot.* = null;
    }
    ao_next += 1;
    var work: AoWork = .{ .pos = &.{}, .tris = &.{}, .nrm = &.{}, .skip = &.{} };
    fillAo(&work, ms, nrm) catch {
        work.deinit();
        return null;
    };
    if (ao_lane == null) ao_lane = .init(off_thread.host());
    slot.* = .{ .key = key, .ticket = ao_lane.?.post(work) catch return null };
    return null;
}

fn fillAo(w: *AoWork, ms: occt3d.Mesh, nrm: []const [3]f32) !void {
    w.pos = try AoWork.gpa.dupe([3]f32, ms.pos);
    w.tris = try AoWork.gpa.dupe([3]u32, ms.tris);
    w.nrm = try AoWork.gpa.dupe([3]f32, nrm);
    w.skip = try AoWork.gpa.alloc(bool, ms.tris.len);
    for (w.skip, ms.colour) |*sk, col| sk.* = mesh_jobs.isPlane(col);
}

/// At the end, before the host it works on.
pub fn deinit() void {
    if (ao_lane) |*l| l.deinit();
    ao_lane = null;
    for (&ao_slots) |*s| {
        if (s.*) |x| if (x.state == .done) AoWork.gpa.free(x.state.done);
        s.* = null;
    }
}

/// How much ambient light reaches a vertex of openness `o`: never quite
/// none, so a cavity still shows its colour.
pub fn aoFactor(o: f32) f64 {
    return 0.45 + 0.55 * @as(f64, o);
}

var vertex_normals: [docviews.max_views + 1]struct { ptr: usize = 0, len: usize = 0, tris: usize = 0, nrm: [][3]f32 = &.{} } = @splat(.{});

/// The mesh's bounds (mm), for its depth range on the GPU.
var gpu_mesh_box: [2][3]f64 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 } };

/// Which of a mesh's triangles are seen through: those of `runs`, at
/// `alpha` (0: not drawn).
pub const Ghosts = struct {
    runs: []const [2]usize = &.{},
    alpha: u8 = 0,

    /// Triangle `k`'s opacity.
    pub fn of(g: Ghosts, k: usize) u8 {
        for (g.runs) |r| if (k >= r[0] and k < r[1]) return g.alpha;
        return 255;
    }
};

/// The mesh uploaded to the GPU (again when it or the display correction
/// changed): three vertices a triangle, each with its face's normal and
/// its corrected colour, those of `lifted` marked to go up. Its bounds; null where the GPU does not draw 3D.
pub fn gpuMesh(ms: occt3d.Mesh, ghosts: Ghosts, lifted: []const [2]usize) ?[2][3]f64 {
    if (!gpu.meshesOnGpu()) return null;
    var h = std.hash.Wyhash.init(doc.doc_generation);
    h.update(std.mem.asBytes(&display.get()));
    if (display.profileInUse()) |p| h.update(p.name);
    h.update(std.mem.asBytes(&ms.pos.ptr));
    h.update(std.mem.asBytes(&ms.tris.len));
    // Again when the faces tinted change (`faces.tintFaces`).
    h.update(std.mem.asBytes(&faces.tint_key));
    // Again once its occlusion is there.
    const smooth_n = vertexNormals(docviews.max_views, ms);
    const occl: ?[]const f32 = if (smooth_n) |nv| meshAo(ms, nv) else null;
    h.update(&.{ @intFromBool(occl != null), ghosts.alpha });
    h.update(std.mem.sliceAsBytes(ghosts.runs));
    const key = h.final();
    const ar = dvui.currentWindow().arena();
    if (!gpu.meshUploaded(key)) {
        const smooth = smooth_n;
        const verts = ar.alloc(gpu.MeshVertex, 3 * ms.tris.len) catch return null;
        var lo: [3]f64 = @splat(std.math.inf(f64));
        var hi: [3]f64 = @splat(-std.math.inf(f64));
        // Opaque faces first, then the translucent plane's, which the GPU
        // draws last, blended (`clear_from`).
        var at: usize = 0;
        var clear_from: usize = 0;
        for (0..2) |pass| {
            if (pass == 1) clear_from = 3 * at;
            for (ms.tris, 0..) |t, k| {
                const alpha = if (mesh_jobs.isPlane(ms.colour[k])) mesh_jobs.plane_alpha else ghosts.of(k);
                if (alpha == 0 or (alpha < 255) != (pass == 1)) continue;
                const p0 = v3.from32(ms.pos[t[0]]);
                const n = v3.unit(v3.cross(v3.sub(v3.from32(ms.pos[t[1]]), p0), v3.sub(v3.from32(ms.pos[t[2]]), p0)));
                const col = ms.colour[k].color;
                const fixed = faces.tinted(k, display.fix(dvui.Color{ .r = col.r, .g = col.g, .b = col.b }));
                for (t, 0..) |vi, j| {
                    const p = ms.pos[vi];
                    for (0..3) |a| {
                        lo[a] = @min(lo[a], p[a]);
                        hi[a] = @max(hi[a], p[a]);
                    }
                    const vn: [3]f32 = if (smooth) |sn| sn[vi] else .{ @floatCast(n[0]), @floatCast(n[1]), @floatCast(n[2]) };
                    const dim = if (occl) |oc| scaled(fixed, aoFactor(oc[vi])) else fixed;
                    const lk = ms.colour[k].look;
                    verts[3 * at + j] = .{ .pos = p, .normal = vn, .colour = .{ dim.r, dim.g, dim.b, alpha }, .look = .{ @intFromFloat(@round(255 * std.math.clamp(lk.gloss, 0, 1))), @intFromFloat(@round(255 * std.math.clamp(lk.metallic, 0, 1))), if (goes(lifted, k)) 255 else 0, 0 } };
                }
                at += 1;
            }
        }
        // Feature edges, each in a colour that stands off its part's: a
        // dark part's edges lighter, a light part's darker.
        // Where two parts' colours meet flush (an inlay's outline in the
        // top it sits in), the colours already show the edge: no line.
        const vcol = ar.alloc([4]u8, ms.pos.len) catch return null;
        @memset(vcol, .{ 0, 0, 0, 255 });
        const vlift = ar.alloc(f32, ms.pos.len) catch return null;
        @memset(vlift, 0);
        for (lifted) |r| for (ms.tris[r[0]..@min(r[1], ms.tris.len)]) |t| for (t) |vi| {
            vlift[vi] = 1;
        };
        const Spot = struct { colour: [4]u8, mixed: bool };
        var spots: std.AutoHashMapUnmanaged([3]i32, Spot) = .empty;
        for (ms.tris, 0..) |t, k| for (t) |vi| {
            const c0 = ms.colour[k].color;
            const fc = display.fix(dvui.Color{ .r = c0.r, .g = c0.g, .b = c0.b });
            const col: [4]u8 = .{ fc.r, fc.g, fc.b, 255 };
            if (ghosts.of(k) == 0) {
                // (Its edges go with it.)
                vcol[vi] = .{ 0, 0, 0, 0 };
                continue;
            }
            vcol[vi] = col;
            const g = spots.getOrPut(ar, spotKey(ms.pos[vi])) catch return null;
            if (!g.found_existing) {
                g.value_ptr.* = .{ .colour = col, .mixed = false };
            } else if (!std.mem.eql(u8, &g.value_ptr.colour, &col)) g.value_ptr.mixed = true;
        };
        // Silhouette candidates: edges between two triangles of a curved
        // face (their normals apart by more than half a degree, less
        // than a crease), drawn by the GPU only where the outline runs.
        const Side = struct { n: [3]f32, a: u32, b: u32 };
        const Cand = struct { a: u32, b: u32, n0: [3]f32, n1: [3]f32 };
        var halves: std.AutoHashMapUnmanaged([6]i32, Side) = .empty;
        var cands: std.ArrayList(Cand) = .empty;
        for (ms.tris, 0..) |t, k| {
            if (mesh_jobs.isPlane(ms.colour[k]) or ghosts.of(k) == 0) continue;
            const p0 = v3.from32(ms.pos[t[0]]);
            const nd = v3.unit(v3.cross(v3.sub(v3.from32(ms.pos[t[1]]), p0), v3.sub(v3.from32(ms.pos[t[2]]), p0)));
            const n: [3]f32 = .{ @floatCast(nd[0]), @floatCast(nd[1]), @floatCast(nd[2]) };
            for (0..3) |j| {
                const a = t[j];
                const b = t[(j + 1) % 3];
                const ka = spotKey(ms.pos[a]);
                const kb = spotKey(ms.pos[b]);
                const lo_first = std.mem.order(i32, &ka, &kb) == .lt;
                const key6: [6]i32 = if (lo_first) ka ++ kb else kb ++ ka;
                const g = halves.getOrPut(ar, key6) catch return null;
                if (!g.found_existing) {
                    g.value_ptr.* = .{ .n = n, .a = a, .b = b };
                    continue;
                }
                const o = g.value_ptr.*;
                const c = o.n[0] * n[0] + o.n[1] * n[1] + o.n[2] * n[2];
                if (c < 0.9999 and c > 0.17) cands.append(ar, .{ .a = o.a, .b = o.b, .n0 = o.n, .n1 = n }) catch return null;
                _ = halves.remove(key6);
            }
        }
        var kept: usize = 0;
        const everts = ar.alloc(gpu.EdgeVertex, 6 * (ms.edges.len + cands.items.len)) catch return null;
        const corners = [6][2]f32{ .{ 0, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ 0, -1 }, .{ 1, 1 }, .{ 0, 1 } };
        const Line = struct {
            fn colour(fc: [4]u8) [4]u8 {
                const lum = (0.3 * @as(f32, @floatFromInt(fc[0])) + 0.59 * @as(f32, @floatFromInt(fc[1])) + 0.11 * @as(f32, @floatFromInt(fc[2]))) / 255;
                var ec: [4]u8 = .{ 0, 0, 0, 255 };
                for (0..3) |ch| {
                    const x: f32 = @floatFromInt(fc[ch]);
                    ec[ch] = @intFromFloat(if (lum < 0.35) x + (255 - x) * 0.3 else x * 0.45);
                }
                return ec;
            }
        };
        for (cands.items) |cd| {
            const k = kept;
            kept += 1;
            const ec = Line.colour(vcol[cd.a]);
            for (corners, 0..) |cn, j| everts[6 * k + j] = .{ .p0 = ms.pos[cd.a], .p1 = ms.pos[cd.b], .corner = cn, .colour = ec, .n0 = cd.n0, .n1 = cd.n1, .lift = vlift[cd.a] };
        }
        for (ms.edges) |e| {
            if (vcol[e[0]][3] == 0) continue;
            const m0 = if (spots.get(spotKey(ms.pos[e[0]]))) |sp| sp.mixed else false;
            const m1 = if (spots.get(spotKey(ms.pos[e[1]]))) |sp| sp.mixed else false;
            if (m0 and m1) continue;
            const k = kept;
            kept += 1;
            const ec = Line.colour(vcol[e[0]]);
            for (corners, 0..) |cn, j| everts[6 * k + j] = .{ .p0 = ms.pos[e[0]], .p1 = ms.pos[e[1]], .corner = cn, .colour = ec, .lift = vlift[e[0]] };
        }
        if (!gpu.uploadMesh(key, verts[0 .. 3 * at], everts[0 .. 6 * kept], clear_from)) return null;
        gpu_mesh_box = if (at > 0) .{ lo, hi } else .{ .{ 0, 0, 0 }, .{ 0, 0, 0 } };
    }
    return gpu_mesh_box;
}

/// Whether triangle `k` is of `runs`.
fn goes(runs: []const [2]usize, k: usize) bool {
    for (runs) |r| if (k >= r[0] and k < r[1]) return true;
    return false;
}

/// A position to a ten-thousandth of a millimetre, to find where parts meet.
fn spotKey(p: [3]f32) [3]i32 {
    return .{ @intFromFloat(@round(p[0] * 1e4)), @intFromFloat(@round(p[1] * 1e4)), @intFromFloat(@round(p[2] * 1e4)) };
}

/// How far from `from` box `b` reaches (mm).
pub fn boxReach(b: [2][3]f64, from: [3]f64) f64 {
    var r: f64 = 0;
    for (0..3) |a| {
        const d = @max(@abs(b[0][a] - from[a]), @abs(b[1][a] - from[a]));
        r += d * d;
    }
    return @sqrt(r) + 1;
}
