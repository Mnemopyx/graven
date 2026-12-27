//! The rules every tool keeps (docs/tools.md), over the canvas's tools: a
//! new one is covered by being listed, from its example.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const canvas = @import("root.zig");
const testing = std.testing;
const Session = canvas.Session;
const Answer = canvas.Answer;

fn noWake() void {}

/// A canvas with two shapes, each with line art, two tracks, a figure and a
/// constraint. In the examples, object 1 is the first shape, 2 the second.
const Bench = struct {
    host: jobs.Host,
    h: canvas.History,
    m: canvas.Model,
    s: Session,
    conditions: canvas.Conditions = .{},
    chosen: [2]canvas.ObjectId = undefined,

    fn init(b: *Bench) !void {
        const gpa = testing.allocator;
        b.* = .{ .host = .{ .gpa = gpa, .io = testing.io, .wake = noWake }, .h = .init(gpa), .m = .init(gpa), .s = undefined };
        const m = &b.m;
        _ = try m.startCanvas(.mm);
        try b.h.reset(m);
        const p = try b.h.do(m, .addShape, .{ 0, .none, .rect, .{ .x0 = 0, .y0 = 0, .x1 = 40, .y1 = 20 }, 6 });
        const q = try b.h.do(m, .addShape, .{ 0, .none, .rect, .{ .x0 = 60, .y0 = 0, .x1 = 90, .y1 = 30 }, 6 });
        const st = try b.h.do(m, .addStyle, .{ "Label", .{ .cap_height = 3 } });
        for ([_][]const u8{ "One", "Two" }, 0..) |name, i| _ = try b.h.do(m, .addTracks, .{ .{ .space = 0 }, .{ .name = name, .origin = .{ .x = 0, .y = 100 - 20 * @as(f64, @floatFromInt(i)) }, .major = .row, .kind = .region, .prototype = null, .style = st, .count = 1, .length = 10, .pitch = 5 } });
        _ = try b.h.do(m, .setPanelPromoted, .{ p, true });
        b.chosen = .{ m.panels.items[p].id, m.panels.items[q].id };
        _ = try b.h.do(m, .addConstraint, .{.{ .a = .{ .object = .by(b.chosen[1]), .feature = .bottom }, .b = .{ .object = .by(b.chosen[0]), .feature = .bottom }, .value = 0 }});
        const f = try b.h.do(m, .addFigure, .{ "Square", &.{.{ .subpaths = &.{.{ .segments = &.{
            .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } } },
            .{ .line = .{ .{ .x = 10, .y = 0 }, .{ .x = 10, .y = 10 } } },
            .{ .line = .{ .{ .x = 10, .y = 10 }, .{ .x = 0, .y = 0 } } },
        }, .closed = true }}, .fill = .{ .r = 0, .g = 0, .b = 0 } }}, "" });
        const sk = try b.h.do(m, .newSketch, .{});
        const proto = try b.h.do(m, .addPrototype, .{ "key", .{ .tracks = &.{.{ .name = "top" }} } });
        const g = try b.h.do(m, .addGrid, .{ .{ .panel = q }, .{ .x = 5, .y = 5 }, .{ .cols = 3, .rows = 2, .pitch_x = layout.model.measure.mm(10), .pitch_y = layout.model.measure.mm(10) } });
        const stamp = try b.h.do(m, .addStamp, .{ .{ .panel = q }, g, .{ .name = "Keys", .prototype = m.protoRef(proto), .w = layout.model.measure.mm(8), .h = layout.model.measure.mm(8) } });
        b.conditions = .{ .chosen = &b.chosen, .options = .{ .stamp = .{ .parent = .{ .panel = q }, .grid = g, .stamp = stamp }, .sketch = m.sketches.items[sk].id, .figure = m.figures.items[f].id, .layer = m.spaces.items[0].layers.items[0].id, .target = .{ .track = .{ .parent = .{ .space = 0 }, .region = 0 } } } };
        b.s = .init(gpa, &b.host);
    }
    fn deinit(b: *Bench) void {
        b.s.deinit();
        b.m.deinit();
        b.h.deinit();
        b.host.deinit();
    }
    fn view(b: *Bench) Session.View {
        return .{ .of = &b.m, .rev = b.m.revision, .conditions = b.conditions };
    }
    /// An example's answer, of this document.
    fn real(b: *Bench, a: Answer) Answer {
        var x = a;
        switch (x.on) {
            .object => |*o| o.id = b.object(o.id),
            .edges => |*o| o.id = b.object(o.id),
            .panel => |*id| id.* = b.object(id.*),
            .feature => |*f| f.object = .by(b.object(f.object.id())),
            .dimension => |*d| d.id = b.m.constraints.items[0].id,
            else => {},
        }
        return x;
    }
    fn object(b: *Bench, id: canvas.ObjectId) canvas.ObjectId {
        return b.chosen[@intCast(@backingInt(id) - 1)];
    }
    /// Until nothing is under way: what came of it, given to the document.
    fn settle(b: *Bench) !?std.meta.Tag(Session.Outcome) {
        while (true) {
            const busy = b.s.busy();
            if (b.s.tick(b.view())) |o| switch (o) {
                .made => |made| {
                    var x = made;
                    defer x.drop();
                    if (x.changes()) {
                        const rev = b.m.revision;
                        b.m.deinit();
                        b.m = x.handOver().?;
                        b.m.revision = rev + 1;
                        try b.h.adopt(&b.m, &x.done);
                    }
                    b.s.handedOver(b.view());
                    return .made;
                },
                .refused => {
                    return .refused;
                },
            };
            if (!busy) return null;
            std.Thread.yield() catch {};
        }
    }
    fn saved(b: *Bench) ![]u8 {
        return layout.native.encode(testing.allocator, &b.m);
    }
    fn play(b: *Bench, t: *const canvas.Tool, answers: []const Answer) !void {
        b.s.choose(t);
        for (answers) |a| {
            const x = b.real(a);
            b.s.aim(b.view(), x, 0);
            _ = try b.settle();
            try testing.expectEqual(null, b.s.answer(b.view(), x));
        }
    }
};

/// What can be dragged, besides the tool's own example.
const drags = [_]canvas.On{
    .chosen,
    .{ .edges = .{ .id = @fromBackingInt(1), .edges = .{ .right = true, .top = true } } },
    .{ .panel = @fromBackingInt(2) },
    .{ .dimension = .{ .id = @fromBackingInt(1), .value = true } },
    .{ .dimension = .{ .id = @fromBackingInt(1), .value = false } },
    .{ .path = .{ .parent = .{ .space = 0 }, .region = 0, .across = 0 } },
};

const Case = struct { tool: *const canvas.Tool, answers: []const Answer };

fn cases(buf: []Case, store: *[drags.len][2]Answer) []Case {
    var n: usize = 0;
    for (canvas.all) |t| {
        buf[n] = .{ .tool = t, .answers = t.example };
        n += 1;
    }
    for (drags, store) |on, *s| {
        s.* = .{ .{ .at = .{ .x = 5, .y = 5 }, .on = on }, .{ .at = .{ .x = 12, .y = 9 } } };
        buf[n] = .{ .tool = &canvas.drag, .answers = s };
        n += 1;
    }
    return buf[0..n];
}

test "every canvas tool: let go at any point, it leaves no trace" {
    var buf: [32]Case = undefined;
    var store: [drags.len][2]Answer = undefined;
    for (cases(&buf, &store)) |c| for (0..c.answers.len + 1) |n| {
        errdefer std.debug.print("tool: {s} ({t})\n", .{ c.tool.name, c.answers[0].on });
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const before = try b.saved();
        defer testing.allocator.free(before);
        const steps = b.h.stepCount();
        try b.play(c.tool, c.answers[0..n]);
        while (b.s.escape(.back)) {}
        try testing.expectEqual(null, try b.settle());
        try testing.expectEqual(null, b.s.shown);
        const after = try b.saved();
        defer testing.allocator.free(after);
        try testing.expectEqualSlices(u8, before, after);
        try testing.expectEqual(steps, b.h.stepCount());
    };
}

test "every canvas tool: what was shown last is what is made, in one step, the same undone and done again" {
    var buf: [32]Case = undefined;
    var store: [drags.len][2]Answer = undefined;
    for (cases(&buf, &store)) |c| {
        errdefer std.debug.print("tool: {s} ({t})\n", .{ c.tool.name, c.answers[0].on });
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const before = try b.saved();
        defer testing.allocator.free(before);
        const steps = b.h.stepCount();
        try b.play(c.tool, c.answers);
        // The last preview: the same actions, as they are written down.
        const shown = &b.s.shown.?;
        try testing.expectEqual(null, shown.refused);
        const n = shown.done.log.items.len;
        const was = try layout.native.encodeValue(testing.allocator, canvas.Box, if (b.chosen[0] != .none) layout.constrain.boxOf(&shown.doc.?, b.chosen[0]).? else .empty);
        defer testing.allocator.free(was);
        try testing.expectEqual(.made, (try b.settle()).?);
        const now = try layout.native.encodeValue(testing.allocator, canvas.Box, layout.constrain.boxOf(&b.m, b.chosen[0]).?);
        defer testing.allocator.free(now);
        try testing.expectEqualSlices(u8, was, now);
        const makes = n > 0;
        try testing.expectEqual(steps + @intFromBool(makes), b.h.stepCount());
        if (!makes) continue;
        const after = try b.saved();
        defer testing.allocator.free(after);
        try testing.expect(!std.mem.eql(u8, before, after));
        try testing.expect(try b.h.undo(&b.m));
        const undone = try b.saved();
        defer testing.allocator.free(undone);
        try testing.expectEqualSlices(u8, before, undone);
        try testing.expect(try b.h.redoStep(&b.m));
        const redone = try b.saved();
        defer testing.allocator.free(redone);
        try testing.expectEqualSlices(u8, after, redone);
    }
}

test "drawn by a drag, or by two clicks; too small, it is asked again and nothing is made" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = canvas.byName("add_art").?;
    const n = b.m.panels.items.len;
    const p: Answer = .{ .at = .{ .x = 0, .y = 200 } };
    const q: Answer = .{ .at = .{ .x = 30, .y = 230 } };
    // Pressed, dragged, let go.
    b.s.choose(t);
    try testing.expectEqual(null, b.s.answer(b.view(), p));
    try testing.expectEqual(null, b.s.release(b.view(), q, 0.5));
    try testing.expectEqual(.made, (try b.settle()).?);
    try testing.expectEqual(n + 1, b.m.panels.items.len);
    try testing.expectEqual(null, b.s.run.tool);
    // Clicked twice.
    b.s.choose(t);
    try testing.expectEqual(null, b.s.answer(b.view(), p));
    try testing.expectEqual(null, b.s.release(b.view(), p, 0.5));
    try testing.expectEqual(1, b.s.run.n);
    try testing.expectEqual(null, b.s.answer(b.view(), q));
    try testing.expectEqual(.made, (try b.settle()).?);
    try testing.expectEqual(n + 2, b.m.panels.items.len);
    // A slip.
    const steps = b.h.stepCount();
    b.s.choose(t);
    try testing.expectEqual(null, b.s.answer(b.view(), p));
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 0.1, .y = 200 } }));
    try testing.expectEqual(.refused, (try b.settle()).?);
    try testing.expectEqual(1, b.s.run.n);
    try testing.expectEqual(steps, b.h.stepCount());
}

test "a constraint holds while what it holds is dragged; measured, it moves nothing" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    // The second shape's bottom keeps to the first's: it goes across only.
    try b.play(&canvas.drag, &.{ .{ .at = .{ .x = 70, .y = 5 }, .on = .{ .panel = @fromBackingInt(2) } }, .{ .at = .{ .x = 80, .y = 15 } } });
    try testing.expectEqual(.made, (try b.settle()).?);
    const x = layout.constrain.boxOf(&b.m, b.chosen[1]).?;
    const y = layout.constrain.boxOf(&b.m, b.chosen[0]).?;
    try testing.expectApproxEqAbs(y.y0, x.y0, 1e-9);
    try testing.expectApproxEqAbs(70, x.x0, 1e-9);
    b.conditions.options.measure = true;
    const n = b.m.constraints.items.len;
    try b.play(canvas.byName("constrain").?, canvas.byName("constrain").?.example);
    try testing.expectEqual(.made, (try b.settle()).?);
    try testing.expectEqual(n + 1, b.m.constraints.items.len);
    try testing.expect(!b.m.constraints.items[n].driving);
}
