const std = @import("std");
const words = @import("../words.zig");
const i18n = @import("../i18n.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const v3 = layout.geom.v3;
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const geom = layout.geom;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const canvas_colours = @import("../canvas/colours.zig");
const camera3d = @import("camera3d.zig");
const cut_view = @import("cut_view.zig");
const mesh_jobs = @import("mesh_jobs.zig");
const project_tool = @import("project_tool.zig");
const faces = @import("faces.zig");
const slots3d = @import("slots3d.zig");
const ref_planes = @import("ref_planes.zig");
const face_tool = @import("face_tool.zig");
const canvas_run = @import("../canvas/run.zig");
const shade3d = @import("shade3d.zig");
const props3d = @import("props.zig");
const beads3d = @import("beads.zig");
const doc = @import("../doc.zig");
const flow_view = @import("../flow/root.zig");
const canvas_paint = @import("../canvas/paint.zig");

/// What would be printed on air (`mesh_jobs.Hangs`), over the parts and
/// seen through them: it is on their undersides, which the view from above
/// hides. Each place's faces filled, its edge a line.
fn drawHangs(area: dvui.Rect.Physical, c: camera3d.Cam3d, hangs: []const mesh_jobs.Hangs, pieces: []const mesh_jobs.PieceHang) void {
    const ax = camera3d.camAxes(c);
    const At = struct {
        area: dvui.Rect.Physical,
        ax: [3][3]f64,
        c: camera3d.Cam3d,
        o: [2]f64 = .{ 0, 0 },
        turn: f64 = 0,

        pub fn px(s: @This(), p: [3]f32) dvui.Point.Physical {
            const cs = @cos(s.turn);
            const sn = @sin(s.turn);
            const q = v3.sub(.{ s.o[0] + cs * p[0] - sn * p[1], s.o[1] + sn * p[0] + cs * p[1], p[2] }, s.c.target);
            return .{ .x = @floatCast(s.area.x + s.area.w / 2 + v3.dot(q, s.ax[0]) * s.c.ppm), .y = @floatCast(s.area.y + s.area.h / 2 - v3.dot(q, s.ax[1]) * s.c.ppm) };
        }
    };
    paintHangs(hangs, At{ .area = area, .ax = ax, .c = c });
    for (pieces) |p| if (p.hangs < hangs.len) paintHang(hangs[p.hangs], At{ .area = area, .ax = ax, .c = c, .o = p.at, .turn = p.turn });
}

/// `hangs`' places in the colour of what fails a check, where `at.px` puts
/// them: the parts' and generated objects' (a bed's pieces are painted a
/// copy at a time, `paintHang`).
pub fn paintHangs(hangs: []const mesh_jobs.Hangs, at: anytype) void {
    for (hangs) |h| if (h.of != .piece) paintHang(h, at);
}

pub fn paintHang(h: mesh_jobs.Hangs, at: anytype) void {
    const ar = dvui.currentWindow().arena();
    const colour = canvas_colours.now.problem;
    for (h.places) |p| {
        const batch = 6000;
        var from: usize = 0;
        while (from < p.tris.len) : (from += batch) {
            const part = p.tris[from..@min(from + batch, p.tris.len)];
            var b = dvui.Triangles.Builder.init(ar, 3 * part.len, 3 * part.len) catch return;
            for (part, 0..) |t, k| {
                var v: [3]dvui.Point.Physical = undefined;
                for (t, &v) |q, *o| {
                    o.* = at.px(q);
                    b.appendVertex(.{ .pos = o.*, .col = .fromColor(colour.opacity(0.55)) });
                }
                const i: dvui.Vertex.Index = @intCast(3 * k);
                b.appendTriangles(&canvas_paint.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
            }
            dvui.renderTriangles(b.build_unowned(), null) catch {};
        }
        // A frame round it where it is too small to see.
        var r: dvui.Rect.Physical = .{};
        for (p.tris, 0..) |t, k| for (t, 0..) |q, j| {
            const o = at.px(q);
            const one: dvui.Rect.Physical = .{ .x = o.x, .y = o.y };
            r = if (k == 0 and j == 0) one else r.unionWith(one);
        };
        const s = dvui.windowNaturalScale();
        if (@max(r.w, r.h) >= 10 * s) continue;
        const frame: dvui.Rect.Physical = .{ .x = r.x + r.w / 2 - 7 * s, .y = r.y + r.h / 2 - 7 * s, .w = 14 * s, .h = 14 * s };
        frame.stroke(.square, .{ .thickness = 1.5 * s, .color = .{ .color = colour } });
    }
}

/// What a view draws with its mesh.
pub const With = struct {
    /// What would be printed on air, marked over the parts.
    hangs: []const mesh_jobs.Hangs = &.{},
    piece_hangs: []const mesh_jobs.PieceHang = &.{},
    /// What stands round them.
    props: ?*props3d.Props = null,
    /// What machine programs make.
    beads: []const beads3d.Shown = &.{},
    /// How far all of that reaches, mm.
    box: ?[2][3]f64 = null,
    /// Faces of the mesh seen through, or not at all.
    ghosts: shade3d.Ghosts = .{},
    /// Triangles that come away, and how far up they are, mm.
    lifted: []const [2]usize = &.{},
    lift: f64 = 0,
};

pub fn drawMesh(view: usize, area: dvui.Rect.Physical, c: camera3d.Cam3d, built: occt3d.Mesh, owners: []const faces.Owned, with: With) void {
    defer camera3d.view_cube.draw(area, c.unsquashed());
    defer cut_view.drawCut(view, area, c, built);
    defer drawHangs(area, c, with.hangs, with.piece_hangs);
    const ar = dvui.currentWindow().arena();
    const ax = camera3d.camAxes(c);
    // Lit as the camera turned, whatever the heights shown.
    const lights = shade3d.lightsFor(camera3d.camAxes(c.unsquashed()));
    // On SDL GPU: drawn there, with a depth buffer (apps/gui/gpu.zig).
    if (shade3d.gpuMesh(built, with.ghosts, with.lifted)) |mesh_box| {
        var reach = shade3d.boxReach(mesh_box, c.target) + with.lift;
        if (with.box) |b| reach = @max(reach, shade3d.boxReach(b, c.target));
        var scene: gpu.Scene = .{ .mesh = built.tris.len > 0, .lift = @floatCast(with.lift) };
        if (with.props) |p| if (!p.isEmpty()) {
            reach = @max(reach, shade3d.boxReach(p.box().?, c.target));
            scene.props = p.upload();
        };
        var laid: std.ArrayList(gpu.BeadDraw) = .empty;
        for (with.beads) |b| laid.append(ar, beads3d.scene(b, area, c) orelse continue) catch break;
        scene.beads = laid.items;
        if (gpu.drawMesh(view, area, .{ .axes = ax, .target = c.target, .ppm = c.ppm, .reach = reach, .lights = lights, .forward = camera3d.camAxes(c.unsquashed())[2], .edge_half_px = 0.4 * dvui.windowNaturalScale() }, scene)) return;
    }
    if (with.props) |p| p.draw(area, c);
    defer for (with.beads) |b| beads3d.draw(b, area, c);
    const nrm = shade3d.vertexNormals(view, built);
    const occl: ?[]const f32 = if (nrm) |nv| shade3d.meshAo(built, nv) else null;
    var ms = built;
    if (with.lift > 0) {
        const pos = ar.dupe([3]f32, built.pos) catch return;
        for (with.lifted) |r| for (built.tris[r[0]..@min(r[1], built.tris.len)]) |t| for (t) |vi| {
            pos[vi][2] = built.pos[vi][2] + @as(f32, @floatCast(with.lift));
        };
        ms.pos = pos;
    }
    const cx = area.x + area.w / 2;
    const cy = area.y + area.h / 2;
    // The parts are prisms (flat tops, upright walls) seen from above, so
    // an exact order: up through the heights, at each one the walls
    // reaching up to it (farthest first), then the tops at it. A top hides
    // what is below it in its footprint and nothing below covers it.
    // 3D references (DSA caps and the like) are no prisms: hollow and
    // curved, their own faces need a depth order. Each is drawn whole, as
    // one item at its highest point (lowest, from below), the references
    // at one level far to near, inside one its triangles far to near.
    const below = c.pitch > std.math.pi / 2.0;
    const Group = struct { level: f32, depth: f32, mid: [3]f64 = .{ 0, 0, 0 } };
    const group_of = ar.alloc(u32, ms.tris.len) catch return;
    @memset(group_of, 0);
    var groups: std.ArrayList(Group) = .empty;
    groups.append(ar, .{ .level = 0, .depth = 0 }) catch return;
    for (owners) |o| if (o.owner == .reference and o.tris[1] > o.tris[0] and o.tris[1] <= ms.tris.len) {
        var hi: f64 = -std.math.inf(f64);
        var lo: f64 = std.math.inf(f64);
        var sum: [3]f64 = .{ 0, 0, 0 };
        for (ms.tris[o.tris[0]..o.tris[1]]) |t| for (t) |vi| {
            const p = v3.from32(ms.pos[vi]);
            hi = @max(hi, p[2]);
            lo = @min(lo, p[2]);
            sum = .{ sum[0] + p[0], sum[1] + p[1], sum[2] + p[2] };
        };
        const nv: f64 = @floatFromInt(3 * (o.tris[1] - o.tris[0]));
        const mid: [3]f64 = .{ sum[0] / nv, sum[1] / nv, sum[2] / nv };
        const g: u32 = @intCast(groups.items.len);
        groups.append(ar, .{ .level = @floatCast(@round((if (below) -lo else hi) * 1e4) / 1e4), .depth = @floatCast(v3.dot(v3.sub(mid, c.target), ax[2])), .mid = mid }) catch return;
        @memset(group_of[o.tris[0]..o.tris[1]], g);
    };
    const Item = struct { t: u32, level: f32, top: bool, depth: f32, group: u32 = 0, gdepth: f32 = 0 };
    var items: std.ArrayList(Item) = .empty;
    for (ms.tris, 0..) |t, k| {
        if (with.ghosts.of(k) == 0) continue;
        const p0 = v3.from32(ms.pos[t[0]]);
        const p1 = v3.from32(ms.pos[t[1]]);
        const p2 = v3.from32(ms.pos[t[2]]);
        const n = v3.cross(v3.sub(p1, p0), v3.sub(p2, p0));
        // The plane shows from both sides (seen through from below).
        if (v3.dot(n, ax[2]) >= 0 and !mesh_jobs.isPlane(ms.colour[k])) continue;
        const mid: [3]f64 = .{ (p0[0] + p1[0] + p2[0]) / 3, (p0[1] + p1[1] + p2[1]) / 3, (p0[2] + p1[2] + p2[2]) / 3 };
        const nz = @abs(v3.unit(n)[2]);
        const top = nz > 0.99;
        // From below, the same order mirrored: down through the heights,
        // the flat faces (bottoms) hiding what is above them.
        const level = if (top) (if (below) -mid[2] else mid[2]) else if (below) -@min(p0[2], @min(p1[2], p2[2])) else @max(p0[2], @max(p1[2], p2[2]));
        const depth: f32 = @floatCast(v3.dot(v3.sub(mid, c.target), ax[2]));
        const g = group_of[k];
        if (g != 0) {
            const gr = groups.items[g];
            // From above, a reference's inside (a cap's hollow: walls
            // facing its own middle, its underside) never shows: left out,
            // so no order can bring it forward.
            if (!below and !slots3d.isDecal(ms.colour[k])) {
                const un = v3.unit(n);
                const out: [2]f64 = .{ mid[0] - gr.mid[0], mid[1] - gr.mid[1] };
                if (un[2] < -0.1 or (un[2] < 0.7 and un[0] * out[0] + un[1] * out[1] < 0)) continue;
            }
            // Inside a reference: by each triangle's nearest corner, which
            // keeps long faces (a space bar's) behind those nearer them.
            var near: f64 = std.math.inf(f64);
            for ([_][3]f64{ p0, p1, p2 }) |q| near = @min(near, v3.dot(v3.sub(q, c.target), ax[2]));
            // Text projected onto it last: it lies on what it is drawn
            // over, and its back is never seen.
            const key: f64 = if (slots3d.isDecal(ms.colour[k])) -std.math.floatMax(f32) else near;
            items.append(ar, .{ .t = @intCast(k), .level = gr.level, .top = false, .depth = @floatCast(key), .group = g, .gdepth = gr.depth }) catch return;
            continue;
        }
        items.append(ar, .{ .t = @intCast(k), .level = @floatCast(@round(level * 1e4) / 1e4), .top = top, .depth = depth }) catch return;
    }
    std.mem.sort(Item, items.items, {}, struct {
        fn far(_: void, x: Item, y: Item) bool {
            if (x.level != y.level) return x.level < y.level;
            if (x.top != y.top) return !x.top;
            // A reference whole, among the others and the walls by its
            // middle's depth.
            const xd = if (x.group != 0) x.gdepth else x.depth;
            const yd = if (y.group != 0) y.gdepth else y.depth;
            if (x.group != y.group and xd != yd) return xd > yd;
            if (x.group != y.group) return x.group < y.group;
            return x.depth > y.depth;
        }
    }.far);
    const batch = 6000;
    var from: usize = 0;
    while (from < items.items.len) : (from += batch) {
        const part = items.items[from..@min(from + batch, items.items.len)];
        var b = dvui.Triangles.Builder.init(ar, 3 * part.len, 3 * part.len) catch |e| {
            std.debug.print("3D view: no room for triangles: {s}\n", .{@errorName(e)});
            return;
        };
        for (part, 0..) |it, k| {
            const t = ms.tris[it.t];
            const p0 = v3.from32(ms.pos[t[0]]);
            const flat = v3.unit(v3.cross(v3.sub(v3.from32(ms.pos[t[1]]), p0), v3.sub(v3.from32(ms.pos[t[2]]), p0)));
            const col = ms.colour[it.t].color;
            const base = faces.tinted(it.t, display.fix(dvui.Color{ .r = col.r, .g = col.g, .b = col.b }));
            const alpha: u8 = if (mesh_jobs.isPlane(ms.colour[it.t])) mesh_jobs.plane_alpha else with.ghosts.of(it.t);
            var v: [3]dvui.Point.Physical = undefined;
            for (t, &v) |vi, *o| {
                const q = v3.sub(v3.from32(ms.pos[vi]), c.target);
                o.* = .{ .x = @floatCast(cx + v3.dot(q, ax[0]) * c.ppm), .y = @floatCast(cy - v3.dot(q, ax[1]) * c.ppm) };
                // Smooth across a face: the vertex's normal, else the
                // facet's.
                const n = if (nrm) |nv| v3.from32(nv[vi]) else flat;
                var lit = shade3d.shade(if (occl) |oc| shade3d.scaled(base, shade3d.aoFactor(oc[vi])) else base, n, lights, ms.colour[it.t].look);
                lit.a = alpha;
                b.appendVertex(.{ .pos = o.*, .col = .fromColor(lit) });
            }
            const i: dvui.Vertex.Index = @intCast(3 * k);
            b.appendTriangles(&canvas_paint.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
        }
        dvui.renderTriangles(b.build_unowned(), null) catch |e| std.debug.print("3D view: not drawn: {s}\n", .{@errorName(e)});
    }
}

/// The space the canvas in depth shows, if one is open.
fn shownSpace() ?usize {
    return if (app.openCanvas() and doc.shown_space < doc.state.model.spaces.items.len) doc.shown_space else null;
}

/// Canvas view `v` in depth (the owner, 2026-12-03: "a canvas starts as
/// a plane, but obtains depth as panels are extruded, cuts are made,
/// textures are applied"): its space's panels as solids, each from its
/// own design (`fab.depth`: its stack of layers, else its stock, holes
/// and print), standing on the canvas's plane. No manufacturing plan
/// enters it. It opens looking where the flat canvas looked, tilted; a
/// drag turns it, Shift-drag moves, the wheel zooms; 3 goes back.
pub fn canvasDepth(v: u8) void {
    const active = v == app.vl.active;
    var box = dvui.box(@src(), .{}, .{ .expand = .both, .background = true, .color_fill = .{ .color = app.colors.desk }, .id_extra = v });
    defer box.deinit();
    const area = box.data().contentRectScale().r;
    const cam = &camera3d.cams[v];
    var refit = false;
    for (dvui.events()) |*e| {
        if (e.handled) continue;
        // Keys while nothing else has the keyboard; the pointer's events
        // over it, or a drag it holds.
        if (e.evt == .mouse and !dvui.eventMatchSimple(e, box.data()) and !dvui.captured(box.data().id)) continue;
        switch (e.evt) {
            .mouse => |me| {
                // A press gives it the keyboard.
                if (me.action == .press and active) dvui.focusWidget(box.data().id, null, e.num);
                if (shownSpace()) |si| if (face_tool.on()) {
                    if (face_tool.event(e, box.data(), v, area, cam.*, si)) continue;
                } else
                // Faces (and reference planes) chosen by a click, as
                // everywhere in 3D.
                faces.chooseEvent(e, box.data(), v, area, cam.*, si);
                camera3d.orbitEvent(e, box.data(), area, cam, v, active);
            },
            // The view's keys while it has the keyboard: 3 flat again, 0
            // the whole canvas in view.
            .key => if (active and face_tool.on() and cancels(e)) {
                e.handle(@src(), box.data());
                _ = canvas_run.escape();
            } else if (active) if (keymap.match1(e, kmode("view"))) |inv| {
                if (dvui.focusedWidgetId()) |f| if (f != box.data().id and (flow_view.caret.canvas_id == null or f != flow_view.caret.canvas_id.?)) continue;
                if (inv.action == kact("view.depth") or inv.action == kact("view.depth-beside") or inv.action == kact("view.cut-plane") or inv.action == kact("view.project-plane") or inv.action == kact("view.reference-plane")) {
                    e.handle(@src(), box.data());
                    _ = app.runAction(inv);
                } else if (inv.action == kact("view.zoom-fit") or inv.action == kact("view.zoom-all")) {
                    e.handle(@src(), box.data());
                    refit = true;
                }
            } else if (keymap.match1(e, kmode("canvas"))) |inv| {
                // Part Design's keys work in depth too: E pads, N sketches
                // on the chosen panel's top face, D pockets, H makes a
                // sketch's points holes.
                if (dvui.focusedWidgetId()) |f| if (f != box.data().id and (flow_view.caret.canvas_id == null or f != flow_view.caret.canvas_id.?)) continue;
                if (inv.action == kact("tool.pad") or inv.action == kact("tool.pocket") or inv.action == kact("tool.hole") or inv.action == kact("tool.new-sketch") or inv.action == kact("tool.round-edges")) {
                    e.handle(@src(), box.data());
                    _ = app.runAction(inv);
                }
            },
            else => {},
        }
    }
    const prev_clip = dvui.clip(area);
    defer dvui.clipSet(prev_clip);
    const sid: ObjectId = if (app.openCanvas() and doc.shown_space < doc.state.model.spaces.items.len) app.spaceId(doc.shown_space) else .none;
    const src: mesh_jobs.MeshSource = .{ .space = sid };
    const slot = mesh_jobs.sourceMesh(src, mesh_jobs.depth_tolerance);
    const got: ?occt3d.Mesh = if (slot) |sl| (if (sl.failed == null) sl.mesh else null) else null;
    if (got) |ms| {
        if (refit) cam.set = false;
        if (camera3d.cam_moves[v] != null) camera3d.stepCamMove(v, cam);
        if (!app.vl.views[v].solid) return;
        if (!cam.set) {
            // Fitted to the space's panels (not the plane round them),
            // turned and tilted a little: depth shows at once.
            if (platform.env("GRAVEN_CAM3D") == null) {
                cam.yaw = -0.35;
                cam.pitch = 0.9;
            }
            camera3d.fitCam(cam, area, ms);
            var b = geom.Box.empty;
            for (doc.state.model.panels.items, 0..) |pn, pi| if (layout.model.refId(pn.space) == sid) {
                b = b.join(app.panelBox(pi));
            };
            if (!b.isEmpty() and platform.env("GRAVEN_CAM3D") == null) {
                cam.target = .{ (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2, 0 };
                cam.ppm = 0.8 * @min(area.w / @max(b.width(), 1), area.h / @max(b.height(), 1));
            }
        }
        cut_view.cut_space = if (sid != .none) doc.state.model.spaceIndex(sid) else null;
        defer cut_view.cut_space = null;
        // The chosen face and the one under the pointer, tinted as drawn.
        faces.tintFaces(v, .{ .mesh = ms, .owners = slot.?.owners }, if (face_tool.hover(v)) |h| h.face else null, camera3d.viewFree(area));
        drawMesh(v, area, cam.*, ms, slot.?.owners, .{});
        faces.untint();
        if (cut_view.cut_space) |si| ref_planes.draw(v, si, area, cam.*);
        if (doc.state.tool == .project_plane) if (cut_view.cut_space) |si| project_tool.projPreview(v, si, area, cam.*);
    }
    var cap = dvui.textLayout(@src(), .{}, .{ .background = true, .color_fill = .{ .color = app.colors.desk.opacity(0.85) }, .gravity_x = 0, .gravity_y = 0, .margin = .all(8), .padding = .all(4), .id_extra = v + 100 });
    defer cap.deinit();
    if (got) |ms| {
        if (doc.state.tool == .reference_plane) {
            cap.addText(i18n.text("Reference plane: click a face, or the canvas's plane; the plane goes there, its normal the face's. Drag turns; 6 or Esc stops."), .{ .color_text = .{ .color = canvas_colours.now.name } });
        } else if (doc.state.tool == .project_plane) {
            const name = if (project_tool.projSketch()) |k| doc.state.model.nameOf(doc.state.model.sketches.items[k]) else "";
            cap.addText(words.fmt("Project plane onto surface: click a face; {s} goes on the plane touching it there. Drag turns; 5 or Esc stops.", .{name}), .{ .color_text = .{ .color = canvas_colours.now.name } });
        } else {
            if (describeUnrounded(ms)) |t| cap.addText(words.fmt("{s} ", .{t}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
            cap.addText(words.fmt("In depth: {d} triangles, {d:.0} ms{s}. Drag turns, Shift-drag moves, wheel zooms; 3: the 2D view.", .{ ms.tris.len, slot.?.ms, if (mesh_jobs.meshBuilding(src)) " (updating)" else "" }), .{ .color_text = .{ .color = canvas_colours.now.name } });
        }
    } else if (mesh_jobs.anyBuilding()) {
        cap.addText(i18n.text("Giving the canvas depth…"), .{ .color_text = .{ .color = canvas_colours.now.name } });
    } else cap.addText(words.fmt("No depth: {s}.", .{(if (slot) |sl| sl.failed else null) orelse "the panels are still being laid out"}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
}

/// Whether a key lets go of the tool chosen.
fn cancels(e: *dvui.Event) bool {
    const inv = keymap.match1(e, kmode("canvas")) orelse return false;
    return inv.action == kact("canvas.tool.cancel");
}

/// What a view of `ms` says when a fillet or chamfer of it could not be
/// made: the part is shown, and exported, with those edges square.
pub fn describeUnrounded(ms: anytype) ?[]const u8 {
    if (ms.unrounded == 0) return null;
    return i18n.text("A fillet or chamfer could not be made: its edges are left square. Try a smaller size, or look for a pad that hangs over a hole or pocket.");
}
