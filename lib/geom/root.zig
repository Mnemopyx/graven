//! Planar geometry: Graven's operations on the topology library's curves
//! (points, affine transforms, segments and contours: zparades' curve.zig).
//!
//! Units are whatever the caller works in: font units for glyph outlines,
//! mm once placed. Coordinates are f64; y points up.

const std = @import("std");
/// The basic types live in the topology library (zparades' curve.zig, the
/// owner 2026-12-07: Graven's geometry folds into it); re-exported here so
/// the rest of Graven keeps writing `geom.Point`.
const topo = @import("zparades");
const curve = topo.curve;

pub const spring = @import("spring.zig");
/// The nonzero region of overlapping polygons, as simple loops.
pub const fill = topo.fill;
pub const boolean = curve.boolean;
pub const earcut = topo.earcut;
/// Outlines grown outward: a heavier weight.
pub const grow = topo.grow;
pub const simplify = topo.simplify;
/// Curves as straight pieces for a screen (`apps/gui/curves.zig`).
pub const flat = topo.flat;
/// Lines and areas clipped to what a window shows (`apps/gui/in_view.zig`).
pub const window = topo.window;
/// Multi-channel signed distance fields: glyphs drawn at any size, grown.
pub const msdf = @import("msdf.zig");
/// A stroke font: text as polylines, turned and sized freely (annotations).
pub const strokefont = @import("strokefont.zig");
/// The shortest route between two directed ends, bending no more sharply
/// than a given radius (Dubins paths, with straight leads).
pub const dubins = topo.dubins;
/// Polyline paths (rings and lines): the nearest point on one to a point,
/// inside, area.
pub const path = topo.path;
/// Strokes: a path's ink at a pen width, with caps and joins.
pub const stroke = topo.stroke;
pub const wrap = topo.wrap;
/// An open path shortened at its ends by lengths along it, and its end
/// directions (a connection stopping at its end marks).
pub const trim = topo.trim;
/// An area filled with tiles sharing their vertices (triangles, squares,
/// hexagons), cut to it or whole only.
pub const tessellate = topo.tessellate;
/// Snapping drags to targets (edges, centres, lines, points, the grid),
/// with the guides that show it.
pub const snap = @import("snap.zig");
/// Triangles read from mesh files (positions, corners).
/// Vectors in space, of f64 and, for meshes, f32.
pub const Vec3 = @import("vec3.zig").Vec3;
pub const v3 = Vec3(f64);
pub const v3f = Vec3(f32);
pub const TriMesh = @import("trimesh.zig").Mesh;
/// Lengths along curves (exact where there is a closed form, integrated
/// otherwise) and places at lengths along a path: equal subdivisions.
pub const arclength = curve.arclength;

pub const Point = curve.Point;
pub const Affine = curve.Affine;
pub const Transform = curve.Transform;
pub const mappedBounds = curve.mappedBounds;
pub const Box = curve.Box;
pub const Conic = curve.Conic;
pub const arc = curve.arc;
pub const ellipseArc = curve.ellipseArc;
pub const Segment = curve.Segment;
pub const cubicAt = curve.cubicAt;
pub const cubicDeriv = curve.cubicDeriv;
pub const cubicNearest = curve.cubicNearest;
pub const cubicPart = curve.cubicPart;
pub const cubicSplit = curve.cubicSplit;
pub const Wire = curve.Wire;
pub const Arc = curve.Arc;
pub const withoutArcs = curve.withoutArcs;
pub const Name = curve.Name;
pub const Edge = curve.Edge;
pub const Region = curve.Region;
pub const FillRule = curve.FillRule;

test {
    _ = arclength;
    _ = spring;
    _ = boolean;
    _ = msdf;
    _ = strokefont;
    _ = snap;
}
