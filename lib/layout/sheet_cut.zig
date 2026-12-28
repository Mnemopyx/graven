//! The sheet a plan cuts parts from, before and after the cut (Mnemopyx,
//! 2026-12-28, "operations as a sequence, with cut pieces coming away"):
//! whole, with what earlier operations have done to it; then with the parts
//! gone from it, what falls out of their holes still lying in them. As steps
//! (`fab.Step`), for `fab.body`.

const std = @import("std");
const geom = @import("graven_geom");
const fab = @import("fab.zig");
const model = @import("model.zig");
const place = @import("place.zig");
const manufacture = model.manufacture;
const font = @import("graven_font");
const refId = model.refId;
const Allocator = std.mem.Allocator;

/// How a part is cut from a sheet: by which of its plan's operations, and
/// whether that frees pieces from a panel that is the sheet itself (a sheet
/// of tiles: its outline is made by no operation, and what is cut away of it
/// is what is wanted).
pub const Cut = struct { op: usize, frees: bool };

/// How plan `mp` cuts panel `panel`; null: it makes it some other way.
pub fn cutBy(m: *const model.Model, mp: manufacture.Plan, panel: model.ObjectId) ?Cut {
    const pn = m.panels.items[m.panelIndex(panel) orelse return null];
    var first: ?usize = null;
    var outline = false;
    for (mp.operations, 0..) |op, k| {
        const pr = m.profileById(refId(op.process)) orelse continue;
        for (op.targets) |t| if (refId(t.panel) == panel) {
            if (pr.kind() == .fdm) return null;
            if (!pr.kind().cuts()) continue;
            for (pn.part.fab.layers) |l| if (std.mem.eql(u8, l.name, t.layer)) {
                const adds = l.op == .add;
                if (adds and !outline) {
                    outline = true;
                    first = k;
                } else if (first == null) first = k;
            };
        };
    }
    const op = first orelse return null;
    if (outline) return .{ .op = op, .frees = false };
    return if (board(pn.part.fab, mp, panel) != null) .{ .op = op, .frees = true } else null;
}

/// The layer that is the sheet itself: a panel's outline no operation makes.
fn board(own: model.Fab, mp: manufacture.Plan, panel: model.ObjectId) ?usize {
    for (own.layers, 0..) |l, i| if (l.op == .add and l.source == .edge and !mp.makes(panel, l.name, null).made) return i;
    return null;
}

/// What `cut` makes of panel `pi`, as steps: outlines added, holes taken from
/// them.
pub fn cutSteps(a: Allocator, m: *const model.Model, mp: manufacture.Plan, cut: Cut, pi: usize, placed: *const place.Placed, faces: []const *font.Face) ![]const fab.Step {
    const mask = try a.alloc(bool, mp.operations.len);
    for (mask, 0..) |*x, k| x.* = k == cut.op;
    const made = try fab.madeBy(a, m, mp, mask, pi, placed, faces);
    if (!cut.frees) return made;
    const pn = m.panels.items[pi];
    const li = board(pn.part.fab, mp, pn.id) orelse return made;
    const its = for ((try fab.plan(a, m, pi, placed, faces)).steps) |st| {
        if (st.layer == li) break st;
    } else return made;
    var out: std.ArrayList(fab.Step) = .empty;
    for (made) |st| if (st.op == .subtract and st.z0 < its.z0 + 1e-6 and st.z1 > its.z1 - 1e-6) {
        var piece = st;
        piece.op = .{ .add = its.op.add };
        piece.z0 = its.z0;
        piece.z1 = its.z1;
        try out.append(a, piece);
    };
    return out.items;
}

/// As `fab.madeBy`, a sheet's freed pieces as what is left of it.
pub fn madeBy(a: Allocator, m: *const model.Model, mp: manufacture.Plan, ops: ?[]const bool, pi: usize, placed: *const place.Placed, faces: []const *font.Face) ![]const fab.Step {
    const cut = cutBy(m, mp, m.panels.items[pi].id) orelse return fab.madeBy(a, m, mp, ops, pi, placed, faces);
    if (!cut.frees or (ops != null and !ops.?[cut.op])) return fab.madeBy(a, m, mp, ops, pi, placed, faces);
    const rest = try a.alloc(bool, mp.operations.len);
    for (rest, 0..) |*x, k| x.* = k != cut.op and (ops == null or ops.?[k]);
    return std.mem.concat(a, fab.Step, &.{ try cutSteps(a, m, mp, cut, pi, placed, faces), try fab.madeBy(a, m, mp, rest, pi, placed, faces) });
}

/// A part cut from the sheet: where it is on it, what the cut makes of it
/// and what was done to it before. Steps as the plan makes them.
pub const Part = struct {
    at: geom.Point,
    /// The cutting operation's: its outlines (adds), its holes (subtracts).
    cut: []const fab.Step,
    before: []const fab.Step,
};

/// The sheet over `box`, `parts` cut from it or not yet; empty where nothing
/// of them has an outline.
pub fn sheet(a: Allocator, box: geom.Box, parts: []const Part, cut: bool) ![]const fab.Step {
    var z0 = std.math.inf(f64);
    var z1 = -std.math.inf(f64);
    var colour: ?model.FabColour = null;
    for (parts) |p| for (p.cut) |st| if (st.op == .add) {
        z0 = @min(z0, st.z0);
        z1 = @max(z1, st.z1);
        if (colour == null) colour = st.op.add;
    };
    const stock = colour orelse return &.{};
    var out: std.ArrayList(fab.Step) = .empty;
    const whole = try a.dupe(geom.Region, &.{try rect(a, box)});
    try out.append(a, .{ .layer = 0, .pieces = whole, .z0 = z0, .z1 = z1, .op = .{ .add = stock } });
    for (parts) |p| for (p.before) |st| try out.append(a, try moved(a, st, p.at));
    if (!cut) return out.items;
    for (parts) |p| for (p.cut) |st| if (st.op == .add) {
        var gone = try moved(a, st, p.at);
        gone.op = .subtract;
        // (All that lay on it too.)
        gone.z0 = -1e3;
        gone.z1 = 1e3;
        try out.append(a, gone);
    };
    for (parts) |p| for (p.cut) |st| if (st.op == .subtract and st.z0 < z0 + 1e-6 and st.z1 > z1 - 1e-6) {
        var slug = try moved(a, st, p.at);
        slug.op = .{ .add = stock };
        slug.z0 = z0;
        slug.z1 = z1;
        slug.cones = &.{};
        try out.append(a, slug);
    };
    return out.items;
}

fn moved(a: Allocator, st: fab.Step, at: geom.Point) !fab.Step {
    var out = st;
    const by: geom.Affine = .translate(at.x, at.y);
    const pieces = try a.alloc(geom.Region, st.pieces.len);
    for (pieces, st.pieces) |*q, p| q.* = try p.transformed(a, by);
    out.pieces = pieces;
    const cones = try a.dupe(fab.Cone, st.cones);
    for (cones) |*c| c.at = by.apply(c.at);
    out.cones = cones;
    return out;
}

fn rect(a: Allocator, b: geom.Box) !geom.Region {
    const c = [4]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } };
    const segs = try a.alloc(geom.Segment, 4);
    for (segs, 0..) |*s, i| s.* = .{ .line = .{ c[i], c[(i + 1) % 4] } };
    return .{ .wires = try a.dupe(geom.Wire, &.{.{ .segments = segs }}) };
}

test "a sheet, whole and with a washer cut from it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const outer = try a.dupe(geom.Region, &.{try rect(a, .{ .x0 = 0, .y0 = 0, .x1 = 10, .y1 = 10 })});
    const hole = try a.dupe(geom.Region, &.{try rect(a, .{ .x0 = 4, .y0 = 4, .x1 = 6, .y1 = 6 })});
    const cut = [_]fab.Step{
        .{ .layer = 0, .pieces = outer, .z0 = 0, .z1 = 3, .op = .{ .add = fab.stock_colour } },
        .{ .layer = 1, .pieces = hole, .z0 = 0, .z1 = 3, .op = .subtract },
    };
    const parts = [_]Part{ .{ .at = .{ .x = 5, .y = 5 }, .cut = &cut, .before = &.{} }, .{ .at = .{ .x = 20, .y = 5 }, .cut = &cut, .before = &.{} } };
    const box: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = 40, .y1 = 20 };
    for ([_]bool{ false, true }, [_]f64{ 800, 800 - 200 + 8 }) |is_cut, area| {
        const b = try fab.body(a, try sheet(a, box, &parts, is_cut), &.{});
        try std.testing.expectEqual(1, b.slabs.len);
        try std.testing.expectApproxEqAbs(area, @abs(b.slabs[0].regions[0].outline.signedArea()), 1e-6);
    }
}
