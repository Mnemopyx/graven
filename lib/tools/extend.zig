//! The end of a line or an arc nearest the answer run on to the next thing
//! it meets.

const tools = @import("root.zig");
const skl = tools.skl;

pub const tool: tools.Tool = .{
    .name = "extend",
    .next = tools.asks(&.{.{ .kind = .piece, .ask = "Click a line or an arc near the end to run on. " }}),
    .stand = tools.standHere,
    .make = make,
    .after = .stay,
    .unchoose = true,
    .example = &.{.{ .at = .{ .x = 11, .y = 20 }, .on = .{ .curve = 5 } }},
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const g = c[0].on.curve;
    const at = c[0].at;
    const r = skl.trim.reach(m.sketch, m.a, g, at) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Locked => m.refuse("That curve is not this sketch's to change: an axis, external geometry, or an array's or dial's own lines. "),
        error.NothingAhead => m.refuse("Nothing ahead of that end to run on to. "),
        error.NotACurve, error.Unbounded => m.refuse("Extend works on lines, and on arcs, which have ends to run on. "),
        else => m.refuse("That curve could not be changed. "),
    };
    // Curves run counter-clockwise: from the start back is from what it
    // reaches to the start.
    const from, const to = if (r.role == .end) .{ r.from, r.to.at } else .{ r.to.at, r.from };
    try skl.pieces.runSegments(m.sketch, m.a, g, from, to, &m.gained);
    const object = skl.composite.objectOf(m.sketch, skl.symmetry.originalAt(m.sketch, g, at).g) != null;
    _ = try m.do(.{ .extend = .{ .g = g, .at = at } });
    m.note = if (object) "The object is now ordinary lines and arcs, its constraints kept; Ctrl+Z takes it back. " else "Extended. ";
}
