//! A work area's check: what of a panel's manufacture lies past the work
//! area it is placed in (a machine's bed, reach or printable area). Only
//! manufacturing features count, the same pieces fabrication takes from
//! the placed part (`fab.zig`): its outline, the holes cut through it, its
//! parts, its ink and fills, and its text, the last three clipped to its
//! outline as they are made. Annotations and construction are never made,
//! so never checked. Containment is exact (`geom.boolean`): the boundary
//! may be any enclosed outline, not only a box.

const std = @import("std");
const measure = @import("measure.zig");
const font = @import("graven_font");
const geom = @import("graven_geom");
const model = @import("model.zig");
const place = @import("place.zig");
const art = @import("art.zig");
const fab = @import("fab.zig");
const Allocator = std.mem.Allocator;
const boolean = geom.boolean;

/// What a feature past the boundary is.
pub const Kind = enum { outline, hole, part, ink, text };

/// A feature that reaches past the boundary: what it is, the tile it is
/// (a hole or part), the bounds of its part outside (mm, panel frame), and
/// how far that reaches past the boundary's box.
pub const Past = struct {
    kind: Kind,
    tile: ?model.TileId = null,
    box: geom.Box,
    depth: f64,
};

/// A box as a closed outline (counter-clockwise).
pub fn boxOutline(a: Allocator, b: geom.Box) Allocator.Error!geom.Region {
    const p = [4]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } };
    const segs = try a.alloc(geom.Segment, 4);
    for (0..4) |i| segs[i] = .{ .line = .{ p[i], p[(i + 1) % 4] } };
    const cs = try a.alloc(geom.Wire, 1);
    cs[0] = .{ .segments = segs };
    return .{ .wires = cs };
}

/// The bounds of the part of `piece` (even-odd) outside `bound`, or null
/// when none of it is (touching the boundary is inside). A piece clear of
/// the boundary is judged by one point; one crossing it is cut exactly.
pub fn outsideOf(a: Allocator, piece: geom.Region, bound: geom.Region) boolean.Error!?geom.Box {
    const pb = piece.bounds();
    if (pb.isEmpty()) return null;
    if (!boolean.touches(bound, pb)) {
        const first = for (piece.wires) |c| {
            if (c.segments.len > 0) break c.segments[0].start();
        } else return null;
        return if (boolean.contains(bound, first)) null else pb;
    }
    const R = struct {
        fn inside(_: *const anyopaque, in: []const bool) bool {
            return in[0] and !in[1];
        }
    };
    const r = try boolean.combine(a, &.{ piece, bound }, .{ .ctx = undefined, .inside = R.inside });
    var area: f64 = 0;
    for (r.wires) |c| area += c.signedArea();
    // A sliver below a square micrometre is rounding along a shared edge.
    if (@abs(area) < 1e-6) return null;
    return r.bounds();
}

/// How far box `r` reaches past box `b` (0 when within it).
fn depthPast(r: geom.Box, b: geom.Box) f64 {
    return @max(@max(@max(b.x0 - r.x0, r.x1 - b.x1), @max(b.y0 - r.y0, r.y1 - b.y1)), 0);
}

/// The manufacturing features of panel `panel` (as `placed` lays it out,
/// labels set in `faces`) that reach past `bound` (an enclosed outline in
/// the panel's frame): one entry per feature, a label's glyphs together.
/// Allocated from `a` (an arena).
pub fn outside(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face, bound: geom.Region) ![]const Past {
    var out: std.ArrayList(Past) = .empty;
    const bb = bound.bounds();
    const edge = try fab.edgeOf(a, m, panel, placed);
    if (try outsideOf(a, edge, bound)) |r| try out.append(a, .{ .kind = .outline, .box = r, .depth = depthPast(r, bb) });
    // Holes are cut as drawn, wherever they are.
    for (placed.art) |pa| if (pa.cutout) for (pa.shapes) |sh| {
        if (try outsideOf(a, sh.outline, bound)) |r| try out.append(a, .{ .kind = .hole, .box = r, .depth = depthPast(r, bb) });
    };
    for (placed.tiles) |t| if (t.grid == .hole) for (t.shapes) |sh| {
        if (try outsideOf(a, sh.outline, bound)) |r| try out.append(a, .{ .kind = .hole, .tile = t.id, .box = r, .depth = depthPast(r, bb) });
    };
    // The rest is made only within the panel's outline: past the boundary
    // only where the outline is.
    if (out.items.len == 0 or out.items[0].kind != .outline) return out.items;
    for (placed.tiles) |t| if (t.grid == .part) {
        var best: ?geom.Region = null;
        var best_area: f64 = -1;
        for (t.shapes) |sh| {
            const b = sh.outline.bounds();
            if (b.width() * b.height() > best_area) {
                best_area = b.width() * b.height();
                best = sh.outline;
            }
        }
        const o = best orelse continue;
        if (try pastClipped(a, &.{o}, edge, bound)) |r| try out.append(a, .{ .kind = .part, .tile = t.id, .box = r, .depth = depthPast(r, bb) });
    };
    for (placed.art) |pa| if (!pa.cutout) {
        var pieces: std.ArrayList(geom.Region) = .empty;
        for (pa.shapes) |sh| {
            const ink = try art.inkRegions(a, sh, model.figure_tolerance);
            for ([3]?geom.Region{ ink.stroke, ink.edge, ink.fill }) |o| if (o) |x| try pieces.append(a, x);
        }
        if (try pastClipped(a, pieces.items, edge, bound)) |r| try out.append(a, .{ .kind = .ink, .box = r, .depth = depthPast(r, bb) });
    };
    for (placed.labels) |l| {
        if (l.annotation) continue;
        // A label clear of the boundary and inside it needs no glyphs.
        if (!boolean.touches(bound, l.box) and boolean.contains(bound, .{ .x = l.box.x0, .y = l.box.y0 })) continue;
        const glyphs = try l.render.outlines(a, faces);
        var pieces: std.ArrayList(geom.Region) = .empty;
        for (glyphs) |g| if (g.wires.len > 0) try pieces.append(a, try g.transformed(a, l.frame()));
        if (try pastClipped(a, pieces.items, edge, bound)) |r| try out.append(a, .{ .kind = .text, .tile = l.tile, .box = r, .depth = depthPast(r, bb) });
    }
    for (placed.rules) |rl| {
        var pieces: std.ArrayList(geom.Region) = .empty;
        for (rl.shapes) |sh| try pieces.append(a, sh.outline);
        if (try pastClipped(a, pieces.items, edge, bound)) |r| try out.append(a, .{ .kind = .text, .box = r, .depth = depthPast(r, bb) });
    }
    return out.items;
}

/// `pieces` clipped to `edge` as they are made, and the bounds of what of
/// them lies past `bound` (null: none).
fn pastClipped(a: Allocator, pieces: []const geom.Region, edge: geom.Region, bound: geom.Region) !?geom.Box {
    if (pieces.len == 0) return null;
    var b: geom.Box = .empty;
    for (try boolean.clip(a, pieces, edge)) |pc| if (try outsideOf(a, pc, bound)) |r| {
        b = b.join(r);
    };
    return if (b.isEmpty()) null else b;
}

const testing = std.testing;

test "a piece inside, crossing, outside and flush with a boundary" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bound = try boxOutline(a, .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 50 });
    try testing.expectEqual(null, try outsideOf(a, try boxOutline(a, .{ .x0 = 10, .y0 = 10, .x1 = 20, .y1 = 20 }), bound));
    // Flush with the right edge: inside.
    try testing.expectEqual(null, try outsideOf(a, try boxOutline(a, .{ .x0 = 90, .y0 = 10, .x1 = 100, .y1 = 20 }), bound));
    const r = (try outsideOf(a, try boxOutline(a, .{ .x0 = 90, .y0 = 10, .x1 = 104, .y1 = 20 }), bound)).?;
    try testing.expectApproxEqAbs(100, r.x0, 1e-9);
    try testing.expectApproxEqAbs(104, r.x1, 1e-9);
    try testing.expectApproxEqAbs(4, depthPast(r, bound.bounds()), 1e-9);
    const far = (try outsideOf(a, try boxOutline(a, .{ .x0 = 200, .y0 = 10, .x1 = 210, .y1 = 20 }), bound)).?;
    try testing.expectApproxEqAbs(200, far.x0, 1e-9);
}

test "a panel past its work area: its outline and a hole past it" {
    const testdata = @import("graven_testdata");
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = model.measure.mm(40), .h = model.measure.mm(20) }, .{ .x = 0, .y = 0 });
    const key = try m.addPrototype("Key", .{});
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 8 }, .{ .cols = 2, .rows = 1, .pitch_x = model.measure.mm(20), .pitch_y = model.measure.mm(10) });
    _ = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Holes", .prototype = m.protoRef(key), .role = .hole, .w = measure.mm(6), .h = measure.mm(5) });
    _ = try m.fillGrid(.{ .panel = plate }, g, 0);
    var labels: place.Labels = .init(gpa, &faces);
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // A work area the plate fits: nothing.
    try testing.expectEqual(0, (try outside(a, &m, plate, &placed, &faces, try boxOutline(a, .{ .x0 = -5, .y0 = -5, .x1 = 50, .y1 = 30 }))).len);
    // One that stops at x = 31: the outline 9 mm past, and the second hole.
    var hole_box: geom.Box = .empty;
    for (placed.tiles) |t| if (t.grid == .hole) for (t.shapes) |sh| {
        const b = sh.outline.bounds();
        if (b.x1 > hole_box.x1 or hole_box.isEmpty()) hole_box = b;
    };
    const past = try outside(a, &m, plate, &placed, &faces, try boxOutline(a, .{ .x0 = -5, .y0 = -5, .x1 = hole_box.x0 + 1, .y1 = 30 }));
    try testing.expectEqual(2, past.len);
    try testing.expectEqual(Kind.outline, past[0].kind);
    try testing.expectApproxEqAbs(40 - (hole_box.x0 + 1), past[0].depth, 1e-9);
    try testing.expectEqual(Kind.hole, past[1].kind);
    try testing.expectApproxEqAbs(hole_box.x1 - (hole_box.x0 + 1), past[1].depth, 1e-9);
}
