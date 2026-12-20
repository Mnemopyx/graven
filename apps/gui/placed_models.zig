//! 3D models placed in a space (`layout.model.PlacedModel`, Mnemopyx,
//! 2026-12-16: STEP models imported into the Browser's 3D models, placed
//! on a canvas, seen in its 2D and 3D views). In 2D a placed model is
//! drawn from above, its mesh shaded where it stands and turned; in 3D
//! the space's mesh carries it (`view3d/mesh_jobs.zig`). Picked by its
//! footprint, dragged and nudged as a whole; its properties are its
//! place, its turn and its layer.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const ObjectId = layout.model.ObjectId;
const PlacedModel = layout.model.PlacedModel;
const app = @import("main.zig");
const doc = @import("doc.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const manufacture_view = @import("manufacture_view.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_layers = @import("canvas/layers.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_events = @import("canvas/events.zig");

/// A 3D model's mesh as the 2D view draws it: its footprint's centre at
/// x = y = 0, its foot at z = 0, unturned (as the 3D view places it).
pub const Top = struct {
    stamp: u64,
    arena: std.heap.ArenaAllocator,
    mesh: layout.threemf.Mesh,
    /// Its footprint's size (x, y) and its height, mm.
    size: [3]f64,
    ok: bool,
};

var tops: std.AutoHashMapUnmanaged(ObjectId, Top) = .empty;

fn stampOf(ref: layout.model.Reference3d) u64 {
    var h = std.hash.Wyhash.init(0);
    h.update(ref.path);
    h.update(ref.sha256);
    h.update(std.mem.asBytes(&ref.up));
    h.update(std.mem.asBytes(&ref.units));
    h.update(std.mem.asBytes(&ref.data.len));
    if (doc.file_path) |p| h.update(p);
    return h.final();
}

/// 3D reference `ref`'s mesh seen from above, read (through the cache
/// the 3D views share) the first time it is asked for; null when its file
/// cannot be read.
pub fn topOf(ref: layout.model.Reference3d) ?*const Top {
    const st = stampOf(ref);
    if (tops.getPtr(ref.id)) |t| {
        if (t.stamp == st) return if (t.ok) t else null;
        t.arena.deinit();
        _ = tops.remove(ref.id);
    }
    var t: Top = .{ .stamp = st, .arena = .init(doc.state.gpa), .mesh = .{ .vertices = &.{}, .triangles = &.{} }, .size = .{ 0, 0, 0 }, .ok = false };
    defer tops.put(doc.state.gpa, ref.id, t) catch {};
    const a = t.arena.allocator();
    while (!mesh_jobs.ref_lock.tryLock()) std.atomic.spinLoopHint();
    const rm_got = mesh_jobs.refMesh(mesh_jobs.refFile(a, ref), ref.up, ref.units.mm_per(), mesh_jobs.depth_tolerance);
    mesh_jobs.ref_lock.unlock();
    const rm = rm_got orelse return null;
    if (rm.pos.len == 0) return null;
    var lo: [3]f32 = rm.pos[0];
    var hi: [3]f32 = rm.pos[0];
    for (rm.pos) |p| for (0..3) |k| {
        lo[k] = @min(lo[k], p[k]);
        hi[k] = @max(hi[k], p[k]);
    };
    const cx = (lo[0] + hi[0]) / 2;
    const cy = (lo[1] + hi[1]) / 2;
    const verts = a.alloc([3]f64, rm.pos.len) catch return null;
    for (verts, rm.pos) |*d, p| d.* = .{ p[0] - cx, p[1] - cy, p[2] - lo[2] };
    t.mesh = .{ .vertices = verts, .triangles = rm.tris };
    t.size = .{ hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2] };
    t.ok = true;
    tops.put(doc.state.gpa, ref.id, t) catch return null;
    return tops.getPtr(ref.id);
}

fn refOf(pm: PlacedModel) ?layout.model.Reference3d {
    const m = &doc.state.model;
    const ri = m.reference3dIndex(layout.model.refId(pm.reference)) orelse return null;
    return m.references3d.items[ri].*;
}

/// Placed model `pm` as it stands: its footprint's size from its file as
/// read now (else as saved).
pub fn current(pm: PlacedModel) PlacedModel {
    var p = pm;
    if (refOf(pm)) |ref| if (topOf(ref)) |t| {
        p.foot = .{ t.size[0], t.size[1] };
    };
    return p;
}

/// Whether worksheet point `p` is on placed model `pm`'s footprint.
fn onFoot(pm: PlacedModel, p: geom.Point) bool {
    const r = -layout.model.measure.degOf(pm.turn) * std.math.pi / 180.0;
    const dx = p.x - doc.state.model.posOf(pm).x;
    const dy = p.y - doc.state.model.posOf(pm).y;
    const lx = dx * @cos(r) - dy * @sin(r);
    const ly = dx * @sin(r) + dy * @cos(r);
    return @abs(lx) <= pm.foot[0] / 2 and @abs(ly) <= pm.foot[1] / 2;
}

/// The placed model in the shown space on an open layer whose footprint
/// holds worksheet point `p`: the last drawn, on top, first.
pub fn modelAt(p: geom.Point) ?ObjectId {
    const m = &doc.state.model;
    if (doc.shown_space >= m.spaces.items.len) return null;
    const list = m.spaces.items[doc.shown_space].models.items;
    var k = list.len;
    while (k > 0) {
        k -= 1;
        if (!canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, list[k].id))) continue;
        if (onFoot(current(list[k].*), p)) return list[k].id;
    }
    return null;
}

/// Space `space`'s placed models on layer `layer`, seen from above; the
/// chosen one marked.
pub fn drawModels(area: dvui.Rect.Physical, space: usize, layer: ObjectId) void {
    const sp = doc.state.model.spaces.items[space].*;
    for (sp.models.items) |pm| {
        if (sp.layerIndex(doc.state.model.layerOf(space, pm.id)) != sp.layerIndex(layer)) continue;
        const ref = refOf(pm.*) orelse continue;
        const t = topOf(ref) orelse {
            // Its file could not be read: its box as saved.
            if (pm.foot[0] > 0) canvas_tracks.marchingBox(area, pm.bounds(doc.state.model.posOf(pm)), app.colors.select.opacity(0.5), dvui.windowNaturalScale());
            continue;
        };
        manufacture_view.drawMeshTop(area, t.mesh, doc.state.model.posOf(pm), layout.model.measure.degOf(pm.turn), ref.colour);
        const sel = switch (doc.state.context) {
            .placed_model => |id| id == pm.id,
            else => false,
        };
        if (sel) canvas_tracks.marchingBox(area, current(pm.*).bounds(doc.state.model.posOf(current(pm.*))), app.colors.select, 2 * dvui.windowNaturalScale());
    }
}

/// 3D reference `ri` placed in the shown space, its footprint centred in
/// the view; chosen.
pub fn placeOnCanvas(ri: usize) void {
    const m = &doc.state.model;
    if (ri >= m.references3d.items.len) return;
    if (doc.shown_space >= m.spaces.items.len) {
        app.tell("Show a canvas first: the model is placed on it. ");
        return;
    }
    const ref = m.references3d.items[ri].*;
    const t = topOf(ref) orelse {
        app.tell("That 3D model's file could not be read. ");
        return;
    };
    const at: geom.Point = .{ .x = doc.state.view.cx, .y = doc.state.view.cy };
    const id = app.act(.addPlacedModel, .{ doc.shown_space, ref.id, at, 0, [2]f64{ t.size[0], t.size[1] } }) catch {
        app.tell("That 3D model could not be placed here. ");
        return;
    };
    doc.state.context = .{ .placed_model = id };
    app.tell("Placed: drag it or use the arrow keys to move it; 3 shows it in 3D. ");
}

/// A placed model being dragged: where the drag began and where it stood
/// then; one undo step for the whole drag.
pub var drag: ?struct { id: ObjectId, start: geom.Point, at0: geom.Point, key: u64 } = null;

/// The dragged model moved with the pointer, its box snapped onto other
/// objects' edges and centres, lines and the grid.
pub fn dragTo(p: geom.Point) void {
    const d = drag orelse return;
    const pm = doc.state.model.placedModelPtr(d.id) orelse return;
    const at0 = current(pm.*);
    canvas_snap.snap_guide = .{};
    const sh = canvas_snap.snapMove(at0.bounds(d.at0), p.x - d.start.x, p.y - d.start.y, 0, 2, &.{});
    _ = app.actM(d.key, .setPlacedModel, .{ d.id, pm.*, geom.Point{ .x = d.at0.x + sh.x, .y = d.at0.y + sh.y }, doc.state.model.nameOf(pm.*) }) catch {};
}

/// Moves the chosen placed model the way an arrow points, by the nudge
/// step.
pub fn moveKey(code: dvui.enums.Key) bool {
    const id = switch (doc.state.context) {
        .placed_model => |id| id,
        else => return false,
    };
    const pm = doc.state.model.placedModelPtr(id) orelse return false;
    const n = canvas_events.nudge_mm;
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = n },
        .down => .{ .x = 0, .y = -n },
        .left => .{ .x = -n, .y = 0 },
        .right => .{ .x = n, .y = 0 },
        else => return false,
    };
    const pat = doc.state.model.posOf(pm);
    _ = app.actM(app.mergeKey(.{ "placedModelKey", @backingInt(id) }), .setPlacedModel, .{ id, pm.*, geom.Point{ .x = pat.x + d.x, .y = pat.y + d.y }, doc.state.model.nameOf(pm.*) }) catch return false;
    return true;
}

/// A placed model's properties: its name, its model, its layer, where it
/// stands and its turn, its size; Show its 3D model, Remove.
pub fn properties(id: ObjectId) void {
    const saved_group = app.pushGroup("placed-model");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const pm = (m.placedModelPtr(id) orelse return).*;
    const space = blk: {
        for (m.spaces.items, 0..) |sp, si| for (sp.models.items) |x| if (x.id == id) break :blk si;
        return;
    };
    const key = app.mergeKey(.{ "placed-model", @backingInt(id) });
    var next = current(pm);
    var at = m.posOf(pm);
    var changed = false;
    var new_name = doc.state.model.nameOf(pm);
    if (app.textProp("Name", doc.state.model.nameOf(pm), 1)) |v| {
        new_name = v;
        changed = true;
    }
    const ref = refOf(pm);
    app.propText("Model", "{s}", .{if (ref) |r| r.name else "(gone)"}, 2);
    if (canvas_layers.layerChoice(space, doc.state.model.layerOf(space, pm.id), 3)) |l| app.act(.setPlacedModelLayer, .{ pm.id, l }) catch {};
    if (canvas_grids.numberProp("X, mm", at.x, -1e6, 1e6, 4)) |v| {
        at.x = v;
        changed = true;
    }
    if (canvas_grids.numberProp("Y, mm", at.y, -1e6, 1e6, 5)) |v| {
        at.y = v;
        changed = true;
    }
    if (canvas_grids.measureProp("Turn, °", pm.turn, -360, 360, 6)) |v| {
        next.turn = v;
        changed = true;
    }
    if (changed) app.actM(key, .setPlacedModel, .{ id, next, at, new_name }) catch app.tell("That name is taken or that value cannot be used. ");
    if (ref) |r| if (topOf(r)) |t| {
        app.propText("Footprint", "{d:.2} × {d:.2} mm", .{ t.size[0], t.size[1] }, 7);
        app.propText("Height", "{d:.2} mm", .{t.size[2]}, 8);
    };
    app.propText("Moves", "{s}", .{"drag, or arrow keys by the nudge step"}, 9);
    app.keyButton(@src(), "show-model", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "remove", 0, .{ .expand = .horizontal });
}

/// How many times 3D reference `id` is placed, in every space.
pub fn placements(id: ObjectId) usize {
    var n: usize = 0;
    for (doc.state.model.spaces.items) |sp| {
        for (sp.models.items) |pm| if (layout.model.refId(pm.reference) == id) {
            n += 1;
        };
    }
    return n;
}
