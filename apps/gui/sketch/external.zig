const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const icons = @import("../icons.zig");
const canvas_theme = @import("../canvas/theme.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const i18n = @import("../i18n.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_grids = @import("../canvas/grids.zig");
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const figure_tol = layout.model.figure_tolerance;

/// 3D references' faces, z up (as the 3D view shows them), by file and
/// up axis: read once, when a sketch first asks (a STEP file reads in a
/// fraction of a second). Null: it could not be read.
var ref_faces: std.StringHashMapUnmanaged(?[]const occt3d.Face) = .empty;

var ref_faces_arena: std.heap.ArenaAllocator = .init(std.heap.c_allocator);

fn upToZ(up: layout.model.Up3d, p: [3]f64) [3]f64 {
    return switch (up) {
        .z => p,
        .y => .{ p[0], -p[2], p[1] },
        .x => .{ p[1], p[2], p[0] },
    };
}

/// 3D reference `ri`'s faces, z up, centred as tiles carry it: the middle
/// of its footprint at x = y = 0, its foot at z = 0.
pub fn refFaces(ri: usize) ?[]const occt3d.Face {
    const m = &doc.state.model;
    if (ri >= m.references3d.items.len) return null;
    const ref = m.references3d.items[ri].*;
    const a = ref_faces_arena.allocator();
    const path = mesh_jobs.refFile(dvui.currentWindow().arena(), ref);
    var kb: [1100]u8 = undefined;
    const key = std.fmt.bufPrint(&kb, "{s}|{s}", .{ @tagName(ref.up), path }) catch return null;
    if (ref_faces.get(key)) |got| return got;
    const k = a.dupe(u8, key) catch return null;
    const read = occt3d.stepFaces(a, path, 0.02) catch null;
    var got: ?[]const occt3d.Face = null;
    if (read) |faces| {
        var lo: [3]f64 = @splat(std.math.inf(f64));
        var hi: [3]f64 = @splat(-std.math.inf(f64));
        for (faces) |f| for (f.polys) |pl| for (pl) |q| {
            const p = upToZ(ref.up, q);
            for (0..3) |i| {
                lo[i] = @min(lo[i], p[i]);
                hi[i] = @max(hi[i], p[i]);
            }
        };
        const mid: [3]f64 = .{ (lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, lo[2] };
        const out = a.alloc(occt3d.Face, faces.len) catch return null;
        for (faces, out) |f, *o| {
            const polys = a.alloc([]const [3]f64, f.polys.len) catch return null;
            for (f.polys, polys) |pl, *op| {
                const pts = a.alloc([3]f64, pl.len) catch return null;
                for (pl, pts) |q, *d| {
                    const p = upToZ(ref.up, q);
                    d.* = .{ p[0] - mid[0], p[1] - mid[1], p[2] - mid[2] };
                }
                op.* = pts;
            }
            const c = upToZ(ref.up, f.centroid);
            o.* = .{ .surface = f.surface, .area = f.area, .centroid = .{ c[0] - mid[0], c[1] - mid[1], c[2] - mid[2] }, .normal = upToZ(ref.up, f.normal), .polys = polys };
        }
        got = out;
    }
    ref_faces.put(a, k, got) catch return null;
    return got;
}

/// The 3D reference whose faces the sketch editor offers (an index).
pub var sk_ext_ref: usize = 0;

/// The faces of `faces` that face up or down (seen from above, they are
/// not edge-on), highest first, as indices.
pub fn upFaces(a: std.mem.Allocator, faces: []const occt3d.Face) []usize {
    var out: std.ArrayList(usize) = .empty;
    for (faces, 0..) |f, i| if (@abs(f.normal[2]) > 0.5 and f.area > 0.5) out.append(a, i) catch return out.items;
    std.mem.sort(usize, out.items, faces, struct {
        fn lt(fs: []const occt3d.Face, x: usize, y: usize) bool {
            return fs[x].centroid[2] > fs[y].centroid[2];
        }
    }.lt);
    return out.items;
}

/// External geometry for the sketch being edited (the owner, 2026-12-01):
/// a 3D reference's faces that face up or down, each added as its edges
/// seen from above (fixed, construction), centred as tiles carry the part.
pub fn skExternalProperties() void {
    const m = &doc.state.model;
    skPlaneSections();
    if (m.references3d.items.len == 0) return;
    const saved_group = app.pushGroup("external");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"External geometry"}, 8401);
    const ar = dvui.currentWindow().arena();
    if (sk_ext_ref >= m.references3d.items.len) sk_ext_ref = 0;
    const names = ar.alloc([]const u8, m.references3d.items.len) catch return;
    for (m.references3d.items, names) |r, *n| n.* = r.name;
    if (app.choiceRow("From", names, sk_ext_ref, 8403)) |k| sk_ext_ref = k;
    const faces = refFaces(sk_ext_ref) orelse {
        app.propText("Faces", "{s}", .{"its file could not be read"}, 8404);
        return;
    };
    // The part's footprint: faces much smaller across (a stem's ribs)
    // are left out.
    var span: f64 = 0;
    for (faces) |f| for (f.polys) |pl| for (pl) |p| {
        span = @max(span, @max(@abs(p[0]), @abs(p[1])));
    };
    var small: usize = 0;
    var k: usize = 0;
    for (upFaces(ar, faces)) |fi| {
        const f = faces[fi];
        var lo: [2]f64 = @splat(std.math.inf(f64));
        var hi: [2]f64 = @splat(-std.math.inf(f64));
        for (f.polys) |pl| for (pl) |p| for (0..2) |i| {
            lo[i] = @min(lo[i], p[i]);
            hi[i] = @max(hi[i], p[i]);
        };
        if (@max(hi[0] - lo[0], hi[1] - lo[1]) < 0.5 * span) {
            small += 1;
            continue;
        }
        defer k += 1;
        const label = std.fmt.allocPrint(ar, "{s} {s} {d:.1} × {d:.1}, z {d:.1} mm", .{ surfaceName(f.surface), if (f.normal[2] > 0) "↑" else "↓", hi[0] - lo[0], hi[1] - lo[1], f.centroid[2] }) catch continue;
        const key = std.fmt.allocPrint(ar, "{d}", .{fi + 1}) catch continue;
        app.keyButtonText(@src(), label, @intCast(fi), .{ .tag = app.listTag("external.face", key), .expand = .horizontal, .id_extra = 8410 + k, .margin = .{ .y = 2 } });
    }
    if (small > 0) app.propText("Left out", "{d} small faces", .{small}, 8405);
}

/// Reference planes as cut planes (the owner, 2026-12-09): each plane's
/// section through its space's 3D objects, added to the sketch being
/// edited as external geometry (fixed), in the plane's own x and y.
fn skPlaneSections() void {
    const m = &doc.state.model;
    var any = false;
    for (m.spaces.items) |sp| any = any or sp.ref_planes.items.len > 0;
    if (!any) return;
    app.heading("{s}", .{"Sections by reference planes"}, 8420);
    var k: usize = 0;
    for (m.spaces.items) |sp| for (sp.ref_planes.items) |p| {
        defer k += 1;
        const ar = dvui.currentWindow().arena();
        const label = std.fmt.allocPrint(ar, "Section by {s}", .{p.name}) catch continue;
        if (dvui.button(@src(), label, .{}, .{ .expand = .horizontal, .id_extra = 8421 + k, .margin = .{ .y = 2 } })) {
            const curves = ref_planes.sectionCurves(ar, p.id);
            if (curves.len == 0) {
                app.tell("That plane cuts nothing shown in 3D (give the canvas depth first: 3). ");
            } else if (sketch_session.skEdit(.{ .external = .{ .curves = curves, .reference = p.id, .face = 0, .construction = sketch_tools.sk_construction } }) != null) {
                app.tell("Section added as external geometry: fixed, in the plane's x and y; constrain to it, ink it or trace it. ");
                app.refreshProblems();
            }
        }
    };
}

fn surfaceName(sf: occt3d.Surface) []const u8 {
    return switch (sf) {
        .plane => "Plane",
        .cylinder => "Cylinder",
        .cone => "Cone",
        .sphere => "Sphere",
        .torus => "Torus",
        .bspline => "Freeform",
        .other => "Surface",
    };
}

/// Face `fi` of the 3D reference chosen in the sketch editor, added to
/// the sketch as external geometry: its edges seen from above.
pub fn skAddExternalFace(fi: usize) void {
    const m = &doc.state.model;
    const faces = refFaces(sk_ext_ref) orelse return;
    if (fi >= faces.len) return;
    const a = dvui.currentWindow().arena();
    const curves = a.alloc([]const geom.Point, faces[fi].polys.len) catch return;
    for (faces[fi].polys, curves) |pl, *c| {
        const pts = a.alloc(geom.Point, pl.len) catch return;
        for (pl, pts) |p, *q| q.* = .{ .x = p[0], .y = p[1] };
        c.* = pts;
    }
    // Construction or not as new geometry is (the construction key): not,
    // its closed paths are the sketch's profiles, a tile's outline.
    if (sketch_session.skEdit(.{ .external = .{ .curves = curves, .reference = m.references3d.items[sk_ext_ref].id, .face = @intCast(fi), .construction = sketch_tools.sk_construction } }) != null) {
        app.tell(if (sketch_tools.sk_construction) "Face added as external geometry: fixed, construction; constrain to it, ink it or trace it. " else "Face added as external geometry: fixed; its closed paths are the sketch's profiles. ");
        app.refreshProblems();
    }
}
