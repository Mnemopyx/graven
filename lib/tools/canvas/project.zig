//! A sketch projected through a generated object, from the plane touching
//! the face clicked in a 3D view.

const std = @import("std");
const canvas = @import("root.zig");
const model = @import("graven_layout").model;

pub const tool: canvas.Tool = .{
    .name = "project_plane",
    .next = canvas.asks(&.{.{ .kind = .face, .ask = "Click a face of an object in a 3D view. The sketch goes on the plane touching it there and is cut through. " }}),
    .check = check,
    .make = make,
    .after = .leave,
    .example = &.{.{ .at = .{ .x = 5, .y = 5 }, .on = .{ .face = .{ .of = .{ .generated = @fromBackingInt(1) }, .plane = .{ .place = model.standing(.{ 5, 5, 2 }, .{ 1, 0, 0 }, .{ 0, 1, 0 }) } } } }},
};

/// Whether a sketch can go through what `f` is a face of.
pub fn takes(f: canvas.Face) bool {
    return f.of == .generated;
}

fn check(_: *const canvas.Model, given: []canvas.Answer) ?[]const u8 {
    return if (takes(given[0].on.face)) null else "Projecting into panels and 3D references is not built yet: choose a generated object's face. ";
}

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const f = c[0].on.face;
    if (m.doc.sketchIndex(m.options.sketch) == null) return m.refuse("Draw a sketch first: it is what goes onto the surface. ");
    const p: model.Projection = .{
        .sketch = m.doc.refFor(model.SketchItem, m.options.sketch),
        .plane = f.plane.place,
        .mode = .through,
        .targets = try model.Geometry.slice(m.a, &.{f.of.generated}),
    };
    _ = try m.doOr(.addProjection, .{ m.options.space, p }, "It could not be projected there. ");
    m.choose = .{ .generated = f.of.generated };
    m.note = "Projected through the object; its modes are in Properties. ";
}
