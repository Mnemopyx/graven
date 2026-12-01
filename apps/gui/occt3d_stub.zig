//! What the GUI imports for 3D views when it is built without OCCT
//! (`zig build gui-build` without -Docct-prebuilt or -Docct): the same
//! interface as bridge/occt/view3d.zig, saying it is not there.

const std = @import("std");
const layout = @import("graven_layout");
const Allocator = std.mem.Allocator;

pub const available = false;

pub const Error = Allocator.Error || error{ Occt, Unavailable };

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

pub fn meshSlabs(gpa: Allocator, a: Allocator, slabs: []const layout.fab.Slab, offset: [2]f64, deflection: f64, into: *Mesh) Error!void {
    _ = .{ gpa, a, slabs, offset, deflection, into };
    return error.Unavailable;
}

pub const RefMesh = struct {
    pos: []const [3]f32 = &.{},
    tris: []const [3]u32 = &.{},
    edges: []const [2]u32 = &.{},
};

pub fn meshStep(a: Allocator, path: []const u8, deflection: f64) Error!RefMesh {
    _ = .{ a, path, deflection };
    return error.Unavailable;
}

pub const Face = struct {
    surface: Surface,
    area: f64,
    centroid: [3]f64,
    normal: [3]f64,
    polys: []const []const [3]f64,
};

pub const Surface = enum { plane, cylinder, cone, sphere, torus, bspline, other };

pub fn stepFaces(a: Allocator, path: []const u8, deflection: f64) Error![]const Face {
    _ = .{ a, path, deflection };
    return error.Unavailable;
}

pub fn writeStep(gpa: Allocator, a: Allocator, slabs: []const layout.fab.Slab, name: []const u8, path: []const u8) Error!void {
    _ = .{ gpa, a, slabs, name, path };
    return error.Unavailable;
}

pub fn lastError() []const u8 {
    return "this build has no OCCT (build it with -Docct-prebuilt)";
}
