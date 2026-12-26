//! A part made as a printed circuit board by a fabrication service (the
//! owner, 2026-12-09: Eurorack panels made as PCBs, their text and
//! graphics in the silkscreen, mask openings where the user says): the
//! files a board house takes. Gerber X2 for each layer (outline, copper,
//! solder mask, silkscreen), Excellon for the holes a drill makes, in one
//! ZIP, named as the common houses expect (KiCad's names with Protel
//! extensions).
//!
//! Every layer is plain 2D regions in the part's frame (mm, y up), which
//! is Gerber's frame too. A layer's regions are joined first, then written
//! by nesting depth, the outermost dark, holes clear, islands in them dark
//! again: overlapping pieces never cancel, and counters stay open.
//! Lines and circular arcs are written as they are; other curves within
//! `tol`.
//! (lib/format, docs/source-layout.md.)

const core = @import("graven_core");

pub const info: core.FormatInfo = .{
    .id = "gerber",
    .name = "Gerber X2 + Excellon",
    .description = "A panel made as a printed circuit board: outline, copper, mask and silkscreen layers (Gerber X2) and drills (Excellon), zipped for a board house.",
    .extensions = &.{ ".zip", ".gbr", ".drl" },
    .media_type = "application/zip",
    .reads = false,
    .writes = true,
};

const std = @import("std");
const geom = @import("graven_geom");
const Allocator = std.mem.Allocator;
const Point = geom.Point;
const Region = geom.Region;
const Wire = geom.Wire;
const Segment = geom.Segment;

pub const Side = enum { top, bottom };

/// What a Gerber file is (its X2 `.FileFunction`), and the name it takes.
pub const Function = enum {
    profile,
    copper_top,
    copper_bottom,
    mask_top,
    mask_bottom,
    silk_top,
    silk_bottom,

    pub fn attribute(f: Function) []const u8 {
        return switch (f) {
            .profile => "Profile,NP",
            .copper_top => "Copper,L1,Top",
            .copper_bottom => "Copper,L2,Bot",
            .mask_top => "Soldermask,Top",
            .mask_bottom => "Soldermask,Bot",
            .silk_top => "Legend,Top",
            .silk_bottom => "Legend,Bot",
        };
    }

    /// KiCad's layer name and the Protel extension board houses read.
    pub fn fileSuffix(f: Function) []const u8 {
        return switch (f) {
            .profile => "-Edge_Cuts.gm1",
            .copper_top => "-F_Cu.gtl",
            .copper_bottom => "-B_Cu.gbl",
            .mask_top => "-F_Mask.gts",
            .mask_bottom => "-B_Mask.gbs",
            .silk_top => "-F_Silkscreen.gto",
            .silk_bottom => "-B_Silkscreen.gbo",
        };
    }

    /// A mask file's drawing is where the mask is NOT (its openings).
    pub fn polarity(f: Function) []const u8 {
        return switch (f) {
            .mask_top, .mask_bottom => "Negative",
            else => "Positive",
        };
    }
};

/// A hole a drill makes: its centre and diameter, mm; a slot (a drill
/// routed from `at` to `to`) where `to` is set.
pub const Hole = struct { at: Point, d: f64, to: ?Point = null };

/// A board: everything its files are made from, mm in the part's frame.
pub const Board = struct {
    /// Its outline, without holes.
    outline: Region,
    /// Holes and cutouts through it, each its own region.
    cutouts: []const Region = &.{},
    /// Silkscreen, copper and mask openings per side.
    silk: [2][]const Region = .{ &.{}, &.{} },
    copper: [2][]const Region = .{ &.{}, &.{} },
    mask_openings: [2][]const Region = .{ &.{}, &.{} },
    /// The largest round hole a drill makes; larger ones are milled on
    /// the outline.
    max_drill: f64 = 6.35,
    /// Copper kept this far from the edge and from every hole.
    copper_clearance: f64 = 0.3,
    /// Mask opened this far round a hole.
    mask_expansion: f64 = 0.05,
    /// Silkscreen kept this far from mask openings and holes (a house
    /// clips it there anyway; done here, the files show what is made).
    silk_clearance: f64 = 0.1,
    /// Board thickness, mm (written to the job's attributes).
    thickness: f64 = 1.6,
    /// Plated holes and slots (round, or a slot's stadium): copper through
    /// them and a ring `ring` mm wide round them on both sides, the mask
    /// open over the ring (a panel grounded through its mounting screws).
    plated: []const Region = &.{},
    ring: f64 = 1.0,
};

pub const File = struct { name: []const u8, data: []const u8 };

/// The circle a cutout is, if it is one: a single wire of circular arcs
/// round one centre at one radius.
pub fn roundHole(o: Region) ?Hole {
    if (o.wires.len != 1) return null;
    const w = o.wires[0];
    if (w.segments.len == 0) return null;
    var c: Point = undefined;
    var r: f64 = 0;
    var sweep: f64 = 0;
    for (w.segments, 0..) |s, i| {
        const ar = switch (s) {
            .arc => |x| x,
            else => return null,
        };
        if (!ar.isCircle()) return null;
        if (i == 0) {
            c = ar.c;
            r = ar.radius();
        } else if (@abs(ar.c.x - c.x) > 1e-6 or @abs(ar.c.y - c.y) > 1e-6 or @abs(ar.radius() - r) > 1e-6) return null;
        sweep += @abs(ar.sweep);
    }
    if (@abs(sweep - 2 * std.math.pi) > 1e-6) return null;
    return .{ .at = c, .d = 2 * r };
}

/// The slot a cutout is, if it is one: circular arcs of one radius about
/// at most two centres (a stadium; one centre: a round hole), joined by
/// straight sides.
pub fn slotOrHole(o: Region) ?Hole {
    if (roundHole(o)) |h| return h;
    if (o.wires.len != 1) return null;
    var cs: [2]Point = undefined;
    var n: usize = 0;
    var r: f64 = -1;
    var sweep: f64 = 0;
    for (o.wires[0].segments) |sg| switch (sg) {
        .line => {},
        .arc => |ar| {
            if (!ar.isCircle()) return null;
            if (r < 0) r = ar.radius() else if (@abs(ar.radius() - r) > 1e-6) return null;
            sweep += @abs(ar.sweep);
            const known = for (cs[0..n]) |c| {
                if (@abs(c.x - ar.c.x) < 1e-6 and @abs(c.y - ar.c.y) < 1e-6) break true;
            } else false;
            if (!known) {
                if (n == 2) return null;
                cs[n] = ar.c;
                n += 1;
            }
        },
        else => return null,
    };
    if (n != 2 or @abs(sweep - 2 * std.math.pi) > 1e-6) return null;
    return .{ .at = cs[0], .d = 2 * r, .to = cs[1] };
}

/// What a board's cutouts are: holes a drill makes, the rest milled.
pub const Split = struct { drilled: []const Hole, milled: []const Region };

pub fn split(a: Allocator, b: Board) Allocator.Error!Split {
    var holes: std.ArrayList(Hole) = .empty;
    var milled: std.ArrayList(Region) = .empty;
    for (b.cutouts) |o| {
        if (roundHole(o)) |h| if (h.d <= b.max_drill + 1e-9) {
            try holes.append(a, h);
            continue;
        };
        try milled.append(a, o);
    }
    return .{ .drilled = holes.items, .milled = milled.items };
}

/// The board's files, allocated from `a` (an arena): every Gerber layer
/// (copper and mask on both sides, so a house reads it as two layers)
/// and the NPTH drill file, each named `stem` plus its suffix.
pub fn files(a: Allocator, stem: []const u8, b: Board, tol: f64) ![]const File {
    const sp0 = try split(a, b);
    // Plated holes and slots; a plated cutout of another shape is milled,
    // unplated (`check` fails it).
    var plated: std.ArrayList(Hole) = .empty;
    var plated_regions: std.ArrayList(Region) = .empty;
    var milled: std.ArrayList(Region) = .empty;
    try milled.appendSlice(a, sp0.milled);
    for (b.plated) |o| if (slotOrHole(o)) |h| {
        try plated.append(a, h);
        try plated_regions.append(a, o);
    } else try milled.append(a, o);
    const sp: Split = .{ .drilled = sp0.drilled, .milled = milled.items };
    // Their rings: copper both sides, the mask open over them.
    var copper: [2][]const Region = b.copper;
    var mask_openings: [2][]const Region = b.mask_openings;
    if (plated_regions.items.len > 0) for (0..2) |si| {
        var cu: std.ArrayList(Region) = .empty;
        try cu.appendSlice(a, b.copper[si]);
        var mo: std.ArrayList(Region) = .empty;
        try mo.appendSlice(a, b.mask_openings[si]);
        for (plated_regions.items) |o| {
            try cu.append(a, try geom.grow.grow(a, o, b.ring, tol));
            try mo.append(a, try geom.grow.grow(a, o, b.ring + b.mask_expansion, tol));
        }
        copper[si] = cu.items;
        mask_openings[si] = mo.items;
    };
    var out: std.ArrayList(File) = .empty;
    // The outline and every milled cutout.
    {
        var wires: std.ArrayList(Wire) = .empty;
        try wires.appendSlice(a, b.outline.wires);
        for (sp.milled) |o| try wires.appendSlice(a, o.wires);
        try out.append(a, .{ .name = try name(a, stem, .profile), .data = try profileFile(a, wires.items, tol) });
    }
    // Every hole and cutout as a region (for clearances).
    var holes: std.ArrayList(Region) = .empty;
    try holes.appendSlice(a, b.cutouts);
    // Copper within the board, clear of its edge and its holes.
    const keep_out = try keepOut(a, b, holes.items, b.copper_clearance, tol);
    for ([_]Side{ .top, .bottom }, 0..) |side, si| {
        const pieces = copper[si];
        const regs = if (pieces.len == 0) pieces else blk: {
            const joined = try union_(a, pieces);
            break :blk &[_]Region{try geom.boolean.cut(a, joined, keep_out)};
        };
        const f: Function = if (side == .top) .copper_top else .copper_bottom;
        try out.append(a, .{ .name = try name(a, stem, f), .data = try regionsFile(a, f, try a.dupe(Region, regs), tol) });
    }
    // Mask openings: the user's, and round every hole.
    var openings: [2]Region = undefined;
    for (0..2) |si| {
        var pieces: std.ArrayList(Region) = .empty;
        try pieces.appendSlice(a, mask_openings[si]);
        for (holes.items) |h| try pieces.append(a, try geom.grow.grow(a, h, b.mask_expansion, tol));
        openings[si] = if (pieces.items.len == 0) .blank else try union_(a, pieces.items);
        const f: Function = if (si == 0) .mask_top else .mask_bottom;
        const regs: []const Region = if (pieces.items.len == 0) &.{} else &.{openings[si]};
        try out.append(a, .{ .name = try name(a, stem, f), .data = try regionsFile(a, f, regs, tol) });
    }
    // Silkscreen within the board, clear of the mask openings.
    for (0..2) |si| {
        const pieces = b.silk[si];
        if (pieces.len == 0 and si == 1) continue;
        var regs: []const Region = &.{};
        if (pieces.len > 0) {
            const joined = try geom.boolean.clip(a, &.{try union_(a, pieces)}, b.outline);
            var cutters: std.ArrayList(Region) = .empty;
            if (openings[si].wires.len > 0) try cutters.append(a, try geom.grow.grow(a, openings[si], b.silk_clearance, tol));
            var kept: std.ArrayList(Region) = .empty;
            for (joined) |j| try kept.append(a, if (cutters.items.len > 0) try geom.boolean.cut(a, j, cutters.items) else j);
            regs = kept.items;
        }
        const f: Function = if (si == 0) .silk_top else .silk_bottom;
        try out.append(a, .{ .name = try name(a, stem, f), .data = try regionsFile(a, f, regs, tol) });
    }
    try out.append(a, .{ .name = try std.fmt.allocPrint(a, "{s}-NPTH.drl", .{stem}), .data = try drillFile(a, sp.drilled, false) });
    if (plated.items.len > 0) try out.append(a, .{ .name = try std.fmt.allocPrint(a, "{s}-PTH.drl", .{stem}), .data = try drillFile(a, plated.items, true) });
    return out.items;
}

fn name(a: Allocator, stem: []const u8, f: Function) ![]const u8 {
    return std.fmt.allocPrint(a, "{s}{s}", .{ stem, f.fileSuffix() });
}

/// What copper keeps clear of: outside the board, and every hole, each
/// grown by `d`.
fn keepOut(a: Allocator, b: Board, holes: []const Region, d: f64, tol: f64) ![]const Region {
    var out: std.ArrayList(Region) = .empty;
    const bb = b.outline.bounds();
    const m = 10 + d;
    const x0 = bb.x0 - m;
    const y0 = bb.y0 - m;
    const x1 = bb.x1 + m;
    const y1 = bb.y1 + m;
    // A frame round the board: a large square, the board's outline its
    // hole (wound the other way).
    var wires: std.ArrayList(Wire) = .empty;
    const sq = try a.alloc(Segment, 4);
    sq[0] = .{ .line = .{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 } } };
    sq[1] = .{ .line = .{ .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 } } };
    sq[2] = .{ .line = .{ .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } } };
    sq[3] = .{ .line = .{ .{ .x = x0, .y = y1 }, .{ .x = x0, .y = y0 } } };
    try wires.append(a, .{ .segments = sq });
    for (b.outline.wires) |w| try wires.append(a, try reversed(a, w, b.outline.signedArea() > 0));
    try out.append(a, try geom.grow.grow(a, .{ .wires = wires.items, .fill = .evenodd }, d, tol));
    for (holes) |h| try out.append(a, try geom.grow.grow(a, h, d, tol));
    return out.items;
}

fn reversed(a: Allocator, w: Wire, flip: bool) !Wire {
    if (!flip) return w;
    const segs = try a.alloc(Segment, w.segments.len);
    for (w.segments, 0..) |s, i| segs[w.segments.len - 1 - i] = s.reversed();
    return .{ .segments = segs };
}

/// Every piece joined into one region.
fn union_(a: Allocator, pieces: []const Region) !Region {
    if (pieces.len == 1 and pieces[0].fill == .evenodd) return pieces[0];
    const R = struct {
        fn inside(_: *const anyopaque, in: []const bool) bool {
            for (in) |x| if (x) return true;
            return false;
        }
    };
    if (pieces.len == 1) return geom.boolean.combineNonzero(a, pieces, .{ .ctx = undefined, .inside = R.inside });
    // Each piece filled its own way first, then all joined.
    var each: std.ArrayList(Region) = .empty;
    for (pieces) |p| try each.append(a, if (p.fill == .nonzero and p.wires.len > 1) try geom.boolean.combineNonzero(a, &.{p}, .{ .ctx = undefined, .inside = R.inside }) else p);
    return geom.boolean.combine(a, each.items, .{ .ctx = undefined, .inside = R.inside });
}

// ---------------------------------------------------------------- Checks

/// What a board house's DRC would object to, found before the files go.
pub const Problem = struct {
    kind: Kind,
    /// Fails the house's DRC, or is changed by it (marginal).
    fails: bool,
    /// Where, mm in the part's frame.
    box: geom.Box,
    area: ?Region = null,
    /// What was measured (a diameter, a width), mm.
    value: f64 = 0,

    pub const Kind = enum {
        /// A drilled hole smaller than the house drills.
        small_drill,
        /// A strip of mask between two openings narrower than it holds.
        mask_web,
        /// Silkscreen over a mask opening or a hole (the house clips it).
        silk_on_opening,
        /// Copper reaching nearer the edge than the house keeps it.
        copper_at_edge,
        /// A plated cutout neither round nor a slot (made unplated).
        plated_shape,
    };
};

/// The limits `check` measures against, mm.
pub const Limits = struct {
    min_drill: f64 = 0.3,
    min_mask_web: f64 = 0.1,
};

/// Board `b`'s problems: holes below the smallest drill, mask webs
/// narrower than `lim.min_mask_web`, silkscreen over openings and holes,
/// copper nearer the edge than its clearance. Allocated from `a` (an
/// arena).
pub fn check(a: Allocator, b: Board, lim: Limits, tol: f64) ![]const Problem {
    var out: std.ArrayList(Problem) = .empty;
    const sp = try split(a, b);
    for (b.plated) |o| {
        if (slotOrHole(o)) |h| {
            if (h.d < lim.min_drill - 1e-9) try out.append(a, .{ .kind = .small_drill, .fails = true, .box = o.bounds(), .value = h.d });
        } else try out.append(a, .{ .kind = .plated_shape, .fails = true, .box = o.bounds(), .area = o });
    }
    for (sp.drilled) |h| if (h.d < lim.min_drill - 1e-9) {
        const r = h.d / 2;
        try out.append(a, .{ .kind = .small_drill, .fails = true, .box = .{ .x0 = h.at.x - r, .y0 = h.at.y - r, .x1 = h.at.x + r, .y1 = h.at.y + r }, .value = h.d });
    };
    for (0..2) |si| {
        // Every opening as the mask sees it: the user's, and each hole's.
        var openings: std.ArrayList(Region) = .empty;
        try openings.appendSlice(a, b.mask_openings[si]);
        for (b.cutouts) |h| try openings.append(a, try geom.grow.grow(a, h, b.mask_expansion, tol));
        // Mask webs: two openings apart by less than the web the mask holds
        // (touching ones join into one opening: no web).
        const polys = try a.alloc([]const []const Point, openings.items.len);
        for (openings.items, polys) |o, *pp| {
            var ls: std.ArrayList([]const Point) = .empty;
            for (o.wires) |w| if (w.segments.len > 0) try ls.append(a, try geom.grow.flatten(a, w, tol));
            pp.* = ls.items;
        }
        for (openings.items, 0..) |oi, i| for (openings.items[i + 1 ..], i + 1..) |oj, j| {
            const bi = oi.bounds();
            const bj = oj.bounds();
            const gap_x = @max(bi.x0 - bj.x1, bj.x0 - bi.x1);
            const gap_y = @max(bi.y0 - bj.y1, bj.y0 - bi.y1);
            if (gap_x > lim.min_mask_web or gap_y > lim.min_mask_web) continue;
            const near = nearest(polys[i], polys[j]);
            if (near.d <= tol or near.d >= lim.min_mask_web) continue;
            // Touching or overlapping regions join; apart ones leave a web.
            if (try overlaps(a, oi, oj)) continue;
            const c: Point = .{ .x = (near.p.x + near.q.x) / 2, .y = (near.p.y + near.q.y) / 2 };
            const r = @max(near.d, 0.2);
            try out.append(a, .{ .kind = .mask_web, .fails = true, .box = .{ .x0 = c.x - r, .y0 = c.y - r, .x1 = c.x + r, .y1 = c.y + r }, .value = near.d });
        };
        // Silkscreen over an opening or a hole: clipped by the house.
        if (b.silk[si].len > 0 and openings.items.len > 0) {
            const R = struct {
                fn inside(_: *const anyopaque, in: []const bool) bool {
                    var silk = false;
                    var open = false;
                    for (in, 0..) |x, k| if (x) {
                        if (k == 0) silk = true else open = true;
                    };
                    return silk and open;
                }
            };
            const silk = try union_(a, b.silk[si]);
            for (openings.items) |o| {
                if (!boxesMeet(silk.bounds(), o.bounds())) continue;
                const both = try geom.boolean.combine(a, &.{ silk, o }, .{ .ctx = undefined, .inside = R.inside });
                if (both.wires.len == 0 or @abs(both.signedArea()) < 1e-4) continue;
                try out.append(a, .{ .kind = .silk_on_opening, .fails = false, .box = both.bounds(), .area = both, .value = @abs(both.signedArea()) });
            }
        }
        // Copper nearer the edge than its clearance: trimmed by the files.
        if (b.copper[si].len > 0) {
            const frame = (try keepOut(a, b, &.{}, b.copper_clearance, tol))[0];
            const R = struct {
                fn inside(_: *const anyopaque, in: []const bool) bool {
                    return in[0] and in[1];
                }
            };
            const cu = try union_(a, b.copper[si]);
            const both = try geom.boolean.combine(a, &.{ cu, frame }, .{ .ctx = undefined, .inside = R.inside });
            if (both.wires.len > 0 and @abs(both.signedArea()) > 1e-4)
                try out.append(a, .{ .kind = .copper_at_edge, .fails = false, .box = both.bounds(), .area = both, .value = b.copper_clearance });
        }
    }
    return out.items;
}

fn boxesMeet(p: geom.Box, q: geom.Box) bool {
    return !(p.x1 < q.x0 or q.x1 < p.x0 or p.y1 < q.y0 or q.y1 < p.y0);
}

fn overlaps(a: Allocator, p: Region, q: Region) !bool {
    const R = struct {
        fn inside(_: *const anyopaque, in: []const bool) bool {
            return in[0] and in[1];
        }
    };
    const both = try geom.boolean.combine(a, &.{ p, q }, .{ .ctx = undefined, .inside = R.inside });
    return both.wires.len > 0 and @abs(both.signedArea()) > 1e-9;
}

/// The nearest points of two sets of closed polylines, and how far apart.
fn nearest(ps: []const []const Point, qs: []const []const Point) struct { d: f64, p: Point, q: Point } {
    var best: f64 = std.math.inf(f64);
    var bp: Point = .{ .x = 0, .y = 0 };
    var bq = bp;
    for (ps) |pl| for (qs) |ql| for (pl, 0..) |p0, i| {
        const p1 = pl[(i + 1) % pl.len];
        for (ql, 0..) |q0, k| {
            const q1 = ql[(k + 1) % ql.len];
            inline for (.{ .{ q0, p0, p1, false }, .{ q1, p0, p1, false }, .{ p0, q0, q1, true }, .{ p1, q0, q1, true } }) |c| {
                const f = footOn(c[0], c[1], c[2]);
                const d = std.math.hypot(f.x - c[0].x, f.y - c[0].y);
                if (d < best) {
                    best = d;
                    if (c[3]) {
                        bp = c[0];
                        bq = f;
                    } else {
                        bp = f;
                        bq = c[0];
                    }
                }
            }
        }
    };
    return .{ .d = best, .p = bp, .q = bq };
}

fn footOn(p: Point, a0: Point, a1: Point) Point {
    const dx = a1.x - a0.x;
    const dy = a1.y - a0.y;
    const l2 = dx * dx + dy * dy;
    if (l2 == 0) return a0;
    const t = std.math.clamp(((p.x - a0.x) * dx + (p.y - a0.y) * dy) / l2, 0, 1);
    return .{ .x = a0.x + t * dx, .y = a0.y + t * dy };
}

// ---------------------------------------------------------------- Gerber

/// Coordinates: mm, six decimals (%FSLAX46Y46*%).
fn coord(v: f64) i64 {
    return @intFromFloat(@round(v * 1e6));
}

fn header(w: *std.Io.Writer, f: Function) !void {
    try w.writeAll("%TF.GenerationSoftware,Graven,Graven,0.1*%\n");
    try w.writeAll("%TF.SameCoordinates,Original*%\n");
    try w.print("%TF.FileFunction,{s}*%\n", .{f.attribute()});
    try w.print("%TF.FilePolarity,{s}*%\n", .{f.polarity()});
    try w.writeAll("%FSLAX46Y46*%\n%MOMM*%\n%LPD*%\nG01*\nG75*\n");
}

fn moveTo(w: *std.Io.Writer, p: Point) !void {
    try w.print("X{d}Y{d}D02*\n", .{ coord(p.x), coord(p.y) });
}

/// Draws segment `s` from where the pen is (its start): a line, a
/// circular arc as one (G02/G03), anything else as lines within `tol`.
fn draw(w: *std.Io.Writer, s: Segment, tol: f64) !void {
    switch (s) {
        .line => |p| try w.print("X{d}Y{d}D01*\n", .{ coord(p[1].x), coord(p[1].y) }),
        .arc => |ar| if (ar.isCircle()) {
            // A full circle in one go is legal (G75), but some readers
            // trip on it: halves.
            const halves: usize = if (@abs(ar.sweep) > std.math.pi) 2 else 1;
            for (0..halves) |k| {
                const t0 = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(halves));
                const t1 = @as(f64, @floatFromInt(k + 1)) / @as(f64, @floatFromInt(halves));
                const p0 = ar.at(t0);
                const p1 = ar.at(t1);
                try w.print("{s}X{d}Y{d}I{d}J{d}D01*\n", .{ if (ar.sweep > 0) "G03" else "G02", coord(p1.x), coord(p1.y), coord(ar.c.x - p0.x), coord(ar.c.y - p0.y) });
            }
            try w.writeAll("G01*\n");
        } else try lines(w, s, tol),
        else => try lines(w, s, tol),
    }
}

fn lines(w: *std.Io.Writer, s: Segment, tol: f64) !void {
    var buf: [256]Point = undefined;
    const pts = flat(s, tol, &buf);
    for (pts) |p| try w.print("X{d}Y{d}D01*\n", .{ coord(p.x), coord(p.y) });
}

/// The points after `s`'s start, chords within about `tol` of it.
fn flat(s: Segment, tol: f64, buf: *[256]Point) []const Point {
    const b = s.bounds();
    const size = @max(b.width(), b.height());
    // Chords of a curve bending no more than a circle through its box.
    const step = 2 * std.math.acos(@max(0.0, 1 - tol / @max(size / 2, 1e-9)));
    var n: usize = @intFromFloat(@min(255.0, @max(4.0, @ceil(2 * std.math.pi / @max(step, 1e-6)))));
    if (s == .quad or s == .cubic) n = @min(255, n * 2);
    for (1..n) |i| buf[i - 1] = s.at(@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n)));
    buf[n - 1] = s.end();
    return buf[0..n];
}

fn wirePoint(wi: Wire) Point {
    return wi.segments[0].at(0.5);
}

/// A Gerber file of `regions` filled: each region's wires by nesting
/// depth, even depths dark, odd clear.
pub fn regionsFile(a: Allocator, f: Function, regions: []const Region, tol: f64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try header(w, f);
    try w.writeAll("G04 Graven: regions, outer dark, holes clear*\n");
    // Regions need no aperture, but older readers take a file without one
    // for RS-274D: one defined and selected.
    try w.writeAll("%ADD10C,0.100000*%\nD10*\n");
    for (regions) |r| {
        const n = r.wires.len;
        if (n == 0) continue;
        const depth = try a.alloc(usize, n);
        var deepest: usize = 0;
        for (r.wires, depth, 0..) |wi, *d, i| {
            d.* = 0;
            if (wi.segments.len == 0) continue;
            const p = wirePoint(wi);
            for (r.wires, 0..) |other, j| {
                if (i == j or other.segments.len == 0) continue;
                if (geom.boolean.contains(.{ .wires = &.{other} }, p)) d.* += 1;
            }
            deepest = @max(deepest, d.*);
        }
        for (0..deepest + 1) |level| {
            var any = false;
            for (r.wires, depth) |wi, d| if (d == level and wi.segments.len > 0) {
                if (!any) {
                    try w.writeAll(if (level % 2 == 0) "%LPD*%\n" else "%LPC*%\n");
                    try w.writeAll("G36*\n");
                    any = true;
                }
                try moveTo(w, wi.start());
                for (wi.segments) |s| try draw(w, s, tol);
            };
            if (any) try w.writeAll("G37*\n");
        }
        try w.writeAll("%LPD*%\n");
    }
    try w.writeAll("M02*\n");
    return out.toOwnedSlice();
}

/// The outline file: every wire drawn with a thin line (the profile).
pub fn profileFile(a: Allocator, wires: []const Wire, tol: f64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try header(w, .profile);
    try w.writeAll("%TA.AperFunction,Profile*%\n%ADD10C,0.100000*%\n%TD*%\nD10*\n");
    for (wires) |wi| {
        if (wi.segments.len == 0) continue;
        try moveTo(w, wi.start());
        for (wi.segments) |s| try draw(w, s, tol);
    }
    try w.writeAll("M02*\n");
    return out.toOwnedSlice();
}

/// The files in one ZIP, as a board house's order form takes them.
pub fn zip(a: Allocator, fs: []const File) ![]u8 {
    const Z = @import("graven_format_zip");
    const zs = try a.alloc(Z.File, fs.len);
    defer a.free(zs);
    for (fs, zs) |f, *z| z.* = .{ .name = f.name, .data = f.data, .deflate = false };
    return Z.write(a, zs);
}

// -------------------------------------------------------------- Excellon

/// An Excellon drill file of holes and slots, plated or not, metric,
/// decimal coordinates (KiCad's own form), one tool per diameter; a slot
/// routed with G85.
pub fn drillFile(a: Allocator, holes: []const Hole, plated: bool) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("M48\n; DRILL file {Graven}\n; FORMAT={-:-/ absolute / metric / decimal}\n");
    try w.print("; #@! TF.GenerationSoftware,Graven,Graven,0.1\n; #@! TF.FileFunction,{s}\n", .{if (plated) "Plated,1,2,PTH" else "NonPlated,1,2,NPTH"});
    try w.writeAll("FMAT,2\nMETRIC\n");
    // Tools: each diameter once (to the micron), in order.
    var ds: std.ArrayList(f64) = .empty;
    for (holes) |h| {
        const d = @round(h.d * 1000) / 1000;
        for (ds.items) |x| {
            if (x == d) break;
        } else try ds.append(a, d);
    }
    std.mem.sort(f64, ds.items, {}, std.sort.asc(f64));
    try w.writeAll(if (plated) "; #@! TA.AperFunction,Plated,PTH,ComponentDrill\n" else "; #@! TA.AperFunction,NonPlated,NPTH,ComponentDrill\n");
    for (ds.items, 1..) |d, t| try w.print("T{d}C{d:.3}\n", .{ t, d });
    try w.writeAll("%\nG90\nG05\n");
    for (ds.items, 1..) |d, t| {
        try w.print("T{d}\n", .{t});
        for (holes) |h| if (@round(h.d * 1000) / 1000 == d) {
            if (h.to) |e|
                try w.print("X{d:.3}Y{d:.3}G85X{d:.3}Y{d:.3}\n", .{ h.at.x, h.at.y, e.x, e.y })
            else
                try w.print("X{d:.3}Y{d:.3}\n", .{ h.at.x, h.at.y });
        };
    }
    try w.writeAll("M30\n");
    return out.toOwnedSlice();
}

const testing = std.testing;

test "checks: a hole below the smallest drill fails, close openings leave a thin web" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sq = [_]Segment{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 30, .y = 0 } } },
        .{ .line = .{ .{ .x = 30, .y = 0 }, .{ .x = 30, .y = 30 } } },
        .{ .line = .{ .{ .x = 30, .y = 30 }, .{ .x = 0, .y = 30 } } },
        .{ .line = .{ .{ .x = 0, .y = 30 }, .{ .x = 0, .y = 0 } } },
    };
    const tiny: Region = .{ .wires = &.{.{ .segments = &.{.{ .arc = .circle(.{ .x = 5, .y = 5 }, 0.1, 0, 2 * std.math.pi) }} }} };
    const p1: Region = .{ .wires = &.{.{ .segments = &.{.{ .arc = .circle(.{ .x = 15, .y = 15 }, 2, 0, 2 * std.math.pi) }} }} };
    const p2: Region = .{ .wires = &.{.{ .segments = &.{.{ .arc = .circle(.{ .x = 19.05, .y = 15 }, 2, 0, 2 * std.math.pi) }} }} };
    const b: Board = .{ .outline = .{ .wires = &.{.{ .segments = &sq }} }, .cutouts = &.{tiny}, .mask_openings = .{ &.{ p1, p2 }, &.{} } };
    const ps = try check(a, b, .{}, 0.002);
    var drill = false;
    var web = false;
    for (ps) |p| switch (p.kind) {
        .small_drill => drill = true,
        .mask_web => {
            web = true;
            try testing.expectApproxEqAbs(0.05, p.value, 0.01);
        },
        else => {},
    };
    try testing.expect(drill and web);
}

test "a round cutout is drilled, a slot milled; files name their function" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sq = [_]Segment{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 30, .y = 0 } } },
        .{ .line = .{ .{ .x = 30, .y = 0 }, .{ .x = 30, .y = 128.5 } } },
        .{ .line = .{ .{ .x = 30, .y = 128.5 }, .{ .x = 0, .y = 128.5 } } },
        .{ .line = .{ .{ .x = 0, .y = 128.5 }, .{ .x = 0, .y = 0 } } },
    };
    const hole: Region = .{ .wires = &.{.{ .segments = &.{.{ .arc = .circle(.{ .x = 7.5, .y = 20 }, 3, 0, -2 * std.math.pi) }} }} };
    const big: Region = .{ .wires = &.{.{ .segments = &.{.{ .arc = .circle(.{ .x = 15, .y = 90 }, 3.5, 0, 2 * std.math.pi) }} }} };
    const b: Board = .{ .outline = .{ .wires = &.{.{ .segments = &sq }} }, .cutouts = &.{ hole, big } };
    const sp = try split(a, b);
    try testing.expectEqual(1, sp.drilled.len);
    try testing.expectApproxEqAbs(6.0, sp.drilled[0].d, 1e-9);
    try testing.expectEqual(1, sp.milled.len);
    const fs = try files(a, "eddy", b, 0.005);
    // A plated slot: a stadium of two half circles and two sides.
    const slot: Region = .{ .wires = &.{.{ .segments = &.{
        .{ .arc = .circle(.{ .x = 5, .y = 125 }, 1.6, 0.5 * std.math.pi, std.math.pi) },
        .{ .line = .{ .{ .x = 5, .y = 123.4 }, .{ .x = 10, .y = 123.4 } } },
        .{ .arc = .circle(.{ .x = 10, .y = 125 }, 1.6, -0.5 * std.math.pi, std.math.pi) },
        .{ .line = .{ .{ .x = 10, .y = 126.6 }, .{ .x = 5, .y = 126.6 } } },
    } }} };
    var bp = b;
    bp.plated = &.{slot};
    const fp = try files(a, "eddy", bp, 0.005);
    const pth = fp[fp.len - 1];
    try testing.expectEqualStrings("eddy-PTH.drl", pth.name);
    try testing.expect(std.mem.indexOf(u8, pth.data, "X5.000Y125.000G85X10.000Y125.000") != null);
    try testing.expectEqualStrings("eddy-Edge_Cuts.gm1", fs[0].name);
    try testing.expect(std.mem.indexOf(u8, fs[0].data, "%TF.FileFunction,Profile,NP*%") != null);
    const drl = fs[fs.len - 1];
    try testing.expectEqualStrings("eddy-NPTH.drl", drl.name);
    try testing.expect(std.mem.indexOf(u8, drl.data, "T1C6.000") != null);
    try testing.expect(std.mem.indexOf(u8, drl.data, "X7.500Y20.000") != null);
}
