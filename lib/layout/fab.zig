//! A part's fabrication plan: its stack of layer operations (`model.Fab`)
//! resolved against the placed part into steps of plain geometry, each a
//! set of outlines swept between two heights and added or cut away. The
//! steps carry no OCCT: the bridge (bridge/occt/fab.zig) turns them into
//! solids, one per colour.

const std = @import("std");
const measure = @import("measure.zig");
const font = @import("graven_font");
const model = @import("model.zig");
const refId = model.refId;
const place = @import("place.zig");
const art = @import("art.zig");
const manufacture = model.manufacture;
const geom = @import("graven_geom");
const topo = @import("zparades");
const Allocator = std.mem.Allocator;

pub const Step = struct {
    /// The layer it comes from (its index in the stack).
    layer: usize,
    /// Its geometry, mm in the part's frame: outlines each filled even-odd,
    /// swept separately and joined (glyphs, holes, parts).
    pieces: []const geom.Region,
    z0: f64,
    z1: f64,
    op: union(enum) { add: model.FabColour, subtract },
    /// The slopes cut away with it (a subtract's): countersinks, and the
    /// points a drill leaves.
    cones: []const Cone = &.{},
    /// Only a hole's wider start (a counterbore), the hole itself being the
    /// step before: what cuts right through leaves it out.
    recess: bool = false,
};

/// `steps` copied whole into `a`: nothing in them is the document's, its
/// layout's or a font's any more.
pub fn ownSteps(a: Allocator, steps: []const Step) Allocator.Error![]const Step {
    const out = try a.dupe(Step, steps);
    for (out) |*st| {
        const pieces = try a.dupe(geom.Region, st.pieces);
        for (pieces) |*p| {
            const wires = try a.dupe(geom.Wire, p.wires);
            for (wires) |*w| {
                w.segments = try a.dupe(geom.Segment, w.segments);
                if (w.names) |n| w.names = try a.dupe(geom.Name, n);
            }
            p.wires = wires;
        }
        st.pieces = pieces;
        st.cones = try a.dupe(Cone, st.cones);
        switch (st.op) {
            .add => |*c| c.name = try a.dupe(u8, c.name),
            .subtract => {},
        }
    }
    return out;
}

/// A cut that narrows as it goes: from `r0` at height `z0` to `r1` (0: a
/// point) at `z1`, about `at`. A part is made of prisms but for these.
pub const Cone = struct {
    at: geom.Point,
    z0: f64,
    r0: f64,
    z1: f64,
    r1: f64,
    /// The height its hole ends at, or its own: made as a solid it goes on
    /// past `z1` inside the hole, no further than this.
    end: f64,

    fn radius(c: Cone, z: f64) f64 {
        return c.r0 + (c.r1 - c.r0) * (z - c.z0) / (c.z1 - c.z0);
    }
};

pub const Plan = struct {
    steps: []const Step,
    /// Depths and heights that are not whole multiples of the layer height:
    /// the layer indices (flagged, not refused).
    off_layers: []const usize,
};

/// The plan for panel `panel` as `placed` lays it out; `faces` are the
/// faces the labels were set in. Allocated from `a`.
pub fn plan(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face) !Plan {
    return planWith(a, m, panel, placed, faces, if (m.activePlan()) |p| p.* else null);
}

/// Panel `panel`'s steps as manufacturing plan `mp` makes them: only the
/// stackup layers its operations (those `ops` marks, by index; null: all)
/// make, each added one in the colour they give it, else the part's
/// material's first finish, else the layer's own. Every plan's output
/// (`produce.zig`) and its views are made from these.
pub fn madeBy(a: Allocator, m: *const model.Model, mp: manufacture.Plan, ops: ?[]const bool, panel: usize, placed: *const place.Placed, faces: []const *font.Face) ![]const Step {
    const pn = m.panels.items[panel].*;
    const part = mp.part(pn.id) orelse return &.{};
    const mat_colour: ?model.FabColour = if (m.materialIndex(refId(part.material))) |mi| (if (m.materials.items[mi].material.finishes.len > 0) m.materials.items[mi].material.finishes[0] else null) else null;
    const own = try planWith(a, m, panel, placed, faces, null);
    var out: std.ArrayList(Step) = .empty;
    for (own.steps) |st| {
        const made = mp.makes(pn.id, pn.part.fab.layers[st.layer].name, ops);
        if (!made.made) continue;
        var s2 = st;
        switch (st.op) {
            .add => |c| s2.op = .{ .add = made.colour orelse mat_colour orelse c },
            .subtract => {},
        }
        try out.append(a, s2);
    }
    return out.items;
}

/// As `plan`, colours from plan `colours` where it gives them (null: the
/// layers' own).
fn planWith(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face, colours: ?manufacture.Plan) !Plan {
    return planOf(a, m, panel, placed, faces, m.panels.items[panel].part.fab, colours);
}

/// The stock a panel's depth shows in before anything says what it is
/// made of, and the ink printed on it.
pub const stock_colour: model.FabColour = .{ .name = "Stock", .color = .{ .r = 0xe6, .g = 0xe1, .b = 0xd6 } };
pub const print_colour: model.FabColour = .{ .name = "Print", .color = .{ .r = 0x26, .g = 0x26, .b = 0x2a } };
/// How far printed ink stands off the stock in a depth view, mm: enough
/// to be seen edge on, too little to read as relief.
pub const print_skin = 0.06;

/// A panel's depth as the canvas shows it (the owner, 2026-12-03: the
/// canvas starts as a plane and gains depth as panels are given it, cut
/// and finished). The canvas is design, what is wanted (the owner,
/// 2026-12-03): no manufacturing plan, media or process enters it (a plan
/// puts real-world limits and checks on it). Its own stack of layers, in
/// their own colours, where it has one; else what any panel has from the
/// start: stock its thickness (`Fab.thickness`) deep, its holes cut
/// through, and its text, ink and fills printed on its top.
pub fn depth(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face) ![]const Step {
    const own = m.panels.items[panel].part.fab;
    if (own.layers.len > 0) return tileSteps(a, m, placed, faces, (try planOf(a, m, panel, placed, faces, own, null)).steps);
    const layers = padLayers(own);
    var fab = own;
    fab.layers = &layers;
    const steps = (try planOf(a, m, panel, placed, faces, fab, null)).steps;
    return tileSteps(a, m, placed, faces, steps);
}

/// The layers a panel gets when it is first padded: its outline its
/// thickness deep, its holes and cutouts through, and what is printed on it
/// on its top.
pub fn padLayers(own: model.Fab) [5]model.FabLayer {
    return .{
        .{ .name = "Pad", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = own.thickness, .op = .{ .add = stock_colour } },
        .{ .name = "Holes", .source = .cutouts, .op = .subtract },
        .{ .name = "Text", .source = .{ .text = "" }, .dir = .up, .depth = measure.mm(print_skin), .op = .{ .add = print_colour } },
        .{ .name = "Ink", .source = .{ .ink = "" }, .dir = .up, .depth = measure.mm(print_skin), .op = .{ .add = print_colour } },
        .{ .name = "Fills", .source = .{ .fills = "" }, .dir = .up, .depth = measure.mm(print_skin), .op = .{ .add = print_colour } },
    };
}

/// The topmost face of a part: the top of the layer adding highest, else of
/// its base. (What is printed on it is no face.)
pub fn topFace(own: model.Fab) model.FabFace {
    var best: model.FabFace = .{};
    var z = own.thicknessMm();
    for (own.layers, 0..) |l, li| {
        if (l.op == .subtract or measure.mmOf(l.depth orelse continue) <= print_skin) continue;
        const f: model.FabFace = .{ .layer = @intCast(li) };
        const t = faceZ(own, f);
        if (t > z + 1e-9) {
            z = t;
            best = f;
        }
    }
    return best;
}

/// `topFace` of a part as it is once something is added to it: one with no
/// layers of its own has those it is made with (`Model.addFabLayer`).
pub fn faceToAddOn(own: model.Fab) model.FabFace {
    var n = own;
    const pad = padLayers(own);
    if (n.layers.len == 0) n.layers = &pad;
    return topFace(n);
}

/// `steps` with the panel's raised tiles added: each tile carrying no 3D
/// reference whose prototype gives a height (`TilePrototype.depth`), its
/// outline extruded that far up from the top of `steps`, its text printed
/// on it. (Tiles carrying a 3D reference show that instead: the views
/// place it.)
pub fn tileSteps(a: Allocator, m: *const model.Model, placed: *const place.Placed, faces: []const *font.Face, steps: []const Step) ![]const Step {
    var top: f64 = 0;
    for (steps) |st| if (st.op == .add) {
        top = @max(top, st.z1);
    };
    var out: std.ArrayList(Step) = .empty;
    try out.appendSlice(a, steps);
    for (placed.tiles) |pt| {
        if (pt.spacer or pt.grid != null) continue;
        const ti = m.tileIndex(pt.id) orelse continue;
        const tile = m.tiles.items[ti].*;
        if (tile.removed) continue;
        const pk = m.protoIndex(tile.protoId()) orelse continue;
        const proto = m.prototypes.items[pk].*;
        const h = proto.depth orelse continue;
        if (!(measure.mmOf(h) > 0) or proto.solidFor(tile.w, tile.h) != null) continue;
        // Its drawing's outline; with no drawing, its body.
        const outline: geom.Region = if (largest(pt.shapes)) |sh| sh.outline else try pt.bodyOutline(a);
        try out.append(a, .{ .layer = 0, .pieces = try a.dupe(geom.Region, &.{outline}), .z0 = top, .z1 = top + measure.mmOf(h), .op = .{ .add = stock_colour } });
        var glyphs: std.ArrayList(geom.Region) = .empty;
        for (placed.labels) |l| {
            const lt = l.tile orelse continue;
            if (lt != pt.id) continue;
            for (try l.render.outlines(a, faces)) |g| {
                if (g.wires.len == 0) continue;
                try glyphs.append(a, try g.transformed(a, l.frame()));
            }
        }
        if (glyphs.items.len > 0) try out.append(a, .{ .layer = 0, .pieces = glyphs.items, .z0 = top + measure.mmOf(h), .z1 = top + measure.mmOf(h) + print_skin, .op = .{ .add = print_colour } });
    }
    return out.items;
}

/// As `planWith`, for stack `fab` (the panel's own, or one made for it).
fn planOf(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face, fab: model.Fab, colours: ?manufacture.Plan) !Plan {
    // The extent of everything but the through layers, for those to cut
    // clean through.
    var lo: f64 = 0;
    var hi: f64 = fab.thicknessMm();
    for (fab.layers) |l| if (l.depth != null) {
        const z = extent(fab, l, 0, fab.thicknessMm());
        lo = @min(lo, z[0]);
        hi = @max(hi, z[1]);
    };
    var steps: std.ArrayList(Step) = .empty;
    var off: std.ArrayList(usize) = .empty;
    for (fab.layers, 0..) |l, li| {
        const pieces: []const geom.Region = if (l.source == .holes) &.{} else try within(a, m, panel, placed, l.source, try source(a, m, panel, placed, faces, l.source));
        if (l.source != .holes and pieces.len == 0) continue;
        // Depths in whole layers, where its process lays layers.
        if (l.depth) |dl| if (m.processOf(panel)) |pr| if (pr.limits().layer) |lh| {
            const d = model.measure.mmOf(dl);
            const n = d / lh;
            if (@abs(n - @round(n)) > 1e-6) try off.append(a, li);
        };
        if (l.source == .holes) {
            try holeSteps(a, m, fab, li, lo - 1, hi + 1, placed.map, &steps);
            continue;
        }
        const z = extent(fab, l, lo - 1, hi + 1);
        // The plan's colour for it, where it gives one; else the layer's
        // own (a document without plans).
        const planned = if (colours) |p| p.makes(m.panels.items[panel].id, l.name, null).colour else null;
        switch (l.op) {
            .add => |own| {
                const c = planned orelse own;
                try steps.append(a, .{ .layer = li, .pieces = pieces, .z0 = z[0], .z1 = z[1], .op = .{ .add = c } });
            },
            .subtract => try steps.append(a, .{ .layer = li, .pieces = pieces, .z0 = z[0], .z1 = z[1], .op = .subtract }),
            .inlay => |own| {
                const c = planned orelse own;
                try steps.append(a, .{ .layer = li, .pieces = pieces, .z0 = z[0], .z1 = z[1], .op = .subtract });
                try steps.append(a, .{ .layer = li, .pieces = pieces, .z0 = z[0], .z1 = z[1], .op = .{ .add = c } });
            },
        }
    }
    return .{ .steps = steps.items, .off_layers = off.items };
}

/// The steps of `fab`'s layer `li`, holes: the holes, then their
/// counterbores. They start at the layer's plane, unlike a through layer of
/// anything else, and one going through ends at `lo` or `hi`.
fn holeSteps(a: Allocator, m: *const model.Model, fab: model.Fab, li: usize, lo: f64, hi: f64, map: ?geom.Affine, steps: *std.ArrayList(Step)) !void {
    const l = fab.layers[li];
    const h = l.source.holes;
    const places = try a.dupe(geom.Point, try m.holePlaces(a, refId(h.sketch)));
    if (places.len == 0 or h.problem(l.depth) != null) return;
    // On a panel that is turned, skewed or scaled each goes where its
    // centre goes, and stays the drill's size, round.
    if (map) |mx| for (places) |*p| {
        p.* = mx.apply(p.*);
    };
    const z = planeOf(fab, l, 0);
    // Along z: which way it goes.
    const way: f64 = if (l.dir == .up) 1 else -1;
    const end = if (l.depth) |d| z + way * measure.mmOf(d) else if (way > 0) @max(hi, z + 1) else @min(lo, z - 1);
    const r = measure.mmOf(h.diameter) / 2;
    const wide = measure.mmOf(h.cut_diameter) / 2;
    const deep = z + way * h.cutDepthMm();
    const bores = try a.alloc(geom.Region, places.len);
    const starts = try a.alloc(geom.Region, places.len);
    var cones: std.ArrayList(Cone) = .empty;
    for (places, bores, starts) |p, *b, *s| {
        b.* = try disc(a, p, r);
        s.* = try disc(a, p, wide);
        if (h.cut == .countersink) try cones.append(a, .{ .at = p, .z0 = z, .r0 = wide, .z1 = deep, .r1 = r, .end = end });
        const tip = end + way * r / @tan(std.math.degreesToRadians(h.point) / 2);
        if (l.depth != null and h.point > 0) try cones.append(a, .{ .at = p, .z0 = end, .r0 = r, .z1 = tip, .r1 = 0, .end = tip });
    }
    try steps.append(a, .{ .layer = li, .pieces = bores, .z0 = @min(z, end), .z1 = @max(z, end), .op = .subtract, .cones = cones.items });
    if (h.cut == .counterbore) try steps.append(a, .{ .layer = li, .pieces = starts, .z0 = @min(z, deep), .z1 = @max(z, deep), .op = .subtract, .recess = true });
}

fn disc(a: Allocator, c: geom.Point, r: f64) !geom.Region {
    const segs = try a.dupe(geom.Segment, &.{.{ .arc = geom.Arc.circle(c, r, 0, 2 * std.math.pi) }});
    return .{ .wires = try a.dupe(geom.Wire, &.{.{ .segments = segs }}) };
}

/// A height range the plan is the same throughout, and each colour's
/// footprint there: exact 2D regions, to be swept from `z0` to `z1`.
pub const Slab = struct {
    z0: f64,
    z1: f64,
    regions: []const Region,
};

pub const Region = struct {
    colour: model.FabColour,
    outline: geom.Region,
};

/// The plan as slabs. Steps are straight sweeps along z, so between any two
/// of their heights each point of the plane belongs to the colour of the
/// last step covering it there (none, when that is a subtract): 2D
/// booleans per slab, so no 3D booleans are needed, and the colours cannot
/// overlap. Cones become stairs `stair` mm high at most (what layers of
/// that height print), each as wide as the cone halfway up it; `body` keeps
/// them exact.
pub fn slabs(a: Allocator, steps_in: []const Step, stair: f64) ![]const Slab {
    var all: std.ArrayList(Step) = .empty;
    for (steps_in) |st| {
        try all.append(a, st);
        for (st.cones) |c| {
            const n: usize = @max(1, @as(usize, @ceil(@abs(c.z1 - c.z0) / stair - 1e-6)));
            for (0..n) |k| {
                const from = c.z0 + (c.z1 - c.z0) * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n));
                const to = c.z0 + (c.z1 - c.z0) * @as(f64, @floatFromInt(k + 1)) / @as(f64, @floatFromInt(n));
                const piece = try a.dupe(geom.Region, &.{try disc(a, c.at, c.radius((from + to) / 2))});
                try all.append(a, .{ .layer = st.layer, .pieces = piece, .z0 = @min(from, to), .z1 = @max(from, to), .op = .subtract });
            }
        }
    }
    return prisms(a, all.items);
}

/// A part to be made as solids: its prisms, and what is done to them after,
/// in this order.
pub const Body = struct {
    slabs: []const Slab,
    /// Cut away.
    cones: []const Cone = &.{},
    /// Edges rounded.
    rounds: []const Round = &.{},
};

/// `steps` as a body, `rounded` its edges to round. (A cone cuts whatever is
/// there in the end: nothing a later step adds fills it.)
pub fn body(a: Allocator, steps: []const Step, rounded: []const Round) !Body {
    var cones: std.ArrayList(Cone) = .empty;
    for (steps) |st| try cones.appendSlice(a, st.cones);
    return .{ .slabs = try prisms(a, steps), .cones = cones.items, .rounds = rounded };
}

fn prisms(a: Allocator, steps: []const Step) ![]const Slab {
    var zs: std.ArrayList(f64) = .empty;
    for (steps) |st| try zs.appendSlice(a, &.{ st.z0, st.z1 });
    std.mem.sort(f64, zs.items, {}, std.sort.asc(f64));
    var out: std.ArrayList(Slab) = .empty;
    // Each slab starts at the very height the one below ends at, so their
    // vertices are the same.
    var lo = if (zs.items.len > 0) zs.items[0] else 0;
    for (zs.items) |hi| {
        if (hi - lo < 1e-9) continue;
        defer lo = hi;
        // The steps covering this slab, in order, and their pieces.
        var inputs: std.ArrayList(geom.Region) = .empty;
        var owner: std.ArrayList(usize) = .empty;
        var kinds: std.ArrayList(?usize) = .empty;
        var colours: std.ArrayList(model.FabColour) = .empty;
        for (steps) |st| {
            if (!(st.z0 <= lo + 1e-9 and st.z1 >= hi - 1e-9)) continue;
            const kind: ?usize = switch (st.op) {
                .subtract => null,
                .add => |c| blk: {
                    for (colours.items, 0..) |have, ci| if (std.mem.eql(u8, have.name, c.name)) break :blk ci;
                    try colours.append(a, c);
                    break :blk colours.items.len - 1;
                },
            };
            try kinds.append(a, kind);
            for (st.pieces) |pc| {
                try inputs.append(a, pc);
                try owner.append(a, kinds.items.len - 1);
            }
        }
        if (colours.items.len == 0) continue;
        // Every colour's region from one pass over the inputs.
        const ctxs = try a.alloc(Owner, colours.items.len);
        const rules = try a.alloc(geom.boolean.Rule, colours.items.len);
        for (ctxs, rules, 0..) |*cx, *r, ci| {
            cx.* = .{ .owner = owner.items, .kinds = kinds.items, .colour = ci };
            r.* = .{ .ctx = cx, .inside = Owner.inside };
        }
        const outs = try geom.boolean.combineMany(a, inputs.items, rules);
        var regions: std.ArrayList(Region) = .empty;
        for (colours.items, outs) |col, o| {
            if (o.wires.len > 0) try regions.append(a, .{ .colour = col, .outline = o });
        }
        if (regions.items.len > 0) try out.append(a, .{ .z0 = lo, .z1 = hi, .regions = regions.items });
    }
    return out.items;
}

/// Whose a point is: the colour of the last covering step's add.
const Owner = struct {
    owner: []const usize,
    kinds: []const ?usize,
    colour: usize,

    fn inside(ctx: *const anyopaque, in: []const bool) bool {
        const o: *const Owner = @ptrCast(@alignCast(ctx));
        var last: ?usize = null;
        for (in, o.owner) |hit, step| if (hit) {
            if (last == null or step > last.?) last = step;
        };
        const step = last orelse return false;
        return if (o.kinds[step]) |k| k == o.colour else false;
    }
};

/// The heights layer `l` spans; a through layer spans `lo` to `hi`.
fn extent(fab: model.Fab, l: model.FabLayer, lo: f64, hi: f64) [2]f64 {
    return extentIn(fab, l, lo, hi, 0);
}

/// Edges to round once a part's solid is made (`Fab.edges`): every edge
/// lying in the plane at `z`.
pub const Round = struct { z: f64, chamfer: bool, size: f64 };

/// The colour of most volume in `slabs`: the part's body, whose edges
/// rounds round (printed skins and inlays are left square).
pub fn bodyColour(stack: []const Slab) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_v: f64 = 0;
    for (stack) |sl| for (sl.regions) |r| {
        var v: f64 = 0;
        for (stack) |sl2| for (sl2.regions) |r2| {
            if (std.mem.eql(u8, r2.colour.name, r.colour.name)) v += @abs(r2.outline.signedArea()) * (sl2.z1 - sl2.z0);
        };
        if (best == null or v > best_v) {
            best = r.colour.name;
            best_v = v;
        }
    };
    return best;
}

/// `stack` with only colour `name` in it.
pub fn ofColour(a: Allocator, stack: []const Slab, name: []const u8) Allocator.Error![]const Slab {
    var out: std.ArrayList(Slab) = .empty;
    for (stack) |sl| for (sl.regions) |*r| if (std.mem.eql(u8, r.colour.name, name)) {
        try out.append(a, .{ .z0 = sl.z0, .z1 = sl.z1, .regions = r[0..1] });
    };
    return out.items;
}

/// `fab`'s rounded edges, each at its face's height.
pub fn rounds(a: Allocator, fab: model.Fab) Allocator.Error![]const Round {
    const out = try a.alloc(Round, fab.edges.len);
    for (fab.edges, out) |e, *r| r.* = .{ .z = faceZ(fab, e.face), .chamfer = e.kind == .chamfer, .size = e.size };
    return out;
}

/// As `rounds`, those on what plan `mp`'s operations `ops` make of it
/// (`madeBy`): the edges of a face that is not made (cut from the sheet by
/// another machine, say) are not theirs to round.
pub fn madeRounds(a: Allocator, m: *const model.Model, mp: manufacture.Plan, ops: ?[]const bool, panel: usize) Allocator.Error![]const Round {
    const pn = m.panels.items[panel].*;
    var out: std.ArrayList(Round) = .empty;
    for (pn.part.fab.edges, try rounds(a, pn.part.fab)) |e, r| {
        const made = if (e.face.layer) |li|
            li < pn.part.fab.layers.len and mp.makes(pn.id, pn.part.fab.layers[li].name, ops).made
        else for (pn.part.fab.layers) |l| {
            // The base's: what fills the panel's outline and ends there.
            if (l.op != .add or l.source != .edge or !mp.makes(pn.id, l.name, ops).made) continue;
            const z = extentIn(pn.part.fab, l, 0, pn.part.fab.thicknessMm(), 0);
            if (@abs(z[if (e.face.top) 1 else 0] - r.z) < 1e-9) break true;
        } else false;
        if (made) try out.append(a, r);
    }
    return out.items;
}

/// How a part of a plan stands on the print bed (Mnemopyx, 2026-12-28: up in
/// the manufacturing view is away from the bed, whatever the canvas calls
/// up; a panel may be printed with its top on it): as designed, or turned
/// half a turn about the upright line across its middle, and its lowest
/// point at 0.
pub const Standing = struct {
    over: bool = false,
    /// Turned over: the sum of its outline's sides, about whose middle it
    /// is turned.
    across: f64 = 0,
    /// The design's height that lies on the bed.
    foot: f64 = 0,

    pub const as_designed: Standing = .{};

    /// How a mesh stands on side `side` of it, turned over about its own
    /// middle.
    pub fn ofMesh(pos: []const [3]f32, side: @import("manufacture.zig").BedSide) Standing {
        if (pos.len == 0) return .as_designed;
        const b = (geom.TriMesh{ .pos = pos }).bounds();
        return if (side == .top) .{ .over = true, .across = @as(f64, b.lo[0]) + b.hi[0], .foot = b.hi[2] } else .{ .foot = b.lo[2] };
    }

    /// A mesh's vertices as it stands.
    pub fn points(s: Standing, a: Allocator, pos: []const [3]f32) Allocator.Error![]const [3]f32 {
        if (s.isDesign()) return pos;
        const out = try a.alloc([3]f32, pos.len);
        for (out, pos) |*d, p| {
            const q = s.map().apply(.{ .x = p[0], .y = p[1] });
            d.* = .{ @floatCast(q.x), @floatCast(q.y), @floatCast(s.height(p[2])) };
        }
        return out;
    }

    pub fn height(s: Standing, z: f64) f64 {
        return if (s.over) s.foot - z else z - s.foot;
    }

    /// Where a point of the design is, seen from above.
    pub fn map(s: Standing) geom.Affine {
        return if (s.over) .{ .a = -1, .e = s.across } else .identity;
    }

    fn isDesign(s: Standing) bool {
        return !s.over and s.foot == 0;
    }

    pub fn steps(s: Standing, a: Allocator, from: []const Step) ![]const Step {
        if (s.isDesign()) return from;
        const out = try a.dupe(Step, from);
        const flat = s.map();
        for (out) |*st| {
            const z = [2]f64{ s.height(st.z0), s.height(st.z1) };
            st.z0 = @min(z[0], z[1]);
            st.z1 = @max(z[0], z[1]);
            const cones = try a.dupe(Cone, st.cones);
            for (cones) |*c| {
                c.at = flat.apply(c.at);
                c.z0 = s.height(c.z0);
                c.z1 = s.height(c.z1);
                c.end = s.height(c.end);
            }
            st.cones = cones;
            if (!s.over) continue;
            const pieces = try a.alloc(geom.Region, st.pieces.len);
            for (st.pieces, pieces) |p, *q| q.* = try p.transformed(a, flat);
            st.pieces = pieces;
        }
        return out;
    }

    pub fn rounds(s: Standing, a: Allocator, from: []const Round) Allocator.Error![]const Round {
        if (s.isDesign()) return from;
        const out = try a.dupe(Round, from);
        for (out) |*r| r.z = s.height(r.z);
        return out;
    }
};

/// How part `panel` of plan `mp` stands on the bed of what prints it, the
/// operations `ops` marks; what is not printed is as designed.
pub fn standing(a: Allocator, m: *const model.Model, mp: manufacture.Plan, ops: []const bool, panel: usize, placed: *const place.Placed, faces: []const *font.Face) !Standing {
    const pt = mp.part(m.panels.items[panel].id) orelse return .as_designed;
    var lo = std.math.inf(f64);
    var hi = -std.math.inf(f64);
    for (try madeBy(a, m, mp, ops, panel, placed, faces)) |st| if (st.op == .add) {
        lo = @min(lo, st.z0);
        hi = @max(hi, st.z1);
    };
    if (!(lo < hi)) return .as_designed;
    if (pt.bed == .bottom) return .{ .foot = lo };
    const b = (try edgeOf(a, m, panel, placed)).bounds();
    return .{ .over = true, .across = b.x0 + b.x1, .foot = hi };
}

/// Where face `f` lies: the height of the base's top or bottom, or of
/// the end of the layer it names (a through layer's ends are the base's).
pub fn faceZ(fab: model.Fab, f: model.FabFace) f64 {
    return faceZIn(fab, f, 0);
}

fn faceZIn(fab: model.Fab, f: model.FabFace, nest: u32) f64 {
    const base: f64 = if (f.top) fab.thicknessMm() else 0;
    const li = f.layer orelse return base;
    // A face of a layer that is not there, or a chain of faces too long
    // (a layer on its own face): the base's.
    if (li >= fab.layers.len or nest > 16) return base;
    const z = extentIn(fab, fab.layers[li], 0, fab.thicknessMm(), nest + 1);
    return if (f.top) z[1] else z[0];
}

fn extentIn(fab: model.Fab, l: model.FabLayer, lo: f64, hi: f64, nest: u32) [2]f64 {
    const d = model.measure.mmOf(l.depth orelse return .{ lo, hi });
    const plane = planeOf(fab, l, nest);
    return switch (l.dir) {
        .up => .{ plane, plane + d },
        .down => .{ plane - d, plane },
    };
}

/// The height layer `l` starts from.
fn planeOf(fab: model.Fab, l: model.FabLayer, nest: u32) f64 {
    return model.measure.mmOf(l.offset) + if (l.on) |f| faceZIn(fab, f, nest) else switch (l.surface) {
        .base_bottom => @as(f64, 0),
        .base_top => fab.thicknessMm(),
    };
}

/// The panel's outline: its edge as placed, else its rectangle.
pub fn edgeOf(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed) !geom.Region {
    if (placed.edge) |e| return e;
    const p = m.panels.items[panel].*;
    const shapes = try art.primitive(a, "edge", .{ .rect = .{ .w = p.wMm(), .h = p.hMm() } }, .{});
    return shapes[0].outline;
}

/// A layer's pieces kept within the panel's outline: whatever the panel
/// holds (text, captions, ink, fills, figures, parts) is clipped to its
/// edge, so nothing is made beyond the part (a caption hanging off a panel
/// would print in the air). One step for every kind of content; the edge
/// itself and the cutouts (holes cut from it) are left as they are.
fn within(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, src: model.FabSource, pieces: []const geom.Region) ![]const geom.Region {
    switch (src) {
        .edge, .cutouts, .sketch, .holes => return pieces,
        .text, .ink, .fills, .parts, .prototype => {},
    }
    if (pieces.len == 0) return pieces;
    return geom.boolean.clip(a, pieces, try edgeOf(a, m, panel, placed));
}

/// The outlines source `src` takes from the placed part.
fn source(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face, src: model.FabSource) ![]const geom.Region {
    var out: std.ArrayList(geom.Region) = .empty;
    switch (src) {
        .edge => try out.append(a, try edgeOf(a, m, panel, placed)),
        // Its profiles as faces (named edges, outers counter-clockwise),
        // one outline filled even-odd.
        .sketch => |r| if (m.sketchIndex(refId(r))) |ski| {
            const fs = m.sketches.items[ski].usedConst().faces(a) catch |e| switch (e) {
                error.OutOfMemory => return error.OutOfMemory,
                else => &.{},
            };
            if (fs.len > 0) {
                const o = try topo.regionOf(a, fs);
                try out.append(a, if (placed.map) |mx| try o.transformed(a, mx) else o);
            }
        },
        // Made by `holeSteps`.
        .holes => {},
        .cutouts => {
            for (placed.art) |pa| if (pa.cutout) for (pa.shapes) |sh| try out.append(a, sh.outline);
            for (placed.tiles) |t| if (t.grid == .hole) for (t.shapes) |sh| try out.append(a, sh.outline);
        },
        .parts => for (placed.tiles) |t| if (t.grid == .part) {
            if (largest(t.shapes)) |sh| try out.append(a, sh.outline);
        },
        .prototype => |r| for (placed.tiles) |t| if (t.grid == .part and m.tileConst(t.id).protoId() == refId(r)) {
            if (largest(t.shapes)) |sh| try out.append(a, sh.outline);
        },
        .text => |track| {
            for (placed.labels) |l| {
                if (l.annotation) continue;
                if (!takes(m, track, l)) continue;
                const glyphs = try l.render.outlines(a, faces);
                for (glyphs) |g| {
                    if (g.wires.len == 0) continue;
                    try out.append(a, try g.transformed(a, l.frame()));
                }
            }
            // Paragraph rules are the text's ink too (not a tile track's).
            if (track.len == 0) for (placed.rules) |r| for (r.shapes) |sh| try out.append(a, sh.outline);
        },
        .ink, .fills => |name| {
            const list = m.panels.items[panel].content.art.items;
            for (placed.art) |pa| {
                if (pa.cutout or pa.index >= list.len) continue;
                if (name.len > 0 and !std.mem.eql(u8, list[pa.index].name, name)) continue;
                // Every fill (no name) leaves out fills whose style gives
                // a finish of its own: a layer of their own takes them.
                if (name.len == 0 and src == .fills and m.fillFinish(list[pa.index].name).len > 0) continue;
                for (pa.shapes) |sh| {
                    const ink = try art.inkRegions(a, sh, model.figure_tolerance);
                    const take = if (src == .ink) [2]?geom.Region{ ink.stroke, ink.edge } else [2]?geom.Region{ ink.fill, null };
                    for (take) |o| if (o) |x| try out.append(a, x);
                }
            }
        },
    }
    return out.items;
}

/// Whether a text layer naming `track` (every label when empty) takes
/// label `l`: a tile's text in a track of that name.
pub fn takes(m: *const model.Model, track: []const u8, l: place.PlacedLabel) bool {
    if (track.len == 0) return true;
    const tile = l.tile orelse return false;
    const proto = m.proto(m.tileConst(tile).protoId());
    return l.slot < proto.tracks.items.len and std.mem.eql(u8, proto.tracks.items[l.slot].name, track);
}

/// The shape with the largest box: a part's outline.
fn largest(shapes: []const art.Shape) ?art.Shape {
    var best: ?art.Shape = null;
    var best_area: f64 = -1;
    for (shapes) |sh| {
        const b = sh.outline.bounds();
        if (b.width() * b.height() > best_area) {
            best_area = b.width() * b.height();
            best = sh;
        }
    }
    return best;
}

const testing = std.testing;
const testdata = @import("graven_testdata");

test "a part standing on its top: its solids turned over, not mirrored" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const at = struct {
        fn f(al: Allocator, x: f64) !geom.Region {
            const p = [_]geom.Point{ .{ .x = x, .y = 0 }, .{ .x = x + 2, .y = 0 }, .{ .x = x + 2, .y = 3 }, .{ .x = x, .y = 3 } };
            const segs = try al.alloc(geom.Segment, 4);
            for (segs, 0..) |*s, k| s.* = .{ .line = .{ p[k], p[(k + 1) % 4] } };
            return .{ .wires = try al.dupe(geom.Wire, &.{.{ .segments = segs }}) };
        }
    }.f;
    const from = [_]Step{
        .{ .layer = 0, .pieces = &.{try at(a, 1)}, .z0 = 0, .z1 = 4, .op = .{ .add = stock_colour } },
        .{ .layer = 1, .pieces = &.{try at(a, 6)}, .z0 = 3, .z1 = 5, .op = .subtract, .cones = &.{.{ .at = .{ .x = 7, .y = 1 }, .z0 = 4, .r0 = 1, .z1 = 3, .r1 = 0, .end = 3 }} },
    };
    const s: Standing = .{ .over = true, .across = 10, .foot = 4 };
    const got = try s.steps(a, &from);
    try std.testing.expectEqual(0, got[0].z0);
    try std.testing.expectEqual(4, got[0].z1);
    try std.testing.expectEqual(7, got[0].pieces[0].bounds().x0);
    try std.testing.expectEqual(-1, got[1].z0);
    try std.testing.expectEqual(1, got[1].z1);
    try std.testing.expectEqual(2, got[1].pieces[0].bounds().x0);
    try std.testing.expectEqual(3, got[1].cones[0].at.x);
    try std.testing.expectEqual(0, got[1].cones[0].z0);
    try std.testing.expectEqual(1, got[1].cones[0].z1);
    // Twice is as it was.
    const back = try (Standing{ .over = true, .across = 10, .foot = 4 }).steps(a, got);
    try std.testing.expectEqual(from[0].pieces[0].bounds(), back[0].pieces[0].bounds());
    // And one that starts below 0 stands at it.
    try std.testing.expectEqual(2, (try (Standing{ .foot = -2 }).steps(a, &from))[0].z0);
}

test "a plate's stack: base, holes through, an inlaid legend; heights from its surfaces" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const style = try m.addStyle("Legend", .{ .cap_height = 2 });
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = model.measure.mm(40), .h = model.measure.mm(20) }, .{ .x = 0, .y = 0 });
    const key = try m.addPrototype("Key", .{});
    const legend = try m.addPrototype("Legend", .{ .tracks = &.{.{ .name = "f", .style = m.refFor(model.TextStyle, style), .alignment = .centre }} });
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 8 }, .{ .cols = 2, .rows = 1, .pitch_x = model.measure.mm(20), .pitch_y = model.measure.mm(10) });
    _ = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Holes", .prototype = m.protoRef(key), .role = .hole, .w = measure.mm(6), .h = measure.mm(5) });
    _ = try m.fillGrid(.{ .panel = plate }, g, 0);
    _ = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Legends", .prototype = m.protoRef(legend), .role = .legend, .w = measure.mm(10), .h = measure.mm(4), .offset = .{ .x = 0, .y = 6 } });
    const t = try m.placeInstance(.{ .panel = plate }, g, 1, 0, 0, 1, 1);
    try m.setTrackText(t, "f", "HOD");
    const gold: model.FabColour = .{ .name = "gold", .color = .hex("#d4a017") };
    // Made by FDM at 0.2 mm layers: a depth not a whole number of them is
    // flagged.
    const fdm = try m.addProcess(model.process.builtin("Generic FDM, 0.4 mm nozzle").?);
    try m.setPanelFab(plate, .{ .thickness = model.lengthMm(2), .process = m.refFor(model.Process, fdm), .layers = &.{
        .{ .name = "Base", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = model.measure.mm(2), .op = .{ .add = .{ .name = "black", .color = .hex("#202020") } } },
        .{ .name = "Holes", .source = .cutouts, .op = .subtract },
        .{ .name = "Legends", .source = .{ .text = "f" }, .depth = model.measure.mm(0.5), .op = .{ .inlay = gold } },
    } });

    var labels: place.Labels = .init(gpa, &faces);
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const p = try plan(arena.allocator(), &m, plate, &placed, &faces);
    // Base, holes, and the inlay's cut and fill.
    try testing.expectEqual(@as(usize, 4), p.steps.len);
    const base = p.steps[0];
    try testing.expectEqual(@as(usize, 1), base.pieces.len);
    try testing.expectEqual(@as(f64, 0), base.z0);
    try testing.expectEqual(@as(f64, 2), base.z1);
    // Through: past the base both ways.
    const holes = p.steps[1];
    try testing.expectEqual(@as(usize, 2), holes.pieces.len);
    try testing.expect(holes.op == .subtract and holes.z0 < 0 and holes.z1 > 2);
    // The inlay: cut then filled, 0.5 down from the top; a piece a glyph.
    try testing.expect(p.steps[2].op == .subtract and p.steps[3].op == .add);
    try testing.expectEqual(@as(usize, 3), p.steps[3].pieces.len);
    try testing.expectApproxEqAbs(@as(f64, 1.5), p.steps[3].z0, 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 2), p.steps[3].z1, 1e-12);
    try testing.expectEqualStrings("gold", p.steps[3].op.add.name);
    // 0.5 is not a whole number of 0.2 mm layers: flagged.
    try testing.expectEqualSlices(usize, &.{2}, p.off_layers);
    // Glyphs lie over the legend's box, above the first hole.
    const gb = p.steps[3].pieces[0].bounds();
    try testing.expect(gb.y0 > 8 + 2.5);

    // As slabs: 0 to 1.5, the plate less its holes; 1.5 to 2, the plate
    // less its holes and the glyphs, and the glyphs in gold. Every slab's
    // colours fill the plate less its holes between them.
    const sl = try slabs(arena.allocator(), p.steps, 0.1);
    try testing.expectEqual(@as(usize, 2), sl.len);
    try testing.expectApproxEqAbs(@as(f64, 1.5), sl[0].z1, 1e-12);
    try testing.expectEqual(@as(usize, 1), sl[0].regions.len);
    try testing.expectEqual(@as(usize, 2), sl[1].regions.len);
    const solid = sl[0].regions[0].outline.signedArea();
    var hole_area: f64 = 0;
    for (holes.pieces) |h| hole_area += @abs(h.signedArea());
    try testing.expectApproxEqAbs(800 - hole_area, solid, 1e-6);
    const black = sl[1].regions[0].outline.signedArea();
    const gold_area = sl[1].regions[1].outline.signedArea();
    try testing.expectEqualStrings("gold", sl[1].regions[1].colour.name);
    try testing.expect(gold_area > 1);
    try testing.expectApproxEqAbs(solid, black + gold_area, 1e-6);
}

test "a plan's part keeps the rounded edges of what is made; a layer that makes nothing has no depth to print" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = measure.mm(40), .h = measure.mm(20) }, .{ .x = 0, .y = 0 });
    const grey: model.FabOp = .{ .add = .{ .name = "grey", .color = .hex("#808080") } };
    var layers = [_]model.FabLayer{
        .{ .name = "Pad", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = measure.mm(10), .op = grey },
        .{ .name = "Boss", .source = .edge, .surface = .base_top, .dir = .up, .depth = measure.mm(2), .op = grey },
        // Nothing inked, and no whole number of printed layers.
        .{ .name = "Ink", .source = .{ .ink = "ink" }, .surface = .base_top, .dir = .up, .depth = measure.mm(0.06), .op = grey },
    };
    try m.setPanelFab(plate, .{ .thickness = model.lengthMm(10), .layers = &layers, .edges = &.{
        .{ .name = "Base", .face = .{}, .size = 1 },
        .{ .name = "Top", .face = .{ .layer = 1 }, .kind = .chamfer, .size = 0.5 },
    } });
    const fdm = try m.addProcess(model.process.builtin("Generic FDM, 0.4 mm nozzle").?);
    try m.setPanelProcess(plate, fdm);
    const id = m.panels.items[plate].id;
    const target = struct {
        fn of(mm: *model.Model, pn: model.ObjectId, l: []const u8) manufacture.Target {
            return .{ .panel = mm.refFor(model.Face, pn), .layer = l };
        }
    }.of;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const mp: manufacture.Plan = .{ .name = "Make", .operations = &.{
        .{ .name = "Print", .process = m.refFor(model.Process, fdm), .targets = &.{target(&m, id, "Pad")} },
        .{ .name = "Print more", .process = m.refFor(model.Process, fdm), .targets = &.{target(&m, id, "Boss")} },
    } };
    try testing.expectEqual(2, (try madeRounds(a, &m, mp, null, plate)).len);
    const base = try madeRounds(a, &m, mp, &.{ true, false }, plate);
    try testing.expectEqual(1, base.len);
    try testing.expect(!base[0].chamfer);
    const boss = try madeRounds(a, &m, mp, &.{ false, true }, plate);
    try testing.expectEqual(1, boss.len);
    try testing.expect(boss[0].chamfer);

    var labels: place.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    const p = try plan(a, &m, plate, &placed, &.{});
    try testing.expectEqual(2, p.steps.len);
    try testing.expectEqual(0, p.off_layers.len);
    const report = try @import("check.zig").run(a, &m, plate, &placed, &.{}, null);
    for (report.findings) |f| try testing.expect(f.kind != .depth);
}

test "holes at a sketch's points: bored, sunk, drilled; stairs for a printer" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = measure.mm(40), .h = measure.mm(20) }, .{ .x = 0, .y = 0 });
    const sk = try m.addSketchSpace("Places");
    _ = try m.editSketch(sk, .{ .point = .{ .at = .{ .x = 10, .y = 10 } } });
    _ = try m.editSketch(sk, .{ .circle = .{ .c = .{ .x = 30, .y = 10 }, .r = 1 } });
    _ = try m.editSketch(sk, .{ .point = .{ .at = .{ .x = 20, .y = 10 }, .construction = true } });
    const grey: model.FabOp = .{ .add = .{ .name = "grey", .color = .hex("#808080") } };
    var holes: model.FabHoles = .{ .sketch = m.refFor(model.SketchItem, m.sketches.items[sk].id), .diameter = measure.mm(4), .point = 90, .cut = .countersink, .cut_diameter = measure.mm(8) };
    var layers = [_]model.FabLayer{
        .{ .name = "Pad", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = measure.mm(10), .op = grey },
        .{ .name = "Holes", .source = .{ .holes = holes }, .op = .subtract, .depth = measure.mm(6) },
    };
    try m.setPanelFab(plate, .{ .thickness = model.lengthMm(10), .layers = &layers });
    var labels: place.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const volume = struct {
        fn of(al: Allocator, b: Body) !f64 {
            var bl: topo.Block = .init(al, .{});
            const parts = try program(&bl, al, b);
            try testing.expectEqual(1, parts.len);
            return parts[0].expected;
        }
    }.of;
    const pi = std.math.pi;
    // Two: 6 deep, 8 to 4 across over 2 mm, a 2 mm point.
    var p = try plan(a, &m, plate, &placed, &.{});
    try testing.expectEqual(2, p.steps[1].pieces.len);
    try testing.expectEqual(4, p.steps[1].cones.len);
    const sunk = 24.0 * pi + (2.0 / 3.0 * (16.0 + 8.0 + 4.0) - 8.0) * pi + 8.0 / 3.0 * pi;
    try testing.expectApproxEqAbs(8000 - 2 * sunk, try volume(a, try body(a, p.steps, &.{})), 1e-6);
    // In 0.1 mm layers the cones are stairs, near enough the same.
    try testing.expectApproxEqAbs(8000 - 2 * sunk, try volume(a, .{ .slabs = try slabs(a, p.steps, 0.1) }), 0.1);
    // Counterbored and through: no point.
    holes.cut = .counterbore;
    layers[1].source.holes = holes;
    layers[1].depth = null;
    try m.setPanelFab(plate, .{ .thickness = model.lengthMm(10), .layers = &layers });
    p = try plan(a, &m, plate, &placed, &.{});
    try testing.expectApproxEqAbs(8000 - 2 * pi * (40.0 + 12.0 * 3.0), try volume(a, try body(a, p.steps, &.{})), 1e-6);
    // Sizes no hole can have are refused.
    holes.cut_diameter = measure.mm(3);
    layers[1].source.holes = holes;
    try testing.expectError(error.BadSize, m.setPanelFab(plate, .{ .thickness = model.lengthMm(10), .layers = &layers }));
    // A size from an expression, through which the depth is set too.
    const id = m.sketches.items[sk].id;
    _ = try m.bindTo(.{ .hole = .{ .sketch = id, .size = .diameter } }, "=2.5 * 2");
    try testing.expectEqual(5, measure.mmOf(m.panels.items[plate].part.fab.layers[1].source.holes.diameter));
}

test "line art's ink and fills are sources: edges stroked exactly, fills as filled" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = model.measure.mm(40), .h = model.measure.mm(20) }, .{ .x = 0, .y = 0 });
    var shape_arena: std.heap.ArenaAllocator = .init(gpa);
    defer shape_arena.deinit();
    const square = try art.primitive(shape_arena.allocator(), "square", .{ .rect = .{ .w = 10, .h = 10 } }, .{});
    const patch = try art.primitive(shape_arena.allocator(), "patch", .{ .rect = .{ .w = 10, .h = 5 } }, .{});
    // A square drawn with a 0.5 mm pen, a patch filled red.
    const shapes = [_]art.Shape{
        .{ .name = "square", .outline = square[0].outline, .paint = .{ .edge = .hex("#000000"), .edge_width = 0.5 } },
        .{ .name = "patch", .outline = patch[0].outline, .paint = .{ .fill = .{ .solid = .hex("#ff0000") } } },
    };
    _ = try m.addArt(plate, .{ .name = "Drawing", .at = .{ .x = 5, .y = 5 }, .shapes = &shapes, .wrap = .none });
    const red: model.FabColour = .{ .name = "red", .color = .hex("#ff0000") };
    try m.setPanelFab(plate, .{ .thickness = model.lengthMm(2), .layers = &.{
        .{ .name = "Base", .source = .edge, .op = .{ .add = .{ .name = "white", .color = .hex("#ffffff") } } },
        .{ .name = "Ink", .source = .{ .ink = "" }, .depth = model.measure.mm(0.4), .op = .{ .inlay = .{ .name = "black", .color = .hex("#000000") } } },
        .{ .name = "Fills", .source = .{ .fills = "Drawing" }, .depth = model.measure.mm(0.4), .op = .{ .inlay = red } },
        .{ .name = "None", .source = .{ .fills = "Other" }, .depth = model.measure.mm(0.4), .op = .{ .inlay = red } },
    } });
    var labels: place.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const p = try plan(arena.allocator(), &m, plate, &placed, &.{});
    // Base; the ink's cut and fill; the fills' cut and fill; none named Other.
    try testing.expectEqual(@as(usize, 5), p.steps.len);
    // The square's pen: 10.5² less 9.5² (mitred corners).
    const ink = p.steps[2];
    try testing.expectEqualStrings("black", ink.op.add.name);
    try testing.expectEqual(@as(usize, 1), ink.pieces.len);
    var ink_area: f64 = 0;
    for (ink.pieces[0].wires) |c| ink_area += (geom.Region{ .wires = &.{c} }).signedArea();
    try testing.expectApproxEqAbs(@as(f64, 20), @abs(ink_area), 1e-6);
    const ib = ink.pieces[0].bounds();
    try testing.expectApproxEqAbs(@as(f64, 4.75), ib.x0, 1e-9);
    // The patch: its own region, red.
    const fl = p.steps[4];
    try testing.expectEqualStrings("red", fl.op.add.name);
    try testing.expectApproxEqAbs(@as(f64, 50), @abs(fl.pieces[0].signedArea()), 1e-9);
}

test "a drawing's ink is stroked, so it is ink and not fill" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const figure = @import("figure.zig");
    const segs = [_]geom.Segment{.{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } } }};
    const f: figure.Figure = .{ .paths = &.{.{ .subpaths = &.{.{ .segments = &segs }}, .stroke = .{ .color = .hex("#000000"), .width = measure.mm(1) } }} };
    const shapes = try figure.ink(a, f, 1e-3);
    const ink = try art.inkRegions(a, shapes[0], 1e-3);
    try testing.expect(ink.fill == null and ink.edge == null);
    try testing.expectApproxEqAbs(@as(f64, 10), @abs(ink.stroke.?.signedArea()), 1e-9);
}

/// One colour's solid in a part's block (`program`).
pub const BlockPart = struct {
    colour: model.FabColour,
    solid: topo.block.Ref(.solid),
    /// Its volume as the 2D areas and heights give it, mm³.
    expected: f64,
};

/// The part's slabs as a program of the topology library's operations,
/// recorded into `b` (the owner, 2026-12-10: everything on the library):
/// each slab's colour regions as faces swept straight up, one optional
/// extrusion per face (a face the kernel will not sweep is skipped and
/// told in `b.skips()`, as before), each colour's pieces held as one
/// compound, and the body colour's edges at each of `rounds`' heights
/// rounded or bevelled (optional too: one that fails leaves the edges
/// square). Run it with `b.end()` on a 3D engine.
///
/// Between the two, each colour a cone reaches has it cut away (optional
/// again): a countersink on towards its point, inside the hole, so that it
/// crosses the hole's wall instead of ending on it.
pub fn program(b: *topo.Block, a: Allocator, made: Body) Allocator.Error![]const BlockPart {
    const stack = made.slabs;
    const round = made.rounds;
    const Acc = struct { colour: model.FabColour, pieces: std.ArrayList(topo.block.Ref(.solid)) = .empty, expected: f64 = 0 };
    var accs: std.ArrayList(Acc) = .empty;
    for (stack) |slab| for (slab.regions) |reg| {
        const acc = for (accs.items) |*acc| {
            if (std.mem.eql(u8, acc.colour.name, reg.colour.name)) break acc;
        } else blk: {
            try accs.append(a, .{ .colour = reg.colour });
            break :blk &accs.items[accs.items.len - 1];
        };
        acc.expected += reg.outline.signedArea() * (slab.z1 - slab.z0);
        // Segments of no length left out; then outers with their holes.
        var wires: std.ArrayList(topo.Wire) = .empty;
        for (reg.outline.wires) |w| {
            var segs: std.ArrayList(geom.Segment) = .empty;
            for (w.segments) |sg| if (!degenerate(sg)) try segs.append(a, sg);
            if (segs.items.len > 0) try wires.append(a, .{ .segments = segs.items });
        }
        const faces = topo.facesOf(a, wires.items) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        for (faces) |f| {
            const holes = try a.alloc(topo.block.Ref(.wire), f.holes.len);
            for (f.holes, holes) |h, *d| d.* = b.wire(h);
            const face = b.face(b.wire(f.outer), holes);
            try acc.pieces.append(a, b.optional().extrude(face, .of(slab.z0), .of(slab.z1)));
        }
    };
    const main = bodyColour(stack) orelse "";
    const out = try a.alloc(BlockPart, accs.items.len);
    for (accs.items, out) |acc, *o| {
        var s = b.compound(acc.pieces.items);
        var expected = acc.expected;
        for (made.cones) |c| {
            const lost = try coneIn(a, stack, acc.colour.name, c);
            if (!(lost > 1e-9)) continue;
            expected -= lost;
            const ray: topo.block.Ray = .{ .o = .{ c.at.x, c.at.y, c.z0 }, .d = .{ 0, 0, if (c.z1 > c.z0) 1 else -1 } };
            s = b.optional().hole(s, &.{ray}, .{ .diameter = .of(0), .depth = .of(@abs(c.end - c.z0)), .cut = .countersink, .cut_diameter = .of(2 * c.r0), .cut_angle = .of(2 * std.math.atan((c.r0 - c.r1) / @abs(c.z1 - c.z0))) });
        }
        if (std.mem.eql(u8, acc.colour.name, main)) for (round) |r| {
            s = b.optional().roundAt(s, .of(r.z), .of(r.size), r.chamfer);
        };
        o.* = .{ .colour = acc.colour, .solid = s, .expected = expected };
    }
    return out;
}

/// How much of colour `name` cone `c` cuts away, mm³. Within a slab what it
/// covers is a disc less what is already missing there, a quadratic in the
/// height while the disc crosses no edge: Gauss's three points are exact.
fn coneIn(a: Allocator, stack: []const Slab, name: []const u8, c: Cone) Allocator.Error!f64 {
    var v: f64 = 0;
    for (stack) |sl| {
        const lo = @max(sl.z0, @min(c.z0, c.z1));
        const hi = @min(sl.z1, @max(c.z0, c.z1));
        if (!(hi - lo > 1e-9)) continue;
        for (sl.regions) |r| {
            if (!std.mem.eql(u8, r.colour.name, name)) continue;
            const off = @sqrt(3.0 / 5.0);
            for ([_]f64{ -off, 0, off }, [_]f64{ 5.0 / 9.0, 8.0 / 9.0, 5.0 / 9.0 }) |x, w| {
                const at = (lo + hi) / 2 + x * (hi - lo) / 2;
                const d = disc(a, c.at, c.radius(at)) catch return error.OutOfMemory;
                const area = geom.boolean.overlapArea(a, r.outline, d) catch |e| switch (e) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => 0,
                };
                v += w * area * (hi - lo) / 2;
            }
        }
    }
    return v;
}

fn degenerate(sg: geom.Segment) bool {
    if (sg == .arc) return @abs(sg.arc.sweep) * sg.arc.radius() <= 1e-9;
    const pts = sg.points();
    for (pts[1..]) |p| if (@abs(p.x - pts[0].x) > 1e-9 or @abs(p.y - pts[0].y) > 1e-9) return false;
    return true;
}

test "fab: a part's slabs recorded as a block program" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sq = try topo.roundRect(a, 0, 0, 10, 10, 0, 1);
    const ring = [_]geom.Wire{ sq, try (try topo.roundRect(a, 0, 0, 4, 4, 0, 2)).reversed(a) };
    const white: model.FabColour = .{ .name = "white", .color = .{ .r = 255, .g = 255, .b = 255 } };
    const black: model.FabColour = .{ .name = "black", .color = .{ .r = 0, .g = 0, .b = 0 } };
    const stack = [_]Slab{
        .{ .z0 = 0, .z1 = 2, .regions = &.{.{ .colour = white, .outline = .{ .wires = &ring } }} },
        .{ .z0 = 2, .z1 = 3, .regions = &.{ .{ .colour = white, .outline = .{ .wires = &ring } }, .{ .colour = black, .outline = .{ .wires = &.{try topo.roundRect(a, 0, 0, 4, 4, 0, 3)} } } } },
    };
    var b: topo.Block = .init(std.testing.allocator, .{});
    defer b.deinit();
    const parts = try program(&b, a, .{ .slabs = &stack, .rounds = &.{.{ .z = 3, .chamfer = false, .size = 0.5 }} });
    try std.testing.expectEqual(2, parts.len);
    try std.testing.expectApproxEqAbs(84 * 3, parts[0].expected, 1e-9);
    try std.testing.expectApproxEqAbs(16, parts[1].expected, 1e-9);
    // Per face: the outer's wire, its hole's, the face, the extrusion;
    // then a compound per colour, the body's rounding.
    var kinds: [16]topo.block.OpKind = undefined;
    for (b.program(), 0..) |op, i| kinds[i] = op.kind();
    try std.testing.expectEqual(4 + 4 + 3 + 1 + 1 + 1, b.program().len);
    try std.testing.expectEqual(topo.block.OpKind.round_at, kinds[b.program().len - 2]);
    try std.testing.expect(b.program()[3].optional);
    // No 3D engine here: the first extrusion is skipped, the compound fails.
    try std.testing.expectError(error.Failed, b.end());
}
