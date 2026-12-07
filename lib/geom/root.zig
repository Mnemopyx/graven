//! Planar geometry: Graven's operations on the topology library's curves
//! (points, affine transforms, segments and contours: lib/topo/curve.zig).
//!
//! Units are whatever the caller works in: font units for glyph outlines,
//! mm once placed. Coordinates are f64; y points up.

const std = @import("std");
/// The basic types live in the topology library (lib/topo/curve.zig, the
/// owner 2026-12-07: Graven's geometry folds into it); re-exported here so
/// the rest of Graven keeps writing `geom.Point`.
const curve = @import("graven_topo").curve;

pub const spring = @import("spring.zig");
/// The nonzero region of overlapping polygons, as simple loops.
pub const fill = @import("fill.zig");
pub const boolean = curve.boolean;
pub const earcut = @import("earcut.zig");
/// Outlines grown outward: a heavier weight.
pub const grow = @import("grow.zig");
pub const simplify = @import("simplify.zig");
/// Multi-channel signed distance fields: glyphs drawn at any size, grown.
pub const msdf = @import("msdf.zig");
/// A stroke font: text as polylines, turned and sized freely (annotations).
pub const strokefont = @import("strokefont.zig");
/// The shortest route between two directed ends, bending no more sharply
/// than a given radius (Dubins paths, with straight leads).
pub const dubins = @import("dubins.zig");
/// Polyline paths (rings and lines): the nearest point on one to a point,
/// inside, area.
pub const path = @import("path.zig");
/// Strokes: a path's ink at a pen width, with caps and joins.
pub const stroke = @import("stroke.zig");
pub const wrap = @import("wrap.zig");
/// An open path shortened at its ends by lengths along it, and its end
/// directions (a connection stopping at its end marks).
pub const trim = @import("trim.zig");
/// An area filled with tiles sharing their vertices (triangles, squares,
/// hexagons), cut to it or whole only.
pub const tessellate = @import("tessellate.zig");
/// Snapping drags to targets (edges, centres, lines, points, the grid),
/// with the guides that show it.
pub const snap = @import("snap.zig");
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
    _ = fill;
    _ = boolean;
    _ = earcut;
    _ = grow;
    _ = simplify;
    _ = msdf;
    _ = strokefont;
    _ = path;
    _ = stroke;
    _ = trim;
    _ = tessellate;
    _ = wrap;
    _ = snap;
}
