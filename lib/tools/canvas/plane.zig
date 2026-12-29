//! A reference plane put on a face in a 3D view (or on the canvas's own
//! plane): its origin where the face was touched, its normal the face's. On
//! a 3D reference it goes in the reference's own frame, so every tile that
//! carries the reference carries the plane.

const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "reference_plane",
    .next = canvas.asks(&.{.{ .kind = .face, .ask = "Click a face, or the canvas's plane, in a 3D view. The plane goes there, its normal the face's. " }}),
    .make = make,
    .after = .leave,
    .example = &.{.{ .at = .{ .x = 5, .y = 5 }, .on = .{ .face = .{ .of = .nothing, .plane = .{ .place = @import("graven_layout").model.standing(.{ 5, 5, 2 }, .{ 1, 0, 0 }, .{ 0, 1, 0 }) } } } }},
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const f = c[0].on.face;
    switch (f.of) {
        .reference => |id| {
            m.choose = .{ .ref_plane = try m.doOr(.addReferencePlane, .{ id, f.plane }, "The plane could not be made. ") };
            m.note = "Plane made on the 3D reference (every tile carrying it): Properties sets tracks on it. ";
        },
        else => {
            m.choose = .{ .ref_plane = try m.doOr(.addRefPlane, .{ m.options.space, f.plane }, "The plane could not be made. ") };
            m.note = "Plane made: Properties moves it, flips it or projects a sketch from it. ";
        },
    }
}
