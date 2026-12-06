//! Parts for viewing in 3D, through OCCT: a part's fabrication slabs built
//! as solids (fab.zig, one a colour), then meshed by OCCT's mesher, for the
//! GUI's manufacturing view to draw (decided 2026-11-19: OCCT models and
//! meshes, Graven draws; blueprint "Manufacturing visualization through
//! OCCT"). The GUI imports it as graven_occt3d (OCCT is part of every
//! build, decided 2026-12-01).

const std = @import("std");
const c = @import("occt_shim");
const layout = @import("graven_layout");
const fab = @import("fab.zig");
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
};

/// `slabs` as OCCT solids, meshed within `deflection` mm, moved by
/// `offset` (where the part sits), appended to `into` (in `a`).
pub fn meshSlabs(gpa: Allocator, a: Allocator, slabs: []const layout.fab.Slab, offset: [2]f64, deflection: f64, into: *Mesh) Error!void {
    var built = try fab.build(gpa, a, slabs, .{});
    defer built.deinit(gpa);
    var pos: std.ArrayList([3]f32) = .empty;
    var tris: std.ArrayList([3]u32) = .empty;
    var colour: std.ArrayList(layout.model.FabColour) = .empty;
    try pos.appendSlice(a, into.pos);
    try tris.appendSlice(a, into.tris);
    try colour.appendSlice(a, into.colour);
    var edges: std.ArrayList([2]u32) = .empty;
    try edges.appendSlice(a, into.edges);
    for (built.parts) |p| {
        var m: c.os_mesh = undefined;
        if (c.os_solid_mesh(p.solid, deflection, 0.6, &m) != c.OS_OK) return error.Occt;
        defer c.os_mesh_free(&m);
        const base: u32 = @intCast(pos.items.len);
        for (0..m.n_verts) |i| try pos.append(a, .{ m.xyz[3 * i] + @as(f32, @floatCast(offset[0])), m.xyz[3 * i + 1] + @as(f32, @floatCast(offset[1])), m.xyz[3 * i + 2] });
        for (0..m.n_tris) |i| {
            try tris.append(a, .{ base + m.idx[3 * i], base + m.idx[3 * i + 1], base + m.idx[3 * i + 2] });
            try colour.append(a, p.colour);
        }
        for (0..m.n_edges) |i| try edges.append(a, .{ base + m.edges[2 * i], base + m.edges[2 * i + 1] });
    }
    into.* = .{ .pos = pos.items, .tris = tris.items, .colour = colour.items, .edges = edges.items, .skipped = into.skipped + built.skipped.len };
}

/// A 3D reference file's surface (STEP), meshed within `deflection` mm,
/// in the file's own axes (mm), one colour: what `placeInstances` copies.
pub const RefMesh = struct {
    pos: []const [3]f32 = &.{},
    tris: []const [3]u32 = &.{},
    edges: []const [2]u32 = &.{},
};

/// STEP file `path` read and meshed (in `a`).
pub fn meshStep(a: Allocator, path: []const u8, deflection: f64) Error!RefMesh {
    const z = try a.dupeSentinel(u8, path, 0);
    var s: ?*c.os_solid = null;
    if (c.os_read_step(z.ptr, &s) != c.OS_OK) return error.Occt;
    defer c.os_solid_free(s);
    var m: c.os_mesh = undefined;
    if (c.os_solid_mesh(s, deflection, 0.5, &m) != c.OS_OK) return error.Occt;
    defer c.os_mesh_free(&m);
    const pos = try a.alloc([3]f32, m.n_verts);
    for (pos, 0..) |*p, i| p.* = .{ m.xyz[3 * i], m.xyz[3 * i + 1], m.xyz[3 * i + 2] };
    const tris = try a.alloc([3]u32, m.n_tris);
    for (tris, 0..) |*t, i| t.* = .{ m.idx[3 * i], m.idx[3 * i + 1], m.idx[3 * i + 2] };
    const edges = try a.alloc([2]u32, m.n_edges);
    for (edges, 0..) |*e, i| e.* = .{ m.edges[2 * i], m.edges[2 * i + 1] };
    return .{ .pos = pos, .tris = tris, .edges = edges };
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
    const z = try a.dupeSentinel(u8, path, 0);
    var s: ?*c.os_solid = null;
    if (c.os_read_step(z.ptr, &s) != c.OS_OK) return error.Occt;
    defer c.os_solid_free(s);
    var f: c.os_faces = undefined;
    if (c.os_shape_faces(s, deflection, &f) != c.OS_OK) return error.Occt;
    defer c.os_faces_free(&f);
    const faces = try a.alloc(Face, f.n_faces);
    for (faces, 0..) |*out, i| {
        const fi = f.faces[i];
        const polys = try a.alloc([]const [3]f64, fi.n_polys);
        for (polys, 0..) |*pl, k| {
            const p = f.polys[fi.first_poly + k];
            const pts = try a.alloc([3]f64, p.n_pts);
            for (pts, 0..) |*q, j| q.* = .{ f.pts[3 * (p.first_pt + j)], f.pts[3 * (p.first_pt + j) + 1], f.pts[3 * (p.first_pt + j) + 2] };
            pl.* = pts;
        }
        out.* = .{
            .surface = switch (fi.surface) {
                c.OS_SURF_PLANE => .plane,
                c.OS_SURF_CYLINDER => .cylinder,
                c.OS_SURF_CONE => .cone,
                c.OS_SURF_SPHERE => .sphere,
                c.OS_SURF_TORUS => .torus,
                c.OS_SURF_BSPLINE => .bspline,
                else => .other,
            },
            .area = fi.area,
            .centroid = fi.centroid,
            .normal = fi.normal,
            .polys = polys,
        };
    }
    return faces;
}

/// `slabs` as OCCT solids, one a colour, written as STEP at `path` (each
/// solid named `name` and its colour), as graven-fab writes a part.
pub fn writeStep(gpa: Allocator, a: Allocator, slabs: []const layout.fab.Slab, name: []const u8, path: []const u8) Error!void {
    var built = try fab.build(gpa, a, slabs, .{});
    defer built.deinit(gpa);
    var doc: ?*c.os_doc = null;
    if (c.os_doc_new(&doc) != c.OS_OK) return error.Occt;
    defer c.os_doc_free(doc);
    try built.addTo(doc.?, name, a);
    const z = try a.dupeSentinel(u8, path, 0);
    if (c.os_doc_write_step(doc.?, z.ptr) != c.OS_OK) return error.Occt;
}

/// The bridge's last error, for messages.
pub fn lastError() []const u8 {
    return fab.lastError();
}

/// A solid made elsewhere (an extension's, wasm_geom.zig), owned by the
/// caller: free with `freeSolid`.
pub const Solid = c.os_solid;

pub fn freeSolid(s: *Solid) void {
    c.os_solid_free(s);
}

/// Solid `s` meshed within `deflection` mm, one colour (in `a`).
pub fn meshSolid(a: Allocator, s: *const Solid, deflection: f64, colour: layout.model.FabColour) Error!Mesh {
    var m: c.os_mesh = undefined;
    if (c.os_solid_mesh(s, deflection, 0.5, &m) != c.OS_OK) return error.Occt;
    defer c.os_mesh_free(&m);
    const pos = try a.alloc([3]f32, m.n_verts);
    for (pos, 0..) |*p, i| p.* = .{ m.xyz[3 * i], m.xyz[3 * i + 1], m.xyz[3 * i + 2] };
    const tris = try a.alloc([3]u32, m.n_tris);
    for (tris, 0..) |*t, i| t.* = .{ m.idx[3 * i], m.idx[3 * i + 1], m.idx[3 * i + 2] };
    const edges = try a.alloc([2]u32, m.n_edges);
    for (edges, 0..) |*e, i| e.* = .{ m.edges[2 * i], m.edges[2 * i + 1] };
    const cols = try a.alloc(layout.model.FabColour, m.n_tris);
    @memset(cols, colour);
    return .{ .pos = pos, .tris = tris, .colour = cols, .edges = edges };
}

/// Solid `s` written to a STEP file at `path`, named `name`, in `rgb` (0..1).
pub fn writeSolidStep(a: Allocator, s: *const Solid, name: []const u8, rgb: [3]f64, path: []const u8) Error!void {
    var doc: ?*c.os_doc = null;
    if (c.os_doc_new(&doc) != c.OS_OK) return error.Occt;
    defer c.os_doc_free(doc);
    const n = try a.dupeSentinel(u8, name, 0);
    if (c.os_doc_add_solid(doc.?, n.ptr, &rgb, s) != c.OS_OK) return error.Occt;
    const z = try a.dupeSentinel(u8, path, 0);
    if (c.os_doc_write_step(doc.?, z.ptr) != c.OS_OK) return error.Occt;
}
