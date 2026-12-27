//! Objects of a kind this Graven does not handle (a newer one's:
//! `LogicKind.unhandled`), on the canvas: picked by what their version
//! described of them (outline, box, rays), moved with the arrow keys (a
//! pending move, for a Graven that handles the kind to apply) and put on
//! another layer from Properties (Mnemopyx, 2026-12-16). Drawn by
//! `view.zig`'s `drawUnhandled`.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const geom = layout.geom;
const doc = @import("../doc.zig");
const app = @import("../main.zig");
const canvas_layers = @import("layers.zig");
const canvas_events = @import("events.zig");
const canvas_insets = @import("insets.zig");
const gen_objects = @import("../gen_objects.zig");

const CoreId = layout.model.CoreId;
const ObjectId = layout.model.ObjectId;

/// Whether `id` in space `space` is the context.
pub fn chosen(space: usize, id: CoreId) bool {
    return switch (doc.state.context) {
        .unhandled => |u| u.space == space and u.id == id,
        else => false,
    };
}

/// The layer (its ObjectId) of space `space` holding `id`.
pub fn layerOf(space: usize, id: CoreId) ?ObjectId {
    const m = &doc.state.model;
    const lu = m.logic.s.layerOf(id) orelse return null;
    for (m.spaces.items[space].layers.items) |l| if (l.id == lu) return l.id;
    return null;
}

/// Where it is picked: its outline's box, else its own box (inset edges
/// from the space's bound, infinite ones cut far out), moved by its
/// pending move. Null for one described by rays alone.
pub fn pickBox(space: usize, fb: layout.model.Fallback) ?geom.Box {
    const d = fb.moved.mm();
    if (fb.outline.len >= 2) {
        var b: geom.Box = .{ .x0 = std.math.inf(f64), .y0 = std.math.inf(f64), .x1 = -std.math.inf(f64), .y1 = -std.math.inf(f64) };
        for (fb.outline) |q| {
            b.x0 = @min(b.x0, q.x + d.x);
            b.y0 = @min(b.y0, q.y + d.y);
            b.x1 = @max(b.x1, q.x + d.x);
            b.y1 = @max(b.y1, q.y + d.y);
        }
        return b;
    }
    if (fb.unbounded.len > 0) return null;
    const r = fb.extent.moved(fb.moved).resolve(doc.state.model.spaces.items[space].bound);
    const big = 1e5;
    const b: geom.Box = .{ .x0 = @max(r.x0, -big), .y0 = @max(r.y0, -big), .x1 = @min(r.x1, big), .y1 = @min(r.y1, big) };
    return if (b.x1 >= b.x0 and b.y1 >= b.y0) b else null;
}

fn nearRay(ray: layout.model.Ray, d: geom.Point, at: geom.Point, tol: f64) bool {
    const len = @sqrt(ray.dir.x * ray.dir.x + ray.dir.y * ray.dir.y);
    if (!(len > 0)) return false;
    const ux = ray.dir.x / len;
    const uy = ray.dir.y / len;
    const px = at.x - (ray.at.x + d.x);
    const py = at.y - (ray.at.y + d.y);
    const along = px * ux + py * uy;
    if (!ray.both and along < 0) return false;
    return @abs(px * uy - py * ux) <= tol;
}

/// The top-most unhandled object of the shown space under `at`, on an
/// open layer.
pub fn under(at: geom.Point) ?app.Context {
    const m = &doc.state.model;
    const space = doc.shown_space;
    if (space >= m.spaces.items.len) return null;
    const sp = m.spaces.items[space].*;
    const tol = if (doc.state.view.ppm > 0) 10 * dvui.windowNaturalScale() / doc.state.view.ppm else 1;
    var li = sp.layers.items.len;
    while (li > 0) {
        li -= 1;
        const l = sp.layers.items[li];
        if (!canvas_layers.layerOpen(space, l.id)) continue;
        const ms = m.logic.s.membersOf(l.id) orelse continue;
        var i = ms.len();
        while (i > 0) {
            i -= 1;
            const id = ms.at(@intCast(i));
            if (m.logic.s.kindOf(id) != .unhandled) continue;
            const fb = m.logic.fallback.get(id) orelse continue;
            var hit = if (pickBox(space, fb)) |b| at.x >= b.x0 and at.x <= b.x1 and at.y >= b.y0 and at.y <= b.y1 else false;
            for (fb.unbounded) |ray| hit = hit or nearRay(ray, fb.moved.mm(), at, tol);
            if (hit) return .{ .unhandled = .{ .space = space, .id = id } };
        }
    }
    return null;
}

/// Arrow key `code` on the chosen one: moved by the nudge step.
pub fn moveKey(code: dvui.enums.Key) bool {
    const u = switch (doc.state.context) {
        .unhandled => |u| u,
        else => return false,
    };
    const s = canvas_events.nudge_mm;
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = s },
        .down => .{ .x = 0, .y = -s },
        .left => .{ .x = -s, .y = 0 },
        .right => .{ .x = s, .y = 0 },
        else => return false,
    };
    app.actM(app.mergeKey(.{ "moveUnhandled", u.id }), .moveUnhandled, .{ u.id, d.x, d.y }) catch return false;
    return true;
}

/// Its properties: what it is, its layer, its pending move.
pub fn properties(space: usize, id: CoreId) !void {
    const saved_group = app.pushGroup("unhandled");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const fb = m.logic.fallback.get(id) orelse return;
    app.propText("Kind", "{s} (not handled by this version)", .{fb.name}, 1);
    if (layerOf(space, id)) |cur| if (canvas_layers.layerChoice(space, cur, 2)) |l| try app.act(.setUnhandledLayer, .{ space, id, l });
    var bx: [32]u8 = undefined;
    var by: [32]u8 = undefined;
    app.propText("Moved", "{s}, {s}", .{ lengthText(&bx, fb.moved.x), lengthText(&by, fb.moved.y) }, 3);
    app.propText("Moves", "{s}", .{"arrow keys; applied by a version that handles it"}, 4);
}

fn lengthText(buf: []u8, l: layout.model.Length) []const u8 {
    return std.fmt.bufPrint(buf, "{d:.2} {s}", .{ l.value, l.unit.symbol() }) catch "";
}

/// `Model.extent_hook`: where the GUI draws what the model alone cannot
/// measure, for the box an older Graven shows of it: an inset by its
/// window, a sketch's view by its ink, a generated object by its last
/// result. Only for the document shown (it measures through the GUI's
/// own state).
pub fn extentHook(m: *const layout.model.Model, space: usize, uid: CoreId) ?geom.Box {
    if (m != &doc.state.model or space >= m.spaces.items.len) return null;
    const sp = m.spaces.items[space].*;
    for (sp.views.items) |sv| if (sv.id == uid) return canvas_insets.insetBox(sv.*);
    for (sp.sketch_views.items) |v| if (v.id == uid) {
        const si = m.sketchIndex(refId(v.sketch)) orelse return null;
        return app.sketchUseBox(si, doc.state.model.posOf(v));
    };
    for (sp.generated.items) |g| if (g.id == uid) {
        const gc = gen_objects.gen_cache.getPtr(g.id) orelse return null;
        return gen_objects.genBox(g.*, gc);
    };
    return null;
}
