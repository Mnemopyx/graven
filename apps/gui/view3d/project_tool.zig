const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const geom = layout.geom;
const ObjectId = layout.model.ObjectId;
const app = @import("../main.zig");
const camera3d = @import("camera3d.zig");
const cut_view = @import("cut_view.zig");
const shade3d = @import("shade3d.zig");
const gen_objects = @import("../gen_objects.zig");
const doc = @import("../doc.zig");
const faces = @import("faces.zig");

/// The view the tool is on in, if any.
pub var proj_tool: ?u8 = null;

/// Where the pointer last touched an object, with the tool on.
var proj_hit: ?faces.Hit = null;

var proj_drag: ?dvui.Point.Physical = null;

/// The face under the pointer with the tool on, for the view to tint.
pub fn hoverFace() ?faces.FaceRef {
    return if (proj_hit) |h| h.face else null;
}

/// The sketch the tool projects: the one chosen, else the newest.
pub fn projSketch() ?usize {
    switch (doc.state.context) {
        .sketch_def => |i| if (i < doc.state.model.sketches.items.len) return i,
        else => {},
    }
    return if (doc.state.model.sketches.items.len > 0) doc.state.model.sketches.items.len - 1 else null;
}

/// The face under screen point `sp` in space `si`'s depth (`area`,
/// `cam`), picked as every face in 3D is (`faces.pick`): any object's, so
/// the pointer shows what it is over even where projecting cannot go yet.
fn projPick(si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d, sp: dvui.Point.Physical) ?faces.Hit {
    const s = faces.shownFor(si) orelse return null;
    return faces.pick(s, area, cam, sp, .{});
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
            redraw.ask();
        },
        .press => if (me.button == .left and dvui.eventMatchSimple(e, wd)) {
            proj_drag = me.p;
        },
        .release => if (me.button == .left) if (proj_drag) |pd| {
            proj_drag = null;
            const moved = @abs(me.p.x - pd.x) + @abs(me.p.y - pd.y);
            if (moved > 4 * dvui.windowNaturalScale()) return false;
            const h = projPick(si, area, cam, me.p) orelse return false;
            const gen = switch (h.face.owner) {
                .generated => |id| id,
                else => {
                    app.tell("Projecting into panels and 3D references is not built yet: choose a generated object's face. ");
                    return false;
                },
            };
            const k = projSketch() orelse return false;
            const pl = faces.planeAt(h.p, h.n);
            const targets = dvui.currentWindow().arena().dupe(ObjectId, &.{gen}) catch return false;
            const p: layout.model.Projection = .{ .sketch = layout.space_list.refTo(layout.model.SketchItem, doc.state.model.sketches.items[k]), .origin = pl.o, .x = pl.x, .normal = pl.n, .mode = .through, .targets = targets };
            if (dvui.captured(wd.id)) dvui.captureMouse(null, e.num);
            e.handle(@src(), wd);
            _ = app.act(.addProjection, .{ si, p }) catch {
                app.tell("It could not be projected there. ");
                return true;
            };
            doc.state.context = .{ .generated = gen };
            proj_tool = null;
            proj_hit = null;
            app.tell("Projected through the object; its modes are in Properties. ");
            return true;
        },
        else => {},
    }
    return false;
}

/// The tool's preview: the sketch's profiles on the plane touching the
/// face under the pointer, and the plane's normal.
pub fn projPreview(si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d) void {
    const h = proj_hit orelse return;
    const k = projSketch() orelse return;
    const ar = dvui.currentWindow().arena();
    const fs = doc.state.model.sketches.items[k].usedConst().faces(ar) catch return;
    const pl = faces.planeAt(h.p, h.n);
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
    _ = si;
    // Where it cannot go yet, only the face (tinted as the mesh is drawn).
    if (h.face.owner != .generated) return;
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
