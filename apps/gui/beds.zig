//! The beds of a plan's machines, and where its parts stand on them
//! (Mnemopyx, 2026-12-28, "show the machine bed in 3D with the parts placed
//! on it"): each part on the bed of the first machine that works on it.
//! Parts lie as the canvas has them; those a bed does not hold together
//! stand on beds side by side (`layout.bed.stand`). Derived, for the plan's
//! views from above and in 3D alike.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const gen_objects = @import("gen_objects.zig");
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
        .blade_cut, .pcb => null,
    };
}

pub const Bed = struct {
    /// The operation whose machine it is.
    op: usize,
    box: geom.Box,
    size: Size,
    fits: bool,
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
        for (try layout.bed.stand(a, .{ .w = size.w, .d = size.d, .margin = 0 }, boxes.items, taken.items)) |s| {
            const on = try a.alloc(ObjectId, s.items.len);
            for (s.items, on) |i, *o| {
                o.* = ids.items[i];
                if (s.by.x != 0 or s.by.y != 0) try moved.append(a, .{ .id = o.*, .by = s.by });
            }
            try beds.append(a, .{ .op = k, .box = s.bed, .size = size, .fits = s.fits, .on = on });
            try taken.append(a, s.bed);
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

/// What does not fit its bed, in words; null: all of it does.
pub fn tooBig(b: Beds) ?[]const u8 {
    for (b.beds) |x| if (!x.fits and x.on.len > 0) {
        const m = &doc.state.model;
        const name = if (m.panelIndex(x.on[0]) != null) app.panelNameOf(x.on[0]) else if (m.generatedPtr(x.on[0])) |g| m.nameOf(g) else continue;
        return words.fmt("{s} is larger than the machine's bed ({d:.0} × {d:.0} mm).", .{ name, x.size.w, x.size.d });
    };
    return null;
}

pub const plate: dvui.Color = .{ .r = 0x74, .g = 0x78, .b = 0x80 };
const grid_line: dvui.Color = .{ .r = 0x86, .g = 0x8a, .b = 0x92 };
const grid_strong: dvui.Color = .{ .r = 0xa8, .g = 0xac, .b = 0xb4 };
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

/// Every bed of `plan` in 3D: its program's where that says where it is.
pub fn draw3d(props: *props3d.Props, plan: manufacture.Plan, all: Beds, under: bool) void {
    const own = programs.bedOf(plan.id);
    for (all.beds) |b| {
        const mid: geom.Point = .{ .x = (b.box.x0 + b.box.x1) / 2, .y = (b.box.y0 + b.box.y1) / 2 };
        if (own) |o| if (inside(o, mid)) continue;
        stand(props, b.box, 0, b.fits, under);
    }
    if (own) |o| stand(props, o, 0, true, under);
}

fn inside(b: geom.Box, p: geom.Point) bool {
    return p.x > b.x0 and p.x < b.x1 and p.y > b.y0 and p.y < b.y1;
}
