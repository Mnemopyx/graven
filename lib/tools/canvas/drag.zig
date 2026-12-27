//! What is there moved, or sized by its edges, as far as its constraints
//! let it: what is chosen, one object by a point of it, a panel, a model;
//! a dimension placed; a track's path bent. The press says what, the
//! release where to, from where it was pressed: what is held has snapped,
//! not the pointer.

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const constrain = layout.constrain;
const dimension = layout.model.sketch_.constraint.dimension;
const mmOf = layout.model.measure.mmOf;
const Box = canvas.Box;
const Point = canvas.Point;
const ObjectId = canvas.ObjectId;

pub const tool: canvas.Tool = .{
    .name = "drag",
    .next = canvas.asks(&.{
        .{ .kind = .grip, .ask = "" },
        .{ .kind = .goes, .ask = "Let go where it goes. " },
    }),
    .make = make,
    .after = .leave,
    .held = true,
    .example = &.{
        .{ .at = .{ .x = 5, .y = 5 }, .on = .{ .object = .{ .id = @fromBackingInt(1) } } },
        .{ .at = .{ .x = 25, .y = 15 } },
    },
};

/// Whether a press on `on` can move something.
pub fn grips(m: *const canvas.Model, c: *const canvas.Conditions, on: canvas.On) bool {
    return switch (on) {
        .chosen => c.chosen.len > 0,
        .object => |h| h.x or h.y,
        .edges => |h| h.edges.left or h.edges.right or h.edges.bottom or h.edges.top,
        .dimension => |d| constraint(m, d.id) != null,
        .panel => |id| m.panelIndex(id) != null,
        .generated, .model, .path => true,
        .nothing, .feature, .track, .face, .node => false,
    };
}

fn constraint(m: *const canvas.Model, id: ObjectId) ?layout.model.Constraint {
    for (m.constraints.items) |c| if (c.id == id) return c.*;
    return null;
}

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const by: Point = .{ .x = c[1].at.x - c[0].at.x, .y = c[1].at.y - c[0].at.y };
    const gone = "What was dragged is no longer there. ";
    switch (c[0].on) {
        .nothing, .feature, .track, .face, .node => return m.refuse("There is nothing there to move. "),
        .chosen => try move(m, m.chosen, by),
        .object => |h| try move(m, &.{h.id}, .{ .x = if (h.x) by.x else 0, .y = if (h.y) by.y else 0 }),
        .edges => |h| {
            const was = constrain.boxOf(m.doc, h.id) orelse return m.refuse(gone);
            var b = sized(was, h.edges, by);
            if (proportionsOf(m.doc, h.id)) |p| b = keepProportions(p, was, b, h.edges);
            _ = try m.do(.placeObjects, .{ &.{h.id}, &.{b} });
        },
        .panel => |id| {
            const pi = m.doc.panelIndex(id) orelse return m.refuse(gone);
            const o = m.doc.posOf(m.doc.panels.items[pi]);
            const d = m.doc.moveFor(id, by);
            // It may go past the sheet's edge, but keeps a grip on it.
            _ = try m.do(.movePanel, .{ pi, m.doc.clampOnSheet(pi, .{ .x = o.x + d.x, .y = o.y + d.y }) });
        },
        .generated => |id| {
            const g = m.doc.generatedPtr(id) orelse return m.refuse(gone);
            _ = try m.do(.moveGenerated, .{ id, .{ .x = g.at.x + by.x, .y = g.at.y + by.y } });
        },
        .model => |id| {
            const p = m.doc.placedModelPtr(id) orelse return m.refuse(gone);
            const o = m.doc.posOf(p);
            _ = try m.do(.setPlacedModel, .{ id, p.*, .{ .x = o.x + by.x, .y = o.y + by.y }, m.doc.nameOf(p.*) });
        },
        .dimension => |d| {
            const k = constraint(m.doc, d.id) orelse return m.refuse(gone);
            const ms = constrain.dimensionOf(m.doc, k) orelse return m.refuse(gone);
            // The line through the pointer; the value, taken, at it along
            // the line.
            const place = dimension.withinReach(ms, if (d.value) dimension.textAt(ms, k.place, c[1].at) else dimension.offsetThrough(ms, k.place, c[1].at), m.options.reach);
            _ = try m.do(.setConstraintPlace, .{ d.id, place });
        },
        .path => |p| {
            const to = canvas.path.fromCanvas(m.doc, p.parent, p.region, c[1].at);
            const across = @max(0, to.across);
            if (p.point != .none) {
                _ = try m.do(.moveControlPoint, .{ p.point, to.along, across });
                m.choose = .{ .path_point = p.point };
            } else m.choose = .{ .path_point = try m.do(.bendPath, .{ p.parent, p.region, p.across, to.along, across }) };
        },
    }
}

/// `ids` moved `by`, each in its own frame; a group with all that is in it.
fn move(m: *canvas.Maker, ids: []const ObjectId, by: Point) canvas.Maker.Error!void {
    var at: std.ArrayList(ObjectId) = .empty;
    var boxes: std.ArrayList(Box) = .empty;
    for (ids) |id| {
        // Seen moved `by`: on a turned face or in a turned group, by that
        // much back along its turn.
        const d = m.doc.moveFor(id, by);
        if (m.doc.group(id) != null) {
            _ = try m.do(.moveGroup, .{ id, d.x, d.y });
            continue;
        }
        const b = constrain.boxOf(m.doc, id) orelse continue;
        try at.append(m.a, id);
        try boxes.append(m.a, .{ .x0 = b.x0 + d.x, .x1 = b.x1 + d.x, .y0 = b.y0 + d.y, .y1 = b.y1 + d.y });
    }
    if (at.items.len > 0) _ = try m.do(.placeObjects, .{ at.items, boxes.items });
    if (!m.done.canUndo()) return m.refuse("What was dragged is no longer there. ");
}

/// Box `b` with `edges` of it moved `by`, never thinner than 1 mm.
fn sized(was: Box, edges: canvas.Edges, by: Point) Box {
    const least = 1.0;
    var b = was;
    if (edges.left) b.x0 = @min(b.x0 + by.x, b.x1 - least);
    if (edges.right) b.x1 = @max(b.x1 + by.x, b.x0 + least);
    if (edges.bottom) b.y0 = @min(b.y0 + by.y, b.y1 - least);
    if (edges.top) b.y1 = @max(b.y1 + by.y, b.y0 + least);
    return b;
}

/// What keeps its proportions when sized: a placed figure (its ink's,
/// inside its margin), or line art that is a figure's placement (its
/// box's).
pub const Proportions = struct { aspect: f64, margin: f64 };

pub fn proportionsOf(m: *const canvas.Model, id: ObjectId) ?Proportions {
    for (m.spaces.items) |sp| for (sp.figure_places.items) |f| if (f.id == id)
        return if (mmOf(f.h) > 0) .{ .aspect = mmOf(f.w) / mmOf(f.h), .margin = mmOf(f.margin) } else null;
    for (m.panels.items) |p| for (p.content.art.items) |x| if (x.id == id and x.figure.obj() != null) {
        const b = x.box();
        return if (b.height() > 0) .{ .aspect = b.width() / b.height(), .margin = 0 } else null;
    };
    return null;
}

/// A placement's boundary `b`, resized from `was` by `edges`, made to keep
/// its ink's proportions: the edge moved most decides; the edges not
/// moved stay (a side's middle handle: the other axis about its middle).
pub fn keepProportions(pr: Proportions, was: Box, b: Box, edges: canvas.Edges) Box {
    const aspect = pr.aspect;
    const g = pr.margin;
    const horiz = edges.left or edges.right;
    const vert = edges.bottom or edges.top;
    var w = @max(b.width() - 2 * g, 1e-3);
    var h = @max(b.height() - 2 * g, 1e-3);
    if (horiz and vert) {
        if (@abs(b.width() - was.width()) / @max(was.width(), 1e-9) >= @abs(b.height() - was.height()) / @max(was.height(), 1e-9)) h = w / aspect else w = h * aspect;
    } else if (horiz) h = w / aspect else w = h * aspect;
    var o = b;
    const W = w + 2 * g;
    const H = h + 2 * g;
    if (edges.left) o.x0 = o.x1 - W else if (edges.right) o.x1 = o.x0 + W else {
        const mx = (was.x0 + was.x1) / 2;
        o.x0 = mx - W / 2;
        o.x1 = mx + W / 2;
    }
    if (edges.bottom) o.y0 = o.y1 - H else if (edges.top) o.y1 = o.y0 + H else {
        const my = (was.y0 + was.y1) / 2;
        o.y0 = my - H / 2;
        o.y1 = my + H / 2;
    }
    return o;
}
