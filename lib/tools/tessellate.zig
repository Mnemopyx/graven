//! An area filled with tiles, in three steps (Mnemopyx, 2026-12-27): the
//! centre of one of them, in an enclosed area, nothing of the pattern
//! shown yet; where the next one's centre is, so how far apart they are and
//! which way the pattern is turned; and, pulled back
//! from there, the lattice left between them, which may be nothing. Or an
//! area joined to a tessellation there is (`Options.joins`), or taken out
//! of it, with the one click.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;

pub const tool: tools.Tool = .{
    .name = "tessellate",
    .next = next,
    .check = check,
    .holds = holds,
    .stand = stand,
    .make = make,
    .after = .stay,
    .fine = true,
    // Three, four or six sides: no other regular tile fills a plane.
    .count = struct {
        fn f(o: *tools.Options, by: i32) ?tools.Counted {
            o.tile = if (by > 0) (if (o.tile == 3) 4 else 6) else if (o.tile == 6) 4 else 3;
            return .{ .what = "Tile sides", .n = o.tile };
        }
    }.f,
    .example = &.{ .{ .at = .{ .x = 85, .y = 10 } }, .{ .at = .{ .x = 89, .y = 10 } }, .{ .at = .{ .x = 88, .y = 10 } } },
};

const outside = "The center goes inside an enclosed area: a face, or a hole to fill round. ";

/// Finer than this over its area, a pattern is refused.
const most_tiles = 20_000;

fn next(given: []const tools.Answer, o: *const tools.Options) ?tools.Question {
    if (o.joins != null) return if (given.len == 0) .{ .kind = .free, .ask = "Click inside an area to join it to the tessellation, or to take it out. " } else null;
    return switch (given.len) {
        0 => .{ .kind = .place, .ask = "Click the center of the pattern, inside an enclosed area. ", .offers = .{ .on = .held } },
        1 => .{ .kind = .side, .size = .made, .ask = "Move out to the next tile's center and click: it sets the spacing and the angle (Alt: any angle). Tab types them. ", .turns = true, .fine = .{ .at = given[0].at } },
        2 => .{ .kind = .side, .size = .made, .ask = "Pull back for the thickness of the lattice and click, or Tab to type it; click again where you are for none. ", .fine = .{ .at = given[0].at, .across = 2.6 * apart(given) } },
        else => null,
    };
}

/// Centre to centre.
fn apart(c: []const tools.Answer) f64 {
    return if (c[1].typed) |t| @abs(t) else tools.dist(c[0].at, c[1].at);
}

/// Which way the next tile's centre lies, radians: brought to steps of 15°,
/// or, close by, to where the tiles lie along a straight edge of what they
/// fill (Mnemopyx, 2026-12-27: turning needs snapping), unless the answer is
/// free, typed, or on a point.
fn way(m: *tools.Maker, c: tools.Answers, found: []const skl.pieces.Found) tools.Maker.Error!f64 {
    if (c[1].typed_way) |deg| return std.math.degreesToRadians(deg);
    const raw = tools.angle(c[0].at, c[1].at);
    if (c[1].free or c[1].on == .point or c[1].on == .crossing) return raw;
    const step = std.math.degreesToRadians(15.0);
    // What is nearest within this goes before the steps.
    var near: f64 = std.math.degreesToRadians(3.0);
    var out = @round(raw / step) * step;
    const again: f64 = if (m.options.tile == 4) std.math.pi / 2.0 else std.math.pi / 6.0;
    var segs: std.ArrayList(tools.Segment) = .empty;
    for (found) |f| try skl.pieces.foundSegments(m.sketch, m.a, f, &segs);
    for (segs.items) |s| if (s == .line) {
        const d = tools.angle(s.start(), s.end());
        const at = d + @round((raw - d) / again) * again;
        if (@abs(at - raw) < near) {
            near = @abs(at - raw);
            out = at;
        }
    };
    return out;
}

/// The pattern's turn for its next centre to lie at `to`: the least there is
/// that looks the same.
fn turnOf(tile: u32, to: f64) f64 {
    const pi = std.math.pi;
    // (A triangle's nearest neighbour is up at 30°.)
    const first: f64, const again: f64 = switch (tile) {
        3 => .{ pi / 6.0, 2.0 * pi / 3.0 },
        4 => .{ 0, pi / 2.0 },
        else => .{ 0, pi / 3.0 },
    };
    const t = @mod(to - first, again);
    return if (t < 1e-9 or again - t < 1e-9) 0 else t;
}

fn check(s: *const skl.Sketch, given: []tools.Answer) ?[]const u8 {
    if (given.len != 1) return null;
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const areas = skl.pieces.tileAreas(s, arena.allocator(), given[0].at, false) catch return outside;
    return if (areas.len == 0) outside else null;
}

/// A centre goes on points and crossings; a curve bounds what is filled.
fn holds(_: *const skl.Sketch, _: []const tools.Answer, a: tools.Answer) bool {
    return a.on != .curve;
}

/// The lattice not given yet: none.
fn stand(c: *tools.Answers, n: usize) void {
    if (n == 1) c[2] = .{ .at = c[1].at };
}

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const o = &m.options;
    if (o.joins) |g| {
        _ = try m.doOr(.{ .tessellate_area = .{ .g = g, .at = c[0].at, .level = o.area } }, "That area cannot be joined to the tessellation. ");
        m.note = "Tessellation changed: the area joined to it, or taken out of it. ";
        return;
    }
    if (m.n < 2) return m.refuse(outside);
    const spacing = apart(&c);
    m.guide = .{ c[0].at, c[1].at };
    m.size = spacing;
    if (!(spacing > o.zero) or !(spacing > 1e-9)) return m.refuse("Tiles need a distance between their centers. ");
    var gap: f64 = 0;
    if (m.n > 2) {
        // Of the pointer's own way back, the distance typed or not; a click
        // where it was is none.
        const pulled = tools.dist(c[0].at, c[1].at) - tools.dist(c[0].at, c[2].at);
        gap = if (c[2].typed) |t| @abs(t) else if (pulled > @max(o.zero / 2, 1e-9)) pulled else 0;
        m.size = gap;
        if (gap >= spacing * (1 - 1e-6)) return m.refuse("That leaves nothing of the tiles: pull back less. ");
    }
    const areas = try skl.pieces.tileAreas(m.sketch, m.a, c[0].at, false);
    if (areas.len == 0) return m.refuse(outside);
    // (What a tile covers, its share of the lattice too, over the spacing
    // squared.)
    const share: f64 = switch (o.tile) {
        3 => 3 * @sqrt(3.0) / 4.0,
        4 => 1,
        else => @sqrt(3.0) / 2.0,
    };
    if (areas[@min(o.area, areas.len - 1)].area / (share * spacing * spacing) > most_tiles) return m.refuse("Too fine for this area: more than 20,000 tiles. Move further out. ");
    const area = areas[@min(o.area, areas.len - 1)];
    const to = try way(m, c, area.found);
    const out = struct {
        fn f(from: tools.Point, a: f64, d: f64) tools.Point {
            return .{ .x = from.x + d * @cos(a), .y = from.y + d * @sin(a) };
        }
    }.f;
    m.way = std.math.radiansToDegrees(to);
    m.guide = if (m.n > 2) .{ out(c[0].at, to, spacing), out(c[0].at, to, spacing - gap) } else .{ c[0].at, out(c[0].at, to, spacing) };
    const g = try m.doOr(.{ .tessellate = .{ .at = c[0].at, .sides = o.tile, .spacing = spacing, .whole = o.whole, .level = o.area, .gap = gap, .angle = turnOf(o.tile, to) } }, outside);
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    // Its tiles worked out here, not when they are first drawn.
    var segs: std.ArrayList(tools.Segment) = .empty;
    try m.sketch.appendSegments(m.a, m.sketch.geometry.items[g], &segs);
    m.choose = g;
    m.note = "Tessellation made: Ctrl+click adds more areas to it; drag its center to move the pattern; its spacing, gap, turn and margin are in Properties. ";
}
