const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const v3 = @import("graven_layout").geom.v3;
const redraw = @import("../redraw.zig");
const docviews = @import("graven_ui").views;
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const tabs = @import("../tabs.zig");
const cut_view = @import("cut_view.zig");
const doc = @import("../doc.zig");
const canvas_navigate = @import("../canvas/navigate.zig");
const words = @import("../words.zig");

pub const Cam3d = struct {
    set: bool = false,
    yaw: f64 = -0.5,
    pitch: f64 = 0.85,
    ppm: f64 = 1,
    target: [3]f64 = .{ 0, 0, 0 },
    /// Heights as shown, 0 to 1: 0 flattens everything onto the plane
    /// (the switch from the 2D view starts there and grows to 1).
    squash: f64 = 1,

    pub fn unsquashed(c: Cam3d) Cam3d {
        var u = c;
        u.squash = 1;
        return u;
    }
};

/// A canvas view switching between its 2D and 3D loops (the owner,
/// 2026-12-08: "two separate drawing and interaction loops that may be
/// selected between for the canvas viewport"; 3D starts as the 2D view in
/// 3D space and animates to an isometric view): the camera moved from
/// `from` to `to` over `switch_ns`, eased; `back`: then the 2D loop again.
const CamMove = struct {
    from: Cam3d,
    to: Cam3d,
    /// When it started (0: not yet, waiting for the mesh).
    t0: i128 = 0,
    back: bool = false,
};

pub var cam_moves: [docviews.max_views]?CamMove = @splat(null);

const switch_ns: f64 = 650 * std.time.ns_per_ms;

/// The isometric view of the switch: from the front-right-top corner.
fn isoCam(c: Cam3d) Cam3d {
    var t = c;
    t.yaw = std.math.pi / 4.0;
    t.pitch = std.math.acos(@as(f64, 1.0 / @sqrt(3.0)));
    t.squash = 1;
    return t;
}

/// The camera a 2D view (`v`: centre and scale) is in 3D: straight down,
/// flat.
fn flatCam(v: app.View) Cam3d {
    return .{ .set = true, .yaw = 0, .pitch = 0, .ppm = v.ppm, .target = .{ v.cx, v.cy, 0 }, .squash = 0 };
}

/// Canvas view `v` switched to its other loop in place, animated.
pub fn switchDepth(v: u8) void {
    const view = &app.vl.views[v];
    if (!view.solid) {
        const look = if (v == app.vl.active) doc.state.view else app.view_slots[v].view;
        if (!(look.ppm > 0)) {
            view.solid = true;
            cams[v] = .{};
            return;
        }
        const from = flatCam(look);
        cams[v] = from;
        cam_moves[v] = .{ .from = from, .to = isoCam(from) };
        view.solid = true;
        app.tell("In 3D: the canvas rising from the plane. 3: back to 2D; Shift+3: a 3D view beside. ");
    } else {
        // Back down: straight down, flat, the yaw the nearest whole turn.
        const c = cams[v];
        var to = c;
        to.yaw = @round(c.yaw / (2 * std.math.pi)) * 2 * std.math.pi;
        to.pitch = 0;
        to.squash = 0;
        cam_moves[v] = .{ .from = c, .to = to, .t0 = 0, .back = true };
    }
    redraw.ask();
}

/// The switch's camera this frame (view `v`), the move ended when it is
/// done; false while it waits for the mesh.
pub fn stepCamMove(v: u8, cam: *Cam3d) void {
    const mv = &(cam_moves[v] orelse return);
    const now: i128 = platform.monotonicNs();
    if (mv.t0 == 0) mv.t0 = now;
    const t: f64 = std.math.clamp(@as(f64, @floatFromInt(now - mv.t0)) / switch_ns, 0, 1);
    // Smooth at both ends.
    const e = t * t * (3 - 2 * t);
    const a = mv.from;
    const b = mv.to;
    cam.* = .{ .set = true, .yaw = a.yaw + (b.yaw - a.yaw) * e, .pitch = a.pitch + (b.pitch - a.pitch) * e, .ppm = a.ppm * std.math.pow(f64, b.ppm / a.ppm, e), .squash = a.squash + (b.squash - a.squash) * e, .target = .{
        a.target[0] + (b.target[0] - a.target[0]) * e,
        a.target[1] + (b.target[1] - a.target[1]) * e,
        a.target[2] + (b.target[2] - a.target[2]) * e,
    } };
    if (t < 1) {
        redraw.ask();
        return;
    }
    const back = mv.back;
    cam_moves[v] = null;
    if (back) {
        // The 2D loop again, looking where the camera looked.
        const look: app.View = .{ .cx = cam.target[0], .cy = cam.target[1], .ppm = cam.ppm };
        app.view_slots[v].view.cx = look.cx;
        app.view_slots[v].view.cy = look.cy;
        app.view_slots[v].view.ppm = look.ppm;
        app.view_slots[v].view.fit = null;
        if (v == app.vl.active) {
            doc.state.view.cx = look.cx;
            doc.state.view.cy = look.cy;
            doc.state.view.ppm = look.ppm;
            doc.state.view.fit = null;
        }
        app.vl.views[v].solid = false;
        cams[v] = .{};
        redraw.ask();
    }
}

pub var cams: [docviews.max_views]Cam3d = @splat(.{});

/// The camera's axes: right, up and forward (into the scene). Pitch 0
/// looks straight down; yaw turns about the vertical.
pub fn camAxes(c: Cam3d) [3][3]f64 {
    const cy = @cos(c.yaw);
    const sy = @sin(c.yaw);
    const cp = @cos(c.pitch);
    const sp = @sin(c.pitch);
    // Heights scaled by `squash` (the switch from 2D): z's share of each.
    const z = c.squash;
    return .{ .{ cy, sy, 0 }, .{ -sy * cp, cy * cp, sp * z }, .{ -sy * sp, cy * sp, -cp * z } };
}

/// The mesh drawn as camera `c` sees it, within `area`: triangles facing
/// it, in an order exact for prisms seen from above (see below), each
/// shaded by how it faces a light over the viewer's left shoulder.
/// The cut plane of view `view` over mesh `ms`, seen by camera `c`: the
/// section's outline in 3D where the plane crosses the parts, the plane's
/// edge round them, and the section drawn flat in an inset in the view's
/// bottom right corner (filled even-odd, outlined), with its extent.
/// The part of a view that the overlays (pinned panes, the expression
/// bar) leave clear.
pub fn viewFree(area: dvui.Rect.Physical) dvui.Rect.Physical {
    const ns = dvui.windowNaturalScale();
    const ins = app.overlayInsets();
    const x0 = @max(area.x, area.x + ins.left * ns);
    return .{ .x = x0, .y = area.y, .w = @max(1, area.w - (ins.left + ins.right) * ns), .h = @max(1, area.h - ins.bottom * ns) };
}

/// The view cube with the axis legend (the owner, 2026-12-08): a
/// translucent cube in the 3D view's top right corner turned as the camera
/// is, its edges and corners chamfered, its faces named (Top, Front, Right
/// …), and the x, y and z axes drawn from its centre in red, green and
/// blue. Each of its 26 facets is a view to click: a face looks straight
/// at it, an edge's chamfer from 45° between its two faces, a corner's from
/// along the cube's diagonal (isometric). The corners are cut deep (the
/// owner, 2026-12-09), past the chamfers into the faces, so each corner is
/// a hexagon (a bigger target than a triangle) and each face an octagon.
/// A click turns the camera there animated, as the switch from 2D does.
pub const view_cube = struct {
    /// Its box in the view, physical pixels.
    pub fn rect(area: dvui.Rect.Physical) dvui.Rect.Physical {
        const s = dvui.windowNaturalScale();
        const size = 170 * s;
        const free = viewFree(area);
        return .{ .x = free.x + free.w - size - 14 * s, .y = free.y + 44 * s, .w = size, .h = size };
    }

    /// How far the chamfers cut in from each edge (the cube is 2 across).
    const chamfer = 0.32;
    /// The corner cut, as the plane |x|+|y|+|z| = 1 + 2k - corner_cut
    /// (k = 1 - chamfer): the chamfer's own width makes each corner a
    /// regular hexagon.
    const corner_cut = chamfer;

    const Facet = struct {
        /// Outward normal, unit length.
        n: [3]f64,
        pts: [8][3]f64,
        /// 8: a face (octagon); 4: an edge's chamfer; 6: a corner's.
        len: usize,
        name: []const u8 = "",
    };

    const face_names = [6][]const u8{ "Right", "Left", "Back", "Front", "Top", "Bottom" };

    /// The 26 facets: 6 faces, 12 edges' chamfers, 8 corners'.
    const facets: [26]Facet = blk: {
        @setEvalBranchQuota(20_000);
        var out: [26]Facet = undefined;
        var at: usize = 0;
        const k = 1 - chamfer;
        // Where a corner's plane meets the faces and chamfers next to it.
        const m = k - corner_cut;
        // Faces: axis a, sign sg.
        for (0..3) |a| for ([2]f64{ 1, -1 }, 0..) |sg, si| {
            var n: [3]f64 = .{ 0, 0, 0 };
            n[a] = sg;
            const b = (a + 1) % 3;
            const c = (a + 2) % 3;
            var f: Facet = .{ .n = n, .pts = undefined, .len = 8, .name = face_names[2 * a + si] };
            // The square's corners in turn, each cut off: the point on
            // the side from the last corner, then on the side to the next.
            const signs = [4][2]f64{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
            for (signs, 0..) |q, j| {
                const prev = signs[(j + 3) % 4];
                var p = n;
                p[b] = q[0] * (if (prev[0] != q[0]) m else k);
                p[c] = q[1] * (if (prev[1] != q[1]) m else k);
                f.pts[2 * j] = p;
                p[b] = q[0] * (if (prev[0] != q[0]) k else m);
                p[c] = q[1] * (if (prev[1] != q[1]) k else m);
                f.pts[2 * j + 1] = p;
            }
            out[at] = f;
            at += 1;
        };
        // Edges: between the faces along axes a and b (signs sa, sb),
        // running along the third.
        for ([3][2]usize{ .{ 0, 1 }, .{ 1, 2 }, .{ 0, 2 } }) |ab| {
            const a = ab[0];
            const b = ab[1];
            const c = 3 - a - b;
            for ([2]f64{ 1, -1 }) |sa| for ([2]f64{ 1, -1 }) |sb| {
                var n: [3]f64 = .{ 0, 0, 0 };
                n[a] = sa / @sqrt(2.0);
                n[b] = sb / @sqrt(2.0);
                var f: Facet = .{ .n = n, .pts = undefined, .len = 4 };
                const quad = [4][3]f64{ .{ 1, k, -1 }, .{ 1, k, 1 }, .{ k, 1, 1 }, .{ k, 1, -1 } };
                for (quad, 0..) |q, j| {
                    var p: [3]f64 = .{ 0, 0, 0 };
                    p[a] = sa * q[0];
                    p[b] = sb * q[1];
                    p[c] = q[2] * m;
                    f.pts[j] = p;
                }
                out[at] = f;
                at += 1;
            };
        }
        // Corners: signs sx, sy, sz.
        for ([2]f64{ 1, -1 }) |sx| for ([2]f64{ 1, -1 }) |sy| for ([2]f64{ 1, -1 }) |sz| {
            const sg = [3]f64{ sx, sy, sz };
            var f: Facet = .{ .n = .{ sx / @sqrt(3.0), sy / @sqrt(3.0), sz / @sqrt(3.0) }, .pts = undefined, .len = 6 };
            // A hexagon: by turns on a face (one coordinate 1) and on a
            // chamfer, round the corner.
            const hex = [6][3]f64{ .{ 1, k, m }, .{ 1, m, k }, .{ k, m, 1 }, .{ m, k, 1 }, .{ m, 1, k }, .{ k, 1, m } };
            for (hex, 0..) |q, j| {
                for (0..3) |a| f.pts[j][a] = sg[a] * q[a];
            }
            out[at] = f;
            at += 1;
        };
        break :blk out;
    };

    fn scale(r: dvui.Rect.Physical) f64 {
        return r.w / 4.6;
    }

    fn cubePoint(r: dvui.Rect.Physical, ax: [3][3]f64, p: [3]f64) dvui.Point.Physical {
        const k = scale(r);
        return .{ .x = @floatCast(r.x + r.w / 2 + v3.dot(p, ax[0]) * k), .y = @floatCast(r.y + r.h / 2 - v3.dot(p, ax[1]) * k) };
    }

    /// How much facet `f` faces the viewer (above 0: seen).
    fn facing(f: Facet, ax: [3][3]f64) f64 {
        return -v3.dot(f.n, ax[2]);
    }

    /// Facet `f` on screen, wound one way (fillConvex wants that).
    fn screen(r: dvui.Rect.Physical, ax: [3][3]f64, f: Facet, buf: *[8]dvui.Point.Physical) []dvui.Point.Physical {
        const pts = buf[0..f.len];
        for (f.pts[0..f.len], pts) |q, *o| o.* = cubePoint(r, ax, q);
        const cross = (pts[1].x - pts[0].x) * (pts[2].y - pts[0].y) - (pts[1].y - pts[0].y) * (pts[2].x - pts[0].x);
        if (cross < 0) std.mem.reverse(dvui.Point.Physical, pts);
        return pts;
    }

    pub fn draw(area: dvui.Rect.Physical, c: Cam3d) void {
        const r = rect(area);
        const s = dvui.windowNaturalScale();
        const ax = camAxes(c);
        const hover = hit(area, c, dvui.currentWindow().mouse_pt);
        const font = words.font(.small);
        var order: [facets.len]usize = undefined;
        for (&order, 0..) |*o, i| o.* = i;
        std.mem.sort(usize, &order, ax, struct {
            fn far(a: [3][3]f64, x: usize, y: usize) bool {
                return facing(facets[x], a) < facing(facets[y], a);
            }
        }.far);
        const paper: dvui.Color = .{ .r = 0xf4, .g = 0xf1, .b = 0xea };
        // The far side first, faint through the near side; the axes from
        // the centre inside the cube, then the near side over them.
        for (order) |i| {
            const f = facets[i];
            if (facing(f, ax) > 1e-3) continue;
            var buf: [8]dvui.Point.Physical = undefined;
            const pts = screen(r, ax, f, &buf);
            dvui.Path.fillConvex(.{ .points = pts }, .{ .color = .{ .color = paper.opacity(0.18) } });
            dvui.Path.stroke(.{ .points = pts }, .{ .thickness = s, .color = .{ .color = app.colors.edge.opacity(0.18) }, .closed = true });
        }
        for (0..3) |k| axis(r, ax, k, 0, 1, false);
        for (order) |i| {
            const f = facets[i];
            const fc = facing(f, ax);
            if (fc <= 1e-3) continue;
            var buf: [8]dvui.Point.Physical = undefined;
            const pts = screen(r, ax, f, &buf);
            const lit: f32 = @floatCast(0.80 + 0.20 * fc);
            // Under the pointer: tinted towards the selection colour, and
            // less see-through.
            const on = hover != null and hover.? == i;
            const base: dvui.Color = if (on) paper.lerp(app.colors.select, 0.5) else paper;
            const col: dvui.Color = .{ .r = @intFromFloat(@as(f32, @floatFromInt(base.r)) * lit), .g = @intFromFloat(@as(f32, @floatFromInt(base.g)) * lit), .b = @intFromFloat(@as(f32, @floatFromInt(base.b)) * lit), .a = 255 };
            dvui.Path.fillConvex(.{ .points = pts }, .{ .color = .{ .color = col.opacity(if (on) 0.85 else 0.6) } });
            dvui.Path.stroke(.{ .points = pts }, .{ .thickness = s, .color = .{ .color = app.colors.edge.opacity(0.55) }, .closed = true });
            if (f.name.len > 0 and fc > 0.45) {
                const mid = cubePoint(r, ax, f.n);
                const sz = font.textSize(f.name);
                const tc = dvui.themeGet().color(.window, .text).opacity(@floatCast(@min(1, (fc - 0.45) * 2.5)));
                dvui.renderText(.{ .font = font, .text = f.name, .rs = .{ .r = r, .s = s }, .p = .{ .x = mid.x - sz.w * s / 2, .y = mid.y - sz.h * s / 2 }, .color = tc }) catch {};
            }
        }
        // Past the cube: the axes whole, and their names past their tips.
        for (0..3) |k| axis(r, ax, k, 1, 2.05, true);
    }

    /// Axis `k` of the legend from the cube's centre, drawn from `from` to
    /// `to` along it (the cube is 2 across); `named`: its name past `to`.
    fn axis(r: dvui.Rect.Physical, ax: [3][3]f64, k: usize, from: f64, to: f64, named: bool) void {
        const s = dvui.windowNaturalScale();
        const axis_cols = [3]dvui.Color{ .{ .r = 0xd0, .g = 0x3a, .b = 0x32 }, .{ .r = 0x2e, .g = 0x9a, .b = 0x45 }, .{ .r = 0x2f, .g = 0x6f, .b = 0xd6 } };
        const axis_names = [3][]const u8{ "x", "y", "z" };
        var a0: [3]f64 = .{ 0, 0, 0 };
        a0[k] = from;
        var tip: [3]f64 = .{ 0, 0, 0 };
        tip[k] = to;
        const o = cubePoint(r, ax, a0);
        const t = cubePoint(r, ax, tip);
        dvui.Path.stroke(.{ .points = &.{ o, t } }, .{ .thickness = 2.2 * s, .color = .{ .color = axis_cols[k] } });
        if (!named) return;
        const font = dvui.Font.theme(.body);
        const sz = font.textSize(axis_names[k]);
        const base = cubePoint(r, ax, .{ 0, 0, 0 });
        const dx = t.x - base.x;
        const dy = t.y - base.y;
        const len = @max(1, @sqrt(dx * dx + dy * dy));
        const lx = t.x + dx / len * 9 * s;
        const ly = t.y + dy / len * 9 * s;
        dvui.renderText(.{ .font = font, .text = axis_names[k], .rs = .{ .r = r.outset(.all(24 * s)), .s = s }, .p = .{ .x = lx - sz.w * s / 2, .y = ly - sz.h * s / 2 }, .color = axis_cols[k] }) catch {};
    }

    /// The facet under `p`, if the cube is there (the nearest seen one).
    fn hit(area: dvui.Rect.Physical, c: Cam3d, p: dvui.Point.Physical) ?usize {
        const r = rect(area);
        if (!r.contains(p)) return null;
        const ax = camAxes(c);
        var best: ?usize = null;
        var best_f: f64 = 0;
        for (facets, 0..) |f, i| {
            const fc = facing(f, ax);
            if (fc <= 1e-3) continue;
            var buf: [8]dvui.Point.Physical = undefined;
            const pts = screen(r, ax, f, &buf);
            var inside = true;
            for (0..pts.len) |k| {
                const a = pts[k];
                const b = pts[(k + 1) % pts.len];
                const cr = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
                if (cr < 0) inside = false;
            }
            if (inside and fc > best_f) {
                best = i;
                best_f = fc;
            }
        }
        return best;
    }

    /// The camera's turn and tilt that look at the cube along `-n` (`n`
    /// toward the viewer), as `camAxes` reads them; straight down or up:
    /// no turn.
    fn lookAlong(n: [3]f64) [2]f64 {
        const pitch = std.math.acos(std.math.clamp(n[2], -1, 1));
        const yaw = if (@abs(n[0]) + @abs(n[1]) < 1e-9) 0 else std.math.atan2(n[0], -n[1]);
        return .{ yaw, pitch };
    }

    /// A press on the cube: the camera turned to look at the facet
    /// pressed. True when it took the press.
    fn press(area: dvui.Rect.Physical, cam: *Cam3d, v: u8, p: dvui.Point.Physical) bool {
        if (!rect(area).contains(p)) return false;
        if (hit(area, cam.*, p)) |i| {
            const yp = lookAlong(facets[i].n);
            var to = cam.*;
            to.set = true;
            // The short way round.
            const tau = 2 * std.math.pi;
            to.yaw = yp[0] + @round((cam.yaw - yp[0]) / tau) * tau;
            to.pitch = yp[1];
            cam_moves[v] = .{ .from = cam.*, .to = to };
            redraw.ask();
        }
        return true;
    }
};

/// Camera `c` fitted to the mesh within `area`.
pub fn fitCam(c: *Cam3d, area: dvui.Rect.Physical, ms: occt3d.Mesh) void {
    var lo: [3]f64 = .{ std.math.inf(f64), std.math.inf(f64), std.math.inf(f64) };
    var hi: [3]f64 = .{ -std.math.inf(f64), -std.math.inf(f64), -std.math.inf(f64) };
    for (ms.pos) |p| for (0..3) |k| {
        lo[k] = @min(lo[k], p[k]);
        hi[k] = @max(hi[k], p[k]);
    };
    if (!(hi[0] >= lo[0])) return;
    c.target = .{ (lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2 };
    // Its box as the camera sees it, turned as it is, within the view.
    const ax = camAxes(c.*);
    var seen: [2]f64 = .{ 0, 0 };
    for (&seen, 0..) |*w, i| for (0..3) |k| {
        w.* += @abs(ax[i][k]) * (hi[k] - lo[k]);
    };
    c.ppm = 0.85 * @min(area.w / @max(seen[0], 1), area.h / @max(seen[1], 1));
    c.set = true;
    // GRAVEN_CAM3D=yaw,pitch[,zoom[,x,y]]: the camera's turn and tilt
    // (degrees), zoom over the fit, and the point looked at (mm), for
    // screenshots.
    if (platform.env("GRAVEN_CAM3D")) |spec| {
        var v: [5]?f64 = @splat(null);
        var it = std.mem.splitScalar(u8, spec, ',');
        for (&v) |*x| x.* = if (it.next()) |t| std.fmt.parseFloat(f64, std.mem.trim(u8, t, " ")) catch null else null;
        if (v[0]) |y| c.yaw = std.math.degreesToRadians(y);
        if (v[1]) |pt| c.pitch = std.math.degreesToRadians(pt);
        if (v[2]) |z| c.ppm *= z;
        if (v[3] != null and v[4] != null) c.target = .{ v[3].?, v[4].?, c.target[2] };
    }
}

pub var mfg_drag: dvui.Point.Physical = .{};

/// A mouse event `e` in a 3D view (`v`, its box `wd` over `area`), seen
/// by camera `cam`: a drag orbits, with Shift pans; the wheel zooms about
/// the pointer. A press in an inactive view makes it the active one.
pub fn orbitEvent(e: *dvui.Event, wd: *dvui.WidgetData, area: dvui.Rect.Physical, cam: *Cam3d, v: u8, active: bool) void {
    const me = e.evt.mouse;
    switch (me.action) {
        .press => if (dvui.eventMatchSimple(e, wd)) {
            e.handle(@src(), wd);
            if (!active) tabs.choose(v);
            if (!(cam_moves[v] != null and cam_moves[v].?.back) and view_cube.press(area, cam, v, me.p)) return;
            dvui.captureMouse(wd, e.num);
            mfg_drag = me.p;
        },
        .release => if (dvui.captured(wd.id)) {
            e.handle(@src(), wd);
            dvui.captureMouse(null, e.num);
        },
        .motion => if (dvui.captured(wd.id)) {
            e.handle(@src(), wd);
            const dx: f64 = me.p.x - mfg_drag.x;
            const dy: f64 = me.p.y - mfg_drag.y;
            // Turning by the drag's length on screen, whatever the scale.
            const turn = 0.008 / @as(f64, dvui.windowNaturalScale());
            if (me.mod.shift()) {
                const ax = camAxes(cam.*);
                for (0..3) |k| cam.target[k] += (-dx * ax[0][k] + dy * ax[1][k]) / cam.ppm;
            } else {
                cam.yaw -= dx * turn;
                // Over the top and round to straight underneath (the owner,
                // 2026-12-07): from above (0) to below (pi).
                cam.pitch = std.math.clamp(cam.pitch - dy * turn, 0, std.math.pi);
            }
            mfg_drag = me.p;
        },
        .wheel_y => |dy| if (dvui.eventMatchSimple(e, wd)) {
            e.handle(@src(), wd);
            // Ctrl: the cut plane moved along its axis (0.25 mm a notch's
            // worth on screen, finer zoomed in).
            if (me.mod.control() and cut_view.view_cuts[v].axis != null) {
                cut_view.view_cuts[v].at += @as(f64, dy) / 120.0 * @max(0.05, 25 / cam.ppm);
                redraw.ask();
                return;
            }
            // About the pointer: what is under it stays there.
            const z = canvas_navigate.heldZoom(cam.target[0], cam.target[1], cam.ppm, @exp(@log(1.003) * @as(f64, dy)));
            const ox: f64 = me.p.x - (area.x + area.w / 2);
            const oy: f64 = me.p.y - (area.y + area.h / 2);
            const k = (1 - 1 / z) / cam.ppm;
            const ax = camAxes(cam.*);
            for (0..3) |q| cam.target[q] += ox * k * ax[0][q] - oy * k * ax[1][q];
            cam.ppm *= z;
        },
        else => {},
    }
}

// Fabrication checks (DRC) and the process's simulation --------------------------
//
// Run only when asked (C, View or File menu, or Check this panel in a
// panel's Fabrication), never as the document changes: the results stand
// as of their run, marked out of date once it has changed. They show as
// result layers above the document's own, each shown or hidden: stroke
// findings, gap findings, the rest (cap height, depths, colours, size),
// and the process simulated (FDM: the walls a slicer would lay). Kept for
// the session, not saved, not undone.
