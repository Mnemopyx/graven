//! Parts for viewing in 3D, through OCCT: a part's fabrication slabs built
//! as solids (fab.zig, one a colour), then meshed by OCCT's mesher, for the
//! GUI's manufacturing view to draw (decided 2026-11-19: OCCT models and
//! meshes, Graven draws; blueprint "Manufacturing visualization through
//! OCCT"). The GUI imports it as graven_occt3d (OCCT is part of every
//! build, decided 2026-12-01).

const std = @import("std");
const occt = @import("zparades_occt");
const solid = occt.solid;
const layout = @import("graven_layout");
const fab = @import("fab.zig");
/// Solids kept between builds by input hash (zparades' block cache).
pub const ResultCache = occt.ResultCache;
const Allocator = std.mem.Allocator;

pub const Error = Allocator.Error || error{Occt};

/// Triangles to draw: positions (mm), each triangle's corners (wound with
/// the outside counter-clockwise) and colour.
pub const Mesh = struct {
    pos: []const [3]f32 = &.{},
    tris: []const [3]u32 = &.{},
    colour: []const layout.model.FabColour = &.{},
    /// Feature edges (creases between faces) as line segments, two
    /// positions each, for drawing as lines.
    edges: []const [2]u32 = &.{},
    /// Faces OCCT would not sweep (simplified too far: a stroke's sides
    /// crossing), left out.
    skipped: usize = 0,
    /// Fillets and chamfers OCCT would not make: their edges are square.
    unrounded: usize = 0,
    /// The solids it was meshed from, each where it stands (moved by
    /// `at`, mm, in x and y), kept for exact work on what is shown
    /// (sections). The holder frees them (`freeSolids`).
    solids: []const Kept = &.{},

    /// `tris` are the triangles meshed from it (indices into `tris`).
    pub const Kept = struct { solid: *Solid, at: [2]f64, colour: layout.model.FabColour, tris: [2]usize = .{ 0, 0 } };

    pub fn freeSolids(m: Mesh) void {
        for (m.solids) |k| freeSolid(k.solid);
    }
};

/// `body` as OCCT solids, meshed within `deflection` mm, moved by
/// `offset` (where the part sits), appended to `into` (in `a`).
/// `cache`: solids kept from earlier builds (`results`, whose allocator
/// must be `gpa`): a part whose operations' inputs are unchanged is not
/// built again, and its faces keep the triangles OCCT gave them.
pub fn meshBody(gpa: Allocator, a: Allocator, body: layout.fab.Body, offset: [2]f64, deflection: f64, cache: ?*occt.ResultCache, stop: ?layout.place.Stop, into: *Mesh) (Error || error{Canceled})!void {
    var built = try fab.buildUntil(gpa, a, body, .{ .cache = cache }, stop);
    // With a cache, its meshes too, by the solid's input hash.
    const meshes: ?*MeshCache = if (cache != null) &part_meshes else null;
    defer built.deinit(gpa);
    var kept: std.ArrayList(Mesh.Kept) = .empty;
    errdefer for (kept.items[into.solids.len..]) |k| freeSolid(k.solid);
    try kept.appendSlice(a, into.solids);
    var pos: std.ArrayList([3]f32) = .empty;
    var tris: std.ArrayList([3]u32) = .empty;
    var colour: std.ArrayList(layout.model.FabColour) = .empty;
    try pos.appendSlice(a, into.pos);
    try tris.appendSlice(a, into.tris);
    try colour.appendSlice(a, into.colour);
    var edges: std.ArrayList([2]u32) = .empty;
    try edges.appendSlice(a, into.edges);
    for (built.parts) |*p| {
        try layout.place.Stop.check(stop);
        const m = if (meshes) |mc| try mc.meshOf(gpa, a, p, deflection) else blk: {
            const got = solid.mesh.mesh(gpa, &p.solid, deflection, 0.6) catch |e| return occtErr(e);
            defer got.deinit(gpa);
            break :blk try PartMesh.copy(a, got.xyz, got.idx, got.edges);
        };
        const n_verts = m.xyz.len / 3;
        const n_tris = m.idx.len / 3;
        const base: u32 = @intCast(pos.items.len);
        try kept.append(a, .{ .solid = try newSolid(p.solid.clone()), .at = offset, .colour = p.colour, .tris = .{ tris.items.len, tris.items.len + n_tris } });
        for (0..n_verts) |i| try pos.append(a, .{ m.xyz[3 * i] + @as(f32, @floatCast(offset[0])), m.xyz[3 * i + 1] + @as(f32, @floatCast(offset[1])), m.xyz[3 * i + 2] });
        for (0..n_tris) |i| {
            try tris.append(a, .{ base + m.idx[3 * i], base + m.idx[3 * i + 1], base + m.idx[3 * i + 2] });
            try colour.append(a, p.colour);
        }
        for (0..m.edges.len / 2) |i| try edges.append(a, .{ base + m.edges[2 * i], base + m.edges[2 * i + 1] });
    }
    into.* = .{ .pos = pos.items, .tris = tris.items, .colour = colour.items, .edges = edges.items, .skipped = into.skipped + built.skipped.len - built.unrounded, .unrounded = into.unrounded + built.unrounded, .solids = kept.items };
}

/// A part's mesh, where it was made (OCCT's arrays, copied).
const PartMesh = struct {
    xyz: []const f32,
    idx: []const u32,
    edges: []const u32,

    fn copy(a: Allocator, xyz: []const f32, idx: []const u32, edges: []const u32) Allocator.Error!PartMesh {
        return .{ .xyz = try a.dupe(f32, xyz), .idx = try a.dupe(u32, idx), .edges = try a.dupe(u32, edges) };
    }
};

/// Parts' meshes kept by their solid's input hash and the deflection:
/// meshing (OCCT's, then the arrays read out) costs more than a cached
/// solid, so a part whose operations are unchanged is not meshed again.
/// The least recently used dropped past `max`. Safe between threads.
pub const MeshCache = struct {
    max: usize = 256,
    map: std.AutoHashMapUnmanaged(u64, struct { mesh: PartMesh, used: u64 }) = .empty,
    tick: u64 = 0,
    lock: std.atomic.Mutex = .unlocked,
    hits: u64 = 0,
    misses: u64 = 0,

    const gpa = std.heap.c_allocator;

    /// Part `p`'s mesh within `deflection` (kept, or made and kept), in `a`.
    fn meshOf(mc: *MeshCache, mgpa: Allocator, a: Allocator, p: *fab.Part, deflection: f64) Error!PartMesh {
        const key = std.hash.Wyhash.hash(p.hash, std.mem.asBytes(&deflection));
        {
            mc.hold();
            defer mc.lock.unlock();
            if (mc.map.getPtr(key)) |e| {
                mc.tick += 1;
                e.used = mc.tick;
                mc.hits += 1;
                return PartMesh.copy(a, e.mesh.xyz, e.mesh.idx, e.mesh.edges);
            }
            mc.misses += 1;
        }
        const got = solid.mesh.mesh(mgpa, &p.solid, deflection, 0.6) catch |e| return occtErr(e);
        defer got.deinit(mgpa);
        mc.hold();
        defer mc.lock.unlock();
        if (!mc.map.contains(key)) keep: {
            const kept = PartMesh.copy(gpa, got.xyz, got.idx, got.edges) catch break :keep;
            if (mc.map.count() >= mc.max) mc.dropOldest();
            mc.tick += 1;
            mc.map.put(gpa, key, .{ .mesh = kept, .used = mc.tick }) catch free(kept);
        }
        return PartMesh.copy(a, got.xyz, got.idx, got.edges);
    }

    fn hold(mc: *MeshCache) void {
        while (!mc.lock.tryLock()) std.atomic.spinLoopHint();
    }

    fn free(m: PartMesh) void {
        gpa.free(m.xyz);
        gpa.free(m.idx);
        gpa.free(m.edges);
    }

    fn dropOldest(mc: *MeshCache) void {
        var oldest: ?u64 = null;
        var at: u64 = std.math.maxInt(u64);
        var it = mc.map.iterator();
        while (it.next()) |e| if (e.value_ptr.used < at) {
            at = e.value_ptr.used;
            oldest = e.key_ptr.*;
        };
        if (oldest) |k| if (mc.map.fetchRemove(k)) |kv| free(kv.value.mesh);
    }
};

/// The meshes `meshBody` keeps when given a solid cache.
pub var part_meshes: MeshCache = .{};

/// A 3D reference file's surface (STEP), meshed within `deflection` mm,
/// in the file's own axes (mm), one colour: what `placeInstances` copies.
pub const RefMesh = struct {
    pos: []const [3]f32 = &.{},
    tris: []const [3]u32 = &.{},
    edges: []const [2]u32 = &.{},
};

/// STEP file `path` read and meshed (in `a`).
pub fn meshStep(a: Allocator, path: []const u8, deflection: f64) Error!RefMesh {
    var s = try readStep(a, path);
    defer s.deinit();
    const m = try meshOf(a, &s, deflection);
    return .{ .pos = m.pos, .tris = m.tris, .edges = m.edges };
}

/// A face of a 3D reference (`stepFaces`): its surface's kind, area (mm²),
/// centroid and normal (outward) in the file's axes, and its boundary's
/// edges as polylines (mm).
pub const Face = struct {
    surface: Surface,
    area: f64,
    centroid: [3]f64,
    normal: [3]f64,
    polys: []const []const [3]f64,
};

pub const Surface = enum { plane, cylinder, cone, sphere, torus, bspline, other };

/// STEP file `path`'s faces, their edges within `deflection` mm (in `a`).
pub fn stepFaces(a: Allocator, path: []const u8, deflection: f64) Error![]const Face {
    var s = try readStep(a, path);
    defer s.deinit();
    const f = solid.mesh.faces(a, &s, deflection) catch |e| return occtErr(e);
    const faces = try a.alloc(Face, f.faces.len);
    for (faces, f.faces) |*out, fi| {
        const polys = try a.alloc([]const [3]f64, fi.n_polys);
        for (polys, f.polys[fi.first_poly..][0..fi.n_polys]) |*pl, p| pl.* = f.pts[p[0]..][0..p[1]];
        out.* = .{
            .surface = @fromBackingInt(@intCast(@backingInt(fi.surface))),
            .area = fi.area,
            .centroid = fi.centroid,
            .normal = fi.normal,
            .polys = polys,
        };
    }
    return faces;
}

/// `body` as OCCT solids, one a colour, written as STEP at `path` (each
/// solid named `name` and its colour), as graven-fab writes a part; asks
/// `stop` as it goes, and leaves no file when told to. Its size.
pub fn writeStep(gpa: Allocator, a: Allocator, io: std.Io, body: layout.fab.Body, name: []const u8, path: []const u8, stop: ?layout.place.Stop) (Error || error{Canceled})!u64 {
    var built = try fab.buildUntil(gpa, a, body, .{}, stop);
    defer built.deinit(gpa);
    var doc: solid.doc.Doc = undefined;
    doc.init() catch |e| return occtErr(e);
    defer doc.deinit();
    try built.addTo(&doc, name, a);
    return doc.saveStep(io, path, stop) catch |e| if (e == error.Canceled) error.Canceled else occtErr(e);
}

/// Rounds 3MF files' edges.
pub const Rounding = fab.Rounding;

/// The bridge's last error, for messages.
pub fn lastError() []const u8 {
    return fab.lastError();
}

fn occtErr(e: anyerror) Error {
    return fab.noted(e);
}

/// A solid kept past the call that made it (a mesh's, an extension's,
/// zparades' script/host.zig), on the heap: free with `freeSolid`.
pub const Solid = occt.Shape;

/// `sh` moved to the heap.
pub fn newSolid(sh: Solid) Error!*Solid {
    return occt.toHeap(sh);
}

pub fn freeSolid(s: *Solid) void {
    occt.freeHeap(s);
}

/// The shape a STEP file holds.
fn readStep(a: Allocator, path: []const u8) Error!Solid {
    return solid.mesh.readStep(try a.dupeSentinel(u8, path, 0)) catch |e| occtErr(e);
}

/// Solid `s` moved by `d` (mm), a new solid.
pub fn translate(s: *const Solid, d: [3]f64) Error!*Solid {
    return newSolid(solid.translate(s, d) catch |e| return occtErr(e));
}

const Tris = struct { pos: []const [3]f32, tris: []const [3]u32, edges: []const [2]u32 };

fn meshOf(a: Allocator, s: *const Solid, deflection: f64) Error!Tris {
    const m = solid.mesh.mesh(a, s, deflection, 0.5) catch |e| return occtErr(e);
    return .{
        .pos = std.mem.bytesAsSlice([3]f32, std.mem.sliceAsBytes(m.xyz)),
        .tris = std.mem.bytesAsSlice([3]u32, std.mem.sliceAsBytes(m.idx)),
        .edges = std.mem.bytesAsSlice([2]u32, std.mem.sliceAsBytes(m.edges)),
    };
}

/// Solid `s` meshed within `deflection` mm, one colour (in `a`).
pub fn meshSolid(a: Allocator, s: *const Solid, deflection: f64, colour: layout.model.FabColour) Error!Mesh {
    const m = try meshOf(a, s, deflection);
    const cols = try a.alloc(layout.model.FabColour, m.tris.len);
    @memset(cols, colour);
    return .{ .pos = m.pos, .tris = m.tris, .colour = cols, .edges = m.edges };
}

/// A plane in space: its origin, its x and its normal.
pub const Plane = occt.Plane;

/// Where `plane` cuts solid `s`, exactly: each outline and hole as points
/// within `tolerance` mm of it, in the plane's own x and y, in `a`. Not
/// closed (the last point is not the first again); none where it misses.
pub fn section(a: Allocator, s: *const Solid, plane: Plane, tolerance: f64) Error![]const []const layout.geom.Point {
    const faces = occt.section(a, s, plane) catch |e| return occtErr(e);
    var out: std.ArrayList([]const layout.geom.Point) = .empty;
    for (faces) |f| for (0..1 + f.holes.len) |k| {
        const pts = layout.geom.grow.flatten(a, if (k == 0) f.outer else f.holes[k - 1], tolerance) catch continue;
        if (pts.len > 1) try out.append(a, pts);
    };
    return out.items;
}

/// Profiles projected onto solids until they meet a shell, and what each
/// mode then does.
pub const ProjectMode = occt.ProjectMode;
pub const project = occt.project;

/// Solid `s` written to a STEP file at `path`, named `name`, in `rgb` (0..1).
pub fn writeSolidStep(a: Allocator, io: std.Io, s: *const Solid, name: []const u8, rgb: [3]f64, path: []const u8) Error!void {
    var doc: solid.doc.Doc = undefined;
    doc.init() catch |e| return occtErr(e);
    defer doc.deinit();
    doc.addSolid(try a.dupeSentinel(u8, name, 0), rgb, s) catch |e| return occtErr(e);
    _ = doc.saveStep(io, path, null) catch |e| return occtErr(e);
}

/// What a 3D view is written as for other programs: glTF 2.0 binary (one
/// .glb), glTF 2.0 with its buffer beside it (.gltf + .bin), or Wavefront
/// OBJ (.obj + .mtl).
pub const MeshFormat = enum {
    glb,
    gltf,
    obj,

    /// The format a file name asks for, by its extension; null: none of them.
    pub fn of(path: []const u8) ?MeshFormat {
        const ext = std.fs.path.extension(path);
        if (std.ascii.eqlIgnoreCase(ext, ".glb")) return .glb;
        if (std.ascii.eqlIgnoreCase(ext, ".gltf")) return .gltf;
        if (std.ascii.eqlIgnoreCase(ext, ".obj")) return .obj;
        return null;
    }
};

/// A part, where it stands, and its name.
pub const NamedBody = struct { name: []const u8, body: layout.fab.Body, offset: [2]f64 };

/// A solid made elsewhere (a generated object's), where it stands, its
/// name and colour (0..1).
pub const PlacedSolid = struct { name: []const u8, solid: *const Solid, at: [2]f64, rgb: [3]f64 };

/// `parts` (built as solids, one a colour, each named "<name> (<colour>)")
/// and `solids`, each moved to where it stands, meshed within
/// `deflection` mm and written at `path` as `format`, colours kept.
pub fn writeMeshFile(gpa: Allocator, a: Allocator, parts: []const NamedBody, solids: []const PlacedSolid, path: []const u8, format: MeshFormat, deflection: f64) Error!void {
    var doc: solid.doc.Doc = undefined;
    doc.init() catch |e| return occtErr(e);
    defer doc.deinit();
    for (parts) |pt| {
        var built = try fab.build(gpa, a, pt.body, .{});
        defer built.deinit(gpa);
        for (built.parts) |*p| {
            const name = try std.fmt.allocPrintSentinel(a, "{s} ({s})", .{ pt.name, p.colour.name }, 0);
            try addMoved(&doc, name, fab.rgbOf(p.colour), &p.solid, pt.offset);
        }
    }
    for (solids) |s| try addMoved(&doc, try a.dupeSentinel(u8, s.name, 0), s.rgb, s.solid, s.at);
    const z = try a.dupeSentinel(u8, path, 0);
    (switch (format) {
        .glb => doc.writeGltf(z, deflection, true, "Graven"),
        .gltf => doc.writeGltf(z, deflection, false, "Graven"),
        .obj => doc.writeObj(z, deflection),
    }) catch |e| return occtErr(e);
}

fn addMoved(doc: *solid.doc.Doc, name: [:0]const u8, rgb: [3]f64, s: *const Solid, at: [2]f64) Error!void {
    var moved = solid.translate(s, .{ at[0], at[1], 0 }) catch |e| return occtErr(e);
    defer moved.deinit();
    doc.addSolid(name, rgb, &moved) catch |e| return occtErr(e);
}
