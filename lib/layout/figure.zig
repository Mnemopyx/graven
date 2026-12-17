//! Figures: line art kept in the document as a prototype, its ink only
//! (no boundary: a figure's placements carry those). A figure is paths,
//! back to front; each path is subpaths of exact segments (lines,
//! quadratics, cubics, conics), open or closed, with an optional fill and
//! an optional stroke (a pen: colour, width, caps, joins). What it makes,
//! its ink, is computed from them (`ink`): the fill's region, and the
//! stroke's outline (`geom.stroke`) over it. A figure's ink, not its
//! paths, is what is drawn, measured and made.
//!
//! Figures come from SVG files (`svg.zig`), mm, y up, their origin the
//! drawing's bottom left.

const std = @import("std");
const geom = @import("graven_geom");
const art = @import("art.zig");

const Allocator = std.mem.Allocator;
const Point = geom.Point;
const Box = geom.Box;
const Segment = geom.Segment;

/// A run of segments, each starting where the one before ends; closed when
/// its end joins its start (a fill closes an open one with a line).
pub const Subpath = struct {
    segments: []const Segment,
    closed: bool = false,
};

pub const FillRule = enum { nonzero, evenodd };

pub const Stroke = struct {
    color: art.Color,
    /// mm.
    width: f64,
    cap: geom.stroke.Cap = .butt,
    join: geom.stroke.Join = .miter,
    miter_limit: f64 = 4,
    /// Dashes: lengths along the path, mm, on and off in turn (SVG's
    /// stroke-dasharray; an odd count repeats twice over); empty is solid.
    /// An on length of 0 with round or square caps is a dot.
    dash: []const f64 = &.{},
    /// How far into the pattern the path starts, mm.
    dash_offset: f64 = 0,
};

pub const Path = struct {
    subpaths: []const Subpath,
    fill: ?art.Color = null,
    /// An image painting the fill's area instead of its colour (`fill`
    /// then the colour standing for it).
    image: ?art.ImagePaint = null,
    fill_rule: FillRule = .nonzero,
    stroke: ?Stroke = null,
    /// Its fill is a pen's mark (a connection's arrowhead or dot): ink,
    /// made with the strokes, not a fill.
    pen: bool = false,
    /// A cutout fill's whole area (its fill style means a cutout): what
    /// an editor marks as cut out, in screen units, in place of the
    /// pattern in `subpaths`, which output keeps as it is.
    cutout: ?[]const geom.Wire = null,
};

/// What fills an area: solid, or a hatch of parallel lines.
pub const Pattern = union(enum) {
    solid,
    hatch: Hatch,
    /// One of the document's images, covering the area (cropped to it,
    /// its proportions kept) and printed `bleed` past its edge.
    image: Image,

    pub const Image = struct {
        /// The image (`Model.image_files`).
        image: @import("model.zig").ObjectId,
        /// How far past the area's edge it is printed, mm, so that it
        /// reaches the cut edge however the cut and the print register.
        bleed: f64 = 2,
        /// 1: just covers the area and its bleed; more enlarges it.
        scale: f64 = 1,
        /// Its centre moved from the area's, mm.
        offset: Point = .{ .x = 0, .y = 0 },
        /// Degrees, anticlockwise.
        turn: f64 = 0,
    };

    pub const Hatch = struct {
        /// Degrees, anticlockwise from the x axis.
        angle: f64 = 45,
        /// mm, line to line (centres).
        spacing: f64 = 1,
        /// mm, each line's width.
        width: f64 = 0.15,
    };
};

/// An area of a sketch filled in a fill style: inside the closed path
/// its geometry `geoms` makes; with `enclosed` off, the closed paths of
/// the sketch's other geometry inside it are left out (holes).
pub const Fill = struct {
    /// Whole curves of its boundary.
    geoms: []const u32,
    /// Pieces of curves in its boundary (between their cuts:
    /// `sketch.pieces`).
    pieces: []const Piece = &.{},
    /// Its fill style (`Model.fill_styles`).
    style: @import("model.zig").ObjectId,
    enclosed: bool = false,
    /// Or a tessellation's cell (the owner, 2026-11-30: a tile's own
    /// image): its boundary is that cell's, whatever the tessellation's
    /// spacing, gap or area becomes, named by its place in the pattern.
    cell: ?Cell = null,

    pub const Cell = struct { geom: u32, i: i64, j: i64, k: u8 };
};

/// Part of a sketch's curve, between two points on it (`sketch.pieces`).
pub const Piece = @import("zparades_sketch").pieces.Piece;

/// A sketch's geometry inked: drawn as a stroke in a stroke style.
pub const Ink = struct {
    /// The geometry, in the figure's sketch.
    geom: u32,
    /// Which of its curves (a macro's ring or border, by index).
    part: @import("zparades_sketch").Part = .{},
    /// The piece of it inked, between these points on it (both null:
    /// the whole of it).
    from: ?@import("zparades_sketch").PointRef = null,
    to: ?@import("zparades_sketch").PointRef = null,
    /// Its stroke style (`Model.stroke_styles`).
    style: @import("model.zig").ObjectId,

    pub fn piece(k: Ink) Piece {
        return .{ .geom = k.geom, .part = k.part, .from = k.from, .to = k.to };
    }
};

/// A drawing's marks over its sketch: what is inked, and what filled.
pub const Marks = struct {
    inks: []const Ink = &.{},
    fills: []const Fill = &.{},
};

pub const Figure = struct {
    id: @import("model.zig").ObjectId = .none,
    /// Its core ID (`core.Id`): random, made once by the action that
    /// made it (`Model.giveUids`), what core models know it by.
    uid: @import("model.zig").CoreId = .none,
    /// Its name as files from before its kind's names were saved on
    /// core (2026-12-17) had it: read, never written (conversion).
    old_name: []const u8 = @import("model.zig").no_old_name,
    name: []const u8 = "",
    /// True while the name is one the app gave it (Figure 1).
    default_name: bool = false,
    /// Back to front.
    paths: []const Path,
    /// The file it was imported from, if any (its name only).
    source: []const u8 = "",
    /// A figure drawn over a sketch: the sketch (its `SketchItem` ID),
    /// whose geometry its `inks` stroke. Its `paths` are made from them
    /// (`Model.syncSketchFigures`), in the sketch's own frame, and follow
    /// the sketch; it is drawn where the sketch's views are.
    sketch: @import("model.zig").ObjectId = .none,
    inks: []const Ink = &.{},
    /// Areas of the sketch filled (drawn under its ink).
    fills: []const Fill = &.{},
    /// While its sketch has a draft pending: its paths as the draft would
    /// make them, for the sketch editor (not saved; `paths` are what its
    /// uses see until the draft is accepted).
    draft: []const Path = &.{},
    /// Ink and fills changed in the sketch editor, not yet accepted: what
    /// `inks` and `fills` become when the sketch's draft is accepted
    /// (dropped when it is discarded). Null when none are pending.
    pending: ?Marks = null,

    /// As written to a file: a figure drawn over a sketch keeps no paths
    /// there, being made again from its sketch on reading
    /// (`Model.restoreDerived`); a draft's paths are never kept.
    pub fn forSaving(f: Figure) Figure {
        var v = f;
        if (v.sketch != .none) v.paths = &.{};
        v.draft = &.{};
        return v;
    }

    /// Its paths' bounds, strokes' widths included (a pen's reach, not
    /// its caps' or miters' exact extent).
    pub fn bounds(f: Figure) Box {
        var b: Box = .empty;
        for (f.paths) |p| {
            var pb: Box = .empty;
            for (p.subpaths) |sp| for (sp.segments) |s| {
                pb = pb.join(s.bounds());
            };
            if (pb.isEmpty()) continue;
            if (p.stroke) |st| {
                const h = st.width / 2;
                pb = .{ .x0 = pb.x0 - h, .y0 = pb.y0 - h, .x1 = pb.x1 + h, .y1 = pb.y1 + h };
            }
            b = b.join(pb);
        }
        return b;
    }

    pub const unsaved = .{"name"};
    pub const file_names = .{ .old_name = "name" };
};

/// A figure's ink, back to front: for each path, its fill's region, then
/// its stroke's outline, each a shape painted solid in its colour. Curves
/// in strokes are flattened to `tol` mm first; fills keep their curves.
pub fn ink(a: Allocator, f: Figure, tol: f64) Allocator.Error![]const art.Shape {
    var out: std.ArrayList(art.Shape) = .empty;
    for (f.paths) |p| {
        if (p.fill) |c| {
            var contours: std.ArrayList(geom.Wire) = .empty;
            for (p.subpaths) |sp| {
                if (sp.segments.len == 0) continue;
                const s0 = sp.segments[0].start();
                const e = sp.segments[sp.segments.len - 1].end();
                if (s0.eql(e)) {
                    try contours.append(a, .{ .segments = sp.segments });
                } else {
                    const segs = try a.alloc(Segment, sp.segments.len + 1);
                    @memcpy(segs[0..sp.segments.len], sp.segments);
                    segs[sp.segments.len] = .{ .line = .{ e, s0 } };
                    try contours.append(a, .{ .segments = segs });
                }
            }
            var o: geom.Region = .{ .wires = contours.items };
            if (p.fill_rule == .evenodd and contours.items.len > 1) {
                // Even-odd made explicit, so a nonzero fill draws it.
                const R = struct {
                    fn inside(_: *const anyopaque, in: []const bool) bool {
                        return in[0];
                    }
                };
                o = geom.boolean.combine(a, &.{o}, .{ .ctx = undefined, .inside = R.inside }) catch o;
            }
            const paint: art.Fill = if (p.image) |im| .{ .image = im } else .{ .solid = c };
            if (o.wires.len > 0) try out.append(a, .{ .name = if (p.pen) "mark" else "fill", .outline = o, .paint = .{ .fill = paint, .pen = p.pen } });
        }
        if (p.stroke) |st| {
            // Stroked as curves (the owner, 2026-12-04): lines, arcs and
            // cubics, never polylines.
            var paths: std.ArrayList(geom.stroke.Path) = .empty;
            for (p.subpaths) |sp| {
                if (sp.segments.len == 0) continue;
                const path: geom.stroke.Path = .{ .segments = sp.segments, .closed = sp.closed };
                if (st.dash.len == 0) try paths.append(a, path) else try geom.stroke.dashedPath(a, path, st.dash, st.dash_offset, &paths);
            }
            const o = try geom.stroke.strokePaths(a, paths.items, .{ .width = st.width, .cap = st.cap, .join = st.join, .miter_limit = st.miter_limit }, tol);
            if (o.wires.len > 0) try out.append(a, .{ .name = "stroke", .outline = o, .paint = .{ .fill = .{ .solid = st.color }, .pen = true } });
        }
    }
    return out.items;
}

/// A run of segments as points within `tol` of it, its start included.
pub fn flatten(a: Allocator, segs: []const Segment, tol: f64) Allocator.Error![]const Point {
    var pts: std.ArrayList(Point) = .empty;
    if (segs.len == 0) return pts.items;
    try pts.append(a, segs[0].start());
    for (segs) |seg| {
        const ps = seg.points();
        var dev: f64 = 0;
        for (ps[1 .. ps.len - 1]) |q| dev = @max(dev, distToLine(q, ps[0], ps[ps.len - 1]));
        const n: usize = if (seg == .line) 1 else if (seg == .arc) seg.arc.steps(tol) else @max(1, @min(512, @as(usize, @intFromFloat(@ceil(@sqrt(dev / tol) * 1.5)))));
        for (1..n + 1) |i| try pts.append(a, seg.at(@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
    }
    return pts.items;
}

fn distToLine(p: Point, a: Point, b: Point) f64 {
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const l = @sqrt(dx * dx + dy * dy);
    if (l == 0) return @sqrt((p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y));
    return @abs((p.x - a.x) * dy - (p.y - a.y) * dx) / l;
}

/// Its ink's bounds (what a placement's box boundary holds).
/// Figure `f` with its paths' geometry mapped by `m`, before any ink is
/// made from them: a transform is the geometry's, and ink (strokes, their
/// widths, dashes and caps) is applied after it (the owner, 2026-11-29),
/// so line weights stay true however it is skewed or scaled.
pub fn mapped(a: Allocator, f: Figure, m: geom.Affine) Allocator.Error!Figure {
    var out = f;
    const paths = try a.alloc(Path, f.paths.len);
    for (f.paths, paths) |p, *q| {
        q.* = p;
        const sps = try a.alloc(Subpath, p.subpaths.len);
        for (p.subpaths, sps) |sp, *o| {
            const segs = try a.alloc(Segment, sp.segments.len);
            for (sp.segments, segs) |sg, *os| os.* = sg.transformed(m);
            o.* = .{ .segments = segs, .closed = sp.closed };
        }
        q.subpaths = sps;
        if (p.image) |im| q.image = im.transformed(m);
    }
    out.paths = paths;
    return out;
}

/// The map from mm to an image's square (u right, v down) that lays an
/// image of `px_w` × `px_h` pixels over `area` as `pat` says: centred on
/// it (moved by its offset), turned, and just covering it grown by the
/// bleed all round (times its scale), its proportions kept.
pub fn coverMap(area: Box, px_w: u32, px_h: u32, pat: Pattern.Image) geom.Affine {
    const r = @as(f64, @floatFromInt(@max(px_w, 1))) / @as(f64, @floatFromInt(@max(px_h, 1)));
    const b = @max(0, pat.bleed);
    const th = pat.turn * std.math.pi / 180;
    const c: Point = .{ .x = (area.x0 + area.x1) / 2 + pat.offset.x, .y = (area.y0 + area.y1) / 2 + pat.offset.y };
    // The area's box turned into the image's frame, so a turned image
    // still covers it.
    const cs = @abs(@cos(th));
    const sn = @abs(@sin(th));
    const aw = area.width() + 2 * b;
    const ah = area.height() + 2 * b;
    const need_w = aw * cs + ah * sn;
    const need_h = aw * sn + ah * cs;
    const k = if (pat.scale > 0) pat.scale else 1;
    const w = @max(need_w, need_h * r) * k;
    const h = w / r;
    const unturn: geom.Affine = .{ .a = @cos(-th), .b = @sin(-th), .c = -@sin(-th), .d = @cos(-th) };
    return geom.Affine.translate(-c.x, -c.y).then(unturn).then(.{ .a = 1 / w, .d = -1 / h, .e = 0.5, .f = 0.5 });
}

pub fn inkBounds(shapes: []const art.Shape) Box {
    var b: Box = .empty;
    for (shapes) |s| b = b.join(s.outline.bounds());
    return b;
}

test "a stroked open line's ink is its stroke; a filled one closes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const segs = [_]Segment{ .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } } }, .{ .line = .{ .{ .x = 10, .y = 0 }, .{ .x = 10, .y = 10 } } } };
    const f: Figure = .{ .name = "L", .paths = &.{.{
        .subpaths = &.{.{ .segments = &segs }},
        .fill = art.Color.hex("#cccccc"),
        .stroke = .{ .color = art.Color.hex("#000000"), .width = 2, .cap = .square },
    }} };
    const shapes = try ink(a, f, 1e-3);
    try std.testing.expectEqual(2, shapes.len);
    // The fill: the triangle the line closes.
    try std.testing.expectApproxEqAbs(50, @abs(shapes[0].outline.signedArea()), 1e-9);
    const b = inkBounds(shapes);
    try std.testing.expectApproxEqAbs(-1, b.x0, 1e-9);
    try std.testing.expectApproxEqAbs(11, b.y1, 1e-9);
}
