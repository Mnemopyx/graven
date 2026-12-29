//! A hole where each click lands, on the panel chosen or the one there. The
//! first makes a sketch on the panel's top face, with a point in it, and a
//! layer of holes at the sketch's points; those after it, until the tool is
//! chosen again, are points of the same sketch: one size for all, and moved
//! or constrained as any point is.

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const fab = layout.fab;
const model = layout.model;

pub const tool: canvas.Tool = .{
    .name = "hole",
    .next = canvas.asks(&.{.{ .kind = .place, .ask = "Click where each goes on a panel. Those made in one go are alike; their size is in Properties. " }}),
    .make = make,
    .after = .stay,
    .example = &.{.{ .at = .{ .x = 30, .y = 10 } }},
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const pi = panelAt(m, c[0].at) orelse return m.refuse("Holes: click on a panel (a shape is made one with P). ");
    const pn = m.doc.panels.items[pi];
    const at = m.doc.inFace(pi, c[0].at);

    // More of the holes being made.
    if (m.doc.holeLayer(m.options.holes)) |have| if (have.panel == pi) {
        for (try m.doc.holePlaces(m.a, m.options.holes)) |p| if (canvas.dist(p, at) < 1e-3) return m.refuse("There is a hole there already. ");
        const si = m.doc.sketchIndex(m.options.holes).?;
        _ = try m.do(.editSketch, .{ si, .{ .point = .{ .at = at } } });
        m.choose = .{ .holes = .{ .panel = pi, .sketch = m.options.holes } };
        return;
    };

    const face = fab.faceToAddOn(pn.part.fab);
    const si = try m.do(.newSketch, .{});
    const id = m.doc.sketches.items[si].id;
    _ = try m.do(.setSketchSupport, .{ si, .{ .panel = m.doc.refFor(model.Face, pn.id), .face = face } });
    // The panel's outline, to place them against.
    _ = try m.do(.drawSupport, .{si});
    _ = try m.do(.editSketch, .{ si, .{ .point = .{ .at = at } } });
    _ = try m.doOr(.addFabLayer, .{ pi, .{
        .name = "Hole1",
        .source = .{ .holes = .{ .sketch = m.doc.refFor(model.SketchItem, id) } },
        .on = face,
        .op = .subtract,
    } }, "The hole was not made. ");
    m.choose = .{ .holes = .{ .panel = pi, .sketch = id } };
}

/// The panel a hole at `p` goes in: the one chosen, or the last drawn there.
pub fn panelAt(m: *canvas.Maker, p: canvas.Point) ?usize {
    const d = m.doc;
    if (m.options.space >= d.spaces.items.len) return null;
    const space = d.spaces.items[m.options.space].id;
    var found: ?usize = null;
    for (d.panels.items, 0..) |pn, k| {
        if (!pn.part.on or model.refId(pn.space) != space) continue;
        const b = pn.box(.{ .x = 0, .y = 0 });
        const q = d.inFace(k, p);
        if (q.x < b.x0 or q.x > b.x1 or q.y < b.y0 or q.y > b.y1) continue;
        if (pn.id == m.options.on) return k;
        found = k;
    }
    return found;
}
