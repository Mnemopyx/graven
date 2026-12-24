//! A curve cut in two where it is clicked, nothing taken away; a closed one
//! cut straight across from there too.

const tools = @import("root.zig");
const skl = tools.skl;

pub const tool: tools.Tool = .{
    .name = "split",
    .next = tools.asks(&.{.{ .kind = .on_curve, .ask = "Click a curve where it is to be cut in two. " }}),
    .stand = tools.standHere,
    .make = make,
    .after = .stay,
    .unchoose = true,
    .example = &.{.{ .at = .{ .x = 20, .y = 25 }, .on = .{ .curve = 4 } }},
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const g = c[0].on.curve;
    const at = c[0].at;
    const p = skl.trim.places(m.sketch, g, at) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Locked => m.refuse("That curve is not this sketch's to cut: an axis, external geometry, or an array's or dial's own lines. "),
        error.NotACurve => m.refuse("Split works on lines, arcs, circles, ellipses and curves with ends. "),
        error.AtEnd => m.refuse("That is the curve's end: click along it. "),
        else => m.refuse("That curve could not be changed. "),
    };
    // What becomes the second part.
    const to = p.across orelse (m.sketch.point(.{ .geom = g, .role = .end }) catch p.at);
    try skl.pieces.runSegments(m.sketch, m.a, g, p.at, to, &m.gained);
    try m.marks.append(m.a, p.at);
    if (p.across) |x| try m.marks.append(m.a, x);
    const object = skl.composite.objectOf(m.sketch, skl.symmetry.originalAt(m.sketch, g, at).g) != null;
    _ = try m.do(.{ .split = .{ .g = g, .at = at } });
    m.note = if (object) "The object is now ordinary lines and arcs, its constraints kept; Ctrl+Z takes it back. " else if (p.across != null) "Split in two, there and straight across. " else "Split. The two keep their shape until the constraints between them are deleted. ";
}
