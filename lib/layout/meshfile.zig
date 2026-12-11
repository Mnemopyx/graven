//! Mesh files read as 3D references (plan 9, the owner 2026-12-06: STL and
//! 3MF as well as STEP, read-only): which reader a file takes, by its
//! extension. The readers are formats (`graven_format_stl`,
//! `graven_format_threemf`); STEP is read through OCCT. Nothing here edits
//! a mesh: it is shown, placed and printed as it is.

const std = @import("std");
const geom = @import("graven_geom");
const stl = @import("graven_format_stl");
const threemf = @import("graven_format_threemf");
const Allocator = std.mem.Allocator;

pub const Mesh = geom.TriMesh;
pub const Error = Allocator.Error || error{ BadMesh, Unsupported };

/// Which kind of mesh file `path` names, by its extension; null for any
/// other (STEP, read through OCCT).
pub const Kind = enum { stl, threemf };
pub fn kindOf(path: []const u8) ?Kind {
    if (stl.info.matches(path)) return .stl;
    if (threemf.info.matches(path)) return .threemf;
    return null;
}

/// The mesh in `bytes`, a file of kind `kind`.
pub fn read(a: Allocator, kind: Kind, bytes: []const u8) Error!Mesh {
    return switch (kind) {
        .stl => stl.read(a, bytes),
        .threemf => threemf.read.read3mf(a, bytes),
    };
}

pub const readStl = stl.read;
pub const read3mf = threemf.read.read3mf;
