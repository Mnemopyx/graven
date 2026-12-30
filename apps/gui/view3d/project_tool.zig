//! Project plane onto surface (`lib/tools/canvas/project.zig`; 5 in a 3D
//! view): which sketch it puts there, and what it shows before the click.
const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const v3 = layout.geom.v3;
const geom = layout.geom;
const app = @import("../main.zig");
const camera3d = @import("camera3d.zig");
const shade3d = @import("shade3d.zig");
const doc = @import("../doc.zig");
const curves = @import("../curves.zig");
const faces = @import("faces.zig");
const face_tool = @import("face_tool.zig");
const tools = @import("graven_tools");

/// The sketch the tool projects: the one chosen, else the newest.
pub fn projSketch() ?usize {
    switch (doc.state.context) {
        .sketch_def => |i| if (i < doc.state.model.sketches.items.len) return i,
        else => {},
    }
    return if (doc.state.model.sketches.items.len > 0) doc.state.model.sketches.items.len - 1 else null;
}

/// The tool's preview: the sketch's profiles on the plane touching the
/// face under the pointer, and the plane's normal.
pub fn projPreview(v: u8, si: usize, area: dvui.Rect.Physical, cam: camera3d.Cam3d) void {
    const h = face_tool.hover(v) orelse return;
    const k = projSketch() orelse return;
    const ar = dvui.currentWindow().arena();
    const fs = doc.state.model.sketches.items[k].usedConst().faces(ar) catch return;
    const pl = faces.planeAt(h.p, h.n);
    const y = v3.cross(pl.n, pl.x);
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
    const col = shade3d.hover_colour;
    // Where it cannot go yet, only the face (tinted as the mesh is drawn).
    if (!tools.canvas.projectTakes(face_tool.faceOf(si, h))) return;
    for (fs) |f| for (0..1 + f.holes.len) |wi| {
        const w = if (wi == 0) f.outer else f.holes[wi - 1];
        const pts = curves.ring(ar, w.segments, .{ .tol = curves.at(cam.ppm) }) catch continue;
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
