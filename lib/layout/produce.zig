//! What a manufacturing plan writes. Each plan writes its own output, part
//! by part, from the same steps its views and checks are made from
//! (`fab.madeBy`), so the files are the plan as shown:
//!
//! - a part's print: what the plan's FDM operations make of it, one 3MF
//!   (one object a colour, in the colours the plan gives, curves within
//!   the plan's tolerance), and the same as slabs for STEP through OCCT;
//! - each operation that cuts or engraves a part: one SVG, the part's
//!   frame to scale (mm), every file of a part on the same page so they
//!   register: a cutter's paths as hairlines, an engraving's areas filled.
//!
//! A panel's content is already clipped to its outline in `fab`'s steps.

const std = @import("std");
const measure = @import("measure.zig");
const font = @import("graven_font");
const geom = @import("graven_geom");
const model = @import("model.zig");
const refId = model.refId;
const place = @import("place.zig");
const fab = @import("fab.zig");
const threemf = @import("graven_format_threemf");
const output = @import("graven_format_svg").write;
const gerber = @import("graven_format_gerber");
const manufacture = model.manufacture;
const print_finish = @import("print_finish.zig");
const Allocator = std.mem.Allocator;

pub const File = struct {
    /// Its name in the plan's folder.
    name: []const u8,
    data: []const u8,
    /// The operation it is for (an SVG); null for the part's print.
    op: ?usize = null,
    /// A print whose edges are left square: they could not be rounded.
    square: bool = false,
};

/// Rounds edges for 3MF. Its geometry is OCCT's (`bridge/occt/fab.zig`
/// makes one), which this library does without.
pub const Rounder = struct {
    ctx: *anyopaque,
    /// `body`, one colour's, with its edges rounded, as a closed mesh
    /// within `tolerance`, in `a`; null when that cannot be made.
    mesh: *const fn (ctx: *anyopaque, a: Allocator, body: fab.Body, tolerance: f64) anyerror!?threemf.Mesh,
};

/// A part's meshes for 3MF, one a colour in each of its pieces.
pub const Meshes = struct {
    parts: []const threemf.Part,
    /// Some of its edges to round are left square.
    square: bool = false,
};

/// `steps` as meshes standing on the bed. They are its flat layers' own,
/// joined exactly (`threemf.parts`), but for the colour whose edges are
/// rounded, which `rounder` makes; one it cannot make keeps its layers.
pub fn meshes(a: Allocator, steps: []const fab.Step, rounds: []const fab.Round, stair_: f64, tolerance: f64, bed: threemf.Bed, rounder: ?Rounder) !Meshes {
    const slabs = try fab.slabs(a, steps, stair_);
    const flat = try threemf.parts(a, slabs, tolerance, .colours);
    const main = fab.bodyColour(slabs) orelse return .{ .parts = try threemf.orient(a, flat, bed) };
    if (rounds.len == 0) return .{ .parts = try threemf.orient(a, flat, bed) };
    const r = rounder orelse return .{ .parts = try threemf.orient(a, flat, bed), .square = true };

    // The solids take their cones whole, not as stairs, piece by piece as
    // the flat ones are.
    const body = try fab.body(a, steps, rounds);
    const stairs = try threemf.pieces(a, slabs);
    const whole = try threemf.pieces(a, body.slabs);
    var out: std.ArrayList(threemf.Part) = .empty;
    var square = false;
    var k: u32 = 0;
    for (stairs, 0..) |sl, i| {
        const ps = try threemf.parts(a, sl, tolerance, .colours);
        if (ps.len == 0) continue;
        defer k += 1;
        for (ps) |p| {
            var q = p;
            q.piece = k;
            if (std.mem.eql(u8, p.colour, main)) {
                const same = whole.len == stairs.len;
                const one: fab.Body = .{
                    .slabs = try fab.ofColour(a, if (same) whole[i] else sl, main),
                    .cones = if (same) body.cones else &.{},
                    .rounds = rounds,
                };
                if (try r.mesh(r.ctx, a, one, tolerance)) |mesh| q.mesh = mesh else square = true;
            }
            try out.append(a, q);
        }
    }
    return .{ .parts = try threemf.orient(a, out.items, bed), .square = square };
}

/// Panel `panel` as 3MF: its fabrication layers as the active plan colours
/// them, else as they are, whatever makes them.
pub fn panel3mf(a: Allocator, m: *const model.Model, panel: usize, placed: *const place.Placed, faces: []const *font.Face, bed: threemf.Bed, rounder: ?Rounder) !File {
    const pn = m.panels.items[panel].*;
    const plan = try fab.plan(a, m, panel, placed, faces);
    const ms = try meshes(a, plan.steps, try fab.rounds(a, pn.part.fab), stair(m.processOf(panel)), m.exportTolerance(), bed, rounder);
    const name = m.nameOf(pn);
    return .{ .name = name, .data = try threemf.packageMeta(a, name, ms.parts, try threemfMeta(a, m)), .square = ms.square };
}

/// What a plan's FDM operations make of one part, before it is made: its
/// outlines, their heights and colours, and what its files say of it. Its
/// 3MF and STEP need nothing else.
pub const Print = struct {
    panel: model.ObjectId = .none,
    /// The part's full name.
    name: []const u8,
    /// Its files' name without an extension (".3mf", ".step").
    stem: []const u8,
    /// As `fab.madeBy` gives them; null: they could not be worked out.
    steps: ?[]const fab.Step,
    /// Its edges filleted or chamfered.
    rounds: []const fab.Round = &.{},
    stair: f64,
    tolerance: f64,
    meta: threemf.Meta,
    /// Its surfaces' finish, as it stands on the bed.
    finish: print_finish.Made = .{},
    /// The slicer its file is for: a finish is said in its words.
    reads: threemf.Reads = .parts,

    pub fn threeMf(p: Print, a: Allocator, rounder: ?Rounder) !File {
        const ms = try meshes(a, p.steps orelse return error.NoSteps, p.rounds, p.stair, p.tolerance, .bottom, rounder);
        return .{
            .name = try std.fmt.allocPrint(a, "{s}.3mf", .{p.stem}),
            .data = try finishedFile(a, p.name, ms.parts, p.finish, p.meta, p.reads, p.tolerance),
            .square = ms.square,
        };
    }

    /// For STEP, through OCCT.
    pub fn body(p: Print, a: Allocator) !fab.Body {
        return fab.body(a, p.steps orelse return error.NoSteps, p.rounds);
    }

    /// All of it `a`'s: the document may change, or go.
    fn own(p: Print, a: Allocator) Allocator.Error!Print {
        var out = p;
        out.name = try a.dupe(u8, p.name);
        out.stem = try a.dupe(u8, p.stem);
        if (p.steps) |s| out.steps = try fab.ownSteps(a, s);
        out.rounds = try a.dupe(fab.Round, p.rounds);
        out.finish = try p.finish.own(a);
        inline for (@typeInfo(threemf.Meta).@"struct".field_names) |f| @field(out.meta, f) = try a.dupe(u8, @field(p.meta, f));
        return out;
    }
};

/// `ps` finished as `f` has it: triangles marked, and the shapes settings
/// change in added to each piece they reach.
fn finished(a: Allocator, ps: []const threemf.Part, f: print_finish.Made, tolerance: f64) ![]const threemf.Part {
    if (!f.isSet() or ps.len == 0) return ps;
    var out: std.ArrayList(threemf.Part) = .empty;
    for (ps) |p| {
        var q = p;
        if (f.paints()) {
            const marks = try a.alloc(bool, p.mesh.triangles.len);
            var any = false;
            for (marks, p.mesh.triangles) |*d, t| {
                const c = [3][3]f64{ p.mesh.vertices[t[0]], p.mesh.vertices[t[1]], p.mesh.vertices[t[2]] };
                var mid: [3]f64 = undefined;
                for (&mid, 0..) |*x, k| x.* = (c[0][k] + c[1][k] + c[2][k]) / 3;
                d.* = f.marked(mid, geom.v3.unit(geom.v3.cross(geom.v3.sub(c[1], c[0]), geom.v3.sub(c[2], c[0]))));
                any = any or d.*;
            }
            if (any) q.fuzzy = marks;
        }
        try out.append(a, q);
    }
    const count = pieceCount(ps);
    for (f.modifiers, 1..) |x, n| {
        const mesh: threemf.Mesh = switch (x.shape) {
            .prism => |p| try threemf.prism(a, p.outline, p.z0, p.z1, tolerance),
            .mesh => |m| .{ .vertices = try wide(a, m.pos), .triangles = m.tris },
        };
        if (mesh.triangles.len == 0) continue;
        const box = boxOf(&.{mesh});
        for (0..count) |k| {
            var its: std.ArrayList(threemf.Mesh) = .empty;
            var first: ?threemf.Part = null;
            for (ps) |p| if (p.piece == k) {
                try its.append(a, p.mesh);
                if (first == null) first = p;
            };
            const b = boxOf(its.items);
            if (box.x1 < b.x0 or box.x0 > b.x1 or box.y1 < b.y0 or box.y0 > b.y1) continue;
            var q = first orelse continue;
            q.name = try std.fmt.allocPrint(a, "Finish {d}", .{n});
            q.mesh = mesh;
            q.modifier = x.look;
            try out.append(a, q);
        }
    }
    return out.items;
}

fn wide(a: Allocator, pos: []const [3]f32) Allocator.Error![]const [3]f64 {
    const out = try a.alloc([3]f64, pos.len);
    for (out, pos) |*d, p| d.* = .{ p[0], p[1], p[2] };
    return out;
}

/// What meshes cover, from above.
fn boxOf(ms: []const threemf.Mesh) geom.Box {
    var b = geom.Box.empty;
    for (ms) |m| for (m.vertices) |v| {
        b = b.addPoint(.{ .x = v[0], .y = v[1] });
    };
    return b;
}

fn pieceCount(ps: []const threemf.Part) u32 {
    var n: u32 = 0;
    for (ps) |p| n = @max(n, p.piece + 1);
    return n;
}

fn wholeOf(f: print_finish.Made) threemf.finish.Whole {
    return .{ .look = f.look, .fuzz_depth = f.fuzz_depth, .fuzz_spacing = f.fuzz_spacing, .marks = f.paints(), .only_marks = f.allByMarks() };
}

/// `ps` as a 3MF file: as any program reads it, or, with a finish, as the
/// slicer `reads` is does.
fn finishedFile(a: Allocator, name: []const u8, ps: []const threemf.Part, f: print_finish.Made, meta: threemf.Meta, reads: threemf.Reads, tolerance: f64) ![]u8 {
    return packedFile(a, name, try finished(a, ps, f, tolerance), f, meta, reads);
}

/// The same of parts already finished.
fn packedFile(a: Allocator, name: []const u8, ps: []const threemf.Part, f: print_finish.Made, meta: threemf.Meta, reads: threemf.Reads) ![]u8 {
    if (!f.isSet()) return threemf.packageMeta(a, name, ps, meta);
    const count = pieceCount(ps);
    const names = try a.alloc([]const u8, count);
    for (names, 1..) |*d, k| d.* = if (count == 1) name else try std.fmt.allocPrint(a, "{s} {d}", .{ name, k });
    const wholes = try a.alloc(threemf.finish.Whole, count);
    @memset(wholes, wholeOf(f));
    var colours: std.ArrayList([]const u8) = .empty;
    for (ps) |p| {
        for (colours.items) |c| {
            if (std.mem.eql(u8, c, p.colour)) break;
        } else try colours.append(a, p.colour);
    }
    return threemf.packageFilaments(a, name, ps, names, colours.items, wholes, meta, reads);
}

/// What one bed prints, put together for a slicer (`threemf.packageFilaments`):
/// its parts and generated objects, each where it stands.
pub const Plate = struct {
    a: Allocator,
    parts: std.ArrayList(threemf.Part) = .empty,
    names: std.ArrayList([]const u8) = .empty,
    /// Each piece's finish.
    wholes: std.ArrayList(threemf.finish.Whole) = .empty,
    /// Its colours, by name, in the order met: a filament each.
    colours: std.ArrayList(model.FabColour) = .empty,
    square: bool = false,

    /// Print `p`, its part's frame at `at` on the bed, mm.
    pub fn addPrint(pl: *Plate, p: Print, at: geom.Point, rounder: ?Rounder) !void {
        const ms = try meshes(pl.a, p.steps orelse return error.NoSteps, p.rounds, p.stair, p.tolerance, .bottom, rounder);
        pl.square = pl.square or ms.square;
        try pl.add(p.name, try finished(pl.a, ms.parts, p.finish, p.tolerance), p.finish, at);
    }

    /// Generated object `o`, its frame at `at`.
    pub fn addObject(pl: *Plate, o: PrintedMesh, at: geom.Point) !void {
        const ps, const f = try objectParts(pl.a, o);
        try pl.add(o.name, ps, f, at);
    }

    fn add(pl: *Plate, name: []const u8, ps: []const threemf.Part, f: print_finish.Made, at: geom.Point) !void {
        const first: u32 = @intCast(pl.names.items.len);
        var count: u32 = 0;
        for (ps) |p| {
            count = @max(count, p.piece + 1);
            const vs = try pl.a.alloc([3]f64, p.mesh.vertices.len);
            for (vs, p.mesh.vertices) |*d, v| d.* = .{ v[0] + at.x, v[1] + at.y, v[2] };
            var q = p;
            q.mesh.vertices = vs;
            q.piece = first + p.piece;
            try pl.parts.append(pl.a, q);
            for (pl.colours.items) |c| {
                if (std.mem.eql(u8, c.name, p.colour)) break;
            } else try pl.colours.append(pl.a, .{ .name = p.colour, .color = p.color });
        }
        try pl.wholes.appendNTimes(pl.a, wholeOf(f), count);
        for (0..count) |k| try pl.names.append(pl.a, if (count == 1) name else try std.fmt.allocPrint(pl.a, "{s} {d}", .{ name, k + 1 }));
    }

    /// `most`: how many filaments its printer takes (a colour past them is
    /// printed in the first).
    pub fn threeMf(pl: *Plate, name: []const u8, for_: threemf.Reads, most: usize) ![]u8 {
        const own = pl.colours.items[0..@min(pl.colours.items.len, most)];
        const colours = try pl.a.alloc([]const u8, own.len);
        for (colours, own) |*d, c| d.* = c.name;
        return threemf.packageFilaments(pl.a, name, pl.parts.items, pl.names.items, colours, pl.wholes.items, .{}, for_);
    }
};

/// Which of plan `mp`'s operations print part `panel`; null when none does.
pub fn printing(a: Allocator, m: *const model.Model, mp: manufacture.Plan, panel: model.ObjectId) Allocator.Error!?[]const bool {
    const on = try a.alloc(bool, mp.operations.len);
    var any = false;
    for (mp.operations, on, 0..) |op, *o, k| {
        const kind = if (m.profileById(refId(op.process))) |pr| pr.kind() else null;
        o.* = kind == .fdm and mp.touches(k, panel);
        any = any or o.*;
    }
    return if (any) on else null;
}

/// Part `panel`'s print, as `placed` lays it out in `faces`; null when plan
/// `mp` prints none of it. It borrows from all of them.
fn printOf(a: Allocator, m: *const model.Model, mp: manufacture.Plan, panel: usize, placed: *const place.Placed, faces: []const *font.Face) !?Print {
    const pn = m.panels.items[panel].*;
    const on = try printing(a, m, mp, pn.id) orelse return null;
    const pr = for (mp.operations, on) |op, o| {
        if (o) break m.profileById(refId(op.process));
    } else null;
    const stands: ?fab.Standing = fab.standing(a, m, mp, on, panel, placed, faces) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory else null;
    const f: manufacture.PrintFinish = if (mp.part(pn.id)) |x| x.finish else .{};
    const made: ?[]const fab.Step = fab.madeBy(a, m, mp, on, panel, placed, faces) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory else null;
    // (As it stands on the bed.)
    const steps = if (stands != null and made != null) try stands.?.steps(a, made.?) else null;
    return .{
        .panel = pn.id,
        .name = m.nameOf(pn),
        .stem = try safe(a, m.nameOf(pn)),
        .steps = steps,
        .finish = if (steps != null and f.isSet()) try print_finish.ofPart(a, m, panel, f, try fab.slabs(a, steps.?, stair(pr)), placed.map, stands.?) else .{},
        .reads = readsOf(mp),
        .rounds = try (stands orelse fab.Standing.as_designed).rounds(a, try fab.madeRounds(a, m, mp, on, panel)),
        .stair = stair(pr),
        .tolerance = mp.tolerance,
        .meta = try threemfMeta(a, m),
    };
}

/// The slicer plan `mp`'s files are for; Bambu Studio's and OrcaSlicer's
/// where none is chosen.
pub fn readsOf(mp: manufacture.Plan) threemf.Reads {
    return if (mp.slicing.slicer == .prusa) .ranges else .parts;
}

/// Every print of plan `mp`, all of it `a`'s: a copy of the outlines,
/// heights and colours its 3MF and STEP files are made from, and of nothing
/// else (Mnemopyx, 2026-12-26). `gpa` is for working them out; `placed` is the document laid out, by
/// `Model.parentSlot`, in `faces`.
pub fn printsOf(gpa: Allocator, a: Allocator, m: *const model.Model, mp: manufacture.Plan, placed: []const place.Placed, faces: []const *font.Face) ![]const Print {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    var out: std.ArrayList(Print) = .empty;
    for (mp.parts) |pt| {
        defer _ = scratch.reset(.retain_capacity);
        const panel = m.panelIndex(refId(pt.panel)) orelse continue;
        const pl = placedAt(m, placed, .{ .panel = panel }) orelse continue;
        const p = try printOf(scratch.allocator(), m, mp, panel, pl, faces) orelse continue;
        try out.append(a, try p.own(a));
    }
    return out.items;
}

/// Whether plan `mp` makes only prints of its parts (`printsOf`): none of
/// its files is made from the document.
pub fn onlyPrints(m: *const model.Model, mp: manufacture.Plan) bool {
    for (mp.operations) |op| if (op.impose != null or op.bed != null) return false;
    for (mp.parts) |pt| {
        const panel = m.panelIndex(refId(pt.panel)) orelse continue;
        if (pt.leaves and m.panels.items[panel].part.folds.len > 0) return false;
        for (mp.operations, 0..) |op, k| {
            const pr = m.profileById(refId(op.process)) orelse continue;
            if (pr.kind() != .fdm and mp.touches(k, refId(pt.panel))) return false;
        }
    }
    return true;
}

pub const PartOutput = struct {
    files: []const File,
    /// What the FDM operations print, as slabs (for STEP through OCCT);
    /// empty when none prints this part.
    printed: fab.Body = .{ .slabs = &.{} },
    /// The print's file name without its extension (".3mf", ".step").
    print_stem: []const u8 = "",
};

/// A cutter's line colour and width (mm): a hairline, as laser software
/// reads a vector cut.
pub const cut_stroke = "#ff0000";
pub const cut_width = 0.01;

/// How high the stairs are that stand for a hole's cones in what a
/// profile prints (`fab.slabs`), mm: its layers' height.
pub fn stair(pr: anytype) f64 {
    const p = pr orelse return 0.1;
    return p.limits().layer orelse 0.1;
}

/// Part `panel` of plan `mp` as `placed` lays it out (`faces`: the faces
/// its labels were set in): its files, its print's edges rounded by `rounder`.
/// Allocated from `a` (an arena).
pub fn part(a: Allocator, m: *const model.Model, mp: manufacture.Plan, panel: usize, placed: *const place.Placed, faces: []const *font.Face, rounder: ?Rounder) !PartOutput {
    if (mp.part(m.panels.items[panel].id) == null) return .{ .files = &.{} };
    const p = try printOf(a, m, mp, panel, placed, faces) orelse return .{ .files = try drawings(a, m, mp, panel, placed, faces) };
    const print = [_]File{try p.threeMf(a, rounder)};
    return .{
        .files = try std.mem.concat(a, File, &.{ &print, try drawings(a, m, mp, panel, placed, faces) }),
        .printed = try p.body(a),
        .print_stem = p.stem,
    };
}

/// Part `panel`'s files but its print: a drawing (or a board house's files)
/// for each operation that cuts, engraves or prints on it, and a folding
/// board's leaves and wrap.
fn drawings(a: Allocator, m: *const model.Model, mp: manufacture.Plan, panel: usize, placed: *const place.Placed, faces: []const *font.Face) ![]const File {
    const pn = m.panels.items[panel].*;
    if (mp.part(pn.id) == null) return &.{};
    const name = try safe(a, m.nameOf(pn));
    var files: std.ArrayList(File) = .empty;
    const n = mp.operations.len;
    // The page every drawing of the part shares: its outline's box, and
    // round it the marks that register a print to the cutter.
    const box = (try fab.edgeOf(a, m, panel, placed)).bounds();
    const marks = try registrationMarks(a, box, marksFor(m, mp, pn.id));
    var page = box;
    for (marks) |mk| page = page.join(.{ .x0 = mk.at.x - mk.size, .y0 = mk.at.y - mk.size, .x1 = mk.at.x + mk.size, .y1 = mk.at.y + mk.size });
    page = .{ .x0 = page.x0 - 1, .y0 = page.y0 - 1, .x1 = page.x1 + 1, .y1 = page.y1 + 1 };
    const only = try a.alloc(bool, n);
    for (mp.operations, 0..) |op, k| {
        if (!mp.touches(k, pn.id)) continue;
        const kind = (m.profileById(refId(op.process)) orelse continue).kind();
        if (kind == .fdm) continue;
        const file_name = try std.fmt.allocPrint(a, "{s} {d} {s}.svg", .{ name, k + 1, try safe(a, op.name) });
        if (kind == .pcb) {
            const pr = m.profileById(refId(op.process)).?.params.pcb;
            const zip_name = try std.fmt.allocPrint(a, "{s} {d} {s} gerbers.zip", .{ name, k + 1, try safe(a, op.name) });
            const board = try pcbBoard(a, m, mp, k, panel, placed, faces, pr);
            const fs = try gerber.files(a, try gerberStem(a, m.nameOf(pn)), board, @min(mp.tolerance, 0.005));
            try files.append(a, .{ .name = zip_name, .data = try gerber.zip(a, fs), .op = k });
            continue;
        }
        if (kind == .print) {
            const data = try output.printSvg(a, placed, faces, page, marks, m.image_files.items, "#1d1d1b");
            try files.append(a, .{ .name = file_name, .data = data, .op = k });
            continue;
        }
        @memset(only, false);
        only[k] = true;
        const steps = try fab.madeBy(a, m, mp, only, panel, placed, faces);
        // Each layer's pieces once (an inlay is two steps over the same).
        var pieces: std.ArrayList(geom.Region) = .empty;
        var last: ?usize = null;
        for (steps) |st| {
            if (last == st.layer) continue;
            last = st.layer;
            try pieces.appendSlice(a, st.pieces);
        }
        // What is inside cut first: once its outline is cut, the part is
        // loose. (A machine's software keeps the drawing's order.)
        if (kind.cuts()) std.mem.sort(geom.Region, pieces.items, {}, struct {
            fn inner(_: void, x: geom.Region, y: geom.Region) bool {
                const p = x.bounds();
                const q = y.bounds();
                return p.width() * p.height() < q.width() * q.height();
            }
        }.inner);
        const data = if (kind.cuts() and (marks.len > 0 or op.tabs.per_piece > 0)) blk: {
            const paths = try cutPaths(a, pieces.items, op.tabs, mp.tolerance);
            var runs: std.ArrayList([]const geom.Point) = .empty;
            var closed: std.ArrayList(bool) = .empty;
            for (paths) |cp| try cp.runs(a, &runs, &closed);
            break :blk try output.cutSvg(a, runs.items, closed.items, page, marks, cut_stroke, cut_width);
        } else if (marks.len > 0)
            try output.svg(a, pieces.items, page, .{ .margin = 0 })
        else
            try output.svg(a, pieces.items, box, if (kind.cuts()) .{ .stroke = cut_stroke, .stroke_width = cut_width } else .{});
        try files.append(a, .{ .name = file_name, .data = data, .op = k });
    }
    // A folding board (plan 8): its leaves to cut from board stock, and
    // its wrap, printed and cut.
    if (mp.part(pn.id).?.leaves and pn.part.folds.len > 0) {
        const bf = try boardParts(a, pn, measure.mmOf(mp.part(pn.id).?.wrap), placed.map);
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s} leaves.svg", .{name}), .data = try output.cutSvg(a, bf.leaves, bf.leaves_closed, bf.page, &.{}, cut_stroke, cut_width) });
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s} wrap cut.svg", .{name}), .data = try output.cutSvg(a, &.{bf.wrap}, &.{true}, bf.page, &.{}, cut_stroke, cut_width) });
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s} wrap print.svg", .{name}), .data = try output.printSvg(a, placed, faces, bf.page, &.{}, m.image_files.items, "#1d1d1b") });
    }
    return files.items;
}

/// The board stock's thickness its wrap's corners are mitred for, mm.
pub const board_thickness = 2.0;

/// A folding board's parts (plan 8): its leaves (rectangles between its
/// folds, where they are on the panel), and its wrap's outline (the panel
/// grown by `wrap` mm, the corners mitred so the paper folds over the
/// board's corners), on a page round the wrap, panel frame. `map`: what
/// turns, skews or scales the panel, if anything; its folds go with it.
pub fn boardParts(a: Allocator, pn: model.Face, wrap: f64, map: ?geom.Affine) Allocator.Error!struct { leaves: []const []const geom.Point, leaves_closed: []const bool, wrap: []const geom.Point, page: geom.Box } {
    const leaves = try model.leavesOf(a, pn.part.folds, pn.wMm(), pn.hMm());
    const runs = try a.alloc([]const geom.Point, leaves.len);
    const closed = try a.alloc(bool, leaves.len);
    for (leaves, runs, closed) |b, *r, *c| {
        r.* = try a.dupe(geom.Point, &.{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } });
        c.* = true;
    }
    const w = @max(wrap, 2 * board_thickness + 1);
    const k = w - 2 * board_thickness;
    const x0 = -w;
    const y0 = -w;
    const x1 = pn.wMm() + w;
    const y1 = pn.hMm() + w;
    const outline = try a.dupe(geom.Point, &.{
        .{ .x = x0 + k, .y = y0 }, .{ .x = x1 - k, .y = y0 },
        .{ .x = x1, .y = y0 + k }, .{ .x = x1, .y = y1 - k },
        .{ .x = x1 - k, .y = y1 }, .{ .x = x0 + k, .y = y1 },
        .{ .x = x0, .y = y1 - k }, .{ .x = x0, .y = y0 + k },
    });
    var page: geom.Box = .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
    if (map) |mx| {
        for (runs) |run| for (@constCast(run)) |*p| {
            p.* = mx.apply(p.*);
        };
        page = .empty;
        for (outline) |*p| {
            p.* = mx.apply(p.*);
            page = page.addPoint(p.*);
        }
    }
    return .{ .leaves = runs, .leaves_closed = closed, .wrap = outline, .page = .{ .x0 = page.x0 - 2, .y0 = page.y0 - 2, .x1 = page.x1 + 2, .y1 = page.y1 + 2 } };
}

test "a folding board's parts: four leaves less the hinges, the wrap round them mitred" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const folds = try model.Fold.preset(a, .quad, 500, 500, 4);
    const bp = try boardParts(a, .{ .w = model.measure.mm(500), .h = model.measure.mm(500), .part = .{ .folds = folds } }, 18, null);
    try std.testing.expectEqual(4, bp.leaves.len);
    // The top-left leaf: 248 square, at the top left.
    try std.testing.expectApproxEqAbs(0, bp.leaves[0][0].x, 1e-9);
    try std.testing.expectApproxEqAbs(252, bp.leaves[0][0].y, 1e-9);
    try std.testing.expectApproxEqAbs(248, bp.leaves[0][1].x, 1e-9);
    try std.testing.expectEqual(8, bp.wrap.len);
    try std.testing.expectApproxEqAbs(-18, bp.wrap[0].y, 1e-9);
    try std.testing.expectApproxEqAbs(-18 + 14, bp.wrap[0].x, 1e-9);
}

/// The marks plan `mp` registers part `panel`'s print to its cutter by:
/// corner marks when the plan prints the part and then cuts it, else none.
/// (A cutter's profile may give its own scheme later.)
pub fn marksFor(m: *const model.Model, mp: manufacture.Plan, panel: model.ObjectId) manufacture.MarkScheme {
    var prints = false;
    var cuts = false;
    for (mp.operations, 0..) |op, k| {
        if (!mp.touches(k, panel)) continue;
        const kind = (m.profileById(refId(op.process)) orelse continue).kind();
        if (kind == .print) prints = true;
        if (kind.cuts()) cuts = true;
    }
    return if (prints and cuts) .{} else .{ .kind = .none };
}

/// Marks round box `box` by `scheme`: for corner marks, three corners
/// (top left, top right, bottom left) `clear` outside it, the fourth left
/// empty so the sheet's way round cannot be mistaken.
pub fn registrationMarks(a: Allocator, box: geom.Box, scheme: manufacture.MarkScheme) ![]const output.Mark {
    if (scheme.kind == .none or box.isEmpty()) return &.{};
    const d = scheme.clear + scheme.size / 2;
    const ms = try a.alloc(output.Mark, 3);
    ms[0] = .{ .at = .{ .x = box.x0 - d, .y = box.y1 + d }, .size = scheme.size };
    ms[1] = .{ .at = .{ .x = box.x1 + d, .y = box.y1 + d }, .size = scheme.size };
    ms[2] = .{ .at = .{ .x = box.x0 - d, .y = box.y0 - d }, .size = scheme.size };
    return ms;
}

/// A tab on a cut path: where it is (its middle), how far along the path
/// from its start, mm, and how wide.
pub const Tab = struct { at: geom.Point, along: f64, width: f64 };

/// A path a cutter follows: its points (mm), closed or not, and the tabs
/// left uncut on it (data for a toolpath stage, as well as breaks in the
/// cut's file: `runs`).
pub const CutPath = struct {
    pts: []const geom.Point,
    closed: bool,
    tabs: []const Tab = &.{},

    /// The runs actually cut: the path broken at its tabs (closed runs
    /// marked so), into `runs` and `closed`.
    pub fn runs(cp: CutPath, a: Allocator, out: *std.ArrayList([]const geom.Point), closed: *std.ArrayList(bool)) !void {
        if (cp.tabs.len == 0 or !cp.closed) {
            try out.append(a, cp.pts);
            try closed.append(a, cp.closed);
            return;
        }
        const total = length(cp.pts, true);
        // From the end of each tab to the start of the next.
        for (cp.tabs, 0..) |t, i| {
            const nx = cp.tabs[(i + 1) % cp.tabs.len];
            const from = t.along + t.width / 2;
            var to = nx.along - nx.width / 2;
            if (to <= from) to += total;
            try out.append(a, try between(a, cp.pts, total, from, to));
            try closed.append(a, false);
        }
    }
};

fn length(pts: []const geom.Point, closed: bool) f64 {
    var l: f64 = 0;
    const n = pts.len;
    if (n < 2) return 0;
    const segs = if (closed) n else n - 1;
    for (0..segs) |i| {
        const p = pts[i];
        const q = pts[(i + 1) % n];
        l += std.math.hypot(q.x - p.x, q.y - p.y);
    }
    return l;
}

/// The point `s` mm along closed polyline `pts` (wrapping round).
fn pointAlong(pts: []const geom.Point, total: f64, s0: f64) geom.Point {
    var s = @mod(s0, total);
    const n = pts.len;
    for (0..n) |i| {
        const p = pts[i];
        const q = pts[(i + 1) % n];
        const l = std.math.hypot(q.x - p.x, q.y - p.y);
        if (s <= l and l > 0) return .{ .x = p.x + (q.x - p.x) * s / l, .y = p.y + (q.y - p.y) * s / l };
        s -= l;
    }
    return pts[0];
}

/// The run of closed polyline `pts` from `from` to `to` mm along it
/// (`to` may pass its start once).
fn between(a: Allocator, pts: []const geom.Point, total: f64, from: f64, to: f64) ![]const geom.Point {
    var out: std.ArrayList(geom.Point) = .empty;
    try out.append(a, pointAlong(pts, total, from));
    // Every corner strictly between, in order, over two laps.
    for (0..2) |lap| {
        var d: f64 = @as(f64, @floatFromInt(lap)) * total;
        for (pts, 0..) |p, i| {
            if (d > from and d < to) try out.append(a, p);
            const q = pts[(i + 1) % pts.len];
            d += std.math.hypot(q.x - p.x, q.y - p.y);
        }
    }
    try out.append(a, pointAlong(pts, total, to));
    return out.items;
}

/// The paths cutting `pieces` (each contour one path, curves within
/// `tol`), with `tabs` tabs spaced evenly round each closed one, the
/// first half its first side along (on a polygon, tabs at sides' middles
/// rather than at corners).
pub fn cutPaths(a: Allocator, pieces: []const geom.Region, tabs: manufacture.Tabs, tol: f64) ![]const CutPath {
    var out: std.ArrayList(CutPath) = .empty;
    for (pieces) |o| for (o.wires) |c| {
        if (c.segments.len == 0) continue;
        const pts = try geom.grow.flatten(a, c, tol);
        if (pts.len < 2) continue;
        var cp: CutPath = .{ .pts = pts, .closed = true };
        const total = length(pts, true);
        if (tabs.per_piece > 0 and measure.mmOf(tabs.width) > 0 and total > 2 * measure.mmOf(tabs.width) * @as(f64, @floatFromInt(tabs.per_piece))) {
            const ts = try a.alloc(Tab, tabs.per_piece);
            const first = std.math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y) / 2;
            for (ts, 0..) |*t, k| {
                const along = @mod(first + @as(f64, @floatFromInt(k)) * total / @as(f64, @floatFromInt(tabs.per_piece)), total);
                t.* = .{ .at = pointAlong(pts, total, along), .along = along, .width = measure.mmOf(tabs.width) };
            }
            std.mem.sort(Tab, ts, {}, struct {
                fn lt(_: void, x: Tab, y: Tab) bool {
                    return x.along < y.along;
                }
            }.lt);
            cp.tabs = ts;
        }
        try out.append(a, cp);
    };
    return out.items;
}

/// A board house's file names: letters, digits, dashes and underscores
/// only (some houses' tools refuse spaces).
fn gerberStem(a: Allocator, s: []const u8) ![]const u8 {
    const c = try a.dupe(u8, if (s.len == 0) "board" else s);
    for (c) |*ch| if (!(std.ascii.isAlphanumeric(ch.*) or ch.* == '-' or ch.* == '_')) {
        ch.* = '_';
    };
    return c;
}

/// Part `panel` as PCB operation `k` of plan `mp` makes it: what each of
/// the stackup layers it targets is on the board. The panel's outline
/// (an added layer taking its edge) is the board; a cut-away layer its
/// holes and cutouts; every other layer by the finish the operation gives
/// it (silkscreen, exposed copper, bare board, copper under mask), on the
/// side the layer starts from (the base's bottom: the back).
pub fn pcbBoard(a: Allocator, m: *const model.Model, mp: manufacture.Plan, k: usize, panel: usize, placed: *const place.Placed, faces: []const *font.Face, pr_: @import("process.zig").Pcb) !gerber.Board {
    const pr = model.measure.plain(pr_);
    const pn = m.panels.items[panel].*;
    var b: gerber.Board = .{
        .outline = try fab.edgeOf(a, m, panel, placed),
        .max_drill = pr.max_drill,
        .copper_clearance = pr.copper_clearance,
        .mask_expansion = pr.mask_expansion,
        .thickness = pn.part.fab.thicknessMm(),
    };
    var cutouts: std.ArrayList(geom.Region) = .empty;
    var silk: [2]std.ArrayList(geom.Region) = .{ .empty, .empty };
    var copper: [2]std.ArrayList(geom.Region) = .{ .empty, .empty };
    var mask: [2]std.ArrayList(geom.Region) = .{ .empty, .empty };
    const only = try a.alloc(bool, mp.operations.len);
    @memset(only, false);
    only[k] = true;
    const steps = try fab.madeBy(a, m, mp, only, panel, placed, faces);
    for (steps) |st| {
        const l = pn.part.fab.layers[st.layer];
        const side: usize = if (l.surface == .base_bottom and l.source != .edge) 1 else 0;
        switch (st.op) {
            .subtract => if (!st.recess) try cutouts.appendSlice(a, st.pieces),
            .add => |c| {
                if (l.source == .edge) continue; // the board itself
                const n = c.name;
                if (std.mem.eql(u8, n, manufacture.pcb_exposed_copper)) {
                    try copper[side].appendSlice(a, st.pieces);
                    try mask[side].appendSlice(a, st.pieces);
                } else if (std.mem.eql(u8, n, manufacture.pcb_copper_under_mask)) {
                    try copper[side].appendSlice(a, st.pieces);
                } else if (std.mem.eql(u8, n, manufacture.pcb_bare_board)) {
                    try mask[side].appendSlice(a, st.pieces);
                } else try silk[side].appendSlice(a, st.pieces);
            },
        }
    }
    // Cutouts in a style plated on a board: plated, not milled or drilled
    // bare (a cutout art is named after its fill style).
    var plated: std.ArrayList(geom.Region) = .empty;
    for (placed.art) |pa| {
        if (!pa.cutout or pa.index >= pn.content.art.items.len) continue;
        if (!std.mem.eql(u8, m.fillFinish(pn.content.art.items[pa.index].name), manufacture.pcb_plated)) continue;
        for (pa.shapes) |sh| try plated.append(a, sh.outline);
    }
    var bare: std.ArrayList(geom.Region) = .empty;
    for (cutouts.items) |c| {
        const cb = c.bounds();
        const is_plated = for (plated.items) |p| {
            const pb = p.bounds();
            if (@abs(pb.x0 - cb.x0) < 1e-6 and @abs(pb.y0 - cb.y0) < 1e-6 and @abs(pb.x1 - cb.x1) < 1e-6 and @abs(pb.y1 - cb.y1) < 1e-6) break true;
        } else false;
        if (!is_plated) try bare.append(a, c);
    }
    b.cutouts = bare.items;
    b.plated = plated.items;
    b.ring = pr.plated_ring;
    for (0..2) |s| {
        b.silk[s] = silk[s].items;
        b.copper[s] = copper[s].items;
        b.mask_openings[s] = mask[s].items;
    }
    return b;
}

/// `s` fit for a file name: path separators and the characters Windows
/// refuses made dashes.
pub fn safe(a: Allocator, s: []const u8) ![]const u8 {
    const c = try a.dupe(u8, s);
    for (c) |*ch| switch (ch.*) {
        '/', '\\', ':', '*', '?', '"', '<', '>', '|' => ch.* = '-',
        else => {},
    };
    return if (c.len == 0) "part" else c;
}

/// The folder a project's exports go to, in the project's folder.
pub const exports_dir = "exports";

/// The folder plan `mp` of a document at `doc_path` writes to, named for
/// it and the plan ("hp15c Plan1"): in `project_dir`'s exports/ folder when
/// the document is in a project, else beside the document; for an
/// untitled document, the plan's name there or in the working folder.
pub fn folder(a: Allocator, doc_path: ?[]const u8, mp: manufacture.Plan) ![]const u8 {
    const plan_name = try safe(a, mp.name);
    const fp = doc_path orelse return plan_name;
    // Beside the document.
    const dir = std.fs.path.dirname(fp) orelse "";
    const base = std.fs.path.basename(fp);
    const stem = base[0 .. base.len - std.fs.path.extension(base).len];
    const leaf = try std.fmt.allocPrint(a, "{s} {s}", .{ stem, plan_name });
    return if (dir.len > 0) try std.fs.path.join(a, &.{ dir, leaf }) else leaf;
}

// Imposition (plan 5) ---------------------------------------------------------

const impose = @import("impose.zig");

/// A print operation's imposition worked out: its pieces (the tiles its
/// build sheets made, in their rows' order) where they are placed, and
/// its sheets.
pub const Imposed = struct {
    imp: manufacture.Imposition,
    pieces: []const impose.Piece,
    /// Each piece's placement: the solve it is in, and its tile and back
    /// there (indices into `tiles` and `backs`).
    from: []const struct { placed: *const place.Placed, tile: usize, back: ?usize },
    sheets: []const impose.Sheet,
    skipped: []const usize,
    /// Each of `imp.panels`'s solve (plan 8), when it has one, and its
    /// panel's index; those too big for any sheet (`imp.panels` indices).
    panel_placed: []const ?*const place.Placed = &.{},
    skipped_panels: []const usize = &.{},
    /// A booklet's pages' solves (plan 10), by page; whether its pages
    /// fit no sheet.
    page_placed: []const ?*const place.Placed = &.{},
    pages_too_big: bool = false,
};

/// The pieces `imp` lays out, found in `placeds` (every workspace's and
/// panel's solve), and its sheets.
pub fn imposed(a: Allocator, m: *const model.Model, imp: manufacture.Imposition, placeds: []const *const place.Placed, panel_placeds: []const ?*const place.Placed, page_placeds: []const ?*const place.Placed) Allocator.Error!Imposed {
    const From = @typeInfo(@FieldType(Imposed, "from")).pointer.child;
    const Found = struct { sheet: usize, row: usize, copy: u32, piece: impose.Piece, from: From };
    var found: std.ArrayList(Found) = .empty;
    for (placeds) |pl| for (pl.tiles, 0..) |pt, ti| {
        if (pt.spacer or pt.grid != null) continue;
        const made = m.tileConst(pt.id).made orelse continue;
        const sk = for (imp.sheets, 0..) |sid, k| {
            if (refId(sid) == refId(made.sheet)) break k;
        } else continue;
        const si = m.sheetIndex(refId(made.sheet)) orelse continue;
        const row = for (m.sheets.items[si].grid.items, 0..) |r, k| {
            if (r.id == made.row) break k;
        } else continue;
        const back: ?usize = for (pl.backs, 0..) |b, k| {
            if (b.id == pt.id) break k;
        } else null;
        try found.append(a, .{ .sheet = sk, .row = row, .copy = made.copy, .piece = .{ .tile = pt.id, .w = pt.body.width(), .h = pt.body.height() }, .from = .{ .placed = pl, .tile = ti, .back = back } });
    };
    std.mem.sort(Found, found.items, {}, struct {
        fn lt(_: void, x: Found, y: Found) bool {
            if (x.sheet != y.sheet) return x.sheet < y.sheet;
            if (x.row != y.row) return x.row < y.row;
            return x.copy < y.copy;
        }
    }.lt);
    const pieces = try a.alloc(impose.Piece, found.items.len);
    const from = try a.alloc(From, found.items.len);
    for (found.items, pieces, from) |f, *p, *fr| {
        p.* = f.piece;
        fr.* = f.from;
    }
    const got = try impose.layout(a, imp, pieces);
    // Panels printed whole (plan 8): tiled, split at their folds first.
    const pp = try a.alloc(?*const place.Placed, imp.panels.len);
    var whole: std.ArrayList(impose.PanelPiece) = .empty;
    for (imp.panels, pp) |ref, *slot| {
        slot.* = null;
        const pi = m.panelIndex(refId(ref)) orelse {
            try whole.append(a, .{ .w = 0, .h = 0, .leaves = &.{} });
            continue;
        };
        if (pi < panel_placeds.len) slot.* = panel_placeds[pi];
        const p = m.panels.items[pi].*;
        // Turned, skewed or scaled: printed as shown, in one leaf, its
        // folds not being square to the sheet.
        if (slot.*) |pl| if (pl.map != null) {
            const b = pl.edge.?.bounds();
            try whole.append(a, .{ .w = b.width(), .h = b.height(), .leaves = try a.dupe(geom.Box, &.{.{ .x0 = 0, .y0 = 0, .x1 = b.width(), .y1 = b.height() }}), .name = m.nameOf(p) });
            continue;
        };
        try whole.append(a, .{ .w = p.wMm(), .h = p.hMm(), .leaves = try model.leavesOf(a, p.part.folds, p.wMm(), p.hMm()), .name = m.nameOf(p) });
    }
    const tiled = try impose.tilePanels(a, imp, whole.items);
    // An article as a booklet (plan 10): its pages' size from its first.
    var book: []const impose.Sheet = &.{};
    var too_big = false;
    if (imp.article.obj() != null and page_placeds.len > 0) {
        const ai = m.articleIndex(refId(imp.article));
        const li = if (ai) |k| m.spaceIndex(refId(m.articles.items[k].layout)) else null;
        if (li) |l| if (m.spaces.items[l].bound) |b| {
            if (try impose.booklet(a, imp, b.width(), b.height(), page_placeds.len)) |sheets| book = sheets else too_big = true;
        };
    }
    const all = try a.alloc(impose.Sheet, got.sheets.len + tiled.sheets.len + book.len);
    @memcpy(all[0..got.sheets.len], got.sheets);
    @memcpy(all[got.sheets.len..][0..tiled.sheets.len], tiled.sheets);
    @memcpy(all[got.sheets.len + tiled.sheets.len ..], book);
    return .{ .imp = imp, .pieces = pieces, .from = from, .sheets = all, .skipped = got.skipped, .panel_placed = pp, .skipped_panels = tiled.skipped, .page_placed = page_placeds, .pages_too_big = too_big };
}

/// Tile `t` of a panel as printed on its sheet: the panel's pieces, art
/// and rules clipped exactly to what the tile prints, and its text, moved
/// onto the sheet; the text is clipped as it is printed (`Placed.clip`).
fn tileSide(a: Allocator, pl: *const place.Placed, t: impose.PanelTile, arts: *std.ArrayList(place.PlacedArt), labels: *std.ArrayList(place.PlacedLabel)) Allocator.Error!void {
    // A turned panel's sheet starts at the corner of the box round it.
    const c: geom.Point = if (pl.map != null) .{ .x = pl.edge.?.bounds().x0, .y = pl.edge.?.bounds().y0 } else .{ .x = 0, .y = 0 };
    const map = geom.Affine.translate(-c.x, -c.y).then(impose.tileMap(t));
    const print: geom.Box = .{ .x0 = t.print.x0 + c.x, .y0 = t.print.y0 + c.y, .x1 = t.print.x1 + c.x, .y1 = t.print.y1 + c.y };
    const area = try @import("workarea.zig").boxOutline(a, print);
    var shapes: std.ArrayList(art_.Shape) = .empty;
    for (pl.tiles) |pt| {
        if (pt.spacer or pt.grid == .hole) continue;
        try shapes.appendSlice(a, pt.shapes);
    }
    for (pl.art) |pa| if (!pa.cutout) try shapes.appendSlice(a, pa.shapes);
    for (pl.rules) |r| try shapes.appendSlice(a, r.shapes);
    const kept = try place.clipShapes(a, shapes.items, area);
    try arts.append(a, .{ .index = 0, .box = t.at, .shapes = try art_.transformShapes(a, kept, map) });
    for (pl.labels) |l| {
        if (l.annotation) continue;
        if (l.box.x1 < print.x0 or l.box.x0 > print.x1 or l.box.y1 < print.y0 or l.box.y0 > print.y1) continue;
        try labels.append(a, mapLabel(l, map));
    }
}

/// Label `l` moved by `map`.
fn mapLabel(l: place.PlacedLabel, map: geom.Affine) place.PlacedLabel {
    var n = l;
    const lin = l.lin;
    n.lin = .{ .a = map.a * lin.a + map.c * lin.b, .b = map.b * lin.a + map.d * lin.b, .c = map.a * lin.c + map.c * lin.d, .d = map.b * lin.c + map.d * lin.d, .e = 0, .f = 0 };
    n.origin = map.apply(l.origin);
    n.unmapped = null;
    var bx: geom.Box = .empty;
    for ([_]geom.Point{ .{ .x = l.box.x0, .y = l.box.y0 }, .{ .x = l.box.x1, .y = l.box.y0 }, .{ .x = l.box.x0, .y = l.box.y1 }, .{ .x = l.box.x1, .y = l.box.y1 } }) |q| bx = bx.addPoint(map.apply(q));
    n.box = bx;
    return n;
}

/// The map taking box `from` (a piece in its design) onto `to` (its cell
/// on a sheet), turned `turn` degrees about its centre.
pub fn cellMap(from: geom.Box, to: geom.Box, turn: f64) geom.Affine {
    const t = std.math.degreesToRadians(turn);
    const c = @cos(t);
    const s = @sin(t);
    const fc: geom.Point = .{ .x = (from.x0 + from.x1) / 2, .y = (from.y0 + from.y1) / 2 };
    const tc: geom.Point = .{ .x = (to.x0 + to.x1) / 2, .y = (to.y0 + to.y1) / 2 };
    // p ↦ R (p − fc) + tc.
    return .{ .a = c, .b = s, .c = -s, .d = c, .e = tc.x - (c * fc.x - s * fc.y), .f = tc.y - (s * fc.x + c * fc.y) };
}

/// What one side of sheet `k` prints, as a placement (`printSvg` and the
/// canvas draw it): each piece's (or back's) shapes and text moved onto
/// its cell, and the sheet's cut lines or crop marks as hairline ink.
pub fn sheetSide(a: Allocator, im: Imposed, k: usize, back: bool) Allocator.Error!place.Placed {
    const sh = im.sheets[k];
    var arts: std.ArrayList(place.PlacedArt) = .empty;
    var labels: std.ArrayList(place.PlacedLabel) = .empty;
    if (sh.tile) |t| if (!back) if (t.panel < im.panel_placed.len) if (im.panel_placed[t.panel]) |pl| {
        try tileSide(a, pl, t, &arts, &labels);
    };
    // A booklet's pages (plan 10): each page's whole content moved from
    // its trim onto its slot.
    for (if (back) sh.back_pages else sh.pages) |slot| {
        const pg = slot.page orelse continue;
        if (pg >= im.page_placed.len) continue;
        const pl = im.page_placed[pg] orelse continue;
        const map: geom.Affine = .{ .e = slot.at.x0, .f = slot.at.y0 };
        var shapes: std.ArrayList(art_.Shape) = .empty;
        for (pl.tiles) |pt| {
            if (pt.spacer or pt.grid == .hole) continue;
            try shapes.appendSlice(a, pt.shapes);
        }
        for (pl.art) |pa| if (!pa.cutout) try shapes.appendSlice(a, pa.shapes);
        for (pl.rules) |r| try shapes.appendSlice(a, r.shapes);
        try arts.append(a, .{ .index = pg, .box = slot.at, .shapes = try art_.transformShapes(a, shapes.items, map) });
        for (pl.labels) |l| if (!l.annotation) try labels.append(a, mapLabel(l, map));
    }
    const cells = if (back) sh.backs else sh.cells;
    for (cells) |c| {
        const fr = im.from[c.piece];
        const pt = if (back) (if (fr.back) |bi| fr.placed.backs[bi] else continue) else fr.placed.tiles[fr.tile];
        const front_body = fr.placed.tiles[fr.tile].body;
        const map = cellMap(front_body, c.box, c.turn);
        try arts.append(a, .{ .index = c.piece, .box = c.box, .shapes = try @import("art.zig").transformShapes(a, pt.shapes, map) });
        const src = if (back) fr.placed.back_labels else fr.placed.labels;
        for (src) |l| {
            if (l.tile != pt.id) continue;
            try labels.append(a, mapLabel(l, map));
        }
    }
    // Cut lines and crop marks on the front only.
    if (!back and sh.lines.len > 0) {
        var polys: std.ArrayList(geom.stroke.Polyline) = .empty;
        for (sh.lines) |ln| try polys.append(a, .{ .pts = try a.dupe(geom.Point, &.{ ln.p0, ln.p1 }) });
        const o = try geom.stroke.stroke(a, polys.items, .{ .width = 0.2, .cap = .butt, .join = .miter, .miter_limit = 4 }, 0.01);
        const shapes = try a.alloc(@import("art.zig").Shape, 1);
        shapes[0] = .{ .name = "marks", .outline = o, .paint = .{ .fill = .{ .solid = .{ .r = 0x1d, .g = 0x1d, .b = 0x1b } } } };
        try arts.append(a, .{ .index = std.math.maxInt(usize), .box = o.bounds(), .shapes = shapes });
    }
    const size = im.imp.size();
    return .{
        .arena = .init(std.heap.page_allocator),
        .tiles = &.{},
        .art = arts.items,
        .labels = labels.items,
        .issues = &.{},
        .bounds = .{ .x0 = 0, .y0 = 0, .x1 = size.x, .y1 = size.y },
        .clip = if (sh.tile != null and !back) sh.tile.?.at else null,
    };
}

/// A print operation's files when it imposes: each sheet's front (and
/// back, when it has backs) as a print SVG on the media's page, and for a
/// cutter each sheet's cut, its pieces' outlines registered by marks.
pub fn imposedFiles(a: Allocator, m: *const model.Model, im: Imposed, op_name: []const u8, k_op: usize, faces: []const *font.Face) ![]const File {
    var files: std.ArrayList(File) = .empty;
    const size = im.imp.size();
    const page: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = size.x, .y1 = size.y };
    const name = try safe(a, op_name);
    for (im.sheets, 0..) |sh, k| {
        var marks: std.ArrayList(output.Mark) = .empty;
        for (sh.marks) |p| try marks.append(a, .{ .at = p, .size = impose.mark_size });
        const front = try sheetSide(a, im, k, false);
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} sheet {d} front.svg", .{ k_op + 1, name, k + 1 }), .data = try output.printSvg(a, &front, faces, page, marks.items, m.image_files.items, "#1d1d1b"), .op = k_op });
        if (sh.hasBack()) {
            const back = try sheetSide(a, im, k, true);
            if (back.art.len > 0 or back.labels.len > 0)
                try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} sheet {d} back.svg", .{ k_op + 1, name, k + 1 }), .data = try output.printSvg(a, &back, faces, page, &.{}, m.image_files.items, "#1d1d1b"), .op = k_op });
        }
        if (im.imp.method == .cutter) {
            var runs: std.ArrayList([]const geom.Point) = .empty;
            var closed: std.ArrayList(bool) = .empty;
            for (sh.cells) |c| {
                const b = c.box;
                try runs.append(a, try a.dupe(geom.Point, &.{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } }));
                try closed.append(a, true);
            }
            try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} sheet {d} cut.svg", .{ k_op + 1, name, k + 1 }), .data = try output.cutSvg(a, runs.items, closed.items, page, marks.items, cut_stroke, cut_width), .op = k_op });
        }
    }
    return files.items;
}

test "an imposed deck: each piece's text moved onto its cell, backs behind fronts" {
    const testdata = @import("graven_testdata");
    const gpa = std.testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 400, 400);
    const body = try m.addStyle("Body", .{ .cap_height = 3 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 380 }, .style = body, .count = 1, .length = 4, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .tracks = &.{.{ .name = "title", .style = m.refFor(model.TextStyle, body) }} });
    const back = try m.addBackFace(card);
    _ = try m.addPrototypeTrack(back, .{ .name = "back title", .style = m.refFor(model.TextStyle, body) });
    const id = try m.addBuildSheet("Cards", card, deck);
    try m.addSheetRow(id, null, "Two");
    try m.setSheetCell(id, 1, 1, "One");
    try m.setSheetCell(id, 2, 1, "Two");
    const si = m.sheetIndex(id).?;
    const bc = for (0..m.sheets.items[si].gridCols()) |k| {
        if (std.mem.eql(u8, m.sheets.items[si].colName(k), "back title")) break k;
    } else return error.TestUnexpectedResult;
    try m.setSheetCell(id, 1, bc, "Starward");
    try m.setSheetCell(id, 2, bc, "Starward");
    try m.syncSheets();
    var labels: place.Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try place.solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try std.testing.expectEqual(2, s.backs.len);
    try std.testing.expect(s.back_labels.len >= 2);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const im = try imposed(a, &m, .{ .sheets = &.{m.refFor(model.LegendSheet, id)} }, &.{&s}, &.{}, &.{});
    try std.testing.expectEqual(2, im.pieces.len);
    try std.testing.expectEqual(1, im.sheets.len);
    const front = try sheetSide(a, im, 0, false);
    const rear = try sheetSide(a, im, 0, true);
    // Each piece's text inside its cell, front and back.
    for ([_]struct { pl: place.Placed, cells: []const impose.Cell }{ .{ .pl = front, .cells = im.sheets[0].cells }, .{ .pl = rear, .cells = im.sheets[0].backs } }) |side| {
        var n: usize = 0;
        for (side.pl.labels) |l| {
            const c = for (side.cells) |c| {
                if (c.tile == l.tile.?) break c;
            } else return error.TestUnexpectedResult;
            try std.testing.expect(l.box.x0 >= c.box.x0 - 1e-6 and l.box.x1 <= c.box.x1 + 1e-6);
            try std.testing.expect(l.box.y0 >= c.box.y0 - 1e-6 and l.box.y1 <= c.box.y1 + 1e-6);
            n += 1;
        }
        try std.testing.expect(n >= 2);
    }
    const files = try imposedFiles(a, &m, im, "Print", 0, &faces);
    try std.testing.expectEqual(2, files.len);
}

// Bed layout (plan 9) -------------------------------------------------

const bed_ = @import("bed.zig");
const art_ = @import("art.zig");

/// A copy a bed prints (plan 9): a piece a build sheet makes whose
/// prototype carries a 3D reference for its size, or a height (a flat
/// token: its outline extruded).
pub const BedPiece = struct {
    tile: model.TileId,
    /// Its name: its prototype's, its row's and its copy's.
    name: []const u8,
    /// Its meshes, each in one colour (`Part.piece` 0), its footprint's
    /// front left corner at the origin and its foot at z 0, as it is
    /// made (before any turn on the bed).
    parts: []const threemf.Part,
    w: f64,
    h: f64,
    /// Its colours, numbered in `Bed.colours`.
    colours: []const u32,
};

pub const Bed = struct {
    settings: bed_.Settings,
    pieces: []const BedPiece,
    plates: []const bed_.Plate,
    /// Pieces that fit no plate.
    skipped: []const usize,
    /// The colours used, by name, in the order first met.
    colours: []const []const u8,
};

/// The colour a bed piece prints in: its prototype's first colour slot
/// as its row sets it, else its 3D reference's, else the stock's.
fn pieceColour(a: Allocator, m: *const model.Model, tid: model.TileId, ref: ?model.Reference3d) Allocator.Error!art_.Color {
    const slots = try m.tileColours(a, tid);
    if (slots.len > 0) return slots[0].color;
    if (ref) |r| return r.colour;
    return .{ .r = 0xee, .g = 0xec, .b = 0xe6 };
}

/// Mesh `mesh` moved so its box's low corner is at the origin.
fn toOrigin(a: Allocator, mesh: threemf.Mesh) Allocator.Error!struct { mesh: threemf.Mesh, w: f64, h: f64 } {
    if (mesh.vertices.len == 0) return .{ .mesh = mesh, .w = 0, .h = 0 };
    var lo = mesh.vertices[0];
    var hi = mesh.vertices[0];
    for (mesh.vertices) |v| for (0..3) |k| {
        lo[k] = @min(lo[k], v[k]);
        hi[k] = @max(hi[k], v[k]);
    };
    const vs = try a.alloc([3]f64, mesh.vertices.len);
    for (vs, mesh.vertices) |*d, v| d.* = .{ v[0] - lo[0], v[1] - lo[1], v[2] - lo[2] };
    return .{ .mesh = .{ .vertices = vs, .triangles = mesh.triangles }, .w = hi[0] - lo[0], .h = hi[1] - lo[1] };
}

/// Mesh `mesh` turned `deg` degrees about the vertical.
fn turnedMesh(a: Allocator, mesh: threemf.Mesh, deg: f64) Allocator.Error!threemf.Mesh {
    if (deg == 0) return mesh;
    const r = deg * std.math.pi / 180;
    const c = @cos(r);
    const s = @sin(r);
    const vs = try a.alloc([3]f64, mesh.vertices.len);
    for (vs, mesh.vertices) |*d, v| d.* = .{ c * v[0] - s * v[1], s * v[0] + c * v[1], v[2] };
    return .{ .vertices = vs, .triangles = mesh.triangles };
}

/// Operation `op`'s bed (its `bed` set) on FDM printer `fdm`: the pieces
/// its build sheets make (as `placeds` lay them out), in their sheets'
/// and rows' order, laid out on plates. `ref_meshes` holds each of the
/// document's 3D references (by index) as a mesh, z up, mm; null where
/// it could not be read (its pieces left out).
pub fn bedOf(a: Allocator, m: *const model.Model, bl: manufacture.BedLayout, fdm: @import("process.zig").Fdm, placeds: []const *const place.Placed, ref_meshes: []const ?threemf.Mesh, tol: f64) !Bed {
    const Found = struct { sheet: usize, row: usize, copy: u32, piece: BedPiece };
    var found: std.ArrayList(Found) = .empty;
    var colour_names: std.ArrayList([]const u8) = .empty;
    for (placeds) |pl| for (pl.tiles) |pt| {
        if (pt.spacer or pt.grid != null) continue;
        const tile = m.tileConst(pt.id);
        if (tile.removed) continue;
        const made = tile.made orelse continue;
        const sk = for (bl.sheets, 0..) |x, k| {
            if (refId(x) == refId(made.sheet)) break k;
        } else continue;
        const si = m.sheetIndex(refId(made.sheet)) orelse continue;
        const sheet = m.sheets.items[si].*;
        const row = for (sheet.grid.items, 0..) |r, k| {
            if (r.id == made.row) break k;
        } else continue;
        const pk = m.protoIndex(tile.protoId()) orelse continue;
        const proto = m.prototypes.items[pk].*;
        var mesh: threemf.Mesh = undefined;
        var ref: ?model.Reference3d = null;
        if (proto.solidFor(tile.w, tile.h)) |so| {
            const ri = m.reference3dIndex(refId(so.reference)) orelse continue;
            ref = m.references3d.items[ri].*;
            mesh = (if (ri < ref_meshes.len) ref_meshes[ri] else null) orelse continue;
            mesh = try turnedMesh(a, mesh, so.turn + pt.turned());
        } else if (proto.depth) |d| {
            if (!(measure.mmOf(d) > 0)) continue;
            var best: ?art_.Shape = null;
            var best_area: f64 = -1;
            for (pt.shapes) |sh| {
                const sb = sh.outline.bounds();
                if (sb.width() * sb.height() > best_area) {
                    best_area = sb.width() * sb.height();
                    best = sh;
                }
            }
            const outline: geom.Region = if (best) |sh| sh.outline else try pt.bodyOutline(a);
            mesh = try threemf.prism(a, outline, 0, measure.mmOf(d), tol);
        } else continue;
        const at = try toOrigin(a, mesh);
        const color = try pieceColour(a, m, pt.id, ref);
        const cname = try std.fmt.allocPrint(a, "#{x:0>2}{x:0>2}{x:0>2}", .{ color.r, color.g, color.b });
        const ci: u32 = @intCast(for (colour_names.items, 0..) |c, k| {
            if (std.mem.eql(u8, c, cname)) break k;
        } else blk: {
            try colour_names.append(a, cname);
            break :blk colour_names.items.len - 1;
        });
        const title = sheet.gridCell(row + 1, 1);
        const name = try std.fmt.allocPrint(a, "{s} {s} {d}", .{ m.nameOf(proto), title, made.copy + 1 });
        const parts = try a.dupe(threemf.Part, &.{.{ .name = name, .colour = cname, .color = color, .mesh = at.mesh }});
        try found.append(a, .{ .sheet = sk, .row = row, .copy = made.copy, .piece = .{ .tile = pt.id, .name = name, .parts = parts, .w = at.w, .h = at.h, .colours = try a.dupe(u32, &.{ci}) } });
    };
    std.mem.sort(Found, found.items, {}, struct {
        fn lt(_: void, x: Found, y: Found) bool {
            if (x.sheet != y.sheet) return x.sheet < y.sheet;
            if (x.row != y.row) return x.row < y.row;
            return x.copy < y.copy;
        }
    }.lt);
    const pieces = try a.alloc(BedPiece, found.items.len);
    const items = try a.alloc(bed_.Item, found.items.len);
    for (found.items, pieces, items) |f, *p, *it| {
        p.* = f.piece;
        it.* = .{ .w = p.w, .h = p.h, .colours = p.colours };
    }
    // Pieces of a colour together, so plates change filament least.
    const order = try a.alloc(usize, items.len);
    for (order, 0..) |*o, i| o.* = i;
    std.mem.sort(usize, order, items, struct {
        fn lt(its: []const bed_.Item, x: usize, y: usize) bool {
            const cx = if (its[x].colours.len > 0) its[x].colours[0] else 0;
            const cy = if (its[y].colours.len > 0) its[y].colours[0] else 0;
            if (cx != cy) return cx < cy;
            return x < y;
        }
    }.lt);
    const sorted_pieces = try a.alloc(BedPiece, pieces.len);
    const sorted_items = try a.alloc(bed_.Item, items.len);
    for (order, sorted_pieces, sorted_items) |o, *p, *it| {
        p.* = pieces[o];
        it.* = items[o];
    }
    const settings: bed_.Settings = .{ .w = model.measure.mmOf(fdm.build[0]), .d = model.measure.mmOf(fdm.build[1]), .margin = measure.mmOf(bl.margin), .spacing = measure.mmOf(bl.spacing), .slots = fdm.slots };
    const got = try bed_.layout(a, settings, sorted_items);
    return .{ .settings = settings, .pieces = sorted_pieces, .plates = got.plates, .skipped = got.skipped, .colours = colour_names.items };
}

/// A generated object an operation prints: its mesh as its extension makes
/// it (in its own frame, faces with vertices of their own), a colour a
/// triangle, and the side of it on the bed.
pub const PrintedMesh = struct {
    name: []const u8,
    /// The operation that prints it, in the plan's order.
    op: usize,
    mesh: geom.TriMesh,
    colour: []const model.FabColour,
    bed: manufacture.BedSide,
    finish: manufacture.PrintFinish = .{},
    /// The slicer its file is for.
    reads: threemf.Reads = .parts,
};

/// `o` as 3MF, standing as it is printed, a mesh a colour.
pub fn objectFile(a: Allocator, o: PrintedMesh, meta: threemf.Meta) !File {
    const ps, const f = try objectParts(a, o);
    return .{
        .name = try std.fmt.allocPrint(a, "{d} {s}.3mf", .{ o.op + 1, try safe(a, o.name) }),
        // (Already finished: a mesh's finish needs no tolerance.)
        .data = try packedFile(a, o.name, ps, f, meta, o.reads),
        .op = o.op,
    };
}

/// `o`'s meshes, one a colour, standing as it is printed, finished; and
/// its finish.
fn objectParts(a: Allocator, o: PrintedMesh) !struct { []const threemf.Part, print_finish.Made } {
    const stands: fab.Standing = .ofMesh(o.mesh.pos, o.bed);
    const pos = try stands.points(a, o.mesh.pos);
    const f: print_finish.Made = if (o.finish.isSet()) try print_finish.ofMesh(a, o.finish, pos, o.mesh.tris, stands) else .{};
    var colours: std.ArrayList(model.FabColour) = .empty;
    var tris: std.ArrayList(std.ArrayList(u32)) = .empty;
    for (o.mesh.tris, o.colour) |t, c| {
        const k = for (colours.items, 0..) |x, k| {
            if (std.mem.eql(u8, x.name, c.name)) break k;
        } else new: {
            try colours.append(a, c);
            try tris.append(a, .empty);
            break :new colours.items.len - 1;
        };
        try tris.items[k].appendSlice(a, &t);
    }
    const parts = try a.alloc(threemf.Part, colours.items.len);
    for (parts, colours.items, tris.items) |*p, c, idx| {
        // (Only the vertices it has.)
        const xyz = try a.alloc(f32, 3 * idx.items.len);
        const own = try a.alloc(u32, idx.items.len);
        for (idx.items, own, 0..) |v, *to, i| {
            xyz[3 * i ..][0..3].* = pos[v];
            to.* = @intCast(i);
        }
        p.* = .{ .name = o.name, .colour = c.name, .color = c.color, .mesh = try threemf.weld(a, xyz, own, 1e-4) };
    }
    return .{ try finished(a, parts, f, threemf.default_tolerance), f };
}

test "a generated object as 3MF stands on the side it is printed on" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A corner of a cube, 5 up, its right angle at (1, 2, 5).
    const red: model.FabColour = .{ .name = "Red", .color = .{ .r = 255, .g = 0, .b = 0 } };
    var o: PrintedMesh = .{ .name = "Bin", .op = 1, .bed = .bottom, .colour = &.{ red, red, red, red }, .mesh = .{
        .pos = &.{ .{ 1, 2, 5 }, .{ 11, 2, 5 }, .{ 1, 22, 5 }, .{ 1, 2, 8 } },
        .tris = &.{ .{ 0, 2, 1 }, .{ 0, 1, 3 }, .{ 0, 3, 2 }, .{ 1, 2, 3 } },
    } };
    for ([_]manufacture.BedSide{ .bottom, .top }) |side| {
        o.bed = side;
        const f = try objectFile(a, o, .{});
        try std.testing.expectEqualStrings("2 Bin.3mf", f.name);
        const back = try @import("meshfile.zig").read3mf(a, f.data);
        try std.testing.expectEqual(4, back.pos.len);
        const b = back.bounds();
        try std.testing.expectApproxEqAbs(0, b.lo[2], 1e-4);
        try std.testing.expectApproxEqAbs(3, b.hi[2], 1e-4);
        // The tip is up, then down, over the corner it turns with.
        const tip: [3]f32 = if (side == .bottom) .{ 1, 2, 3 } else .{ 11, 2, 0 };
        const there = for (back.pos) |p| {
            if (@abs(p[0] - tip[0]) + @abs(p[1] - tip[1]) + @abs(p[2] - tip[2]) < 1e-3) break true;
        } else false;
        try std.testing.expect(there);
        // The same on a plate, where it is put.
        var pl: Plate = .{ .a = a };
        try pl.addObject(o, .{ .x = 100, .y = 50 });
        try pl.addObject(o, .{ .x = 200, .y = 50 });
        try std.testing.expectEqual(1, pl.colours.items.len);
        try std.testing.expectEqual(1, pl.parts.items[1].piece);
        const on = (try @import("meshfile.zig").read3mf(a, try pl.threeMf("Bed", .parts, 16))).bounds();
        try std.testing.expectApproxEqAbs(101, on.lo[0], 1e-4);
        try std.testing.expectApproxEqAbs(211, on.hi[0], 1e-4);
        try std.testing.expectApproxEqAbs(52, on.lo[1], 1e-4);
        // Still wound outwards.
        const vs = try a.alloc([3]f64, back.pos.len);
        for (vs, back.pos) |*d, p| d.* = .{ p[0], p[1], p[2] };
        try std.testing.expect(threemf.volume(.{ .vertices = vs, .triangles = back.tris }) > 0);
    }
}

/// Bed `b`'s files: one 3MF a plate, each copy an object of its own (its
/// meshes its components, in their colours) where the plate puts it.
pub fn bedFiles(a: Allocator, b: Bed, op_name: []const u8, k_op: usize, meta: threemf.Meta) ![]const File {
    var files: std.ArrayList(File) = .empty;
    const name = try safe(a, op_name);
    for (b.plates, 0..) |pl, k| {
        var parts: std.ArrayList(threemf.Part) = .empty;
        const names = try a.alloc([]const u8, pl.spots.len);
        for (pl.spots, 0..) |sp, n| {
            const pc = b.pieces[sp.item];
            names[n] = pc.name;
            for (pc.parts) |p| {
                var mesh = try turnedMesh(a, p.mesh, sp.turn);
                // Turned a quarter, its footprint runs back from -w.
                const dx = sp.box.x0 + (if (sp.turn != 0) pc.h else 0);
                const vs = try a.alloc([3]f64, mesh.vertices.len);
                for (vs, mesh.vertices) |*d, v| d.* = .{ v[0] + dx, v[1] + sp.box.y0, v[2] };
                mesh.vertices = vs;
                var q = p;
                q.mesh = mesh;
                q.piece = @intCast(n);
                try parts.append(a, q);
            }
        }
        const title = try std.fmt.allocPrint(a, "{s} plate {d}", .{ op_name, k + 1 });
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} plate {d}.3mf", .{ k_op + 1, name, k + 1 }), .data = try threemf.packageNamedMeta(a, title, parts.items, names, meta), .op = k_op });
    }
    return files.items;
}

test "a bed's plate as a 3MF: each copy where the plate puts it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cube: threemf.Mesh = .{
        .vertices = &.{ .{ 0, 0, 0 }, .{ 10, 0, 0 }, .{ 0, 20, 0 }, .{ 0, 0, 5 } },
        .triangles = &.{ .{ 0, 2, 1 }, .{ 0, 1, 3 }, .{ 0, 3, 2 }, .{ 1, 2, 3 } },
    };
    const pc: BedPiece = .{ .tile = .none, .name = "Rocket", .parts = &.{.{ .name = "Rocket", .colour = "#ff0000", .color = .{ .r = 255, .g = 0, .b = 0 }, .mesh = cube }}, .w = 10, .h = 20, .colours = &.{0} };
    const b: Bed = .{
        .settings = .{},
        .pieces = &.{ pc, pc },
        .plates = &.{.{ .spots = &.{ .{ .item = 0, .box = .{ .x0 = 5, .y0 = 5, .x1 = 15, .y1 = 25 } }, .{ .item = 1, .box = .{ .x0 = 20, .y0 = 5, .x1 = 40, .y1 = 15 }, .turn = 90 } }, .colours = &.{0} }},
        .skipped = &.{},
        .colours = &.{"#ff0000"},
    };
    const files = try bedFiles(a, b, "Pieces", 0, .{});
    try std.testing.expectEqual(1, files.len);
    const back = try @import("meshfile.zig").read3mf(a, files[0].data);
    try std.testing.expectEqual(8, back.tris.len);
    const bx = back.bounds();
    try std.testing.expectApproxEqAbs(5, bx.lo[0], 1e-4);
    try std.testing.expectApproxEqAbs(40, bx.hi[0], 1e-4);
    try std.testing.expectApproxEqAbs(25, bx.hi[1], 1e-4);
}

/// How thick a board's solder mask and copper show in a 3D view, mm: real
/// ones are 0.01 to 0.035, too thin to see edge on at a panel's scale.
pub const board_skin = 0.035;

/// Part `panel`'s `steps` (as `fab.madeBy` gives them) as a board looks
/// in a 3D view, when its material is a board under solder mask: the
/// board its core (FR-4, seen at the edges and in the holes) under a skin
/// of mask on both faces, and each plated hole a copper barrel through it
/// with a ring on both faces (`Pcb.plated_ring`). Other parts' steps are
/// returned as they are. The files are made from the steps themselves.
pub fn pcbLook(a: Allocator, m: *const model.Model, mp: manufacture.Plan, panel: usize, placed: *const place.Placed, steps: []const fab.Step) ![]const fab.Step {
    const pn = m.panels.items[panel].*;
    const pt = mp.part(pn.id) orelse return steps;
    const mi = m.materialIndex(refId(pt.material)) orelse return steps;
    const mat = m.materials.items[mi].material;
    if (mat.surface != .solder_mask or mat.finishes.len == 0) return steps;
    const mask = mat.finishes[0];
    const core = mat.core orelse return steps;
    var ring: f64 = 1.0;
    for (mp.operations) |op| if (m.profileById(refId(op.process))) |pf| if (pf.params == .pcb) {
        ring = model.measure.mmOf(pf.params.pcb.plated_ring);
    };
    const copper = (try manufacture.results(a, .pcb, mat))[1];
    var out: std.ArrayList(fab.Step) = .empty;
    var board: ?fab.Step = null;
    for (steps) |st| {
        const l = pn.part.fab.layers[st.layer];
        if (st.op == .add and l.source == .edge and std.mem.eql(u8, st.op.add.name, mask.name)) {
            board = st;
            var c = st;
            c.op = .{ .add = core };
            try out.append(a, c);
            var bottom = st;
            bottom.z1 = st.z0 + board_skin;
            try out.append(a, bottom);
            var top = st;
            top.z0 = st.z1 - board_skin;
            try out.append(a, top);
            continue;
        }
        try out.append(a, st);
    }
    const b = board orelse return out.items;
    var holes: std.ArrayList(geom.Region) = .empty;
    for (placed.art) |pa| {
        if (!pa.cutout or pa.index >= pn.content.art.items.len) continue;
        if (!std.mem.eql(u8, m.fillFinish(pn.content.art.items[pa.index].name), manufacture.pcb_plated)) continue;
        for (pa.shapes) |sh| try holes.append(a, sh.outline);
    }
    if (holes.items.len == 0) return out.items;
    const tol = 0.01;
    var barrels: std.ArrayList(geom.Region) = .empty;
    var rings: std.ArrayList(geom.Region) = .empty;
    for (holes.items) |h| {
        try barrels.append(a, try geom.grow.grow(a, h, board_skin, tol));
        try rings.append(a, try geom.grow.grow(a, h, ring, tol));
    }
    const layer = b.layer;
    try out.append(a, .{ .layer = layer, .pieces = barrels.items, .z0 = b.z0 - board_skin, .z1 = b.z1 + board_skin, .op = .{ .add = copper } });
    try out.append(a, .{ .layer = layer, .pieces = rings.items, .z0 = b.z1, .z1 = b.z1 + board_skin, .op = .{ .add = copper } });
    try out.append(a, .{ .layer = layer, .pieces = rings.items, .z0 = b.z0 - board_skin, .z1 = b.z0, .op = .{ .add = copper } });
    try out.append(a, .{ .layer = layer, .pieces = holes.items, .z0 = b.z0 - 2 * board_skin, .z1 = b.z1 + 2 * board_skin, .op = .subtract });
    return out.items;
}

// The whole plan ---------------------------------------------------------------

/// A plan's prints (`printsOf`), each as 3MF and then as solids, given to
/// `to`, which has of `each`'s
///
///     check, file and failed, and
///     rounder() ?Rounder
///     solids(body, part name, file stem) E!void   // for STEP
///
/// `scratch` as `each`'s.
pub fn eachPrint(scratch: *std.heap.ArenaAllocator, prints: []const Print, to: anytype) @TypeOf(to.*).Error!void {
    const a = scratch.allocator();
    for (prints) |p| {
        defer _ = scratch.reset(.retain_capacity);
        try to.check();
        const f = p.threeMf(a, to.rounder()) catch {
            // (Told to stop, it is not that it cannot be made.)
            try to.check();
            try to.failed(p.name);
            continue;
        };
        try to.file(f);
        const body = p.body(a) catch {
            try to.failed(p.name);
            continue;
        };
        if (body.slabs.len > 0) try to.solids(body, p.name, p.stem);
    }
}

/// Plan `mp`'s files but its parts' prints (`eachPrint`), one after another
/// given to `to`:
///
///     check() E!void                       // between one piece of work and the next
///     file(File) E!void
///     failed(what) E!void                  // what could not be made
///     references(tolerance) E![]const ?threemf.Mesh   // `bedOf`'s, where a bed is laid out
///
/// `placed` is the document laid out, by `Model.parentSlot`, in `faces`.
/// `scratch` holds what is given and is emptied after each part and
/// operation.
pub fn each(scratch: *std.heap.ArenaAllocator, m: *const model.Model, mp: manufacture.Plan, placed: []const place.Placed, faces: []const *font.Face, to: anytype) @TypeOf(to.*).Error!void {
    const a = scratch.allocator();
    for (mp.parts) |pt| {
        defer _ = scratch.reset(.retain_capacity);
        try to.check();
        const panel = m.panelIndex(refId(pt.panel)) orelse continue;
        const files = drawings(a, m, mp, panel, &placed[m.parentSlot(.{ .panel = panel })], faces) catch {
            try to.failed(m.nameOf(m.panels.items[panel]));
            continue;
        };
        for (files) |f| try to.file(f);
    }
    for (mp.operations, 0..) |op, k| {
        defer _ = scratch.reset(.retain_capacity);
        try to.check();
        // (Its generated objects are `objectFile`'s.)
        // Pieces laid out on sheets (plan 5): each sheet's sides, and a
        // cutter's cuts.
        if (op.impose != null) sheets: {
            const im = (imposedOf(a, m, mp, k, placed) catch null) orelse break :sheets;
            const files = imposedFiles(a, m, im, op.name, k, faces) catch {
                try to.failed(op.name);
                break :sheets;
            };
            for (files) |f| try to.file(f);
        }
        // Pieces laid out on an FDM printer's bed (plan 9): a 3MF a plate.
        if (op.bed != null) bed: {
            const b = (bedOfOp(a, m, mp, k, placed, try to.references(mp.tolerance)) catch null) orelse break :bed;
            const files = bedFiles(a, b, op.name, k, threemfMeta(a, m) catch .{}) catch {
                try to.failed(op.name);
                break :bed;
            };
            for (files) |f| try to.file(f);
        }
    }
}

/// Plan `mp`'s operation `k`'s imposition over the document laid out as
/// `placed` (by `Model.parentSlot`); null when it imposes nothing.
pub fn imposedOf(a: Allocator, m: *const model.Model, mp: manufacture.Plan, k: usize, placed: []const place.Placed) Allocator.Error!?Imposed {
    if (k >= mp.operations.len) return null;
    const imp = mp.operations[k].impose orelse return null;
    const by_panel = try a.alloc(?*const place.Placed, m.panels.items.len);
    for (by_panel, 0..) |*o, i| o.* = placedAt(m, placed, .{ .panel = i });
    // An article's pages (plan 10), by page.
    var pages: []?*const place.Placed = &.{};
    if (imp.article.obj() != null) {
        const spaces = m.articlePages(a, refId(imp.article)) catch &.{};
        pages = try a.alloc(?*const place.Placed, spaces.len);
        for (spaces, pages) |sp, *pp| pp.* = if (sp) |si| placedAt(m, placed, .{ .space = si }) else null;
    }
    return try imposed(a, m, imp, try allPlaced(a, m, placed), by_panel, pages);
}

/// Plan `mp`'s operation `k`'s bed (see `bedOf`); null when it has none or
/// its process is not an FDM printer.
pub fn bedOfOp(a: Allocator, m: *const model.Model, mp: manufacture.Plan, k: usize, placed: []const place.Placed, ref_meshes: []const ?threemf.Mesh) !?Bed {
    if (k >= mp.operations.len) return null;
    const bl = mp.operations[k].bed orelse return null;
    const pr = m.profileById(refId(mp.operations[k].process)) orelse return null;
    const fdm = switch (pr.params) {
        .fdm => |f| f,
        else => return null,
    };
    return try bedOf(a, m, bl, fdm, try allPlaced(a, m, placed), ref_meshes, mp.tolerance);
}

fn placedAt(m: *const model.Model, placed: []const place.Placed, p: model.Parent) ?*const place.Placed {
    if (!m.hasParent(p)) return null;
    const k = m.parentSlot(p);
    return if (k < placed.len) &placed[k] else null;
}

/// Every workspace's, then every panel's.
fn allPlaced(a: Allocator, m: *const model.Model, placed: []const place.Placed) Allocator.Error![]const *const place.Placed {
    var out: std.ArrayList(*const place.Placed) = .empty;
    for (0..m.spaces.items.len) |i| if (placedAt(m, placed, .{ .space = i })) |pl| try out.append(a, pl);
    for (0..m.panels.items.len) |i| if (placedAt(m, placed, .{ .panel = i })) |pl| try out.append(a, pl);
    return out.items;
}

/// The document's metadata in 3MF's names (Mnemopyx, 2026-12-21): authors
/// as the Designer, the licence and its URL as the LicenseTerms, dates as
/// ISO 8601 days.
pub fn threemfMeta(a: Allocator, m: *const model.Model) Allocator.Error!threemf.Meta {
    const md = m.metadata;
    const terms = if (md.licence.len > 0 and md.licence_url.len > 0)
        try std.fmt.allocPrint(a, "{s} ({s})", .{ md.licence, md.licence_url })
    else if (md.licence.len > 0) md.licence else md.licence_url;
    return .{
        .title = md.title,
        .designer = try std.mem.join(a, "; ", md.authors),
        .description = md.description,
        .license_terms = terms,
        .creation_date = try isoDay(a, md.created),
        .modification_date = try isoDay(a, md.modified),
    };
}

/// Unix seconds as `2026-12-21` (empty for 0).
pub fn isoDay(a: Allocator, t: i64) Allocator.Error![]const u8 {
    if (t <= 0) return "";
    const es: std.time.epoch.EpochSeconds = .{ .secs = @intCast(t) };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    return std.fmt.allocPrint(a, "{d:0>4}-{d:0>2}-{d:0>2}", .{ yd.year, md.month.numeric(), md.day_index + 1 });
}

test "a finish: the whole, a side, a drawn area; for each slicer, right way up and turned over" {
    const gpa = std.testing.allocator;
    const expect = std.testing.expect;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = measure.mm(40), .h = measure.mm(24) }, .{ .x = 0, .y = 0 });
    const holes = try m.addSketchSpace("Places");
    _ = try m.editSketch(holes, .{ .circle = .{ .c = .{ .x = 32, .y = 12 }, .r = 4 } });
    const area = try m.addSketchSpace("Area");
    _ = try m.editSketch(area, .{ .circle = .{ .c = .{ .x = 14, .y = 12 }, .r = 8 } });
    const grey: model.FabOp = .{ .add = .{ .name = "grey", .color = .hex("#808080") } };
    var layers = [_]model.FabLayer{
        .{ .name = "Pad", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = measure.mm(6), .op = grey },
        .{ .name = "Hole", .source = .{ .sketch = m.refFor(model.SketchItem, m.sketches.items[holes].id) }, .op = .subtract },
    };
    try m.setPanelFab(plate, .{ .thickness = model.lengthMm(6), .layers = &layers });
    const id = m.panels.items[plate].id;
    try m.setSketchSupport(area, .{ .panel = m.refFor(model.Face, id), .face = .{ .top = true } });
    const fdm = try m.addProcess(model.process.builtin("Generic FDM, 0.4 mm nozzle").?);
    var labels: place.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const left: print_finish.Spot = .{ .where = .{ .face = .{ .at = .{ 0, 10, 3 }, .normal = .{ -1, 0, 0 } } }, .look = .{ .sides = .fuzzy } };
    const top: print_finish.Spot = .{ .where = .{ .face = .{ .at = .{ 2, 2, 6 }, .normal = .{ 0, 0, 1 } } }, .look = .{ .top = .concentric } };
    const drawn: print_finish.Spot = .{ .where = .{ .area = m.refFor(model.SketchItem, m.sketches.items[area].id) }, .look = .{ .top = .concentric, .ironing = .top } };
    const gone: print_finish.Spot = .{ .where = .{ .face = .{ .at = .{ 50, 10, 3 }, .normal = .{ -1, 0, 0 } } }, .look = .{ .sides = .fuzzy } };
    var smooth = left;
    smooth.look.sides = .smooth;
    const all: print_finish.Look = .{ .sides = .fuzzy, .top = .concentric, .ironing = .topmost };
    const cases = [_]struct { name: []const u8, finish: manufacture.PrintFinish }{
        .{ .name = "plain", .finish = .{} },
        .{ .name = "whole", .finish = .{ .look = all, .fuzz_depth = measure.mm(0.4), .fuzz_spacing = measure.mm(0.6) } },
        .{ .name = "side", .finish = .{ .spots = &.{ left, gone } } },
        .{ .name = "all-but-side", .finish = .{ .look = .{ .sides = .fuzzy }, .spots = &.{smooth} } },
        .{ .name = "area", .finish = .{ .spots = &.{drawn} } },
        .{ .name = "top", .finish = .{ .spots = &.{top} } },
    };
    const to = @import("graven_platform").env("GRAVEN_FINISH_OUT");
    for (cases) |c| for ([_]manufacture.BedSide{ .bottom, .top }) |side| for ([_]threemf.Reads{ .parts, .ranges }) |reads| {
        const mp: manufacture.Plan = .{
            .name = "Make",
            .slicing = .{ .slicer = if (reads == .ranges) .prusa else .bambu },
            .parts = &.{.{ .panel = m.refFor(model.Face, id), .bed = side, .finish = c.finish }},
            .operations = &.{.{ .name = "Print", .process = m.refFor(model.Process, fdm), .targets = &.{
                .{ .panel = m.refFor(model.Face, id), .layer = "Pad" },
                .{ .panel = m.refFor(model.Face, id), .layer = "Hole" },
            } }},
        };
        const p = try (try printOf(a, &m, mp, plate, &placed, &.{})).?.own(a);
        var pl: Plate = .{ .a = a };
        try pl.addPrint(p, .{ .x = 105, .y = 115 }, null);
        const bytes = try pl.threeMf("Finish", reads, 4);
        if (to) |dir| if (side == .bottom or c.finish.spots.len > 0) try std.Io.Dir.cwd().writeFile(std.testing.io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}/{s}-{s}-{s}.3mf", .{ dir, c.name, @tagName(side), @tagName(reads) }), .data = bytes });
        const marks = std.mem.count(u8, bytes, "fuzzy_skin=\"4\"");
        const has = struct {
            fn f(b: []const u8, s: []const u8) bool {
                return std.mem.indexOf(u8, b, s) != null;
            }
        }.f;
        const file = (try p.threeMf(a, null)).data;
        try expect(has(file, "Metadata/") == p.finish.isSet());
        if (std.mem.eql(u8, c.name, "whole")) {
            try expect(marks == 0);
            try expect(has(bytes, "key=\"fuzzy_skin\" value=\"external\""));
            try expect(has(bytes, if (reads == .ranges) "key=\"fuzzy_skin_point_dist\" value=\"0.600\"" else "key=\"fuzzy_skin_point_distance\" value=\"0.600\""));
        } else if (std.mem.eql(u8, c.name, "side")) {
            // The wall's two triangles, on the side it stands on.
            try std.testing.expectEqual(2, marks);
            try std.testing.expectEqualSlices(print_finish.Found, &.{ .yes, .gone }, p.finish.found);
            const x = p.finish.walls[0].wall.layers.segments[0].start().x;
            try std.testing.expectApproxEqAbs(@as(f64, if (side == .top) 40 else 0), x, 1e-9);
        } else if (std.mem.eql(u8, c.name, "all-but-side")) {
            // The three others' (the hole's left smooth).
            try std.testing.expectEqual(6, marks);
            try expect(has(bytes, "key=\"fuzzy_skin\" value=\"none\""));
        } else if (std.mem.eql(u8, c.name, "area") or std.mem.eql(u8, c.name, "top")) {
            // Nothing to finish with that side on the bed.
            try std.testing.expectEqual(@as(print_finish.Found, if (side == .top) .down else .yes), p.finish.found[0]);
            try std.testing.expectEqual(@as(usize, if (side == .top) 0 else 1), p.finish.modifiers.len);
            if (side == .top) continue;
            try expect(has(bytes, if (reads == .ranges) "ParameterModifier" else "modifier_part"));
            const r = p.finish.modifiers[0].shape.prism;
            const disc = std.math.pi * 64.0;
            try std.testing.expectApproxEqAbs(@as(f64, if (std.mem.eql(u8, c.name, "area")) disc else 40 * 24 - std.math.pi * 16.0), r.outline.signedArea(), 1e-6);
        }
    };
}
