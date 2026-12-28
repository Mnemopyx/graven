//! How a printed part's surfaces are to come out: fuzzy sides, a pattern on
//! its top surfaces, ironing (Mnemopyx, 2026-12-28: "the manufacturing stage
//! should be able to indicate these things without having to specify geometry
//! for them"). A plan says it of a whole part, of a face of it, or of an area
//! drawn on it; the design is not changed. What a slicer needs for it (its
//! settings, triangles marked, a shape to change settings in) is made here
//! from the part as it stands on the bed, and written by `threemf`, each
//! slicer's words for it in `threemf`'s `finish.zig`.

const std = @import("std");
const geom = @import("graven_geom");
const model = @import("model.zig");
const fab = @import("fab.zig");
const measure = @import("measure.zig");
const space_list = @import("space_list.zig");
const topo = @import("zparades");
const Allocator = std.mem.Allocator;
const v3 = geom.v3;

fn apart(p: [3]f64, q: [3]f64) f64 {
    return v3.len(v3.sub(p, q));
}

/// The upright surfaces.
pub const Sides = enum {
    /// As the slicer's print settings have it.
    as_set,
    smooth,
    /// Fuzzy outside, holes left smooth.
    fuzzy,
    fuzzy_and_holes,

    pub fn label(s: Sides) []const u8 {
        return switch (s) {
            .as_set => "Slicer's setting",
            .smooth => "Smooth",
            .fuzzy => "Fuzzy",
            .fuzzy_and_holes => "Fuzzy, holes too",
        };
    }

    pub fn isFuzzy(s: Sides) bool {
        return s == .fuzzy or s == .fuzzy_and_holes;
    }
};

/// The lines a top surface is laid in: those every slicer has.
pub const Pattern = enum {
    as_set,
    monotonic,
    monotonic_lines,
    rectilinear,
    aligned_rectilinear,
    concentric,
    hilbert_curve,
    archimedean_chords,
    octagram_spiral,

    pub fn label(p: Pattern) []const u8 {
        return switch (p) {
            .as_set => "Slicer's setting",
            .monotonic => "Monotonic",
            .monotonic_lines => "Monotonic lines",
            .rectilinear => "Rectilinear",
            .aligned_rectilinear => "Aligned rectilinear",
            .concentric => "Concentric",
            .hilbert_curve => "Hilbert curve",
            .archimedean_chords => "Archimedean chords",
            .octagram_spiral => "Octagram spiral",
        };
    }
};

/// The hot nozzle run again over top surfaces.
pub const Ironing = enum {
    as_set,
    off,
    top,
    /// Only the part's highest.
    topmost,

    pub fn label(i: Ironing) []const u8 {
        return switch (i) {
            .as_set => "Slicer's setting",
            .off => "None",
            .top => "Every top surface",
            .topmost => "The highest surface only",
        };
    }
};

pub const Look = struct {
    sides: Sides = .as_set,
    top: Pattern = .as_set,
    ironing: Ironing = .as_set,

    pub fn isSet(l: Look) bool {
        return l.sides != .as_set or l.setsTop();
    }

    pub fn setsTop(l: Look) bool {
        return l.top != .as_set or l.ironing != .as_set;
    }
};

/// A face of a part or object, by a point on it and its normal there, mm, in
/// the panel's own frame (its layers' heights) or the object's: held while
/// the face is there, whatever its number.
pub const FacePoint = struct {
    at: [3]f64 = @splat(0),
    normal: [3]f64 = .{ 0, 0, 1 },

    /// Whether it is a side, not a top or underside.
    pub fn isSide(f: FacePoint) bool {
        return @abs(f.normal[2]) < side_most;
    }

    pub fn near(f: FacePoint, g: FacePoint) bool {
        return apart(f.at, g.at) < 5e-3 and v3.dot(f.normal, g.normal) > 0.999;
    }
};

/// A surface whose normal rises less than this is a side.
const side_most = 0.7;

pub const Where = union(enum) {
    face: FacePoint,
    /// A sketch drawn on a face of the panel (`SketchSupport`): the top
    /// surface under what it encloses.
    area: space_list.RefOf(model.SketchItem),
};

/// Part of a print finished otherwise than the rest of it.
pub const Spot = struct {
    where: Where = .{ .face = .{} },
    look: Look = .{},
};

/// A printed part's or object's finish.
pub const PrintFinish = struct {
    /// The whole of it.
    look: Look = .{},
    /// How far fuzzy sides wander, and how often they turn; null: as the
    /// slicer's print settings have it.
    fuzz_depth: ?measure.Length = null,
    fuzz_spacing: ?measure.Length = null,
    spots: []const Spot = &.{},

    pub fn isSet(f: PrintFinish) bool {
        if (f.look.isSet()) return true;
        for (f.spots) |s| if (s.look.isSet()) return true;
        return false;
    }

    /// Whether any of it is to be fuzzy.
    pub fn anyFuzzy(f: PrintFinish) bool {
        if (f.look.sides.isFuzzy()) return true;
        for (f.spots) |s| if (s.look.sides.isFuzzy()) return true;
        return false;
    }

    pub fn dupe(f: PrintFinish, a: Allocator) Allocator.Error!PrintFinish {
        var out = f;
        out.spots = try a.dupe(Spot, f.spots);
        return out;
    }
};

// As it is printed ---------------------------------------------------------

/// A shape the slicer changes settings in, and is no part of the print.
pub const Modifier = struct {
    look: Look,
    shape: union(enum) {
        prism: struct { outline: geom.Region, z0: f64, z1: f64 },
        mesh: geom.TriMesh,
    },
};

/// A finish worked out on what is printed, as it stands on the bed: what is
/// said of the whole, the sides said otherwise, and shapes.
pub const Made = struct {
    look: Look = .{},
    /// mm.
    fuzz_depth: ?f64 = null,
    fuzz_spacing: ?f64 = null,
    walls: []const Walled = &.{},
    modifiers: []const Modifier = &.{},
    /// What is found of each spot, in their order.
    found: []const Found = &.{},
    /// Outer contours by height, when a side is to be told from a hole.
    outer: []const Level = &.{},

    pub const Walled = struct { wall: Wall, fuzzy: bool };
    pub const Level = struct { z0: f64, z1: f64, wires: []const geom.Wire };

    pub fn isSet(m: Made) bool {
        return m.look.isSet() or m.walls.len > 0 or m.modifiers.len > 0;
    }

    /// Whether sides are marked triangle by triangle.
    pub fn paints(m: Made) bool {
        return m.walls.len > 0;
    }

    /// Whether a side is smooth where the whole is fuzzy: a slicer can only
    /// add fuzz by marks, so then all of it is by marks.
    pub fn allByMarks(m: Made) bool {
        if (!m.look.sides.isFuzzy()) return false;
        for (m.walls) |w| if (!w.fuzzy) return true;
        return false;
    }

    /// Whether a triangle of the print, its middle at `p`, facing `n`, is
    /// marked fuzzy.
    pub fn marked(m: Made, p: [3]f64, n: [3]f64) bool {
        if (@abs(n[2]) >= side_most) return false;
        var i = m.walls.len;
        while (i > 0) {
            i -= 1;
            if (m.walls[i].wall.holds(p, n)) return m.walls[i].fuzzy;
        }
        if (!m.allByMarks()) return false;
        if (m.look.sides == .fuzzy_and_holes or m.outer.len == 0) return true;
        for (m.outer) |l| if (p[2] >= l.z0 and p[2] <= l.z1) {
            for (l.wires) |w| for (w.segments) |s| if (on(s, p, n)) return true;
        };
        return false;
    }

    pub fn own(m: Made, a: Allocator) Allocator.Error!Made {
        var out = m;
        const ws = try a.dupe(Walled, m.walls);
        for (ws) |*w| w.wall = try w.wall.own(a);
        out.walls = ws;
        const ms = try a.dupe(Modifier, m.modifiers);
        for (ms) |*x| switch (x.shape) {
            .prism => |*p| p.outline = try ownRegion(a, p.outline),
            .mesh => |*t| t.* = .{ .pos = try a.dupe([3]f32, t.pos), .tris = try a.dupe([3]u32, t.tris) },
        };
        out.modifiers = ms;
        out.found = try a.dupe(Found, m.found);
        const ls = try a.dupe(Level, m.outer);
        for (ls) |*l| l.wires = (try ownRegion(a, .{ .wires = l.wires })).wires;
        out.outer = ls;
        return out;
    }
};

/// What a spot comes to.
pub const Found = enum {
    yes,
    /// The face, or the sketch, is no longer there.
    gone,
    /// It lies on the bed, or faces down: no top surface to finish.
    down,
};

fn ownRegion(a: Allocator, r: geom.Region) Allocator.Error!geom.Region {
    const ws = try a.alloc(geom.Wire, r.wires.len);
    for (ws, r.wires) |*d, w| {
        d.* = w;
        d.segments = try a.dupe(geom.Segment, w.segments);
    }
    return .{ .wires = ws };
}

/// One side face.
pub const Wall = union(enum) {
    /// Of a part of flat layers: its segments, and its heights.
    layers: struct { segments: []const geom.Segment, z0: f64, z1: f64 },
    /// Of a mesh: its triangles' middles.
    middles: []const [3]f64,

    fn holds(w: Wall, p: [3]f64, n: [3]f64) bool {
        switch (w) {
            .layers => |l| {
                if (p[2] < l.z0 or p[2] > l.z1) return false;
                for (l.segments) |s| if (on(s, p, n)) return true;
            },
            .middles => |ms| for (ms) |m| {
                if (apart(m, p) < 1e-3) return true;
            },
        }
        return false;
    }

    fn own(w: Wall, a: Allocator) Allocator.Error!Wall {
        return switch (w) {
            .layers => |l| .{ .layers = .{ .segments = try a.dupe(geom.Segment, l.segments), .z0 = l.z0, .z1 = l.z1 } },
            .middles => |m| .{ .middles = try a.dupe([3]f64, m) },
        };
    }
};

/// How far a flattened curve's chord may lie off it, and then some, mm.
const off_most = 0.08;

/// Whether a facet with its middle at `p`, facing `n`, lies along `s`.
fn on(s: geom.Segment, p: [3]f64, n: [3]f64) bool {
    const got = nearest(s, .{ .x = p[0], .y = p[1] });
    if (got.dist > off_most) return false;
    const out = outward(s, got.t);
    return out.x * n[0] + out.y * n[1] > side_most;
}

/// Where `s` is nearest `p`.
fn nearest(s: geom.Segment, p: geom.Point) struct { t: f64, dist: f64 } {
    const d = struct {
        fn at(x: geom.Segment, q: geom.Point, t: f64) f64 {
            const r = x.at(t);
            return std.math.hypot(r.x - q.x, r.y - q.y);
        }
    }.at;
    if (s == .line) {
        const a = s.start();
        const b = s.end();
        const l2 = (b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y);
        const t = if (l2 == 0) 0 else std.math.clamp(((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) / l2, 0, 1);
        return .{ .t = t, .dist = d(s, p, t) };
    }
    const n = 32;
    var best: f64 = 0;
    var least = std.math.inf(f64);
    for (0..n + 1) |k| {
        const t = @as(f64, @floatFromInt(k)) / n;
        const x = d(s, p, t);
        if (x < least) {
            least = x;
            best = t;
        }
    }
    var step: f64 = 0.5 / @as(f64, n);
    while (step > 1e-9) : (step /= 2) for ([2]f64{ -step, step }) |by| {
        const t = std.math.clamp(best + by, 0, 1);
        const x = d(s, p, t);
        if (x < least) {
            least = x;
            best = t;
        }
    };
    return .{ .t = best, .dist = least };
}

/// The way out of the solid across `s` at `t` (what it bounds is on its
/// left).
fn outward(s: geom.Segment, t: f64) geom.Point {
    const p = s.at(@max(0, t - 1e-4));
    const q = s.at(@min(1, t + 1e-4));
    const l = @max(std.math.hypot(q.x - p.x, q.y - p.y), 1e-300);
    return .{ .x = (q.y - p.y) / l, .y = -(q.x - p.x) / l };
}

/// Whether `s` and `r` are of one face: one line, or one circle, the same
/// side of both the solid.
fn oneFace(s: geom.Segment, r: geom.Segment) bool {
    if (std.meta.eql(s, r)) return true;
    if (s == .line and r == .line) {
        const n = outward(s, 0.5);
        const m = outward(r, 0.5);
        if (n.x * m.x + n.y * m.y < 1 - 1e-9) return false;
        const a = s.start();
        for ([2]geom.Point{ r.start(), r.end() }) |b| if (@abs((b.x - a.x) * n.x + (b.y - a.y) * n.y) > 1e-6) return false;
        return true;
    }
    if (s == .arc and r == .arc) {
        if ((s.arc.sweep > 0) != (r.arc.sweep > 0)) return false;
        // (Both ends and the middle of one are on the other's circle.)
        const c = s.arc.c;
        const radius = std.math.hypot(s.arc.u.x, s.arc.u.y);
        for ([4]geom.Point{ s.at(0.3), r.at(0), r.at(0.5), r.at(1) }) |p| {
            if (@abs(std.math.hypot(p.x - c.x, p.y - c.y) - radius) > 1e-5) return false;
        }
        return true;
    }
    return false;
}

fn touch(s: geom.Segment, r: geom.Segment) bool {
    for ([2]geom.Point{ s.start(), s.end() }) |p| for ([2]geom.Point{ r.start(), r.end() }) |q| {
        if (std.math.hypot(p.x - q.x, p.y - q.y) < 1e-5) return true;
    };
    return false;
}

/// The side face at `f` of a part of flat layers `slabs`: the line or curve
/// there, as far up and down as the solid has the same colour and edge.
pub fn wallAt(a: Allocator, slabs: []const fab.Slab, f: FacePoint) Allocator.Error!?Wall {
    const found = struct {
        /// The segment of slab `sl` a facet at `p` facing `n` lies along.
        fn at(sl: fab.Slab, p: [3]f64, n: [3]f64) ?struct { region: usize, segment: geom.Segment } {
            for (sl.regions, 0..) |r, k| for (r.outline.wires) |w| for (w.segments) |s| {
                if (on(s, p, n)) return .{ .region = k, .segment = s };
            };
            return null;
        }
    }.at;
    const slack = 1e-3;
    const first = for (slabs, 0..) |sl, i| {
        if (f.at[2] < sl.z0 - slack or f.at[2] > sl.z1 + slack) continue;
        if (found(sl, f.at, f.normal)) |x| break .{ .slab = i, .x = x };
    } else return null;
    const its = slabs[first.slab].regions[first.x.region];
    var got: std.ArrayList(geom.Segment) = .empty;
    try got.append(a, first.x.segment);
    // Along it, piece by piece.
    var grew = true;
    while (grew) {
        grew = false;
        for (its.outline.wires) |w| for (w.segments) |s| {
            if (!oneFace(first.x.segment, s)) continue;
            var has = false;
            var joins = false;
            for (got.items) |g| {
                if (std.meta.eql(g, s)) has = true;
                if (touch(g, s)) joins = true;
            }
            if (has or !joins) continue;
            try got.append(a, s);
            grew = true;
        };
    }
    // Up and down.
    var z0 = slabs[first.slab].z0;
    var z1 = slabs[first.slab].z1;
    grew = true;
    while (grew) {
        grew = false;
        for (slabs) |sl| {
            const above = @abs(sl.z0 - z1) < 1e-6;
            if (!above and @abs(sl.z1 - z0) >= 1e-6) continue;
            const x = found(sl, f.at, f.normal) orelse continue;
            if (!std.mem.eql(u8, sl.regions[x.region].colour.name, its.colour.name)) continue;
            if (above) z1 = sl.z1 else z0 = sl.z0;
            grew = true;
        }
    }
    return .{ .layers = .{ .segments = got.items, .z0 = z0, .z1 = z1 } };
}

/// The top surface at `f` of a part of flat layers `slabs`: all of it at
/// that height within one outline, islands and other colours in it too.
pub fn topAt(a: Allocator, slabs: []const fab.Slab, f: FacePoint) !?geom.Region {
    var in: std.ArrayList(geom.Region) = .empty;
    for (slabs) |sl| if (@abs(sl.z1 - f.at[2]) < 1e-3) for (sl.regions) |r| try in.append(a, r.outline);
    const under = in.items.len;
    if (under == 0) return null;
    for (slabs) |sl| if (@abs(sl.z0 - f.at[2]) < 1e-3) for (sl.regions) |r| try in.append(a, r.outline);
    const Bare = struct {
        under: usize,
        fn inside(ctx: *const anyopaque, x: []const bool) bool {
            const s: *const @This() = @ptrCast(@alignCast(ctx));
            for (x[s.under..]) |b| if (b) return false;
            for (x[0..s.under]) |b| if (b) return true;
            return false;
        }
    };
    const rule: Bare = .{ .under = under };
    const all = try geom.boolean.combine(a, in.items, .{ .ctx = &rule, .inside = Bare.inside });
    const p: geom.Point = .{ .x = f.at[0], .y = f.at[1] };
    var outer: ?geom.Wire = null;
    for (all.wires) |w| {
        if (w.segments.len == 0 or w.signedArea() <= 0 or !geom.boolean.contains(.{ .wires = &.{w} }, p)) continue;
        if (outer == null or w.signedArea() > outer.?.signedArea()) outer = w;
    }
    const o = outer orelse return null;
    var out: std.ArrayList(geom.Wire) = .empty;
    try out.append(a, o);
    for (all.wires) |w| {
        if (w.segments.len == 0 or w.segments.ptr == o.segments.ptr) continue;
        if (geom.boolean.contains(.{ .wires = &.{o} }, w.segments[0].at(0.37))) try out.append(a, w);
    }
    return .{ .wires = out.items };
}

/// How far into the part a shape for its top surface goes, mm: past the
/// layers a slicer lays as the surface. And how far over it.
const into = 0.8;
const over = 0.02;

/// Sets `out` from what is the same of every kind of thing printed.
fn whole(f: PrintFinish) Made {
    return .{
        .look = f.look,
        .fuzz_depth = if (f.fuzz_depth) |x| measure.mmOf(x) else null,
        .fuzz_spacing = if (f.fuzz_spacing) |x| measure.mmOf(x) else null,
    };
}

/// Finish `f` of panel `panel`, printed as `slabs` (as they stand on the
/// bed), of design turned `map` (what its panel is turned by) and then stood
/// as `stands` has it.
pub fn ofPart(a: Allocator, m: *const model.Model, panel: usize, f: PrintFinish, slabs: []const fab.Slab, map: ?geom.Affine, stands: fab.Standing) !Made {
    var out = whole(f);
    const pn = m.panels.items[panel].*;
    var walls: std.ArrayList(Made.Walled) = .empty;
    var mods: std.ArrayList(Modifier) = .empty;
    const found = try a.alloc(Found, f.spots.len);
    for (f.spots, found) |s, *got| {
        got.* = .gone;
        switch (s.where) {
            .face => |design| {
                const at = stood(design, map, stands);
                if (at.isSide()) {
                    const w = try wallAt(a, slabs, at) orelse continue;
                    got.* = .yes;
                    if (s.look.sides != .as_set) try walls.append(a, .{ .wall = w, .fuzzy = s.look.sides.isFuzzy() });
                } else if (at.normal[2] < 0) {
                    got.* = .down;
                } else {
                    const r = try topAt(a, slabs, at) orelse continue;
                    got.* = .yes;
                    if (s.look.setsTop()) try mods.append(a, .{ .look = topOnly(s.look), .shape = .{ .prism = .{ .outline = r, .z0 = @max(0, at.at[2] - into), .z1 = at.at[2] + over } } });
                }
            },
            .area => |r| {
                const sk = m.sketches.items[m.sketchIndex(model.refId(r)) orelse continue];
                const on_ = sk.support;
                if (model.refId(on_.panel) != pn.id) continue;
                var o = try areaOf(a, sk) orelse continue;
                if (on_.face.top == stands.over) {
                    got.* = .down;
                    continue;
                }
                if (map) |mx| o = try o.transformed(a, mx);
                if (stands.over) o = try o.transformed(a, stands.map());
                // (Mirrored, its contours run the wrong way round.)
                o = try geom.boolean.combine(a, &.{o}, .{ .ctx = undefined, .inside = Any.inside });
                const z = stands.height(fab.faceZ(pn.part.fab, on_.face));
                got.* = .yes;
                if (s.look.setsTop()) try mods.append(a, .{ .look = topOnly(s.look), .shape = .{ .prism = .{ .outline = o, .z0 = @max(0, z - into), .z1 = z + over } } });
            },
        }
    }
    out.walls = walls.items;
    out.modifiers = mods.items;
    out.found = found;
    if (out.allByMarks() and f.look.sides == .fuzzy) out.outer = try outerOf(a, slabs);
    return out;
}

/// What sketch `sk` encloses; null: nothing.
pub fn areaOf(a: Allocator, sk: anytype) Allocator.Error!?geom.Region {
    const fs = sk.usedConst().faces(a) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory else return null;
    return if (fs.len == 0) null else try topo.regionOf(a, fs);
}

fn topOnly(l: Look) Look {
    return .{ .top = l.top, .ironing = l.ironing };
}

/// Design point `f` of a panel, on the bed.
pub fn stood(f: FacePoint, map: ?geom.Affine, stands: fab.Standing) FacePoint {
    var p: geom.Point = .{ .x = f.at[0], .y = f.at[1] };
    var q: geom.Point = .{ .x = f.at[0] + f.normal[0], .y = f.at[1] + f.normal[1] };
    if (map) |mx| {
        p = mx.apply(p);
        q = mx.apply(q);
    }
    const t = stands.map();
    p = t.apply(p);
    q = t.apply(q);
    return .{
        .at = .{ p.x, p.y, stands.height(f.at[2]) },
        .normal = v3.unit(.{ q.x - p.x, q.y - p.y, if (stands.over) -f.normal[2] else f.normal[2] }),
    };
}

/// The other way: a face of the print at `f`, as a point of the design.
pub fn designed(f: FacePoint, map: ?geom.Affine, stands: fab.Standing) FacePoint {
    // (Turning over is its own inverse.)
    const t = stands.map();
    var p = t.apply(.{ .x = f.at[0], .y = f.at[1] });
    var q = t.apply(.{ .x = f.at[0] + f.normal[0], .y = f.at[1] + f.normal[1] });
    if (map) |mx| if (mx.inverse()) |back| {
        p = back.apply(p);
        q = back.apply(q);
    };
    return .{
        .at = .{ p.x, p.y, if (stands.over) stands.foot - f.at[2] else f.at[2] + stands.foot },
        .normal = v3.unit(.{ q.x - p.x, q.y - p.y, if (stands.over) -f.normal[2] else f.normal[2] }),
    };
}

const Any = struct {
    fn inside(_: *const anyopaque, in: []const bool) bool {
        for (in) |x| if (x) return true;
        return false;
    }
};

/// Each layer's outline round all its colours, holes left out.
fn outerOf(a: Allocator, slabs: []const fab.Slab) ![]const Made.Level {
    const out = try a.alloc(Made.Level, slabs.len);
    for (slabs, out) |sl, *l| {
        const in = try a.alloc(geom.Region, sl.regions.len);
        for (in, sl.regions) |*d, r| d.* = r.outline;
        const all: geom.Region = if (in.len == 0) .{ .wires = &.{} } else try geom.boolean.combine(a, in, .{ .ctx = undefined, .inside = Any.inside });
        var ws: std.ArrayList(geom.Wire) = .empty;
        for (all.wires) |w| if (w.segments.len > 0 and w.signedArea() > 0) try ws.append(a, w);
        l.* = .{ .z0 = sl.z0, .z1 = sl.z1, .wires = ws.items };
    }
    return out;
}

/// Finish `f` of a mesh whose faces each have vertices of their own (a
/// generated object's), `pos` as it stands on the bed.
pub fn ofMesh(a: Allocator, f: PrintFinish, pos: []const [3]f32, tris: []const [3]u32, stands: fab.Standing) Allocator.Error!Made {
    var out = whole(f);
    var walls: std.ArrayList(Made.Walled) = .empty;
    var mods: std.ArrayList(Modifier) = .empty;
    const found = try a.alloc(Found, f.spots.len);
    const mesh: geom.TriMesh = .{ .pos = pos, .tris = tris };
    for (f.spots, found) |s, *got| {
        got.* = .gone;
        if (s.where != .face) continue;
        const at = stood(s.where.face, null, stands);
        const its = try faceOf(a, mesh, at) orelse continue;
        got.* = .yes;
        if (at.isSide()) {
            const ms = try a.alloc([3]f64, its.len);
            for (ms, its) |*d, t| d.* = middle(mesh, t);
            if (s.look.sides != .as_set) try walls.append(a, .{ .wall = .{ .middles = ms }, .fuzzy = s.look.sides.isFuzzy() });
        } else if (at.normal[2] < 0) {
            got.* = .down;
        } else if (s.look.setsTop()) {
            try mods.append(a, .{ .look = topOnly(s.look), .shape = .{ .mesh = try skinOf(a, mesh, its) } });
        }
    }
    out.walls = walls.items;
    out.modifiers = mods.items;
    out.found = found;
    return out;
}

fn corners(m: geom.TriMesh, t: [3]u32) [3][3]f64 {
    return .{ v3.from32(m.pos[t[0]]), v3.from32(m.pos[t[1]]), v3.from32(m.pos[t[2]]) };
}

fn middle(m: geom.TriMesh, t: [3]u32) [3]f64 {
    const c = corners(m, t);
    var out: [3]f64 = undefined;
    for (&out, 0..) |*x, k| x.* = (c[0][k] + c[1][k] + c[2][k]) / 3;
    return out;
}

/// The triangle of `m` at `f`, facing as it does; null: none is there.
pub fn triangleAt(m: geom.TriMesh, f: FacePoint) ?usize {
    var from: ?usize = null;
    var least: f64 = 0.05;
    for (m.tris, 0..) |t, i| {
        const c = corners(m, t);
        const n = v3.unit(v3.cross(v3.sub(c[1], c[0]), v3.sub(c[2], c[0])));
        if (!(v3.dot(n, f.normal) > 0.9)) continue;
        const d = fromTriangle(c, n, f.at);
        if (d < least) {
            least = d;
            from = i;
        }
    }
    return from;
}

/// The triangles of the face at `f`: those joined by vertices to the one
/// there; null: none is there.
fn faceOf(a: Allocator, m: geom.TriMesh, f: FacePoint) Allocator.Error!?[]const [3]u32 {
    const from = triangleAt(m, f) orelse return null;
    const parent = try a.alloc(u32, m.pos.len);
    for (parent, 0..) |*p, i| p.* = @intCast(i);
    const Set = struct {
        fn root(ps: []u32, i: u32) u32 {
            var x = i;
            while (ps[x] != x) {
                ps[x] = ps[ps[x]];
                x = ps[x];
            }
            return x;
        }
    };
    for (m.tris) |t| for (t[1..]) |v| {
        const x = Set.root(parent, t[0]);
        const y = Set.root(parent, v);
        parent[@max(x, y)] = @min(x, y);
    };
    const its = Set.root(parent, m.tris[from][0]);
    var out: std.ArrayList([3]u32) = .empty;
    for (m.tris) |t| if (Set.root(parent, t[0]) == its) try out.append(a, t);
    return out.items;
}

/// How far `p` is from triangle `c`, its normal `n`.
fn fromTriangle(c: [3][3]f64, n: [3]f64, p: [3]f64) f64 {
    var inside = true;
    var edge = std.math.inf(f64);
    for (0..3) |k| {
        const e = v3.sub(c[(k + 1) % 3], c[k]);
        const w = v3.sub(p, c[k]);
        if (v3.dot(v3.cross(e, w), n) < 0) inside = false;
        const t = std.math.clamp(v3.dot(w, e) / @max(v3.dot(e, e), 1e-300), 0, 1);
        edge = @min(edge, apart(p, .{ c[k][0] + t * e[0], c[k][1] + t * e[1], c[k][2] + t * e[2] }));
    }
    return if (inside) @abs(v3.dot(v3.sub(p, c[0]), n)) else edge;
}

/// Triangles `its` of `m`, all facing up, as a closed skin from `into` under
/// them to `over` above.
fn skinOf(a: Allocator, m: geom.TriMesh, its: []const [3]u32) Allocator.Error!geom.TriMesh {
    var at: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    var tops: std.ArrayList([3]f32) = .empty;
    var tris: std.ArrayList([3]u32) = .empty;
    for (its) |t| {
        var q: [3]u32 = undefined;
        for (t, &q) |v, *d| {
            const p = m.pos[v];
            const got = try at.getOrPut(a, .{ @bitCast(p[0]), @bitCast(p[1]), @bitCast(p[2]) });
            if (!got.found_existing) {
                got.value_ptr.* = @intCast(tops.items.len);
                try tops.append(a, p);
            }
            d.* = got.value_ptr.*;
        }
        try tris.append(a, q);
    }
    const n: u32 = @intCast(tops.items.len);
    const pos = try a.alloc([3]f32, 2 * n);
    for (tops.items, 0..) |p, i| {
        pos[i] = .{ p[0], p[1], p[2] + over };
        pos[n + i] = .{ p[0], p[1], @max(0, p[2] - into) };
    }
    var edges: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
    for (tris.items) |t| for (0..3) |k| try edges.put(a, .{ t[k], t[(k + 1) % 3] }, {});
    var out: std.ArrayList([3]u32) = .empty;
    for (tris.items) |t| {
        try out.append(a, t);
        try out.append(a, .{ n + t[0], n + t[2], n + t[1] });
        for (0..3) |k| {
            const e = [2]u32{ t[k], t[(k + 1) % 3] };
            if (edges.contains(.{ e[1], e[0] })) continue;
            try out.append(a, .{ e[0], n + e[0], n + e[1] });
            try out.append(a, .{ e[0], n + e[1], e[1] });
        }
    }
    return .{ .pos = pos, .tris = out.items };
}
