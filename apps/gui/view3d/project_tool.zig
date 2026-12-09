const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const ObjectId = layout.model.ObjectId;
const app = @import("../main.zig");
const camera3d = @import("camera3d.zig");
const cut_view = @import("cut_view.zig");
const shade3d = @import("shade3d.zig");
const gen_objects = @import("../gen_objects.zig");
const doc = @import("../doc.zig");

/// The view the tool is on in, if any.
pub var proj_tool: ?u8 = null;

/// Where the pointer last touched an object, with the tool on.
var proj_hit: ?ProjHit = null;

var proj_drag: ?dvui.Point.Physical = null;

const ProjHit = struct { gen: ObjectId, p: [3]f64, n: [3]f64, tri: usize };

/// The sketch the tool projects: the one chosen, else the newest.
pub fn projSketch() ?usize {
    switch (doc.state.context) {
        .sketch_def => |i| if (i < doc.state.model.sketches.items.len) return i,
        else => {},
    }
    return if (doc.state.model.sketches.items.len > 0) doc.state.model.sketches.items.len - 1 else null;
}

/// The face of space `si`'s generated objects under screen point `sp` in
/// a 3D view (`area`, `cam`): the nearest triangle facing the camera.
fn projPick(si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d, sp: dvui.Point.Physical) ?ProjHit {
    const ax = camera3d.camAxes(cam);
    const cx: f64 = area.x + area.w / 2;
    const cy: f64 = area.y + area.h / 2;
    var o: [3]f64 = undefined;
    for (0..3) |k| o[k] = cam.target[k] + ax[0][k] * (sp.x - cx) / cam.ppm - ax[1][k] * (sp.y - cy) / cam.ppm - ax[2][k] * 1e5;
    const d = ax[2];
    var best: ?ProjHit = null;
    var best_t = std.math.inf(f64);
    for (doc.state.model.spaces.items[si].generated.items) |g| {
        const gc = gen_objects.genCache(g) orelse continue;
        const at: [3]f64 = .{ g.at.x, g.at.y, 0 };
        for (gc.mesh.tris, 0..) |t, ti| {
            var v: [3][3]f64 = undefined;
            for (0..3) |q| for (0..3) |k| {
                v[q][k] = gc.mesh.pos[t[q]][k] + at[k];
            };
            const e1 = shade3d.vsub(v[1], v[0]);
            const e2 = shade3d.vsub(v[2], v[0]);
            const n = shade3d.vcross(e1, e2);
            if (shade3d.vdot(n, d) >= 0) continue;
            // Möller–Trumbore.
            const pv = shade3d.vcross(d, e2);
            const det = shade3d.vdot(e1, pv);
            if (@abs(det) < 1e-12) continue;
            const tv = shade3d.vsub(o, v[0]);
            const u = shade3d.vdot(tv, pv) / det;
            if (u < 0 or u > 1) continue;
            const qv = shade3d.vcross(tv, e1);
            const w = shade3d.vdot(d, qv) / det;
            if (w < 0 or u + w > 1) continue;
            const tt = shade3d.vdot(e2, qv) / det;
            if (tt <= 0 or tt >= best_t) continue;
            best_t = tt;
            const ln = @sqrt(shade3d.vdot(n, n));
            best = .{ .gen = g.id, .p = .{ o[0] + d[0] * tt, o[1] + d[1] * tt, o[2] + d[2] * tt }, .n = .{ n[0] / ln, n[1] / ln, n[2] / ln }, .tri = ti };
        }
    }
    return best;
}

/// The tool's plane at a hit: its origin, x (level where it can be) and
/// normal (an axis's exactly when within a hair of one).
fn projPlane(h: ProjHit) struct { o: [3]f64, x: [3]f64, n: [3]f64 } {
    var n = h.n;
    for (0..3) |k| if (@abs(@abs(n[k]) - 1) < 1e-6) {
        n = .{ 0, 0, 0 };
        n[k] = if (h.n[k] > 0) 1 else -1;
    };
    var x: [3]f64 = if (@abs(n[2]) > 0.9) .{ 1, 0, 0 } else shade3d.vcross(.{ 0, 0, 1 }, n);
    if (@abs(n[2]) > 0.9) {
        // Level x, made square to a tilted normal.
        const k = shade3d.vdot(x, n);
        x = .{ x[0] - k * n[0], x[1] - k * n[1], x[2] - k * n[2] };
    }
    const lx = @sqrt(shade3d.vdot(x, x));
    return .{ .o = h.p, .x = .{ x[0] / lx, x[1] / lx, x[2] / lx }, .n = n };
}

/// The tool's pointer events in view `area`: the face under the pointer
/// found as it moves; a click (not a drag) on one projects the sketch
/// there. True when it took the event.
pub fn projEvent(e: *dvui.Event, wd: *dvui.WidgetData, area: dvui.Rect.Physical, cam: camera3d.Cam3d) bool {
    const me = e.evt.mouse;
    const si = cut_view.cut_space orelse (if (app.openCanvas() and doc.shown_space < doc.state.model.spaces.items.len) doc.shown_space else return false);
    switch (me.action) {
        .position, .motion => if (!dvui.captured(wd.id)) {
            proj_hit = projPick(si, area, cam, me.p);
            dvui.refresh(null, @src(), null);
        },
        .press => if (me.button == .left and dvui.eventMatchSimple(e, wd)) {
            proj_drag = me.p;
        },
        .release => if (me.button == .left) if (proj_drag) |pd| {
            proj_drag = null;
            const moved = @abs(me.p.x - pd.x) + @abs(me.p.y - pd.y);
            if (moved > 4 * dvui.windowNaturalScale()) return false;
            const h = projPick(si, area, cam, me.p) orelse return false;
            const k = projSketch() orelse return false;
            const pl = projPlane(h);
            const targets = dvui.currentWindow().arena().dupe(ObjectId, &.{h.gen}) catch return false;
            const p: layout.model.Projection = .{ .sketch = doc.state.model.sketches.items[k].id, .origin = pl.o, .x = pl.x, .normal = pl.n, .mode = .through, .targets = targets };
            if (dvui.captured(wd.id)) dvui.captureMouse(null, e.num);
            e.handle(@src(), wd);
            _ = app.act(.addProjection, .{ si, p }) catch {
                app.tell("It could not be projected there. ");
                return true;
            };
            doc.state.context = .{ .generated = h.gen };
            proj_tool = null;
            proj_hit = null;
            app.tell("Projected through the object; its modes are in Properties. ");
            return true;
        },
        else => {},
    }
    return false;
}

/// The face under the pointer (`h`) tinted: its triangles, those joined to
/// the one hit through shared vertices (OCCT gives each face its own).
fn projFace(h: ProjHit, ax: [3][3]f64, cam: camera3d.Cam3d, cx: f64, cy: f64) void {
    const g = (doc.state.model.generatedPtr(h.gen) orelse return).*;
    const gc = gen_objects.genCache(g) orelse return;
    const ms = gc.mesh;
    if (h.tri >= ms.tris.len) return;
    const ar = dvui.currentWindow().arena();
    // Its vertices grown from the hit triangle's until no more join.
    var in = ar.alloc(bool, ms.pos.len) catch return;
    @memset(in, false);
    for (ms.tris[h.tri]) |vi| in[vi] = true;
    var taken = ar.alloc(bool, ms.tris.len) catch return;
    @memset(taken, false);
    var grew = true;
    while (grew) {
        grew = false;
        for (ms.tris, 0..) |t, k| {
            if (taken[k]) continue;
            if (!(in[t[0]] or in[t[1]] or in[t[2]])) continue;
            taken[k] = true;
            grew = true;
            for (t) |vi| in[vi] = true;
        }
    }
    var n: usize = 0;
    for (taken) |tk| n += @intFromBool(tk);
    var b = dvui.Triangles.Builder.init(ar, 3 * n, 3 * n) catch return;
    // Light and bluish over any colour (blue over the copper parts would
    // go grey).
    const tint: dvui.Color = (dvui.Color{ .r = 0xb8, .g = 0xdc, .b = 0xff }).opacity(0.5);
    var k: usize = 0;
    for (ms.tris, taken) |t, tk| {
        if (!tk) continue;
        var v: [3]dvui.Point.Physical = undefined;
        for (t, &v) |vi, *o| {
            const q = shade3d.vsub(.{ @as(f64, ms.pos[vi][0]) + g.at.x, @as(f64, ms.pos[vi][1]) + g.at.y, ms.pos[vi][2] }, cam.target);
            o.* = .{ .x = @floatCast(cx + shade3d.vdot(q, ax[0]) * cam.ppm), .y = @floatCast(cy - shade3d.vdot(q, ax[1]) * cam.ppm) };
            b.appendVertex(.{ .pos = o.*, .col = .fromColor(tint) });
        }
        const i: dvui.Vertex.Index = @intCast(3 * k);
        b.appendTriangles(&app.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
        k += 1;
    }
    dvui.renderTriangles(b.build_unowned(), null) catch {};
}

/// The tool's preview: the sketch's profiles on the plane touching the
/// face under the pointer, and the plane's normal.
pub fn projPreview(si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d) void {
    _ = si;
    const h = proj_hit orelse return;
    const k = projSketch() orelse return;
    const ar = dvui.currentWindow().arena();
    const fs = doc.state.model.sketches.items[k].usedConst().faces(ar) catch return;
    const pl = projPlane(h);
    const y = shade3d.vcross(pl.n, pl.x);
    const ax = camera3d.camAxes(cam);
    const cx: f64 = area.x + area.w / 2;
    const cy: f64 = area.y + area.h / 2;
    const P = struct {
        fn f(a3: [3][3]f64, c: camera3d.Cam3d, ox: f64, oy: f64, q: [3]f64) dvui.Point.Physical {
            const d = shade3d.vsub(q, c.target);
            return .{ .x = @floatCast(ox + shade3d.vdot(d, a3[0]) * c.ppm), .y = @floatCast(oy - shade3d.vdot(d, a3[1]) * c.ppm) };
        }
    };
    const s = dvui.windowNaturalScale();
    const col = shade3d.hover_colour;
    projFace(h, ax, cam, cx, cy);
    for (fs) |f| for (0..1 + f.holes.len) |wi| {
        const w = if (wi == 0) f.outer else f.holes[wi - 1];
        const pts = geom.grow.flatten(ar, w, 0.05) catch continue;
        var line = ar.alloc(dvui.Point.Physical, pts.len) catch continue;
        for (pts, 0..) |q, i| {
            var r: [3]f64 = undefined;
            for (0..3) |j| r[j] = pl.o[j] + pl.x[j] * q.x + y[j] * q.y;
            line[i] = P.f(ax, cam, cx, cy, r);
        }
        dvui.Path.stroke(.{ .points = line }, .{ .thickness = 2 * s, .color = .{ .color = col }, .closed = true });
    };
    // The normal, 8 mm, from the point.
    const tip: [3]f64 = .{ pl.o[0] + pl.n[0] * 8, pl.o[1] + pl.n[1] * 8, pl.o[2] + pl.n[2] * 8 };
    const a = P.f(ax, cam, cx, cy, pl.o);
    const b = P.f(ax, cam, cx, cy, tip);
    dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = 2 * s, .color = .{ .color = col } });
    var dot = dvui.Path.Builder.init(ar);
    dot.addRect(.{ .x = a.x - 3 * s, .y = a.y - 3 * s, .w = 6 * s, .h = 6 * s }, .all(3 * s));
    dot.build().fillConvex(.{ .color = .{ .color = col } });
}
