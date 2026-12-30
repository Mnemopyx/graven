//! Reference planes in a 3D view (the owner, 2026-12-09: "Need the
//! ability to create reference planes in the 3D view. This is a new tool.
//! These have an origin and x, y axes in 3D space. They may be used as
//! source planes for projection, cut planes to be used as external
//! geometry in sketches, other uses later").
//!
//! The Reference plane tool (6 in a canvas's 3D view, and its ribbon key)
//! places one on the face under the pointer: its origin where the click
//! lands, its normal the face's, x level where it can be (`faces.planeAt`,
//! the same plane Project plane onto surface uses). With a flat face
//! already chosen, the tool puts one on that face's centre at once. A
//! plane is drawn as a translucent square with its x (red) and y (green)
//! axes and its name; a click on it chooses it, and Properties shows and
//! moves it, flips it, projects a sketch from it or removes it.
const std = @import("std");
const i18n = @import("../i18n.zig");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const v3 = layout.geom.v3;
const ObjectId = layout.model.ObjectId;
const RefPlane = layout.model.RefPlane;
const app = @import("../main.zig");
const accepted = @import("../fields.zig");
const camera3d = @import("camera3d.zig");
const shade3d = @import("shade3d.zig");
const faces = @import("faces.zig");
const project_tool = @import("project_tool.zig");
const face_tool = @import("face_tool.zig");
const canvas_run = @import("../canvas/run.zig");
const tools = @import("graven_tools");
const doc = @import("../doc.zig");
const geom = layout.geom;
const occt3d = @import("graven_occt3d");
const mesh_jobs = @import("mesh_jobs.zig");
const gen_objects = @import("../gen_objects.zig");
const platform = @import("graven_platform");
const sketch_session = @import("../sketch/session.zig");

/// The tile whose 3D reference's planes are shown (and placed by the
/// tool): the last one a plane was put on, or a face of it chosen.
pub var plane_tile: ObjectId = .none;

/// Where the 3D reference tile `tile` carries stands in space `si`'s view,
/// and which reference it is.
pub fn tileFrame(si: usize, tile: ObjectId) ?struct { frame: mesh_jobs.Frame, reference: ObjectId } {
    const s = faces.shownFor(si) orelse return null;
    for (s.frames) |f| switch (f.owner) {
        .reference => |r| if (r.tile == tile) return .{ .frame = f, .reference = r.reference },
        else => {},
    };
    return null;
}

/// Reference plane `id` as it stands in space `si`'s view: a space's as
/// it is; a 3D reference's on `plane_tile` (null when that tile does not
/// carry its reference).
pub fn shownPlane(si: usize, id: ObjectId) ?RefPlane {
    const p = (doc.state.model.refPlanePtr(id) orelse return null).*;
    const ref = doc.state.model.refPlaneOwner(id) orelse return p;
    const tf = tileFrame(si, plane_tile) orelse return null;
    if (tf.reference != ref) return null;
    return tf.frame.planeToView(p);
}

/// The space of reference plane `id`.
pub fn spaceOf(id: ObjectId) ?usize {
    for (doc.state.model.spaces.items, 0..) |sp, i| for (sp.ref_planes.items) |p| if (p.id == id) return i;
    return null;
}

/// The tool's key (6, its ribbon key), in space `si`'s 3D view: with a
/// flat face chosen, a plane on that face's centre at once; else the tool
/// chosen, or let go.
pub fn toggle(si: usize) void {
    if (doc.state.tool != .reference_plane) switch (doc.state.context) {
        .face => |f| if (chosenFace(si, f)) |a| return canvas_run.choose(.reference_plane, .{ .at = .{ .x = a.plane.origin()[0], .y = a.plane.origin()[1] }, .on = .{ .face = a } }),
        else => {},
    };
    canvas_run.toggle(.reference_plane);
}

/// Face `f`, flat or of a 3D reference, with the plane on its centre.
fn chosenFace(si: usize, f: faces.FaceRef) ?tools.canvas.Face {
    if (f.owner == .reference) return onReference(si, f);
    const mz = faces.measure(dvui.currentWindow().arena(), faces.shownFor(si) orelse return null, f) orelse return null;
    if (!mz.flat) return null;
    return .{ .of = .nothing, .plane = planeOf(faces.planeAt(mz.centroid, mz.normal)) };
}

pub fn planeOf(pl: faces.Plane) RefPlane {
    return .{ .place = layout.model.standing(pl.o, pl.x, v3.unit(v3.cross(pl.n, pl.x))) };
}

/// Face `f` of a 3D reference (on its tile): the plane's origin on the
/// normal from the face's centre, where the plane touches the face (the
/// owner, 2026-12-09), in the reference's own frame. Null for a face of
/// anything else. The tile's planes are the ones shown from now on.
pub fn onReference(si: usize, f: faces.FaceRef) ?tools.canvas.Face {
    const r = switch (f.owner) {
        .reference => |r| r,
        else => return null,
    };
    const s = faces.shownFor(si) orelse return null;
    const ar = dvui.currentWindow().arena();
    const mz = faces.measure(ar, s, f) orelse return null;
    const n = v3.unit(mz.normal);
    // Out along the normal to the face's farthest point: tangent there.
    var reach: f64 = 0;
    for (faces.faceTris(ar, s, f)) |ti| for (s.mesh.tris[ti]) |vi| {
        reach = @max(reach, v3.dot(v3.sub(v3.from32(s.mesh.pos[vi]), mz.centroid), n));
    };
    const o: [3]f64 = .{ mz.centroid[0] + n[0] * reach, mz.centroid[1] + n[1] * reach, mz.centroid[2] + n[2] * reach };
    const tf = tileFrame(si, r.tile) orelse return null;
    plane_tile = r.tile;
    return .{ .of = .{ .reference = r.reference }, .plane = tf.frame.planeFromView(planeOf(faces.planeAt(o, n))) };
}

/// Where reference plane `p` meets the screen ray through `sp` (`area`,
/// `cam`): its distance along the ray, if within its square.
pub fn rayHit(p: RefPlane, area: dvui.Rect.Physical, cam: camera3d.Cam3d, sp: dvui.Point.Physical) ?f64 {
    const r = faces.ray(area, cam, sp);
    const n = p.normal();
    const den = v3.dot(r.d, n);
    if (@abs(den) < 1e-9) return null;
    const t = v3.dot(v3.sub(p.origin(), r.o), n) / den;
    if (t <= 0) return null;
    const q: [3]f64 = .{ r.o[0] + r.d[0] * t, r.o[1] + r.d[1] * t, r.o[2] + r.d[2] * t };
    const rel = v3.sub(q, p.origin());
    if (@abs(v3.dot(rel, p.x())) > p.size or @abs(v3.dot(rel, p.y())) > p.size) return null;
    return t;
}

/// The reference plane of space `si` nearest under `sp`, and how far.
pub const PlaneHit = struct { id: ObjectId, t: f64 };

pub fn pick(si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d, sp: dvui.Point.Physical) ?PlaneHit {
    if (si >= doc.state.model.spaces.items.len) return null;
    var best: ?PlaneHit = null;
    for (doc.state.model.spaces.items[si].ref_planes.items) |p| if (rayHit(p.*, area, cam, sp)) |t| {
        if (best == null or t < best.?.t) best = .{ .id = p.id, .t = t };
    };
    for (tilePlanes(si)) |p| if (rayHit(p, area, cam, sp)) |t| {
        if (best == null or t < best.?.t) best = .{ .id = p.id, .t = t };
    };
    return best;
}

/// The planes of the 3D reference `plane_tile` carries, as they stand on
/// it in space `si`'s view.
fn tilePlanes(si: usize) []const RefPlane {
    const tf = tileFrame(si, plane_tile) orelse return &.{};
    const m = &doc.state.model;
    const ri = m.reference3dIndex(tf.reference) orelse return &.{};
    const ar = dvui.currentWindow().arena();
    const out = ar.alloc(RefPlane, m.references3d.items[ri].planes.items.len) catch return &.{};
    for (m.references3d.items[ri].planes.items, out) |p, *o| o.* = tf.frame.planeToView(p.*);
    return out;
}

/// Space `si`'s reference planes drawn over a 3D view (`area`, `cam`): each
/// a translucent square, outlined, its x and y axes from its origin and
/// its name; the chosen one stronger. With the tool on, the plane it would
/// make, dashed.
pub fn draw(v: u8, si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d) void {
    if (si >= doc.state.model.spaces.items.len) return;
    const ax = camera3d.camAxes(cam);
    const cx: f64 = area.x + area.w / 2;
    const cy: f64 = area.y + area.h / 2;
    const P = struct {
        fn f(a3: [3][3]f64, c: camera3d.Cam3d, ox: f64, oy: f64, q: [3]f64) dvui.Point.Physical {
            const d = v3.sub(q, c.target);
            return .{ .x = @floatCast(ox + v3.dot(d, a3[0]) * c.ppm), .y = @floatCast(oy - v3.dot(d, a3[1]) * c.ppm) };
        }
    };
    const s = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    const chosen: ?ObjectId = switch (doc.state.context) {
        .ref_plane => |id| id,
        else => null,
    };
    const frame = struct {
        fn one(a3: [3][3]f64, c: camera3d.Cam3d, ox: f64, oy: f64, p: RefPlane, on: bool, ghost: bool, sc: f32, a: std.mem.Allocator) void {
            const edge: dvui.Color = if (ghost) shade3d.hover_colour else if (on) .{ .r = 0xd9, .g = 0x7a, .b = 0x2b } else .{ .r = 0x6a, .g = 0x5a, .b = 0xb8 };
            var corners: [4]dvui.Point.Physical = undefined;
            const sx = [_]f64{ -1, 1, 1, -1 };
            const sy = [_]f64{ -1, -1, 1, 1 };
            for (&corners, 0..) |*q, k| {
                var w: [3]f64 = undefined;
                for (0..3) |j| w[j] = p.origin()[j] + (p.x()[j] * sx[k] + p.y()[j] * sy[k]) * p.size;
                q.* = P.f(a3, c, ox, oy, w);
            }
            var fill = dvui.Path.Builder.init(a);
            for (corners) |q| fill.addPoint(q);
            fill.build().fillConvex(.{ .color = .{ .color = edge.opacity(if (on) 0.22 else 0.12) } });
            dvui.Path.stroke(.{ .points = &corners }, .{ .thickness = @as(f32, if (on) 2.5 else 1.5) * sc, .color = .{ .color = edge }, .closed = true });
            if (ghost) return;
            // Its axes, half its side long: x red, y green; its normal grey.
            const o = P.f(a3, c, ox, oy, p.origin());
            const axes = [_]struct { d: [3]f64, col: dvui.Color }{
                .{ .d = p.x(), .col = .{ .r = 0xd6, .g = 0x2d, .b = 0x2d } },
                .{ .d = p.y(), .col = .{ .r = 0x2a, .g = 0xa0, .b = 0x3c } },
                .{ .d = p.normal(), .col = .{ .r = 0x55, .g = 0x5b, .b = 0x66 } },
            };
            for (axes) |axis| {
                var tip: [3]f64 = undefined;
                for (0..3) |j| tip[j] = p.origin()[j] + axis.d[j] * p.size * 0.6;
                dvui.Path.stroke(.{ .points = &.{ o, P.f(a3, c, ox, oy, tip) } }, .{ .thickness = 2 * sc, .color = .{ .color = axis.col } });
            }
            var dot = dvui.Path.Builder.init(a);
            dot.addRect(.{ .x = o.x - 3 * sc, .y = o.y - 3 * sc, .w = 6 * sc, .h = 6 * sc }, .all(3 * sc));
            dot.build().fillConvex(.{ .color = .{ .color = edge } });
            // Its name by its far corner.
            const at = corners[2];
            const font = words.font(.small);
            const sz = font.textSize(p.name);
            const r: dvui.Rect.Physical = .{ .x = at.x + 4 * sc, .y = at.y - sz.h * sc - 2 * sc, .w = sz.w * sc, .h = sz.h * sc };
            dvui.renderText(.{ .font = font, .text = p.name, .rs = .{ .r = r, .s = sc }, .color = edge }) catch {};
        }
    };
    for (doc.state.model.spaces.items[si].ref_planes.items) |p| frame.one(ax, cam, cx, cy, p.*, chosen != null and chosen.? == p.id, false, s, ar);
    for (tilePlanes(si)) |p| frame.one(ax, cam, cx, cy, p, chosen != null and chosen.? == p.id, false, s, ar);
    if (doc.state.tool == .reference_plane) if (face_tool.hover(v)) |h| frame.one(ax, cam, cx, cy, planeOf(faces.planeAt(h.p, h.n)), false, true, s, ar);
}

/// Properties of reference plane `id`: its origin, axes and normal; moved
/// along its normal, flipped, a sketch projected from it, removed.
/// A plane's turn as yaw, pitch and roll (radians): its frame (x, y,
/// normal) = Rz(yaw) Ry(pitch) Rx(roll).
pub fn anglesOf(p: RefPlane) [3]f64 {
    const n = p.normal();
    const x = p.x();
    const y = p.y();
    const pitch = std.math.asin(std.math.clamp(-x[2], -1.0, 1.0));
    // Straight up or down: yaw and roll turn about the same axis; all of
    // it put in yaw.
    if (@abs(x[2]) > 1 - 1e-9) return .{ std.math.atan2(-y[0], y[1]), pitch, 0 };
    return .{ std.math.atan2(x[1], x[0]), pitch, std.math.atan2(y[2], n[2]) };
}

/// The x and y axes for yaw, pitch and roll (radians).
pub fn axesOf(a: [3]f64) [2][3]f64 {
    const cy = @cos(a[0]);
    const sy = @sin(a[0]);
    const cp = @cos(a[1]);
    const sp = @sin(a[1]);
    const cr = @cos(a[2]);
    const sr = @sin(a[2]);
    return .{
        .{ cy * cp, sy * cp, -sp },
        .{ cy * sp * sr - sy * cr, sy * sp * sr + cy * cr, cp * sr },
    };
}

/// Rounding noise (1e-12 and under) shown as 0.
fn clean(v: f64) f64 {
    return if (@abs(v) < 1e-9) 0 else v;
}

pub fn properties(id: ObjectId) void {
    const p = (doc.state.model.refPlanePtr(id) orelse return).*;
    const on_ref = doc.state.model.refPlaneOwner(id);
    const si_or = spaceOf(id);
    if (on_ref == null and si_or == null) return;
    const muted = words.ink(.quiet);
    dvui.labelNoFmt(@src(), p.name, .{}, .{ .font = dvui.Font.theme(.heading) });
    if (on_ref) |rid| if (doc.state.model.reference3dIndex(rid)) |ri| {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 4 } });
        tl.format("On {s}, so on every tile carrying it; its origin and turn in the reference's own frame (its footprint's centre, its foot).", .{doc.state.model.references3d.items[ri].name}, .{ .color_text = .{ .color = muted } });
        tl.deinit();
    };
    const n = p.normal();
    var next = p;
    var o = p.origin();
    var ax: [2][3]f64 = .{ p.x(), p.y() };
    // Placed by numbers (the owner, 2026-12-09): its origin, and its turn
    // as yaw, pitch and roll (about z, then its own y, then its own x;
    // all 0: the space's xy plane).
    {
        const saved_group = app.pushGroup("ref-plane");
        defer app.popGroup(saved_group);
        const names = [_][]const u8{ "Origin X, mm", "Origin Y, mm", "Origin Z, mm" };
        for (names, 0..) |label, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = k });
            defer row.deinit();
            app.propName(label);
            if (accepted.unitNumberField(@src(), o[k], -1e6, 1e6, layout.units.mm, .{ .expand = .horizontal, .id_extra = k })) |v| o[k] = v;
        }
        const ang = anglesOf(p);
        var turned = ang;
        const deg = 180.0 / std.math.pi;
        const angle_names = [_][]const u8{ "Yaw, °", "Pitch, °", "Roll, °" };
        const lims = [_]f64{ 360, 90, 360 };
        for (angle_names, 0..) |label, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 + k });
            defer row.deinit();
            app.propName(label);
            if (accepted.unitNumberField(@src(), clean(ang[k] * deg), -lims[k], lims[k], layout.units.deg, .{ .expand = .horizontal, .id_extra = 3 + k })) |v| turned[k] = v / deg;
        }
        if (!std.meta.eql(turned, ang)) ax = axesOf(turned);
    }
    app.propText("Normal", "{d:.4}, {d:.4}, {d:.4}", .{ clean(n[0]), clean(n[1]), clean(n[2]) }, 4);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        defer row.deinit();
        words.text(@src(), "Move along its normal", .{}, .{ .gravity_y = 0.5, .margin = .{ .w = 6 } });
        // How far, not a value it keeps: taken, the field is 0 again.
        accepted.measure_id = "ref-plane.move";
        if (accepted.unitNumberField(@src(), 0, -10000, 10000, layout.units.mm, (dvui.Options{ .gravity_y = 0.5 }).min_sizeM(5, 1))) |by| {
            for (0..3) |k| o[k] += n[k] * by;
            dvui.focusWidget(null, null, null);
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        if (words.button(@src(), "Flip", .{}, .{ .gravity_y = 0.5 })) {
            // y turned round: the normal the other way, x kept.
            ax[1] = .{ -ax[1][0], -ax[1][1], -ax[1][2] };
        }
        if (words.button(@src(), "Larger", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } })) next.size = p.size * 1.5;
        if (words.button(@src(), "Smaller", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } })) next.size = p.size / 1.5;
        if (words.button(@src(), "Remove", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } })) {
            _ = app.act(.removeRefPlane, .{id}) catch app.tell("It could not be removed. ");
            doc.state.context = .{ .space = si_or orelse doc.shown_space };
            return;
        }
    }
    if (!std.meta.eql(o, p.origin()) or !std.meta.eql(ax, .{ p.x(), p.y() }) or next.size != p.size) {
        next.place = layout.model.standing(o, ax[0], ax[1]);
        _ = app.act(.setRefPlane, .{ id, next }) catch app.tell("It could not be changed. ");
        return;
    }
    if (on_ref) |rid| {
        trackSlots(id, rid);
        return;
    }
    const si = si_or.?;
    words.text(@src(), "Uses", .{}, .{ .margin = .{ .y = 10 }, .font = dvui.Font.theme(.heading) });
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 4 } });
        tl.addText(i18n.text("A sketch projected from it travels against its normal, through the space's generated objects."), .{ .color_text = .{ .color = muted } });
        tl.deinit();
    }
    if (project_tool.projSketch()) |k| {
        var buf: [160]u8 = undefined;
        const label = std.fmt.bufPrint(&buf, "Project {s} from it", .{doc.state.model.nameOf(doc.state.model.sketches.items[k])}) catch "Project a sketch from it";
        if (dvui.button(@src(), label, .{}, .{ .margin = .{ .y = 4 } })) {
            const pr: layout.model.Projection = .{ .sketch = layout.space_list.refTo(layout.model.SketchItem, doc.state.model.sketches.items[k]), .plane = p.place, .mode = .through };
            _ = app.act(.addProjection, .{ si, pr }) catch app.tell("It could not be projected from there. ");
        }
    } else words.text(@src(), "Draw a sketch to project one from it.", .{}, .{ .color_text = .{ .color = muted } });
}

/// Which tracks lie on reference plane `id` of 3D reference `rid`: for
/// each prototype size carrying the reference, its tracks, each a toggle
/// (`TileSolid.slots`). Their text is projected onto the reference.
fn trackSlots(id: ObjectId, rid: ObjectId) void {
    const m = &doc.state.model;
    const muted = words.ink(.quiet);
    words.text(@src(), "Tracks on it", .{}, .{ .margin = .{ .y = 10 }, .font = dvui.Font.theme(.heading) });
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 4 } });
        tl.addText(i18n.text("A track set on it keeps its place on the tile's face, the face's centre at the plane's origin; its text is projected against the plane's normal onto the reference."), .{ .color_text = .{ .color = muted } });
        tl.deinit();
    }
    const ar = dvui.currentWindow().arena();
    var any = false;
    for (m.prototypes.items, 0..) |pr, pk| for (pr.solids, 0..) |so, sk| {
        if (layout.model.refId(so.reference) != rid) continue;
        any = true;
        var hb: [160]u8 = undefined;
        const head = std.fmt.bufPrint(&hb, "{s}, {d} × {d} u", .{ doc.state.model.nameOf(pr), so.w, so.h }) catch doc.state.model.nameOf(pr);
        dvui.labelNoFmt(@src(), head, .{}, .{ .margin = .{ .y = 6 }, .id_extra = pk * 64 + sk });
        for (pr.tracks.items, 0..) |t, tk| {
            var on = false;
            for (so.slots) |sl| if (layout.model.refId(sl.track) == t.id and layout.model.refId(sl.plane) == id) {
                on = true;
            };
            const was = on;
            if (!dvui.checkbox(@src(), &on, t.name, .{ .id_extra = (pk * 64 + sk) * 256 + tk })) continue;
            if (on == was) continue;
            var slots: std.ArrayList(layout.model.PlaneSlot) = .empty;
            // A track lies on one plane of a size at most.
            for (so.slots) |sl| if (layout.model.refId(sl.track) != t.id) slots.append(ar, sl) catch return;
            if (on) slots.append(ar, .{ .track = m.protoTrackRef(t.id), .plane = m.refPlaneRef(id) }) catch return;
            const solids = ar.dupe(layout.model.TileSolid, pr.solids) catch return;
            solids[sk].slots = slots.items;
            var np = pr.spec(ar) catch return;
            np.solids = solids;
            app.act(.setPrototype, .{ pr.id, np }) catch app.tell("It could not be changed. ");
            return;
        }
    };
    if (!any) words.text(@src(), "No prototype's tiles carry this reference.", .{}, .{ .color_text = .{ .color = muted } });
}

/// Reference plane `id` cut through what its space shows in 3D (its
/// panels as made and its generated objects, exactly, through OCCT): the
/// section's outlines in the plane's own x and y (mm), each closed, in
/// `a`. Empty when it cuts nothing or the space has no depth yet.
pub fn sectionCurves(a: std.mem.Allocator, id: ObjectId) []const []const geom.Point {
    const p = (doc.state.model.refPlanePtr(id) orelse return &.{}).*;
    const si = spaceOf(id) orelse return &.{};
    var out: std.ArrayList([]const geom.Point) = .empty;
    const n = p.normal();
    const one = struct {
        fn f(al: std.mem.Allocator, list: *std.ArrayList([]const geom.Point), s: *occt3d.Solid, off: [3]f64, pl: RefPlane, nn: [3]f64) void {
            const plane: occt3d.Plane = .{ .o = v3.sub(pl.origin(), off), .x = pl.x(), .n = nn };
            for (occt3d.section(al, s, plane, 0.005) catch return) |pts| {
                const closed = al.alloc(geom.Point, pts.len + 1) catch continue;
                @memcpy(closed[0..pts.len], pts);
                closed[pts.len] = pts[0];
                list.append(al, closed) catch {};
            }
        }
    }.f;
    if (mesh_jobs.sourceMesh(.{ .space = app.spaceId(si) }, mesh_jobs.depth_tolerance, null)) |sl| if (sl.failed == null) {
        for (sl.mesh.solids) |k| one(a, &out, k.solid, .{ k.at[0], k.at[1], 0 }, p, n);
    };
    for (doc.state.model.spaces.items[si].generated.items) |g| {
        const gc = gen_objects.genCache(g.*) orelse continue;
        const s = gc.solid orelse continue;
        one(a, &out, s, .{ g.at.x, g.at.y, 0 }, p, n);
    }
    return out.items;
}

/// GRAVEN_PROJECT: a sketch (a round hole and a slanted slot) projected from the chosen
/// generated object's front, a second like it placed behind it; the mode
/// `how` names: `through` (this object only, what it removes
/// kept in its own colour; stopped by the one behind), `through-all`,
/// `single-wall`, `first-hit` (1 deep), `follow` (1 deep), `follow-out`
/// (built out 1).
pub fn projectAsked(how: []const u8) void {
    const gid = switch (doc.state.context) {
        .generated => |id| id,
        else => return,
    };
    const g = (doc.state.model.generatedPtr(gid) orelse return).*;
    const si = gen_objects.spaceOfGenerated(gid) orelse return;
    const gc = gen_objects.genCache(g) orelse return;
    const b = gen_objects.genBox3(gc);
    // For the tool the sketch is about its origin (where the click puts it).
    const mid = if (std.mem.eql(u8, how, "tool")) 0 else (b.lo[2] + b.hi[2]) / 2;
    _ = app.act(.addGenerated, .{ si, doc.state.model.nameOf(g), g.extension, g.operation, g.args, geom.Point{ .x = g.at.x, .y = g.at.y + (b.hi[1] - b.lo[1]) + 8 } }) catch {};
    const idx = app.act(.addSketchSpace, .{"Front cut"}) catch return;
    _ = app.act(.editSketch, .{ idx, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = if (mid == 0) -6 else -9, .y = mid }, .r = 4.5 } } }) catch return;
    _ = app.act(.editSketch, .{ idx, layout.model.SketchEdit{ .slot = .{ .c0 = .{ .x = if (mid == 0) 2 else 4, .y = mid + 3 }, .c1 = .{ .x = if (mid == 0) 10 else 12, .y = mid - 3 }, .r = 2.5 } } }) catch return;
    // `tool`: no projection; the sketch left for the tool (5 in 3D).
    if (std.mem.eql(u8, how, "tool")) return;
    // `plane`: a reference plane stood upright across both bins, along y,
    // then (once their depth is built) a new sketch with its section as
    // external geometry.
    // `plane-props`: the same plane chosen, its Properties shown.
    if (std.mem.eql(u8, how, "plane") or std.mem.eql(u8, how, "plane-props")) {
        const rp: layout.model.RefPlane = .{ .place = layout.model.standing(.{ g.at.x + (b.lo[0] + b.hi[0]) / 2, g.at.y + (b.hi[1] - b.lo[1]) / 2 + 4, (b.lo[2] + b.hi[2]) / 2 }, .{ 0, 1, 0 }, .{ 0, 0, 1 }), .size = 40 };
        const id = app.act(.addRefPlane, .{ si, rp }) catch return;
        doc.state.context = .{ .ref_plane = id };
        if (std.mem.eql(u8, how, "plane")) pending_section = id;
        return;
    }
    const sk = doc.state.model.sketches.items[idx].id;
    const gc2 = gen_objects.genCache(g) orelse return;
    var p = gen_objects.projectionOn(sk, .front, g, gc2, .through);
    p.keep = gen_objects.kept_colour;
    if (std.mem.eql(u8, how, "through-all")) {
        p.targets = &.{};
    } else if (std.mem.eql(u8, how, "single-wall")) {
        p.mode = .single_wall;
    } else if (std.mem.eql(u8, how, "first-hit")) {
        p.mode = .first_hit;
        p.depth = layout.model.measure.mm(1);
    } else if (std.mem.eql(u8, how, "follow") or std.mem.eql(u8, how, "follow-out")) {
        p.mode = .follow;
        p.depth = layout.model.measure.mm(1);
        p.raise = std.mem.eql(u8, how, "follow-out");
    }
    if (p.mode != .through) p.targets = &.{};
    _ = app.act(.addProjection, .{ si, p }) catch |e| std.log.warn("projection: {s}", .{@errorName(e)});
}

/// `GRAVEN_PROJECT=plane`: the plane whose section goes into a new sketch
/// once the space's depth is built (`samplePoll`).
pub var pending_section: ?ObjectId = null;

var sample_sketch_made = false;

pub fn samplePoll() void {
    slotsSamplePoll();
    const id = pending_section orelse return;
    const curves = sectionCurves(dvui.currentWindow().arena(), id);
    if (curves.len == 0) return;
    // The sketch first; its section on a later frame, once it is edited.
    if (!sample_sketch_made) {
        sample_sketch_made = true;
        sketch_session.newSketchInOwnSpace();
        sketch_session.followHome();
        return;
    }
    if (doc.sketch_edit == null) return;
    pending_section = null;
    _ = sketch_session.skEdit(.{ .external = .{ .curves = curves, .reference = id, .face = 0, .construction = false } });
}

var slots_sample_done = false;

/// `GRAVEN_SLOTS3D=1` (with a document whose tiles carry 3D references,
/// e.g. `GRAVEN_SAMPLE=keyboard GRAVEN_DEPTH=1`): once its 3D view is
/// built, a plane "Top" on each reference, square to z through its
/// highest point over its footprint's centre, and every track of every
/// prototype size carrying it set on it.
fn slotsSamplePoll() void {
    if (slots_sample_done) return;
    if (platform.env("GRAVEN_SLOTS3D") == null) {
        slots_sample_done = true;
        return;
    }
    const m = &doc.state.model;
    const si = doc.shown_space;
    const s = faces.shownFor(si) orelse return;
    if (s.frames.len == 0) return;
    slots_sample_done = true;
    var first: ?ObjectId = null;
    for (0..m.references3d.items.len) |ri| {
        const rid = m.references3d.items[ri].id;
        // Its height, from a tile carrying it.
        var top: ?f64 = null;
        for (s.frames) |f| switch (f.owner) {
            .reference => |r| if (r.reference == rid) {
                for (s.owners) |ow| if (std.meta.eql(ow.owner, f.owner)) {
                    var hi: f64 = -std.math.inf(f64);
                    for (s.mesh.tris[ow.tris[0]..ow.tris[1]]) |t| for (t) |vi| {
                        hi = @max(hi, s.mesh.pos[vi][2]);
                    };
                    top = hi - f.place.at.in(layout.units.mm)[2];
                };
                if (first == null) plane_tile = r.tile;
                break;
            },
            else => {},
        };
        const h = top orelse continue;
        const id = app.act(.addReferencePlane, .{ rid, RefPlane{ .name = "Top", .place = layout.model.standing(.{ 0, 0, h }, .{ 1, 0, 0 }, .{ 0, 1, 0 }) } }) catch continue;
        if (first == null) first = id;
        for (m.prototypes.items) |pr| {
            var changed = false;
            const ar = dvui.currentWindow().arena();
            const solids = ar.dupe(layout.model.TileSolid, pr.solids) catch continue;
            for (solids) |*so| if (layout.model.refId(so.reference) == rid) {
                const slots = ar.alloc(layout.model.PlaneSlot, pr.tracks.items.len) catch continue;
                for (pr.tracks.items, slots) |t, *sl| sl.* = .{ .track = m.protoTrackRef(t.id), .plane = m.refPlaneRef(id) };
                so.slots = slots;
                changed = true;
            };
            if (!changed) continue;
            var np = pr.spec(ar) catch continue;
            np.solids = solids;
            app.act(.setPrototype, .{ pr.id, np }) catch {};
        }
    }
    if (first) |id| doc.state.context = .{ .ref_plane = id };
}

/// Which way a face looks, in a 3D reference's own frame (z up; front is
/// toward −y, as a canvas's near edge).
pub const Facing = enum { top, front, back, left, right, bottom };

/// A reference plane on 3D reference `index`'s face facing `f`: its
/// triangles turned within 35° of that way, their centre and mean normal;
/// the origin on that normal from the centre, out to where it touches the
/// face (the owner, 2026-12-09). Named for the way it faces.
pub fn addFacing(index: usize, f: Facing) void {
    const m = &doc.state.model;
    if (index >= m.references3d.items.len) return;
    const ref = m.references3d.items[index].*;
    const ar = dvui.currentWindow().arena();
    while (!mesh_jobs.ref_lock.tryLock()) std.atomic.spinLoopHint();
    const got = mesh_jobs.refMesh(mesh_jobs.refFile(ar, ref), ref.up, ref.units.mm_per(), mesh_jobs.depth_tolerance);
    mesh_jobs.ref_lock.unlock();
    const rm = got orelse {
        app.tell("Its file could not be read. ");
        return;
    };
    if (rm.pos.len == 0) return;
    var lo: [3]f64 = v3.from32(rm.pos[0]);
    var hi = lo;
    for (rm.pos) |p| for (0..3) |k| {
        lo[k] = @min(lo[k], p[k]);
        hi[k] = @max(hi[k], p[k]);
    };
    const shift: [3]f64 = .{ (lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, lo[2] };
    const dir: [3]f64 = switch (f) {
        .top => .{ 0, 0, 1 },
        .bottom => .{ 0, 0, -1 },
        .front => .{ 0, -1, 0 },
        .back => .{ 0, 1, 0 },
        .left => .{ -1, 0, 0 },
        .right => .{ 1, 0, 0 },
    };
    var area: f64 = 0;
    var c: [3]f64 = .{ 0, 0, 0 };
    var nsum: [3]f64 = .{ 0, 0, 0 };
    const cos_max = @cos(std.math.degreesToRadians(35.0));
    for (rm.tris) |t| {
        const p0 = v3.sub(v3.from32(rm.pos[t[0]]), shift);
        const p1 = v3.sub(v3.from32(rm.pos[t[1]]), shift);
        const p2 = v3.sub(v3.from32(rm.pos[t[2]]), shift);
        const cr = v3.cross(v3.sub(p1, p0), v3.sub(p2, p0));
        const a2 = @sqrt(v3.dot(cr, cr));
        if (a2 < 1e-12) continue;
        if (v3.dot(cr, dir) / a2 < cos_max) continue;
        area += a2;
        for (0..3) |k| {
            c[k] += a2 * (p0[k] + p1[k] + p2[k]) / 3;
            nsum[k] += cr[k];
        }
    }
    if (area == 0) {
        app.tell("No face of it looks that way. ");
        return;
    }
    for (&c) |*v| v.* /= area;
    const n = v3.unit(nsum);
    // The face's centre: the middle of its extent across the plane (a
    // face wider at its foot keeps its centre halfway up); then out along
    // the normal to its farthest point.
    const ax = faces.planeAt(c, n);
    const ay = v3.unit(v3.cross(n, ax.x));
    var reach: f64 = 0;
    var ulo: f64 = std.math.inf(f64);
    var uhi: f64 = -std.math.inf(f64);
    var vlo: f64 = std.math.inf(f64);
    var vhi: f64 = -std.math.inf(f64);
    for (rm.tris) |t| {
        const p0 = v3.sub(v3.from32(rm.pos[t[0]]), shift);
        const p1 = v3.sub(v3.from32(rm.pos[t[1]]), shift);
        const p2 = v3.sub(v3.from32(rm.pos[t[2]]), shift);
        const cr = v3.cross(v3.sub(p1, p0), v3.sub(p2, p0));
        const a2 = @sqrt(v3.dot(cr, cr));
        if (a2 < 1e-12 or v3.dot(cr, dir) / a2 < cos_max) continue;
        for ([_][3]f64{ p0, p1, p2 }) |q| {
            const d = v3.sub(q, c);
            reach = @max(reach, v3.dot(d, n));
            ulo = @min(ulo, v3.dot(d, ax.x));
            uhi = @max(uhi, v3.dot(d, ax.x));
            vlo = @min(vlo, v3.dot(d, ay));
            vhi = @max(vhi, v3.dot(d, ay));
        }
    }
    const um = (ulo + uhi) / 2;
    const vm = (vlo + vhi) / 2;
    var o: [3]f64 = undefined;
    for (0..3) |k| o[k] = c[k] + ax.x[k] * um + ay[k] * vm + n[k] * reach;
    const pl = faces.planeAt(o, n);
    const names = [_][]const u8{ "Top", "Front", "Back", "Left", "Right", "Bottom" };
    const id = app.act(.addReferencePlane, .{ ref.id, RefPlane{ .name = names[@backingInt(f)], .place = layout.model.standing(pl.o, pl.x, v3.unit(v3.cross(pl.n, pl.x))), .size = 8 } }) catch {
        app.tell("The plane could not be made. ");
        return;
    };
    _ = id;
    app.sayFmt(.info, "{s} plane added to {s}. ", .{ names[@backingInt(f)], ref.name });
}
