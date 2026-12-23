//! A track's flow taken on into another. The first track is the one the
//! tool was chosen for.

const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "join",
    .next = canvas.asks(&.{
        .{ .kind = .track, .ask = "Choose a track first. " },
        .{ .kind = .track, .ask = "No track there: click the track its flow goes on into. " },
    }),
    .make = make,
    .after = .leave,
    .example = &.{
        .{ .at = .{ .x = 0, .y = 0 }, .on = .{ .track = .{ .parent = .{ .space = 0 }, .region = 0 } } },
        .{ .at = .{ .x = 0, .y = 0 }, .on = .{ .track = .{ .parent = .{ .space = 0 }, .region = 1 } } },
    },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const from = c[0].on.track;
    const to = c[1].on.track;
    _ = try m.doOr(.threadTracks, .{ from.parent, from.region, to.parent, to.region }, "Not joined: a flow joins tracks running the same way, and the track joined must start its own flow. ");
    m.note = "Joined: the flow goes on into it. ";
}
