//! The beds of a plan's machines, and where its parts stand on them
//! (Mnemopyx, 2026-12-28, "show the machine bed in 3D with the parts placed
//! on it"): each part on the bed of the first machine that works on it.
//! Parts lie as the canvas has them; those a bed does not hold together
//! stand on beds side by side (`layout.bed.stand`), and those cut from or
//! printed on sheets of a size the plan says, on a bed for each sheet.
//! Derived, for the plan's views from above and in 3D alike; and what goes
//! past a machine's bed, its build height or a sheet (`findLimits`; Mnemopyx,
//! 2026-12-28: "most plans will have a printbed size/volume limit, with
//! printing on substrate having a sheet size").

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const gen_objects = @import("gen_objects.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const programs = @import("programs.zig");
const sequence = @import("sequence.zig");
const props3d = @import("view3d/props.zig");
const words = @import("words.zig");
const occt3d = @import("graven_occt3d");
const geom = layout.geom;
const manufacture = layout.model.manufacture;
const process = layout.model.process;
const ObjectId = layout.model.ObjectId;
const refId = layout.model.refId;
const mm = layout.model.measure.mmOf;

/// A machine's bed, mm: across, deep, and how high it makes things (0: it
/// works on flat sheets).
pub const Size = struct { w: f64, d: f64, high: f64 = 0 };

pub fn sizeOf(p: process.Params) ?Size {
    return switch (p) {
        .fdm => |x| .{ .w = mm(x.build[0]), .d = mm(x.build[1]), .high = mm(x.build[2]) },
        inline .laser_cut, .laser_engrave, .waterjet, .print => |x| .{ .w = mm(x.bed[0]), .d = mm(x.bed[1]) },
        .blade_cut => |x| .{ .w = mm(x.mat[0]), .d = mm(x.mat[1]) },
        .pcb => null,
    };
}

pub const Bed = struct {
    /// The operation whose machine it is.
    op: usize,
    box: geom.Box,
    size: Size,
    fits: bool,
    /// The sheet on it, when the plan says how large it is, and whether the
    /// parts lie within it.
    sheet: ?geom.Box = null,
    in_sheet: bool = true,
    /// Of what material that is.
    material: ObjectId = .none,
    /// The parts and objects on it.
    on: []const ObjectId,
};

pub const Beds = struct {
    beds: []const Bed = &.{},
    moved: []const Moved = &.{},

    const Moved = struct { id: ObjectId, by: geom.Point };

    /// How far part or object `id` stands from where the canvas has it.
    pub fn by(b: Beds, id: ObjectId) geom.Point {
        for (b.moved) |x| if (x.id == id) return x.by;
        return .{ .x = 0, .y = 0 };
    }

    /// What they cover.
    pub fn extent(b: Beds) geom.Box {
        var all = geom.Box.empty;
        for (b.beds) |x| all = all.join(x.box);
        return all;
    }

    pub fn holding(b: Beds, id: ObjectId) ?Bed {
        for (b.beds) |x| for (x.on) |o| if (o == id) return x;
        return null;
    }
};

/// Plan `plan`'s beds (the frame's memory).
pub fn of(plan: manufacture.Plan) Beds {
    return find(dvui.currentWindow().arena(), plan) catch .{};
}

fn find(a: std.mem.Allocator, plan: manufacture.Plan) !Beds {
    const m = &doc.state.model;
    var beds: std.ArrayList(Bed) = .empty;
    var moved: std.ArrayList(Beds.Moved) = .empty;
    var taken: std.ArrayList(geom.Box) = .empty;
    for (plan.operations, 0..) |op, k| {
        const pr = m.profileById(refId(op.process)) orelse continue;
        const size = sizeOf(pr.params) orelse continue;
        var ids: std.ArrayList(ObjectId) = .empty;
        var boxes: std.ArrayList(geom.Box) = .empty;
        // The material of each, where a sheet of it lies on the bed.
        var of_what: std.ArrayList(ObjectId) = .empty;
        const Add = struct {
            fn f(al: std.mem.Allocator, had: []const Bed, is: *std.ArrayList(ObjectId), bs: *std.ArrayList(geom.Box), id: ObjectId, box: geom.Box) !void {
                if ((Beds{ .beds = had }).holding(id) != null or std.mem.indexOfScalar(ObjectId, is.items, id) != null) return;
                try is.append(al, id);
                try bs.append(al, box);
            }
        };
        for (op.targets) |t| if (m.panelIndex(refId(t.panel))) |pi| try Add.f(a, beds.items, &ids, &boxes, m.panels.items[pi].id, app.panelBox(pi));
        for (op.objects) |o| if (m.generatedPtr(refId(o.object))) |g| if (gen_objects.genCache(g.*)) |gc|
            try Add.f(a, beds.items, &ids, &boxes, g.id, .{ .x0 = g.at.x + gc.box.x0, .y0 = g.at.y + gc.box.y0, .x1 = g.at.x + gc.box.x1, .y1 = g.at.y + gc.box.y1 });
        for (ids.items) |id| try of_what.append(a, if (pr.kind().takesSheets()) materialOf(plan, id) else .none);
        for (of_what.items, 0..) |mat, first| {
            if (std.mem.indexOfScalar(ObjectId, of_what.items[0..first], mat) != null) continue;
            // Those of one material, a sheet of it to a bed.
            var which: std.ArrayList(usize) = .empty;
            var its: std.ArrayList(geom.Box) = .empty;
            for (of_what.items, 0..) |x, i| if (x == mat) {
                try which.append(a, i);
                try its.append(a, boxes.items[i]);
            };
            const settings: layout.bed.Settings = .{ .w = size.w, .d = size.d, .margin = 0 };
            const stands = if (plan.stockOf(mat)) |st| try layout.bed.standOnSheets(a, settings, st.size(), its.items, taken.items) else try layout.bed.stand(a, settings, its.items, taken.items);
            for (stands) |s| {
                const on = try a.alloc(ObjectId, s.items.len);
                for (s.items, on) |i, *o| {
                    o.* = ids.items[which.items[i]];
                    if (s.by.x != 0 or s.by.y != 0) try moved.append(a, .{ .id = o.*, .by = s.by });
                }
                try beds.append(a, .{ .op = k, .box = s.bed, .size = size, .fits = s.fits, .on = on, .sheet = s.sheet, .in_sheet = s.in_sheet, .material = mat });
                try taken.append(a, if (s.sheet) |sh| s.bed.join(sh) else s.bed);
            }
        }
    }
    return .{ .beds = beds.items, .moved = moved.items };
}

/// Part `pi` of plan `plan`'s origin, and its box, where it stands.
pub fn origin(b: Beds, pi: usize) geom.Point {
    const o = app.panelOrigin(pi);
    const by = b.by(doc.state.model.panels.items[pi].id);
    return .{ .x = o.x + by.x, .y = o.y + by.y };
}

pub fn boxOf(b: Beds, pi: usize) geom.Box {
    const x = app.panelBox(pi);
    const by = b.by(doc.state.model.panels.items[pi].id);
    return .{ .x0 = x.x0 + by.x, .y0 = x.y0 + by.y, .x1 = x.x1 + by.x, .y1 = x.y1 + by.y };
}

fn materialOf(plan: manufacture.Plan, panel: ObjectId) ObjectId {
    return if (plan.part(panel)) |pt| refId(pt.material) else .none;
}

/// Which of `plan`'s materials it needs sheets of: its parts' that a machine
/// taking sheets works on, in order.
pub fn sheetMaterials(a: std.mem.Allocator, plan: manufacture.Plan) ![]const ObjectId {
    const m = &doc.state.model;
    var out: std.ArrayList(ObjectId) = .empty;
    for (plan.parts) |pt| {
        const mat = refId(pt.material);
        const mi = m.materialIndex(mat) orelse continue;
        if (m.materials.items[mi].material.form != .sheet or std.mem.indexOfScalar(ObjectId, out.items, mat) != null) continue;
        const on = for (plan.operations, 0..) |op, k| {
            const pr = m.profileById(refId(op.process)) orelse continue;
            if (pr.kind().takesSheets() and plan.touches(k, refId(pt.panel))) break true;
        } else false;
        if (on) try out.append(a, mat);
    }
    return out.items;
}

/// What of `plan` goes past the limits of its machines and sheets: each part
/// and object against every machine that works on it, each sheet against the
/// machines that take it, and the parts against their sheets.
pub fn findLimits(a: std.mem.Allocator, plan: manufacture.Plan) ![]const manufacture.Warning {
    const m = &doc.state.model;
    var out: std.ArrayList(manufacture.Warning) = .empty;
    for (plan.operations, 0..) |op, k| {
        const pr = m.profileById(refId(op.process)) orelse continue;
        const size = sizeOf(pr.params) orelse continue;
        const room: [3]f64 = .{ size.w, size.d, if (size.high > 0) size.high else std.math.inf(f64) };
        var seen: std.ArrayList(ObjectId) = .empty;
        for (op.targets) |t| {
            const id = refId(t.panel);
            const pi = m.panelIndex(id) orelse continue;
            if (std.mem.indexOfScalar(ObjectId, seen.items, id) != null) continue;
            try seen.append(a, id);
            const b = app.panelBox(pi);
            try past(a, &out, k, id, .{ b.width(), b.height(), mesh_jobs.planHeight(plan.id, id) orelse m.panels.items[pi].part.fab.thicknessMm() }, room);
        }
        for (op.objects) |o| {
            const g = m.generatedPtr(refId(o.object)) orelse continue;
            const b = (gen_objects.genCache(g.*) orelse continue).box;
            try past(a, &out, k, g.id, .{ b.width(), b.height(), mesh_jobs.planHeight(plan.id, g.id) orelse 0 }, room);
        }
        // Its sheets on its bed.
        if (pr.kind().takesSheets()) for (try sheetMaterials(a, plan)) |mat| {
            const st = plan.stockOf(mat) orelse continue;
            const takes = for (seen.items) |id| {
                if (materialOf(plan, id) == mat) break true;
            } else false;
            const sz = st.size();
            if (takes and manufacture.fits(.{ sz[0], sz[1], 0 }, room) == .too_big) try out.append(a, .{ .kind = .sheet_too_big, .operation = k, .layer = m.materials.items[m.materialIndex(mat).?].material.name, .size = .{ sz[0], sz[1], 0 }, .room = room });
        };
        if (op.impose) |imp| {
            const sz: [3]f64 = .{ mm(imp.media.w), mm(imp.media.h), 0 };
            if (manufacture.fits(sz, room) == .too_big) try out.append(a, .{ .kind = .sheet_too_big, .operation = k, .layer = imp.media.name, .size = sz, .room = room });
        }
    }
    for (of(plan).beds) |b| if (b.sheet) |sh| if (!b.in_sheet and b.on.len > 0) try out.append(a, .{
        .kind = .off_sheet,
        .operation = b.op,
        .panel = b.on[0],
        .layer = m.materials.items[m.materialIndex(b.material) orelse continue].material.name,
        .room = .{ sh.width(), sh.height(), 0 },
    });
    return out.items;
}

fn past(a: std.mem.Allocator, out: *std.ArrayList(manufacture.Warning), k: usize, id: ObjectId, size: [3]f64, room: [3]f64) !void {
    const kind: @FieldType(manufacture.Warning, "kind") = switch (manufacture.fits(size, room)) {
        .yes => return,
        .turned => .only_turned,
        .too_big => .too_big,
        .too_tall => .too_tall,
    };
    try out.append(a, .{ .kind = kind, .operation = k, .panel = id, .size = size, .room = room });
}

/// The first of `findLimits` that stops the plan being made, in words, and how
/// many more there are; null: none.
pub fn describeTrouble(plan: manufacture.Plan) ?[]const u8 {
    const all = findLimits(dvui.currentWindow().arena(), plan) catch return null;
    var first: ?manufacture.Warning = null;
    var more: usize = 0;
    for (all) |w| if (stops(w)) {
        if (first == null) first = w else more += 1;
    };
    var buf: [400]u8 = undefined;
    const text = app.warningText(&buf, first orelse return null);
    return if (more == 0) words.fmt("{s}", .{text}) else words.fmt("{s} (And {d} more.)", .{ text, more });
}

/// Whether what `w` says stops a part being made as it is (turning one a
/// quarter does not).
pub fn stops(w: manufacture.Warning) bool {
    return switch (w.kind) {
        .too_big, .too_tall, .off_sheet, .sheet_too_big => true,
        else => false,
    };
}

pub const plate: dvui.Color = .{ .r = 0x74, .g = 0x78, .b = 0x80 };
const grid_line: dvui.Color = .{ .r = 0x86, .g = 0x8a, .b = 0x92 };
const grid_strong: dvui.Color = .{ .r = 0xa8, .g = 0xac, .b = 0xb4 };
const sheet_line: dvui.Color = .{ .r = 0xf0, .g = 0xf0, .b = 0xf0 };
const wrong: dvui.Color = .{ .r = 0xe0, .g = 0x20, .b = 0x1b };

/// A bed over `b`, its foot at `z`, in 3D: a plate with a line each
/// centimetre, a stronger one each five. From underneath (`under`), its
/// lines alone, so what stands on it is seen.
pub fn stand(props: *props3d.Props, b: geom.Box, z: f64, fits: bool, under: bool) void {
    add(props, b, z, fits, under) catch {};
}

fn add(props: *props3d.Props, b: geom.Box, z: f64, fits: bool, under: bool) !void {
    const top = z - 0.03;
    if (!under) {
        const foot = z - 3;
        const c = [4][2]f64{ .{ b.x0, b.y0 }, .{ b.x1, b.y0 }, .{ b.x1, b.y1 }, .{ b.x0, b.y1 } };
        try props.quad(.{ .{ c[0][0], c[0][1], top }, .{ c[1][0], c[1][1], top }, .{ c[2][0], c[2][1], top }, .{ c[3][0], c[3][1], top } }, plate);
        for (0..4) |i| {
            const p = c[i];
            const q = c[(i + 1) % 4];
            try props.quad(.{ .{ p[0], p[1], foot }, .{ q[0], q[1], foot }, .{ q[0], q[1], top }, .{ p[0], p[1], top } }, plate);
        }
    }
    const Lines = struct {
        fn run(ps: *props3d.Props, bx: geom.Box, at: f64, across: bool) !void {
            const n: usize = @intFromFloat(@max(0, @floor(((if (across) bx.width() else bx.height()) - 0.01) / 10)));
            for (1..n + 1) |i| {
                const o = 10 * @as(f64, @floatFromInt(i));
                const colour = if (i % 5 == 0) grid_strong else grid_line;
                if (across) try ps.line(.{ bx.x0 + o, bx.y0, at }, .{ bx.x0 + o, bx.y1, at }, colour) else try ps.line(.{ bx.x0, bx.y0 + o, at }, .{ bx.x1, bx.y0 + o, at }, colour);
            }
        }
    };
    try Lines.run(props, b, top, true);
    try Lines.run(props, b, top, false);
    const edge = if (fits) grid_strong else wrong;
    try props.line(.{ b.x0, b.y0, top }, .{ b.x1, b.y0, top }, edge);
    try props.line(.{ b.x1, b.y0, top }, .{ b.x1, b.y1, top }, edge);
    try props.line(.{ b.x1, b.y1, top }, .{ b.x0, b.y1, top }, edge);
    try props.line(.{ b.x0, b.y1, top }, .{ b.x0, b.y0, top }, edge);
}

/// What a view of `plan`, built as `ms`, first looks at: its parts and what
/// sheets they come away from, with the beds they stand on, where those are not so much bigger that the parts would be lost.
pub fn framed(all: Beds, plan: manufacture.Plan, ms: occt3d.Mesh) occt3d.Mesh {
    var lo: [3]f32 = @splat(std.math.inf(f32));
    var hi: [3]f32 = @splat(-std.math.inf(f32));
    for (ms.pos) |p| for (0..3) |k| {
        lo[k] = @min(lo[k], p[k]);
        hi[k] = @max(hi[k], p[k]);
    };
    if (sequence.reach(plan)) |r| for (0..3) |k| {
        lo[k] = @min(lo[k], @as(f32, @floatCast(r[0][k])));
        hi[k] = @max(hi[k], @as(f32, @floatCast(r[1][k])));
    };
    if (!(hi[0] >= lo[0])) return ms;
    const e = all.extent();
    if (e.isEmpty()) return .{ .pos = dvui.currentWindow().arena().dupe([3]f32, &.{ lo, hi }) catch return ms };
    if (@max(e.width(), e.height()) > 2.5 * @max(hi[0] - lo[0], hi[1] - lo[1])) return .{ .pos = dvui.currentWindow().arena().dupe([3]f32, &.{ lo, hi }) catch return ms };
    const box = dvui.currentWindow().arena().dupe([3]f32, &.{ lo, hi, .{ @floatCast(e.x0), @floatCast(e.y0), 0 }, .{ @floatCast(e.x1), @floatCast(e.y1), 0 } }) catch return ms;
    return .{ .pos = box };
}

/// What a printer builds in, `high` over its bed `b`: its corners and its
/// top, as lines; red where something is taller.
fn volume(props: *props3d.Props, b: geom.Box, high: f64, fits: bool) !void {
    const colour = if (fits) grid_line else wrong;
    const c = [4][2]f64{ .{ b.x0, b.y0 }, .{ b.x1, b.y0 }, .{ b.x1, b.y1 }, .{ b.x0, b.y1 } };
    for (0..4) |i| {
        const p = c[i];
        const q = c[(i + 1) % 4];
        try props.line(.{ p[0], p[1], 0 }, .{ p[0], p[1], high }, colour);
        try props.line(.{ p[0], p[1], high }, .{ q[0], q[1], high }, colour);
    }
}

/// Where a sheet lies on its bed: seen through, for what the parts leave of
/// it is not made.
fn sheetEdge(props: *props3d.Props, b: geom.Box, fits: bool) !void {
    const colour = if (fits) sheet_line else wrong;
    const c = [4][3]f64{ .{ b.x0, b.y0, 0.05 }, .{ b.x1, b.y0, 0.05 }, .{ b.x1, b.y1, 0.05 }, .{ b.x0, b.y1, 0.05 } };
    try props.quad(c, colour.opacity(0.22));
    for (0..4) |i| try props.line(c[i], c[(i + 1) % 4], colour);
}

/// Whether bed `b`'s sheet, if it has one, goes on it.
pub fn sheetOnBed(b: Bed) bool {
    const s = b.sheet orelse return true;
    return s.width() <= b.size.w + 1e-6 and s.height() <= b.size.d + 1e-6;
}

/// Whether nothing on bed `b` is taller than its machine builds.
fn lowEnough(plan: manufacture.Plan, b: Bed) bool {
    for (b.on) |id| if ((mesh_jobs.planHeight(plan.id, id) orelse 0) > b.size.high + 1e-6) return false;
    return true;
}

/// Every bed of `plan` in 3D: its program's where that says where it is.
pub fn draw3d(props: *props3d.Props, plan: manufacture.Plan, all: Beds, under: bool) void {
    const own = programs.bedOf(plan.id);
    for (all.beds) |b| {
        const mid: geom.Point = .{ .x = (b.box.x0 + b.box.x1) / 2, .y = (b.box.y0 + b.box.y1) / 2 };
        const at = if (own) |o| (if (inside(o, mid)) o else b.box) else b.box;
        if (b.size.high > 0) volume(props, at, b.size.high, lowEnough(plan, b)) catch {};
        if (b.sheet) |s| sheetEdge(props, s, b.in_sheet and sheetOnBed(b)) catch {};
        if (own) |o| if (inside(o, mid)) continue;
        stand(props, b.box, 0, b.fits, under);
    }
    if (own) |o| stand(props, o, 0, true, under);
}

fn inside(b: geom.Box, p: geom.Point) bool {
    return p.x > b.x0 and p.x < b.x1 and p.y > b.y0 and p.y < b.y1;
}
