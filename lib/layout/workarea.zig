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
    const r = try boolean.combine(a, &.{ piece, bound }, .{ .ctx = undefined, .inside = inFirstOnly });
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

/// What face `panel` holds that reaches past its own outline (the bounded
/// relation, Mnemopyx 2026-12-20: a face's content is within it): ink and
/// text any part of which is outside, and so is not made, and holes and
/// parts wholly outside (one across the edge is a notch, or overhangs).
/// Its own fill is its outline. One entry a feature, `depth` past the
/// outline's box. Allocated from `a` (an arena).
pub fn unbounded(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face) ![]const Past {
    var out: std.ArrayList(Past) = .empty;
    const edge = try fab.edgeOf(a, m, panel, placed);
    const bb = edge.bounds();
    const arts = m.panels.items[panel].content.art.items;
    for (placed.art) |pa| {
        if (pa.index < arts.len and arts[pa.index].isFill()) continue;
        if (pa.cutout) {
            for (pa.shapes) |sh| if (try whollyOutside(sh.outline, edge)) |r| try out.append(a, .{ .kind = .hole, .box = r, .depth = depthPast(r, bb) });
            continue;
        }
        var pieces: std.ArrayList(geom.Region) = .empty;
        var b: geom.Box = .empty;
        for (pa.shapes) |sh| {
            const ink = try art.inkRegions(a, sh, model.figure_tolerance);
            for ([3]?geom.Region{ ink.stroke, ink.edge, ink.fill }) |o| if (o) |x| {
                if (!sh.paint.pen) try pieces.append(a, x) else if (try strokePast(a, x, edge)) |r| {
                    b = b.join(r);
                }
            };
        }
        if (try past(a, pieces.items, edge)) |r| b = b.join(r);
        if (!b.isEmpty()) try out.append(a, .{ .kind = .ink, .box = b, .depth = depthPast(b, bb) });
    }
    for (placed.tiles) |t| {
        if (t.grid != .hole and t.grid != .part) continue;
        for (t.shapes) |sh| if (try whollyOutside(sh.outline, edge)) |r| {
            try out.append(a, .{ .kind = if (t.grid == .hole) .hole else .part, .tile = t.id, .box = r, .depth = depthPast(r, bb) });
            break;
        };
    }
    for (placed.labels) |l| {
        if (l.annotation) continue;
        if (!boolean.touches(edge, l.box) and boolean.contains(edge, .{ .x = l.box.x0, .y = l.box.y0 })) continue;
        const glyphs = try l.render.outlines(a, faces);
        var pieces: std.ArrayList(geom.Region) = .empty;
        for (glyphs) |g| if (g.wires.len > 0) try pieces.append(a, try g.transformed(a, l.frame()));
        if (try past(a, pieces.items, edge)) |r| try out.append(a, .{ .kind = .text, .tile = l.tile, .box = r, .depth = depthPast(r, bb) });
    }
    for (placed.rules) |rl| {
        var pieces: std.ArrayList(geom.Region) = .empty;
        for (rl.shapes) |sh| try pieces.append(a, sh.outline);
        if (try past(a, pieces.items, edge)) |r| try out.append(a, .{ .kind = .text, .box = r, .depth = depthPast(r, bb) });
    }
    return out.items;
}

/// The bounds of `piece` when none of it is within `edge`.
fn whollyOutside(piece: geom.Region, edge: geom.Region) !?geom.Box {
    const b = piece.bounds();
    if (b.isEmpty() or boolean.touches(edge, b)) return null;
    for (piece.wires) |c| if (c.segments.len > 0) return if (boolean.contains(edge, c.segments[0].start())) null else b;
    return null;
}

/// The bounds of what of a pen's stroke `ink` is outside `edge`. A line
/// drawn along the outline has its outer half outside, as meant: what is
/// outside is then no thicker than half the line.
fn strokePast(a: Allocator, ink: geom.Region, edge: geom.Region) !?geom.Box {
    if (!boolean.touches(edge, ink.bounds())) return outsideOf(a, ink, edge);
    const r = try boolean.combine(a, &.{ ink, edge }, .{ .ctx = undefined, .inside = inFirstOnly });
    if (r.wires.len == 0 or thickness(r) <= 0.6 * thickness(ink)) return null;
    return r.bounds();
}

fn inFirstOnly(_: *const anyopaque, in: []const bool) bool {
    return in[0] and !in[1];
}

/// About how thick a long thin region is: twice its area over the length
/// round it.
fn thickness(r: geom.Region) f64 {
    var area: f64 = 0;
    var round: f64 = 0;
    for (r.wires) |w| {
        area += w.signedArea();
        round += w.length();
    }
    return if (round > 0) 2 * @abs(area) / round else 0;
}

/// The bounds of what of `pieces` is outside `edge`; null: none, or no
/// more than a hundredth of a millimetre deep (curves drawn as segments
/// along the same outline).
fn past(a: Allocator, pieces: []const geom.Region, edge: geom.Region) !?geom.Box {
    var b: geom.Box = .empty;
    for (pieces) |pc| if (try outsideOf(a, pc, edge)) |r| {
        if (@min(r.width(), r.height()) > 0.01) b = b.join(r);
    };
    return if (b.isEmpty()) null else b;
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
    const found = try outside(a, &m, plate, &placed, &faces, try boxOutline(a, .{ .x0 = -5, .y0 = -5, .x1 = hole_box.x0 + 1, .y1 = 30 }));
    try testing.expectEqual(2, found.len);
    try testing.expectEqual(Kind.outline, found[0].kind);
    try testing.expectApproxEqAbs(40 - (hole_box.x0 + 1), found[0].depth, 1e-9);
    try testing.expectEqual(Kind.hole, found[1].kind);
    try testing.expectApproxEqAbs(hole_box.x1 - (hole_box.x0 + 1), found[1].depth, 1e-9);
    // Within its own outline; the plate made narrower than its second
    // hole's place, that hole is past it.
    try testing.expectEqual(0, (try unbounded(a, &m, plate, &placed, &faces)).len);
    try m.setPanelSize(plate, model.measure.mm(20), model.measure.mm(20));
    var narrow = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer narrow.deinit();
    const lost = try unbounded(a, &m, plate, &narrow, &faces);
    try testing.expectEqual(1, lost.len);
    try testing.expectEqual(Kind.hole, lost[0].kind);
}
