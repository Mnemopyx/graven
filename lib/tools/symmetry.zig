//! What is chosen copied, linked: reflected across a line, or repeated
//! round a centre, each reflected too when asked. With nothing chosen a
//! click chooses; with Mirror one on anything but a line chooses more.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;
const Answer = tools.Answer;

const done = "Copied: change any one and all follow. Properties has the count; Explode unlinks them. ";
const nothing = "Nothing to copy there: choose geometry other than the line itself. ";

pub const mirror: tools.Tool = .{
    .name = "mirror",
    .next = tools.asks(&.{.{ .kind = .line, .ask = "Click the line to reflect it across, or more to copy. ", .offers = .{ .meets = true } }}),
    .gather = gatherMirror,
    .stand = tools.standHere,
    .make = makeMirror,
    .after = .leave,
    .example = &.{.{ .at = .{ .x = 20, .y = 25 }, .on = .{ .curve = 4 } }},
    .example_chosen = &.{5},
};

pub const radial: tools.Tool = .{
    .name = "radial",
    .next = nextRadial,
    .gather = gatherRadial,
    .early = true,
    .stand = tools.standHere,
    .make = makeRadial,
    .count = tools.counts("Times round", .{.around}, 2, 360),
    .after = .leave,
    .example = &.{.{ .at = .{ .x = 20, .y = 30 }, .on = .{ .point = .{ .geom = 4, .role = .end } } }},
    .example_chosen = &.{5},
};

fn gatherMirror(s: *const skl.Sketch, c: *const tools.Conditions, a: Answer) tools.Gather {
    const any = anyCopied(s, c);
    if (any and tools.admits(.line, s, &.{}, a)) return .answers;
    return choosing(s, a, if (any) "Click the line to reflect it across, or more to copy. " else first);
}

fn gatherRadial(s: *const skl.Sketch, c: *const tools.Conditions, a: Answer) tools.Gather {
    return if (anyCopied(s, c)) .answers else choosing(s, a, first);
}

const first = "Choose what to copy first: click it. ";

fn choosing(s: *const skl.Sketch, a: Answer, nowhere: []const u8) tools.Gather {
    const g = tools.curveOf(.{ .at = a.at, .on = a.over }) orelse return .{ .neither = nowhere };
    if (!skl.symmetry.canCopy(s, g)) return .{ .neither = "That can't be copied: choose points, lines, arcs, circles, ellipses or curves. " };
    return .{ .chooses = g };
}

fn anyCopied(s: *const skl.Sketch, c: *const tools.Conditions) bool {
    for ([_][]const skl.GeomId{ c.chosen, c.points }) |gs| for (gs) |g| if (skl.symmetry.canCopy(s, g)) return true;
    return false;
}

fn copied(m: *Maker) error{OutOfMemory}![]const skl.GeomId {
    var out: std.ArrayList(skl.GeomId) = .empty;
    for ([_][]const skl.GeomId{ m.chosen, m.points }) |gs| for (gs) |g| if (skl.symmetry.canCopy(m.sketch, g)) try out.append(m.a, g);
    return out.items;
}

fn makeMirror(m: *Maker, c: tools.Answers) Maker.Error!void {
    const gs = try copied(m);
    const l = c[0].on.curve;
    // The line itself is not copied; nothing else chosen, nothing is.
    for (gs) |g| {
        if (g != l) break;
    } else return m.refuse(nothing);
    m.choose = try m.doOr(.{ .symmetry = .{ .gs = gs, .line = l, .mirrored = true } }, "That could not be copied. ");
    m.note = done;
    try seams(m, c[0]);
}

/// Where the copies meet each other and what was copied, offered to be
/// joined.
fn seams(m: *Maker, last: Answer) Maker.Error!void {
    const id = skl.composite.objectOf(m.sketch, m.choose.?) orelse return;
    const ks = try skl.symmetry.seams(m.sketch, m.a, id);
    var at: std.ArrayList(tools.Point) = .empty;
    for (ks) |k| try at.append(m.a, m.sketch.point(switch (k.kind) {
        .coincident => |two| two[0],
        .point_on => |x| x.p,
        else => continue,
    }) catch continue);
    try m.joinAll(ks, at.items, last.kept.meets);
}

fn nextRadial(given: []const Answer, o: *const tools.Options) ?tools.Question {
    return switch (given.len) {
        0 => .{ .kind = .centre, .ask = "Click the center to repeat it round. ", .offers = .{ .meets = !o.reflected } },
        1 => if (o.reflected) .{ .kind = .axis, .ask = "Click where each is reflected: a line, or a point the axis runs through. ", .offers = .{ .meets = true } } else null,
        else => null,
    };
}

fn makeRadial(m: *Maker, c: tools.Answers) Maker.Error!void {
    const gs = try copied(m);
    if (gs.len == 0) return m.refuse(nothing);
    var e: @FieldType(tools.SketchEdit, "symmetry") = .{ .gs = gs, .copies = m.options.around };
    if (c[0].on == .point) e.centre = c[0].on.point else e.at = c[0].at;
    // Until its axis is asked, it is shown turned only.
    if (m.options.reflected and m.n > 1) {
        e.mirrored = true;
        // A line is the axis, kept to; else the angle.
        if (tools.admits(.line, m.sketch, &.{}, c[1]) and std.mem.indexOfScalar(skl.GeomId, gs, c[1].on.curve) == null) {
            e.line = c[1].on.curve;
        } else {
            if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("Click a place away from the center for the axis to run through. ");
            e.angle = tools.angle(c[0].at, c[1].at);
        }
    }
    m.choose = try m.doOr(.{ .symmetry = e }, "That could not be copied. ");
    m.note = done;
    if (!m.options.reflected or m.n > 1) try seams(m, c[if (m.options.reflected) 1 else 0]);
}
