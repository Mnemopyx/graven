//! A hole where each click lands, on the panel chosen or the one there. The
//! first makes a sketch on the panel's top face, with a point in it, and a
//! layer of holes at the sketch's points; those after it, until the tool is
//! chosen again, are points of the same sketch: one size for all, and moved
//! or constrained as any point is.

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const fab = layout.fab;
const geom = layout.geom;
const model = layout.model;

pub const tool: canvas.Tool = .{
    .name = "hole",
    .next = canvas.asks(&.{.{ .kind = .place, .ask = "Click where the hole goes. " }}),
    .make = make,
    .after = .stay,
    .example = &.{.{ .at = .{ .x = 30, .y = 10 } }},
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const pi = panelAt(m, c[0].at) orelse return m.refuse("Holes: click on a panel (a shape is made one with P). ");
    const pn = m.doc.panels.items[pi];
    const o = m.doc.posOf(pn);
    const at: canvas.Point = .{ .x = c[0].at.x - o.x, .y = c[0].at.y - o.y };

    // More of the holes being made.
    if (m.doc.holeLayer(m.options.holes)) |have| if (have.panel == pi) {
        for (try m.doc.holePlaces(m.a, m.options.holes)) |p| if (canvas.dist(p, at) < 1e-3) return m.refuse("There is a hole there already. ");
        const si = m.doc.sketchIndex(m.options.holes).?;
        _ = try m.do(.editSketch, .{ si, .{ .point = .{ .at = at } } });
        m.choose = .{ .holes = .{ .panel = pi, .sketch = m.options.holes } };
        return;
    };

    var now = pn.fab;
    if (now.layers.len == 0) now.layers = try m.a.dupe(model.FabLayer, &fab.padLayers(now));
    const face = fab.topFace(now);
    var buf: [32]u8 = undefined;
    const si = try m.do(.addSketchSpace, .{try m.a.dupe(u8, m.doc.freshName(&buf, .sketches, "Sketch"))});
    const id = m.doc.sketches.items[si].id;
    _ = try m.do(.setSketchSupport, .{ si, .{ .panel = m.doc.refFor(model.Panel, pn.id), .face = face } });
    // The panel's outline, to place them against.
    _ = try m.do(.editSketch, .{ si, .{ .external = .{ .curves = try outline(m, pi), .construction = true } } });
    _ = try m.do(.editSketch, .{ si, .{ .point = .{ .at = at } } });
    const layers = try m.a.alloc(model.FabLayer, now.layers.len + 1);
    @memcpy(layers[0..now.layers.len], now.layers);
    layers[now.layers.len] = .{
        .name = try m.a.dupe(u8, m.doc.freshName(&buf, .{ .fab = pi }, "Hole")),
        .source = .{ .holes = .{ .sketch = m.doc.refFor(model.SketchItem, id) } },
        .on = face,
        .op = .subtract,
    };
    now.layers = layers;
    _ = try m.doOr(.setPanelFab, .{ pi, now }, "The hole was not made. ");
    m.choose = .{ .holes = .{ .panel = pi, .sketch = id } };
}

/// The panel a hole at `p` goes in: the one chosen, or the last drawn there.
fn panelAt(m: *canvas.Maker, p: canvas.Point) ?usize {
    const d = m.doc;
    if (m.options.space >= d.spaces.items.len) return null;
    const space = d.spaces.items[m.options.space].id;
    var found: ?usize = null;
    for (d.panels.items, 0..) |pn, k| {
        if (!pn.promoted or model.refId(pn.space) != space) continue;
        const b = pn.box(d.posOf(pn));
        if (p.x < b.x0 or p.x > b.x1 or p.y < b.y0 or p.y > b.y1) continue;
        if (pn.id == m.options.on) return k;
        found = k;
    }
    return found;
}

fn outline(m: *canvas.Maker, pi: usize) canvas.Maker.Error![]const []const canvas.Point {
    const pn = m.doc.panels.items[pi];
    var out: std.ArrayList([]const canvas.Point) = .empty;
    if (pn.edge) |e| {
        for (e.shapes) |sh| for (sh.outline.wires) |w| {
            const pts = try geom.grow.flatten(m.a, w, 0.02);
            if (pts.len < 2) continue;
            const closed = try m.a.alloc(canvas.Point, pts.len + 1);
            for (pts, closed[0..pts.len]) |p, *q| q.* = .{ .x = p.x + e.at.x, .y = p.y + e.at.y };
            closed[pts.len] = closed[0];
            try out.append(m.a, closed);
        };
    }
    if (out.items.len == 0) {
        const w = pn.wMm();
        const h = pn.hMm();
        try out.append(m.a, try m.a.dupe(canvas.Point, &.{ .{ .x = 0, .y = 0 }, .{ .x = w, .y = 0 }, .{ .x = w, .y = h }, .{ .x = 0, .y = h }, .{ .x = 0, .y = 0 } }));
    }
    return out.items;
}
