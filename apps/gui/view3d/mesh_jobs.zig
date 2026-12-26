const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const geom = layout.geom;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const gen_objects = @import("../gen_objects.zig");
const plan_files = @import("../plan_files.zig");
const placed_models = @import("../placed_models.zig");
const doc = @import("../doc.zig");
const faces = @import("faces.zig");
const slots3d = @import("slots3d.zig");

/// What a 3D mesh shows: a manufacturing plan's parts as it makes them,
/// or a canvas's panels in depth (their own design: `fab.depth`), the
/// space's ID (`.none`: a worksheet's panels).
pub const MeshSource = union(enum) {
    plan: ObjectId,
    space: ObjectId,

    pub fn eql(x: MeshSource, y: MeshSource) bool {
        return std.meta.eql(x, y);
    }
};

/// A built mesh, kept for its source: a few at once, so a canvas in depth
/// and a plan's 3D view side by side do not rebuild each other's.
const MeshSlot = struct {
    arena: ?std.heap.ArenaAllocator = null,
    src: ?MeshSource = null,
    mesh: occt3d.Mesh = .{},
    rev: u64 = std.math.maxInt(u64),
    gen: u64 = 0,
    ms: f64 = 0,
    failed: ?[]const u8 = null,
    /// What made each run of its triangles (`faces`).
    owners: []const faces.Owned = &.{},
    /// Where each 3D reference stands (`Frame`).
    frames: []const Frame = &.{},
    /// When it was last asked for (`mesh_tick`): the oldest goes first.
    used: u64 = 0,

    fn clear(sl: *MeshSlot) void {
        sl.mesh.freeSolids();
        if (sl.arena) |*ar| ar.deinit();
        sl.* = .{};
    }
};

var mesh_slots: [4]MeshSlot = @splat(.{});

/// Parts' solids kept between 3D builds by their operations' input hashes
/// (zparades' block cache, stage 3 of the action-program save, 2026-12-16):
/// an edit rebuilds only the parts whose operations it changes, and undo
/// or a second view of the same parts takes them from here.
pub var part_results: occt3d.ResultCache = .{ .gpa = std.heap.c_allocator };

var mesh_tick: u64 = 0;

/// The slot holding source `src`'s mesh, if one does.
fn meshSlotOf(src: MeshSource) ?*MeshSlot {
    for (&mesh_slots) |*sl| if (sl.src) |have| if (have.eql(src)) return sl;
    return null;
}

/// Whether source `src`'s mesh is being built now.
pub fn meshBuilding(src: MeshSource) bool {
    const job = mesh_job orelse return false;
    return job.src.eql(src);
}

/// Every kept mesh dropped (another document, or shutdown).
pub fn clearMeshes() void {
    meshJobWait();
    for (&mesh_slots) |*sl| sl.clear();
}

/// Part `pi`'s fabrication steps as plan `plan` makes them (`fab.madeBy`).
pub fn planSteps(a: std.mem.Allocator, plan: manufacture.Plan, pi: usize) ![]const layout.fab.Step {
    const placed = app.placedOf(.{ .panel = pi }) orelse return &.{};
    const steps = try layout.fab.madeBy(a, &doc.state.model, plan, null, pi, placed, app.faceTable());
    return layout.produce.pcbLook(a, &doc.state.model, plan, pi, placed, steps);
}

/// A 3D build in the background: the slabs made here, OCCT's sweeping and
/// meshing in a worker (they take seconds), the result taken up when done.
const MeshJob = struct {
    arena: std.heap.ArenaAllocator,
    src: MeshSource,
    rev: u64,
    gen: u64,
    /// The plan's tolerance: OCCT's mesh deflection.
    tolerance: f64,
    parts: []const struct { body: layout.fab.Body, offset: [2]f64, owner: faces.Owner },
    /// 3D references shown with the parts (tiles' keycaps).
    /// The plane they stand on (a canvas in depth), corners in mm: drawn
    /// under them, no OCCT needed.
    plane: ?[2][2]f64 = null,
    instances: []const RefInstance = &.{},
    /// Generated objects' meshes (made on the GUI's thread, where their
    /// extensions run), each moved to where it stands.
    extras: []const struct { mesh: occt3d.Mesh, at: [2]f32, owner: faces.Owner } = &.{},
    result: occt3d.Mesh = .{},
    /// What made each run of `result`'s triangles.
    owners: std.ArrayList(faces.Owned) = .empty,
    frames: std.ArrayList(Frame) = .empty,
    failed: ?[]const u8 = null,
    ms: f64 = 0,
    done: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,

    fn run(job: *MeshJob) void {
        const a = job.arena.allocator();
        var clock = Clock.start();
        for (job.parts) |pt| {
            const from = job.result.tris.len;
            occt3d.meshBody(std.heap.c_allocator, a, pt.body, pt.offset, job.tolerance, &part_results, &job.result) catch {
                job.failed = a.dupe(u8, occt3d.lastError()) catch "OCCT failed";
                break;
            };
            job.owned(pt.owner, from, false);
        }
        if (job.failed == null) placeInstances(a, job.instances, job.tolerance, &job.result, job) catch {
            job.failed = "out of memory";
        };
        for (job.extras) |ex| if (job.failed == null) {
            const from = job.result.tris.len;
            appendMesh(a, ex.mesh, ex.at, &job.result) catch {
                job.failed = "out of memory";
            };
            job.owned(ex.owner, from, false);
        };
        if (job.failed == null) if (job.plane) |pl| {
            const from = job.result.tris.len;
            addPlane(a, pl, &job.result) catch {
                job.failed = "out of memory";
            };
            job.owned(.plane, from, false);
        };
        job.ms = clock.lap();
        job.done.store(true, .release);
    }

    /// The triangles from `from` on, made from `owner`, recorded.
    fn owned(job: *MeshJob, owner: faces.Owner, from: usize, by_normal: bool) void {
        if (job.result.tris.len > from) job.owners.append(job.arena.allocator(), .{ .owner = owner, .tris = .{ from, job.result.tris.len }, .by_normal = by_normal }) catch {};
    }
};

pub var mesh_job: ?*MeshJob = null;

/// Where a 3D reference stands in a view: its own frame (its footprint's
/// centre, its foot) at `at`, turned `turn` degrees about the vertical.
pub const Frame = struct {
    owner: faces.Owner,
    at: [3]f64,
    turn: f64,

    /// Point `p` of the reference's own frame, in the view's.
    pub fn toView(f: Frame, p: [3]f64) [3]f64 {
        const t = std.math.degreesToRadians(f.turn);
        return .{ f.at[0] + p[0] * @cos(t) - p[1] * @sin(t), f.at[1] + p[0] * @sin(t) + p[1] * @cos(t), f.at[2] + p[2] };
    }

    /// Direction `d` of the reference's frame, in the view's.
    pub fn dirToView(f: Frame, d: [3]f64) [3]f64 {
        const t = std.math.degreesToRadians(f.turn);
        return .{ d[0] * @cos(t) - d[1] * @sin(t), d[0] * @sin(t) + d[1] * @cos(t), d[2] };
    }

    /// Point `p` of the view, in the reference's own frame.
    pub fn fromView(f: Frame, p: [3]f64) [3]f64 {
        const t = -std.math.degreesToRadians(f.turn);
        const x = p[0] - f.at[0];
        const y = p[1] - f.at[1];
        return .{ x * @cos(t) - y * @sin(t), x * @sin(t) + y * @cos(t), p[2] - f.at[2] };
    }

    pub fn dirFromView(f: Frame, d: [3]f64) [3]f64 {
        const t = -std.math.degreesToRadians(f.turn);
        return .{ d[0] * @cos(t) - d[1] * @sin(t), d[0] * @sin(t) + d[1] * @cos(t), d[2] };
    }

    /// Reference plane `p` (in the reference's frame) in the view's.
    pub fn planeToView(f: Frame, p: layout.model.RefPlane) layout.model.RefPlane {
        var q = p;
        q.origin = f.toView(p.origin);
        q.x = f.dirToView(p.x);
        q.y = f.dirToView(p.y);
        return q;
    }

    pub fn planeFromView(f: Frame, p: layout.model.RefPlane) layout.model.RefPlane {
        var q = p;
        q.origin = f.fromView(p.origin);
        q.x = f.dirFromView(p.x);
        q.y = f.dirFromView(p.y);
        return q;
    }
};

/// A 3D reference shown in a 3D view: its file (as found), its up axis
/// and colour, and where it stands: centred on (x, y), its foot at z,
/// turned `turn` degrees about the vertical.
const RefInstance = struct {
    path: []const u8,
    name: []const u8,
    up: layout.model.Up3d,
    /// Millimetres per file unit (STL and 3MF; STEP says its own).
    scale: f64 = 1,
    colour: layout.model.FabColour,
    /// What it is in the view: the reference, on its tile.
    owner: faces.Owner,
    x: f64,
    y: f64,
    z: f64,
    turn: f64,
    /// Its tile's tracks set on its planes, to project onto it.
    decals: []const slots3d.Decal = &.{},
};

/// 3D reference files read and meshed, by path, in Graven's axes (z up),
/// kept while the app runs: only the build in the background touches it
/// (one at a time). A file that could not be read is kept as null.
var ref_meshes: std.StringHashMapUnmanaged(?occt3d.RefMesh) = .empty;

var ref_arena: std.heap.ArenaAllocator = .init(std.heap.c_allocator);

/// Held while `ref_meshes` is read or grown: the build in the background
/// and a bed's layout (plan 9) both read references.
pub var ref_lock: std.atomic.Mutex = .unlocked;

/// Files that could not be read in the last build, for the view to say.
var ref_missing: std.atomic.Value(usize) = .init(0);

/// Reference file `path`'s mesh, z up (read and meshed the first time).
pub fn refMesh(path: []const u8, up: layout.model.Up3d, scale: f64, tolerance: f64) ?occt3d.RefMesh {
    const a = ref_arena.allocator();
    var kb: [1100]u8 = undefined;
    const key = std.fmt.bufPrint(&kb, "{s}|{d}|{s}|{d}", .{ @tagName(up), scale, path, tolerance }) catch return null;
    if (ref_meshes.get(key)) |got| return got;
    const k = a.dupe(u8, key) catch return null;
    var got: ?occt3d.RefMesh = meshFile(a, path, scale, tolerance);
    if (got) |*rm| {
        // Into Graven's axes: the file's up axis made z.
        const pos = a.dupe([3]f32, rm.pos) catch return null;
        for (pos) |*p| {
            const q = p.*; // a copy: the result aliases p
            p.* = switch (up) {
                .z => q,
                .y => .{ q[0], -q[2], q[1] },
                .x => .{ q[1], q[2], q[0] },
            };
        }
        rm.pos = pos;
    }
    ref_meshes.put(a, k, got) catch return null;
    return got;
}

/// `refMesh` as a 3MF's mesh, on any thread, for a bed that prints it; what
/// is returned is kept to the end.
pub fn meshOf3mf(r: plan_files.Ref, tolerance: f64) ?layout.threemf.Mesh {
    while (!ref_lock.tryLock()) std.atomic.spinLoopHint();
    defer ref_lock.unlock();
    const got = refMesh(r.path, r.up, r.scale, tolerance) orelse return null;
    const a = ref_arena.allocator();
    const kept = ref_3mf.getOrPut(a, got.pos.ptr) catch return null;
    if (!kept.found_existing) {
        const vs = a.alloc([3]f64, got.pos.len) catch {
            _ = ref_3mf.remove(got.pos.ptr);
            return null;
        };
        for (vs, got.pos) |*d, q| d.* = .{ q[0], q[1], q[2] };
        kept.value_ptr.* = vs;
    }
    return .{ .vertices = kept.value_ptr.*, .triangles = got.tris };
}

/// `refMesh`es' vertices as 3MF takes them.
var ref_3mf: std.AutoHashMapUnmanaged([*]const [3]f32, []const [3]f64) = .empty;

/// A reference file read as a mesh: STEP through OCCT, STL and 3MF by
/// Graven's own readers (`layout.meshfile`), their numbers times `scale`.
fn meshFile(a: std.mem.Allocator, path: []const u8, scale: f64, tolerance: f64) ?occt3d.RefMesh {
    const kind = layout.meshfile.kindOf(path) orelse return occt3d.meshStep(a, path, tolerance) catch null;
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, a, .limited(1 << 30)) catch return null;
    const m = layout.meshfile.read(a, kind, bytes) catch return null;
    const pos = a.alloc([3]f32, m.pos.len) catch return null;
    const s: f32 = @floatCast(scale);
    for (pos, m.pos) |*d, p| d.* = .{ p[0] * s, p[1] * s, p[2] * s };
    // Edges: none drawn for a mesh (its triangles have no feature edges).
    return .{ .pos = pos, .tris = m.tris };
}

/// `instances` meshed (each file once) and appended to `into`, in `a`.
fn placeInstances(a: std.mem.Allocator, instances: []const RefInstance, tolerance: f64, into: *occt3d.Mesh, job: *MeshJob) !void {
    if (instances.len == 0) return;
    var pos: std.ArrayList([3]f32) = .empty;
    var tris: std.ArrayList([3]u32) = .empty;
    var colour: std.ArrayList(layout.model.FabColour) = .empty;
    var edges: std.ArrayList([2]u32) = .empty;
    try pos.appendSlice(a, into.pos);
    try tris.appendSlice(a, into.tris);
    try colour.appendSlice(a, into.colour);
    try edges.appendSlice(a, into.edges);
    var missing: usize = 0;
    for (instances) |in| {
        while (!ref_lock.tryLock()) std.atomic.spinLoopHint();
        const rm_got = refMesh(in.path, in.up, in.scale, tolerance);
        ref_lock.unlock();
        const rm = rm_got orelse {
            missing += 1;
            continue;
        };
        if (rm.pos.len == 0) continue;
        // Its footprint's centre and its foot.
        var lo: [3]f32 = rm.pos[0];
        var hi: [3]f32 = rm.pos[0];
        for (rm.pos) |p| for (0..3) |k| {
            lo[k] = @min(lo[k], p[k]);
            hi[k] = @max(hi[k], p[k]);
        };
        const cx = (lo[0] + hi[0]) / 2;
        const cy = (lo[1] + hi[1]) / 2;
        const t = std.math.degreesToRadians(in.turn);
        const ct: f32 = @floatCast(@cos(t));
        const st: f32 = @floatCast(@sin(t));
        const base: u32 = @intCast(pos.items.len);
        for (rm.pos) |p| {
            const dx = p[0] - cx;
            const dy = p[1] - cy;
            try pos.append(a, .{ @as(f32, @floatCast(in.x)) + dx * ct - dy * st, @as(f32, @floatCast(in.y)) + dx * st + dy * ct, @as(f32, @floatCast(in.z)) + p[2] - lo[2] });
        }
        const from = tris.items.len;
        for (rm.tris) |tr| {
            try tris.append(a, .{ base + tr[0], base + tr[1], base + tr[2] });
            try colour.append(a, in.colour);
        }
        const frame: Frame = .{ .owner = in.owner, .at = .{ in.x, in.y, in.z }, .turn = in.turn };
        try job.frames.append(job.arena.allocator(), frame);
        // Its tile's tracks projected onto it (`slots3d`), in its own
        // frame, then placed as it is.
        if (in.decals.len > 0) {
            const local = try a.alloc([3]f64, rm.pos.len);
            for (rm.pos, local) |p, *l| l.* = .{ p[0] - cx, p[1] - cy, p[2] - lo[2] };
            var dp: std.ArrayList([3]f64) = .empty;
            var dt: std.ArrayList([3]u32) = .empty;
            var dc: std.ArrayList(layout.model.FabColour) = .empty;
            try slots3d.drape(a, local, rm.tris, in.decals, &dp, &dt, &dc);
            const dbase: u32 = @intCast(pos.items.len);
            for (dp.items) |p| {
                const v = frame.toView(p);
                try pos.append(a, .{ @floatCast(v[0]), @floatCast(v[1]), @floatCast(v[2]) });
            }
            for (dt.items, dc.items) |tr, c| {
                try tris.append(a, .{ dbase + tr[0], dbase + tr[1], dbase + tr[2] });
                try colour.append(a, c);
            }
        }
        // A mesh file's vertices are shared across its faces.
        if (tris.items.len > from) try job.owners.append(job.arena.allocator(), .{ .owner = in.owner, .tris = .{ from, tris.items.len }, .by_normal = layout.meshfile.kindOf(in.path) != null });
        for (rm.edges) |e| try edges.append(a, .{ base + e[0], base + e[1] });
    }
    ref_missing.store(missing, .release);
    into.* = .{ .pos = pos.items, .tris = tris.items, .colour = colour.items, .edges = edges.items, .skipped = into.skipped, .solids = into.solids };
}

/// Reference file `path` as Graven finds it: relative to the document's
/// folder (the example's, for an example), else as it is.
/// The file 3D reference `ref` is read from: its STEP bytes, when a
/// self-contained part carries them, written once into the cache
/// (`<cache>/parts3d/<sha256>.step`, made again whenever it is missing);
/// else its path, as `refPath` finds it.
pub fn refFile(a: std.mem.Allocator, ref: layout.model.Reference3d) []const u8 {
    if (ref.data.len == 0) return refPath(a, ref.path);
    var hb: [64]u8 = undefined;
    const sha: []const u8 = if (ref.sha256.len == 64) ref.sha256 else blk: {
        hb = layout.linked.sha256Hex(ref.data);
        break :blk &hb;
    };
    const cache = platform.appDir(a, .cache) catch return refPath(a, ref.path);
    const dir = std.fs.path.join(a, &.{ cache, "parts3d" }) catch return refPath(a, ref.path);
    const ext = if (layout.meshfile.kindOf(ref.path) != null) std.fs.path.extension(ref.path) else ".step";
    const name = std.fmt.allocPrint(a, "{s}{s}", .{ sha, ext }) catch return refPath(a, ref.path);
    const file = std.fs.path.join(a, &.{ dir, name }) catch return refPath(a, ref.path);
    std.Io.Dir.cwd().access(dvui.io, file, .{}) catch {
        std.Io.Dir.cwd().createDirPath(dvui.io, dir) catch return refPath(a, ref.path);
        if (!app.writeWhole(file, ref.data)) return refPath(a, ref.path);
    };
    return file;
}

pub fn refPath(a: std.mem.Allocator, path: []const u8) []const u8 {
    if (std.fs.path.isAbsolute(path)) return path;
    const doc_path = doc.fonts_from orelse doc.file_path orelse return path;
    const dir = std.fs.path.dirname(doc_path) orelse return path;
    return std.fs.path.join(a, &.{ dir, path }) catch path;
}

/// Whether any of panel `pi`'s tiles carries a 3D reference.
pub fn panelCarriesSolids(pi: usize) bool {
    const m = &doc.state.model;
    const placed = app.placedOf(.{ .panel = pi }) orelse return false;
    for (placed.tiles) |pt| {
        const ti = m.tileIndex(pt.id) orelse continue;
        const t = m.tiles.items[ti].*;
        const pk = m.protoIndex(t.protoId()) orelse continue;
        if (m.prototypes.items[pk].solidFor(t.w, t.h) != null) return true;
    }
    return false;
}

/// The 3D references panel `pi`'s tiles carry (their prototypes' solids
/// for their sizes), each centred on its tile's body, standing at `z`.
fn tileInstances(a: std.mem.Allocator, pi: usize, z: f64, into: *std.ArrayList(RefInstance)) !void {
    const m = &doc.state.model;
    const placed = app.placedOf(.{ .panel = pi }) orelse return;
    const o = app.panelOrigin(pi);
    for (placed.tiles) |pt| {
        if (pt.spacer or pt.grid != null) continue;
        const ti = m.tileIndex(pt.id) orelse continue;
        const tile = m.tiles.items[ti].*;
        if (tile.removed) continue;
        const pk = m.protoIndex(tile.protoId()) orelse continue;
        const so = m.prototypes.items[pk].solidFor(tile.w, tile.h) orelse continue;
        const ri = m.reference3dIndex(layout.model.refId(so.reference)) orelse continue;
        const ref = m.references3d.items[ri].*;
        const b = pt.body;
        try into.append(a, .{
            .path = refFile(a, ref),
            .name = ref.name,
            .up = ref.up,
            .scale = ref.units.mm_per(),
            .colour = .{ .name = ref.name, .color = ref.colour },
            .owner = .{ .reference = .{ .reference = ref.id, .tile = tile.id } },
            .x = o.x + (b.x0 + b.x1) / 2,
            .y = o.y + (b.y0 + b.y1) / 2,
            .z = z,
            .turn = so.turn,
            .decals = slots3d.tileDecals(a, m, placed, pt, m.prototypes.items[pk].*, so, app.faceTable()) catch &.{},
        });
    }
}

pub const Clock = struct {
    last: i128,
    fn now() i128 {
        return platform.monotonicNs();
    }
    pub fn start() Clock {
        return .{ .last = now() };
    }
    pub fn lap(cl: *Clock) f64 {
        const t = now();
        defer cl.last = t;
        return @as(f64, @floatFromInt(t - cl.last)) / 1e6;
    }
};

/// Takes up a finished build, if there is one.
fn meshJobCollect() void {
    const job = mesh_job orelse return;
    if (!job.done.load(.acquire)) return;
    if (job.thread) |t| t.join();
    // Into its source's slot, else the one asked for longest ago.
    const sl = meshSlotOf(job.src) orelse blk: {
        var old = &mesh_slots[0];
        for (&mesh_slots) |*x| if (x.src == null or (old.src != null and x.used < old.used)) {
            old = x;
        };
        break :blk old;
    };
    const used = if (sl.src != null and sl.src.?.eql(job.src)) sl.used else mesh_tick;
    sl.clear();
    sl.* = .{ .arena = job.arena, .src = job.src, .mesh = job.result, .rev = job.rev, .gen = job.gen, .ms = job.ms, .failed = job.failed, .used = used, .owners = job.owners.items, .frames = job.frames.items };
    doc.state.gpa.destroy(job);
    mesh_job = null;
}

/// Waits for a build under way (at shutdown).
fn meshJobWait() void {
    const job = mesh_job orelse return;
    if (job.thread) |t| t.join();
    job.result.freeSolids();
    job.arena.deinit();
    doc.state.gpa.destroy(job);
    mesh_job = null;
}

/// Source `src`'s mesh as last built for this document (failed or not),
/// built again, in the background, when the document has changed since:
/// the last one stands meanwhile, so the view does not blink as the
/// document is edited. Null before the first is built (see
/// `meshBuilding`). `tolerance`: OCCT's mesh deflection, mm.
pub fn sourceMesh(src: MeshSource, tolerance: f64) ?*const MeshSlot {
    const m = &doc.state.model;
    meshJobCollect();
    mesh_tick += 1;
    const slot = meshSlotOf(src);
    if (slot) |sl| {
        sl.used = mesh_tick;
        if (sl.gen == doc.doc_generation and sl.rev == m.revision) return sl;
    }
    // One build at a time: a newer one starts when it is done.
    if (mesh_job == null and doc.state.placed_rev == m.revision) startMeshJob(src, tolerance);
    if (mesh_job != null) redraw.ask();
    meshJobCollect();
    const got = meshSlotOf(src) orelse return null;
    return if (got.gen == doc.doc_generation) got else null;
}

/// Panel `pi`'s steps simplified for viewing and added to `parts`, with
/// the 3D references its tiles carry to `instances`.
fn meshPart(a: std.mem.Allocator, pi: usize, exact: layout.fab.Body, tolerance: f64, parts: anytype, instances: *std.ArrayList(RefInstance)) void {
    // For viewing: each region simplified to the tolerance, shared edges
    // alike (geom.simplify); OCCT then sweeps and meshes far fewer edges.
    // Not the body where edges are rounded or a hole's cones are cut (the
    // colour they are of, `layout.fab.bodyColour`): a fillet runs along
    // exact curves, and along a chain of short chords it is slow and
    // fragile; a cone ends where its hole's wall is.
    const body: ?[]const u8 = if (exact.rounds.len + exact.cones.len > 0) layout.fab.bodyColour(exact.slabs) else null;
    const slabs = a.alloc(layout.fab.Slab, exact.slabs.len) catch return;
    for (exact.slabs, slabs) |sl, *d| {
        const regs = a.alloc(layout.fab.Region, sl.regions.len) catch return;
        for (sl.regions, regs) |r, *dr| {
            const keep = if (body) |bn| std.mem.eql(u8, bn, r.colour.name) else false;
            dr.* = .{ .colour = r.colour, .outline = if (keep) r.outline else geom.simplify.outline(a, r.outline, tolerance) catch r.outline };
        }
        d.* = .{ .z0 = sl.z0, .z1 = sl.z1, .regions = regs };
    }
    const o = app.panelOrigin(pi);
    parts.append(a, .{ .body = .{ .slabs = slabs, .cones = exact.cones, .rounds = exact.rounds }, .offset = .{ o.x, o.y }, .owner = .{ .panel = doc.state.model.panels.items[pi].id } }) catch return;
    var top: f64 = 0;
    for (exact.slabs) |sl| top = @max(top, sl.z1);
    tileInstances(a, pi, top, instances) catch {};
}

/// Starts building source `src`'s mesh in the background.
fn startMeshJob(src: MeshSource, tolerance: f64) void {
    const m = &doc.state.model;
    const job = doc.state.gpa.create(MeshJob) catch return;
    job.* = .{ .arena = .init(std.heap.c_allocator), .src = src, .rev = m.revision, .gen = doc.doc_generation, .tolerance = tolerance, .parts = &.{} };
    const a = job.arena.allocator();
    var parts: std.ArrayList(@typeInfo(@TypeOf(job.parts)).pointer.child) = .empty;
    var instances: std.ArrayList(RefInstance) = .empty;
    switch (src) {
        .plan => |id| if (m.planIndex(id)) |pk| {
            const plan = m.plans.items[pk].*;
            for (plan.parts) |pt| {
                const pi = m.panelIndex(layout.model.refId(pt.panel)) orelse continue;
                if (app.placedOf(.{ .panel = pi }) == null) continue;
                const steps = planSteps(a, plan, pi) catch continue;
                const exact = layout.fab.body(a, steps, layout.fab.madeRounds(a, m, plan, null, pi) catch &.{}) catch continue;
                meshPart(a, pi, exact, tolerance, &parts, &instances);
            }
        },
        .space => |sid| {
            // Every panel in the space (a shape not promoted is a
            // container only: it has no depth), and the plane under them.
            var b = geom.Box.empty;
            for (m.panels.items, 0..) |pn, pi| {
                if (layout.model.refId(pn.space) != sid) continue;
                b = b.join(app.panelBox(pi));
                if (!pn.promoted) continue;
                const placed = app.placedOf(.{ .panel = pi }) orelse continue;
                const steps = layout.fab.depth(a, m, pi, placed, app.faceTable()) catch continue;
                const exact = layout.fab.body(a, steps, layout.fab.rounds(a, pn.fab) catch &.{}) catch continue;
                meshPart(a, pi, exact, tolerance, &parts, &instances);
            }
            // Its generated objects (made here, where extensions run).
            var extras: std.ArrayList(@typeInfo(@TypeOf(job.extras)).pointer.child) = .empty;
            if (m.spaceIndex(sid)) |si| for (m.spaces.items[si].generated.items) |g| {
                const gc = gen_objects.genCache(g) orelse continue;
                extras.append(a, .{ .mesh = gc.mesh, .at = .{ @floatCast(g.at.x), @floatCast(g.at.y) }, .owner = .{ .generated = g.id } }) catch continue;
                b = b.join(.{ .x0 = g.at.x + gc.box.x0, .y0 = g.at.y + gc.box.y0, .x1 = g.at.x + gc.box.x1, .y1 = g.at.y + gc.box.y1 });
            };
            job.extras = extras.items;
            // Its placed 3D models, standing on its plane.
            if (m.spaceIndex(sid)) |si| for (m.spaces.items[si].models.items) |pm| {
                const ri = m.reference3dIndex(layout.model.refId(pm.reference)) orelse continue;
                const ref = m.references3d.items[ri].*;
                instances.append(a, .{
                    .path = refFile(a, ref),
                    .name = ref.name,
                    .up = ref.up,
                    .scale = ref.units.mm_per(),
                    .colour = .{ .name = ref.name, .color = ref.colour },
                    .owner = .{ .model = pm.id },
                    .x = doc.state.model.posOf(pm).x,
                    .y = doc.state.model.posOf(pm).y,
                    .z = 0,
                    .turn = layout.model.measure.degOf(pm.turn),
                }) catch continue;
                const cur = placed_models.current(pm.*);
                if (cur.foot[0] > 0) b = b.join(cur.bounds(doc.state.model.posOf(cur)));
            };
            if (b.isEmpty()) b = .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 100 };
            const pad = 0.15 * @max(b.width(), b.height()) + 5;
            job.plane = .{ .{ b.x0 - pad, b.y0 - pad }, .{ b.x1 + pad, b.y1 + pad } };
        },
    }
    job.parts = parts.items;
    job.instances = instances.items;
    job.thread = std.Thread.spawn(.{}, MeshJob.run, .{job}) catch {
        job.run();
        mesh_job = job;
        meshJobCollect();
        return;
    };
    mesh_job = job;
}

/// Mesh `ms` moved by `at` (x, y) and appended to `into`, in `a`.
pub fn appendMesh(a: std.mem.Allocator, ms: occt3d.Mesh, at: [2]f32, into: *occt3d.Mesh) !void {
    const base: u32 = @intCast(into.pos.len);
    const pos = try a.alloc([3]f32, into.pos.len + ms.pos.len);
    @memcpy(pos[0..into.pos.len], into.pos);
    for (pos[into.pos.len..], ms.pos) |*d, p| d.* = .{ p[0] + at[0], p[1] + at[1], p[2] };
    const tris = try a.alloc([3]u32, into.tris.len + ms.tris.len);
    @memcpy(tris[0..into.tris.len], into.tris);
    for (tris[into.tris.len..], ms.tris) |*d, t| d.* = .{ t[0] + base, t[1] + base, t[2] + base };
    const colour = try a.alloc(layout.model.FabColour, into.colour.len + ms.colour.len);
    @memcpy(colour[0..into.colour.len], into.colour);
    @memcpy(colour[into.colour.len..], ms.colour);
    const edges = try a.alloc([2]u32, into.edges.len + ms.edges.len);
    @memcpy(edges[0..into.edges.len], into.edges);
    for (edges[into.edges.len..], ms.edges) |*d, e| d.* = .{ e[0] + base, e[1] + base };
    into.* = .{ .pos = pos, .tris = tris, .colour = colour, .edges = edges, .skipped = into.skipped, .solids = into.solids };
}

/// The canvas's plane, the corners `pl`, just under the parts' feet,
/// appended to `into` (two triangles, no edges).
fn addPlane(a: std.mem.Allocator, pl: [2][2]f64, into: *occt3d.Mesh) !void {
    const z: f32 = -0.02;
    const x0: f32 = @floatCast(pl[0][0]);
    const y0: f32 = @floatCast(pl[0][1]);
    const x1: f32 = @floatCast(pl[1][0]);
    const y1: f32 = @floatCast(pl[1][1]);
    const base: u32 = @intCast(into.pos.len);
    const pos = try std.mem.concat(a, [3]f32, &.{ into.pos, &.{ .{ x0, y0, z }, .{ x1, y0, z }, .{ x1, y1, z }, .{ x0, y1, z } } });
    const tris = try std.mem.concat(a, [3]u32, &.{ into.tris, &.{ .{ base, base + 1, base + 2 }, .{ base, base + 2, base + 3 } } });
    const colour = try std.mem.concat(a, layout.model.FabColour, &.{ into.colour, &.{ canvas_plane, canvas_plane } });
    into.* = .{ .pos = pos, .tris = tris, .colour = colour, .edges = into.edges, .skipped = into.skipped, .solids = into.solids };
}

const canvas_plane: layout.model.FabColour = .{ .name = "Canvas", .color = .{ .r = 0xc9, .g = 0xcc, .b = 0xcf } };

/// The plane's opacity in 3D: translucent, so an object's underside
/// shows through it from below (the owner, 2026-12-07).
pub const plane_alpha: u8 = 110;

/// Whether a face's colour is the canvas's plane's (`addPlane`).
pub fn isPlane(c: layout.model.FabColour) bool {
    return c.name.ptr == canvas_plane.name.ptr;
}

/// The OCCT mesh's deflection for a canvas in depth, mm.
pub const depth_tolerance = 0.05;
