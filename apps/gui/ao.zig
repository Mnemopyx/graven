//! Ambient occlusion for the 3D views (the owner, 2026-12-08: corners,
//! cavities and fillets read at a glance): how open each vertex of a mesh
//! is to the sky round it, baked once per mesh by rays cast over the
//! hemisphere about its normal, short ones (`radius`), against a bounding
//! volume tree of the triangles. Both draw paths (CPU and SDL GPU) darken
//! by it; it does not change as the view turns.

const std = @import("std");
const jobs = @import("graven_jobs");

const V = [3]f32;

fn sub(a: V, b: V) V {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}
fn dot(a: V, b: V) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn unit(a: V) V {
    const l = @sqrt(dot(a, a));
    return if (l > 0) .{ a[0] / l, a[1] / l, a[2] / l } else .{ 0, 0, 1 };
}

const Node = struct {
    lo: V,
    hi: V,
    /// Leaf: first triangle (in `order`) and count; inner: left child at
    /// index + 1, right at `right`.
    first: u32,
    count: u32,
    right: u32,
};

const Tree = struct {
    nodes: std.ArrayList(Node) = .empty,
    order: []u32,
    task: ?*jobs.Task,
    pos: []const V,
    tris: []const [3]u32,

    pub fn build(t: *Tree, a: std.mem.Allocator, cent: []const V, from: u32, to: u32) (std.mem.Allocator.Error || error{Canceled})!u32 {
        if (to - from > 1000) if (t.task) |x| try x.check();
        var lo: V = @splat(std.math.inf(f32));
        var hi: V = @splat(-std.math.inf(f32));
        for (t.order[from..to]) |ti| for (t.tris[ti]) |vi| for (0..3) |k| {
            lo[k] = @min(lo[k], t.pos[vi][k]);
            hi[k] = @max(hi[k], t.pos[vi][k]);
        };
        const me: u32 = @intCast(t.nodes.items.len);
        try t.nodes.append(a, .{ .lo = lo, .hi = hi, .first = from, .count = to - from, .right = 0 });
        if (to - from <= 4) return me;
        // Split on the widest axis at the centroids' median.
        var axis: usize = 0;
        for (1..3) |k| if (hi[k] - lo[k] > hi[axis] - lo[axis]) {
            axis = k;
        };
        const Ctx = struct { c: []const V, k: usize };
        std.mem.sort(u32, t.order[from..to], Ctx{ .c = cent, .k = axis }, struct {
            fn lt(x: Ctx, p: u32, q: u32) bool {
                return x.c[p][x.k] < x.c[q][x.k];
            }
        }.lt);
        const mid = from + (to - from) / 2;
        t.nodes.items[me].count = 0;
        _ = try t.build(a, cent, from, mid);
        const r = try t.build(a, cent, mid, to);
        t.nodes.items[me].right = r;
        return me;
    }

    fn boxHit(n: Node, o: V, inv: V, far: f32) bool {
        var t0: f32 = 0;
        var t1: f32 = far;
        for (0..3) |k| {
            var ta = (n.lo[k] - o[k]) * inv[k];
            var tb = (n.hi[k] - o[k]) * inv[k];
            if (ta > tb) std.mem.swap(f32, &ta, &tb);
            t0 = @max(t0, ta);
            t1 = @min(t1, tb);
            if (t0 > t1) return false;
        }
        return true;
    }

    /// Whether a ray from `o` along `d` meets a triangle within `far`.
    fn occluded(t: *const Tree, o: V, d: V, far: f32) bool {
        const inv: V = .{ 1 / d[0], 1 / d[1], 1 / d[2] };
        var stack: [64]u32 = undefined;
        var sp: usize = 1;
        stack[0] = 0;
        while (sp > 0) {
            sp -= 1;
            const ni = stack[sp];
            const n = t.nodes.items[ni];
            if (!boxHit(n, o, inv, far)) continue;
            if (n.count > 0) {
                for (t.order[n.first .. n.first + n.count]) |ti| {
                    const tr = t.tris[ti];
                    const v0 = t.pos[tr[0]];
                    const e1 = sub(t.pos[tr[1]], v0);
                    const e2 = sub(t.pos[tr[2]], v0);
                    const pv = cross(d, e2);
                    const det = dot(e1, pv);
                    if (@abs(det) < 1e-12) continue;
                    const tv = sub(o, v0);
                    const u = dot(tv, pv) / det;
                    if (u < 0 or u > 1) continue;
                    const qv = cross(tv, e1);
                    const w = dot(d, qv) / det;
                    if (w < 0 or u + w > 1) continue;
                    const tt = dot(e2, qv) / det;
                    if (tt > 1e-4 and tt < far) return true;
                }
            } else if (sp + 2 <= stack.len) {
                // The left child follows its parent.
                stack[sp] = ni + 1;
                stack[sp + 1] = n.right;
                sp += 2;
            }
        }
        return false;
    }
};

/// Each vertex's openness (1 open, 0 shut in) of mesh `pos`/`tris` with
/// normals `nrm`, from `rays` rays each reaching `radius` mm; triangles
/// flagged in `skip` neither receive nor occlude (their vertices 1). A
/// part of job `task`, if it is of one.
pub fn compute(task: ?*jobs.Task, a: std.mem.Allocator, pos: []const V, tris: []const [3]u32, nrm: []const V, skip: []const bool, radius: f32) ![]f32 {
    const out = try a.alloc(f32, pos.len);
    errdefer a.free(out);
    @memset(out, 1);
    var keep: std.ArrayList(u32) = .empty;
    defer keep.deinit(a);
    for (tris, 0..) |_, i| if (!skip[i]) try keep.append(a, @intCast(i));
    if (keep.items.len == 0) return out;
    const cent = try a.alloc(V, tris.len);
    defer a.free(cent);
    for (tris, cent) |t, *c| {
        for (0..3) |k| c[k] = (pos[t[0]][k] + pos[t[1]][k] + pos[t[2]][k]) / 3;
    }
    var tree: Tree = .{ .task = task, .order = keep.items, .pos = pos, .tris = tris };
    defer tree.nodes.deinit(a);
    _ = try tree.build(a, cent, 0, @intCast(keep.items.len));
    // The vertices that are some kept triangle's.
    const used = try a.alloc(bool, pos.len);
    defer a.free(used);
    @memset(used, false);
    // Each vertex's triangles' centres summed: the way into its face, so
    // a ray from a corner of it starts a little inside, clear of the face
    // it meets there (which it would otherwise graze).
    const inward = try a.alloc(V, pos.len);
    defer a.free(inward);
    @memset(inward, .{ 0, 0, 0 });
    for (keep.items) |ti| for (tris[ti]) |vi| {
        used[vi] = true;
        for (0..3) |k| inward[vi][k] += cent[ti][k] - pos[vi][k];
    };
    const rays = 24;
    const golden: f32 = std.math.pi * (3 - @sqrt(5.0));
    for (pos, nrm, used, 0..) |p, n, u, vi| {
        if (vi & 0xff == 0) if (task) |x| try x.check();
        if (!u) continue;
        // A frame about the normal, turned by the vertex's index so the
        // pattern does not repeat from vertex to vertex.
        const t0 = unit(if (@abs(n[0]) < 0.9) cross(n, .{ 1, 0, 0 }) else cross(n, .{ 0, 1, 0 }));
        const t1 = cross(n, t0);
        const turn: f32 = @as(f32, @floatFromInt((vi *% 2654435761) % 1024)) / 1024 * 2 * std.math.pi;
        const in = unit(inward[vi]);
        const step = 0.02 * radius;
        const o: V = .{ p[0] + (n[0] + in[0]) * step, p[1] + (n[1] + in[1]) * step, p[2] + (n[2] + in[2]) * step };
        var open: f32 = 0;
        for (0..rays) |r| {
            // Cosine-weighted: evenly over the disc, lifted to the dome.
            const f = (@as(f32, @floatFromInt(r)) + 0.5) / rays;
            const rad = @sqrt(f);
            const ang = @as(f32, @floatFromInt(r)) * golden + turn;
            const x = rad * @cos(ang);
            const y = rad * @sin(ang);
            const z = @sqrt(@max(0, 1 - f));
            const d = unit(.{ t0[0] * x + t1[0] * y + n[0] * z, t0[1] * x + t1[1] * y + n[1] * z, t0[2] * x + t1[2] * y + n[2] * z });
            if (!tree.occluded(o, d, radius)) open += 1;
        }
        out[vi] = open / rays;
    }
    return out;
}

test "a vertex in an inside corner is less open than one on a plain" {
    // Two squares meeting at a right angle along x (a floor and a wall).
    const pos = [_]V{ .{ 0, 0, 0 }, .{ 10, 0, 0 }, .{ 10, 10, 0 }, .{ 0, 10, 0 }, .{ 0, 10, 10 }, .{ 10, 10, 10 } };
    const tris = [_][3]u32{ .{ 0, 1, 2 }, .{ 0, 2, 3 }, .{ 3, 2, 5 }, .{ 3, 5, 4 } };
    const nrm = [_]V{ .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, -1, 0 }, .{ 0, -1, 0 } };
    const skip = [_]bool{ false, false, false, false };
    const ao = try compute(null, std.testing.allocator, &pos, &tris, &nrm, &skip, 5);
    defer std.testing.allocator.free(ao);
    try std.testing.expect(ao[0] > 0.95);
    try std.testing.expect(ao[3] < 0.8);
}
