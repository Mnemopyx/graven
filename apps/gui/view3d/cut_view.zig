const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const i18n = @import("../i18n.zig");
const canvas_colours = @import("../canvas/colours.zig");
const v3 = layout.geom.v3;
const docviews = @import("graven_ui").views;
const section3d = @import("../section3d.zig");
const geom = layout.geom;
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const camera3d = @import("camera3d.zig");
const mesh_jobs = @import("mesh_jobs.zig");
const gen_objects = @import("../gen_objects.zig");
const doc = @import("../doc.zig");
const curves = @import("../curves.zig");

/// Each view's cut plane (`section3d`), in a 3D view.
pub var view_cuts: [docviews.max_views]section3d.Cut = @splat(.{});

/// The space whose generated objects the 3D view being drawn shows (their
/// solids at hand: cut exactly), while it is drawn.
pub var cut_space: ?usize = null;

/// The last exact section made per view, kept while nothing changes.
var exact_cuts: [docviews.max_views]?struct { key: u64, arena: std.heap.ArenaAllocator, segs: []section3d.Seg, n: usize } = @splat(null);

/// The exact section (OCCT) by `cut` of the solids a 3D view shows: the
/// mesh's own (`ms.solids`, panels as made) and space `si`'s generated
/// objects, as segments in the section's coordinates (each face's wires
/// flattened as `ppm` pixels a millimetre need), kept for view `view` until the cut or the
/// solids change; with how many solids it cut.
fn exactCut(view: usize, si: ?usize, ms: occt3d.Mesh, cut: section3d.Cut, ppm: f64) ?struct { segs: []const section3d.Seg, n: usize } {
    const axis = cut.axis orelse return null;
    const gens = if (si) |i| doc.state.model.spaces.items[i].generated.items else &.{};
    if (gens.len == 0 and ms.solids.len == 0) return null;
    // Made again when it is seen from twice as near.
    const tol = curves.at(std.math.exp2(@ceil(@log2(@max(ppm, 1e-6)))));
    var h = std.hash.Wyhash.init(@backingInt(axis));
    h.update(std.mem.asBytes(&tol));
    h.update(std.mem.asBytes(&cut.at));
    h.update(std.mem.asBytes(&@intFromPtr(ms.solids.ptr)));
    h.update(std.mem.asBytes(&ms.solids.len));
    for (gens) |g| {
        h.update(std.mem.asBytes(&g.id));
        h.update(std.mem.asBytes(&g.at));
        h.update(g.args);
    }
    const key = h.final();
    if (exact_cuts[view]) |*e| {
        if (e.key == key) return .{ .segs = e.segs, .n = e.n };
        e.arena.deinit();
        exact_cuts[view] = null;
    }
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    const a = arena.allocator();
    var segs: std.ArrayList(section3d.Seg) = .empty;
    var n: usize = 0;
    const uv = axis.plane();
    const one = struct {
        /// Solid `s`, standing at `off`, cut; its section appended.
        fn f(al: std.mem.Allocator, out: *std.ArrayList(section3d.Seg), s: *occt3d.Solid, off: [3]f64, ax: section3d.Axis, at: f64, plane: [2]usize, near: f64) bool {
            // The plane in the solid's own frame, its u and v as the
            // section's (`Axis.plane`), and the shift back.
            const pl: occt3d.Plane = switch (ax) {
                .x => .{ .o = .{ at - off[0], 0, 0 }, .x = .{ 0, 1, 0 }, .n = .{ 1, 0, 0 } },
                .y => .{ .o = .{ 0, at - off[1], 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, -1, 0 } },
                .z => .{ .o = .{ 0, 0, at - off[2] }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } },
            };
            const outlines = occt3d.section(al, s, pl, near) catch return false;
            for (outlines) |pts| {
                for (pts, 0..) |p, i| {
                    const q = pts[(i + 1) % pts.len];
                    out.append(al, .{ .{ p.x + off[plane[0]], p.y + off[plane[1]] }, .{ q.x + off[plane[0]], q.y + off[plane[1]] } }) catch break;
                }
            }
            return outlines.len > 0;
        }
    }.f;
    for (ms.solids) |k| {
        if (one(a, &segs, k.solid, .{ k.at[0], k.at[1], 0 }, axis, cut.at, uv, tol)) n += 1;
    }
    for (gens) |g| {
        const gc = gen_objects.genCache(g.*) orelse continue;
        const s = gc.solid orelse continue;
        if (one(a, &segs, s, .{ g.at.x, g.at.y, 0 }, axis, cut.at, uv, tol)) n += 1;
    }
    exact_cuts[view] = .{ .key = key, .arena = arena, .segs = segs.items, .n = n };
    return .{ .segs = segs.items, .n = n };
}

pub fn drawCut(view: usize, area: dvui.Rect.Physical, c: camera3d.Cam3d, ms: occt3d.Mesh) void {
    if (!app.env_cut_done) {
        app.env_cut_done = true;
        // GRAVEN_CUT=x|y|z[,at]: a cut in every 3D view (for screenshots).
        if (platform.env("GRAVEN_CUT")) |v| {
            var it = std.mem.splitScalar(u8, v, ',');
            const ax = std.meta.stringToEnum(section3d.Axis, it.next() orelse "") orelse null;
            for (&view_cuts) |*cu| {
                cu.axis = ax;
                if (it.peek()) |at| if (std.fmt.parseFloat(f64, at)) |f| {
                    cu.at = f;
                    cu.placed = true;
                } else |_| {};
            }
        }
    }
    const cut = &view_cuts[view];
    const axis = cut.axis orelse return;
    const ar = dvui.currentWindow().arena();
    const s = dvui.windowNaturalScale();
    const k: usize = @backingInt(axis);
    const uv = axis.plane();
    // What the plane may cut: the parts, not the ground plane under them.
    const skip = ar.alloc(bool, ms.tris.len) catch return;
    var lo: [3]f64 = @splat(std.math.inf(f64));
    var hi: [3]f64 = @splat(-std.math.inf(f64));
    for (ms.tris, 0..) |t, i| {
        skip[i] = mesh_jobs.isPlane(ms.colour[i]);
        if (skip[i]) continue;
        for (t) |vi| for (0..3) |q| {
            lo[q] = @min(lo[q], ms.pos[vi][q]);
            hi[q] = @max(hi[q], ms.pos[vi][q]);
        };
    }
    if (!(lo[0] <= hi[0])) return;
    if (!cut.placed) {
        cut.at = (lo[k] + hi[k]) / 2;
        cut.placed = true;
    }
    // Generated objects' solids are at hand: cut exactly (OCCT), their
    // mesh left out of the slice; the rest sliced from the mesh.
    const exact = exactCut(view, cut_space, ms, cut.*, c.ppm);
    if (exact != null) {
        for (ms.colour, 0..) |col, i| if (app.isGenerated(col)) {
            skip[i] = true;
        };
        for (ms.solids) |kp| @memset(skip[kp.tris[0]..kp.tris[1]], true);
    }
    var sect = section3d.slice(ar, ms.pos, ms.tris, skip, axis, cut.at) catch return;
    if (exact) |ex| if (ex.segs.len > 0) {
        var all = std.ArrayList(section3d.Seg).initCapacity(ar, sect.segs.len + ex.segs.len) catch return;
        all.appendSliceAssumeCapacity(sect.segs);
        all.appendSliceAssumeCapacity(ex.segs);
        for (ex.segs) |sg| for (sg) |p| for (0..2) |q| {
            sect.lo[q] = @min(sect.lo[q], p[q]);
            sect.hi[q] = @max(sect.hi[q], p[q]);
        };
        sect.segs = all.items;
    };
    const exact_n: usize = if (exact) |ex| ex.n else 0;
    const ax = camera3d.camAxes(c);
    const cx = area.x + area.w / 2;
    const cy = area.y + area.h / 2;
    const P = struct {
        fn at3(axis_k: usize, plane: [2]usize, at: f64, p: [2]f64) [3]f64 {
            var q: [3]f64 = undefined;
            q[axis_k] = at;
            q[plane[0]] = p[0];
            q[plane[1]] = p[1];
            return q;
        }
    };
    const proj = struct {
        fn f(a3: [3][3]f64, cam: camera3d.Cam3d, ox: f32, oy: f32, q: [3]f64) dvui.Point.Physical {
            const d = v3.sub(q, cam.target);
            return .{ .x = @floatCast(ox + v3.dot(d, a3[0]) * cam.ppm), .y = @floatCast(oy - v3.dot(d, a3[1]) * cam.ppm) };
        }
    }.f;
    const cut_col: dvui.Color = .{ .r = 0xd9, .g = 0x2b, .b = 0x8a };
    // The plane: a frame a little wider than the parts, tinted.
    const m = 0.06 * @max(hi[uv[0]] - lo[uv[0]], hi[uv[1]] - lo[uv[1]]);
    var rim: [4]dvui.Point.Physical = undefined;
    const fc = [4][2]f64{ .{ lo[uv[0]] - m, lo[uv[1]] - m }, .{ hi[uv[0]] + m, lo[uv[1]] - m }, .{ hi[uv[0]] + m, hi[uv[1]] + m }, .{ lo[uv[0]] - m, hi[uv[1]] + m } };
    for (fc, &rim) |p, *o| o.* = proj(ax, c, cx, cy, P.at3(k, uv, cut.at, p));
    const cr = (rim[1].x - rim[0].x) * (rim[2].y - rim[0].y) - (rim[1].y - rim[0].y) * (rim[2].x - rim[0].x);
    var filled = rim;
    if (cr < 0) std.mem.reverse(dvui.Point.Physical, &filled);
    if (@abs(cr) > 1) dvui.Path.fillConvex(.{ .points = &filled }, .{ .color = .{ .color = cut_col.opacity(0.10) } });
    dvui.Path.stroke(.{ .points = &rim }, .{ .thickness = 1.2 * s, .color = .{ .color = cut_col.opacity(0.8) }, .closed = true });
    // Where it cuts the parts.
    for (sect.segs) |sg| {
        const a = proj(ax, c, cx, cy, P.at3(k, uv, cut.at, sg[0]));
        const b = proj(ax, c, cx, cy, P.at3(k, uv, cut.at, sg[1]));
        dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = 2 * s, .color = .{ .color = cut_col } });
    }

    // The inset: the section flat, seen along the axis.
    const free = camera3d.viewFree(area);
    const iw = @min(free.w * 0.42, 560 * s);
    const ih = @min(free.h * 0.45, iw * 0.66);
    const inset: dvui.Rect.Physical = .{ .x = free.x + free.w - iw - 14 * s, .y = free.y + free.h - ih - 14 * s, .w = iw, .h = ih };
    inset.fill(.all(6 * s), .{ .color = .{ .color = app.colors.desk.opacity(0.96) } });
    inset.stroke(.all(6 * s), .{ .thickness = 1.2 * s, .color = .{ .color = cut_col.opacity(0.8) } });
    const font = words.font(.small);
    const names = [3][]const u8{ "x", "y", "z" };
    const title = if (sect.isEmpty())
        words.fmt("Section at {s} = {d:.2} mm: the plane misses the parts", .{ names[k], cut.at })
    else
        words.fmt("Section {s} = {d:.2} mm: {d:.2} × {d:.2} mm ({s}, {s}){s}", .{ names[k], cut.at, sect.hi[0] - sect.lo[0], sect.hi[1] - sect.lo[1], names[uv[0]], names[uv[1]], if (exact_n > 0) i18n.text(", exact") else "" });
    // On the canvas's own ground, not a pane's.
    const tc = canvas_colours.now.name;
    dvui.renderText(.{ .font = font, .text = title, .rs = .{ .r = inset, .s = s }, .p = .{ .x = inset.x + 8 * s, .y = inset.y + 6 * s }, .color = tc }) catch {};
    if (sect.isEmpty()) return;
    const top = 8 * s + font.textSize(title).h * s + 6 * s;
    const pad = 12 * s;
    const box: dvui.Rect.Physical = .{ .x = inset.x + pad, .y = inset.y + top, .w = inset.w - 2 * pad, .h = inset.h - top - pad };
    const sw = @max(sect.hi[0] - sect.lo[0], 1e-6);
    const sh = @max(sect.hi[1] - sect.lo[1], 1e-6);
    const sc = @min(box.w / sw, box.h / sh);
    const ox = box.x + (box.w - sw * sc) / 2;
    const oy = box.y + (box.h + sh * sc) / 2;
    // Seen along the axis towards its positive end, x across is mirrored
    // for an x cut (y runs to the left as one looks along +x): kept as
    // the plane's own coordinates, across to the right, up up.
    const fill_col: dvui.Color = .{ .r = 0xc2, .g = 0x78, .b = 0x46 };
    var spans: std.ArrayList([2]f64) = .empty;
    var row: f32 = 0;
    const rows: f32 = @floatCast(sh * sc);
    while (row < rows) : (row += 1) {
        const v = sect.lo[1] + (@as(f64, row) + 0.5) / sc;
        spans.clearRetainingCapacity();
        section3d.spans(ar, sect, v, &spans) catch return;
        for (spans.items) |sp| {
            const x0: f32 = @floatCast(ox + (sp[0] - sect.lo[0]) * sc);
            const x1: f32 = @floatCast(ox + (sp[1] - sect.lo[0]) * sc);
            const r: dvui.Rect.Physical = .{ .x = x0, .y = @floatCast(oy - row - 1), .w = @max(x1 - x0, 0.5), .h = 1 };
            r.fill(.{}, .{ .color = .{ .color = fill_col } });
        }
    }
    for (sect.segs) |sg| {
        const a: dvui.Point.Physical = .{ .x = @floatCast(ox + (sg[0][0] - sect.lo[0]) * sc), .y = @floatCast(oy - (sg[0][1] - sect.lo[1]) * sc) };
        const b: dvui.Point.Physical = .{ .x = @floatCast(ox + (sg[1][0] - sect.lo[0]) * sc), .y = @floatCast(oy - (sg[1][1] - sect.lo[1]) * sc) };
        dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = 1.2 * s, .color = .{ .color = app.colors.edge } });
    }
    // A scale bar: a round length near a fifth of the width.
    const want = sw / 5;
    const p10 = std.math.pow(f64, 10, @floor(std.math.log10(want)));
    const bar = for ([_]f64{ 5, 2, 1 }) |f| {
        if (f * p10 <= want) break f * p10;
    } else p10;
    const bx: f32 = inset.x + inset.w - pad - @as(f32, @floatCast(bar * sc));
    const by: f32 = inset.y + inset.h - 6 * s;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = bx, .y = by }, .{ .x = bx + @as(f32, @floatCast(bar * sc)), .y = by } } }, .{ .thickness = 2 * s, .color = .{ .color = tc } });
    var bb: [32]u8 = undefined;
    const bl = std.fmt.bufPrint(&bb, "{d} mm", .{bar}) catch "";
    const bsz = font.textSize(bl);
    dvui.renderText(.{ .font = font, .text = bl, .rs = .{ .r = inset, .s = s }, .p = .{ .x = bx - bsz.w * s - 6 * s, .y = by - bsz.h * s * 0.6 }, .color = tc }) catch {};
}
