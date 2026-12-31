//! The rules every tool keeps (docs/tools.md), over `tools.all`: a new
//! tool is covered by being listed, from its example.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const tools = @import("root.zig");
const example = @import("example.zig");
const testing = std.testing;
const io = testing.io;
const Session = tools.Session;
const Model = layout.model.Model;
const History = layout.history.History;

fn noWake() void {}

const Bench = struct {
    host: jobs.Host,
    h: History,
    m: Model,
    s: Session,
    conditions: tools.Conditions = .{},

    fn init(b: *Bench) !void {
        const gpa = testing.allocator;
        b.* = .{ .host = .{ .gpa = gpa, .io = io, .wake = noWake }, .h = .init(gpa), .m = undefined, .s = undefined };
        errdefer b.h.deinit();
        b.m = try example.document(gpa, &b.h);
        b.s = .init(gpa, &b.host);
    }
    /// What the tool's example has chosen, or copied, for it.
    fn chosenFor(b: *Bench, t: *const tools.Tool) !void {
        b.conditions.chosen = t.example_chosen;
        if (!t.pastes) return;
        if (b.conditions.clip) |c| c.letGo();
        b.conditions.clip = null;
        b.conditions.clip = try .make(testing.allocator, &b.m.sketches.items[0].sketch, t.example_chosen, .{ .x = 5, .y = 20 });
        b.conditions.own = true;
    }
    fn deinit(b: *Bench) void {
        if (b.conditions.clip) |c| c.letGo();
        b.s.deinit();
        b.m.deinit();
        b.h.deinit();
        b.host.deinit();
    }
    fn view(b: *Bench) Session.View {
        return .{ .of = &b.m.sketches.items[0].sketch, .rev = b.m.revision, .conditions = b.conditions };
    }
    /// Until nothing is under way: what came of it, given to the document.
    fn settle(b: *Bench) !?Session.Outcome {
        while (true) {
            const busy = b.s.busy();
            if (b.s.tick(b.view())) |o| {
                switch (o) {
                    .made => |made| {
                        var x = made;
                        defer x.drop();
                        if (x.tool.only_chooses) try testing.expectEqual(0, x.edits.len) else try b.give(&x);
                        b.s.handedOver(b.view());
                    },
                    .refused => {},
                }
                return o;
            }
            if (!busy) return null;
            std.Thread.yield() catch {};
        }
    }
    fn give(b: *Bench, x: *const tools.Made) !void {
        layout.model.sketch_made = x.handOver();
        defer layout.model.sketch_made = null;
        _ = try b.h.do(&b.m, .editSketchRun, .{ 0, x.edits });
    }
    fn saved(b: *Bench) ![]u8 {
        return layout.native.encode(testing.allocator, &b.m);
    }
    /// The tool taken as far as `n` answers of its example, a preview
    /// asked for before each.
    fn play(b: *Bench, t: *const tools.Tool, n: usize) !void {
        try b.chosenFor(t);
        b.s.choose(t);
        for (t.example[0..n]) |a| {
            b.s.aim(b.view(), a, 0);
            _ = try b.settle();
            try testing.expectEqual(null, b.s.answer(b.view(), a));
        }
    }
};

fn sameSketch(x: *const tools.skl.Sketch, y: *const tools.skl.Sketch) !void {
    try testing.expectEqualSlices(f64, x.vars.items, y.vars.items);
    try testing.expectEqual(x.geometry.items.len, y.geometry.items.len);
    try testing.expectEqual(x.constraints.items.len, y.constraints.items.len);
    for (x.geometry.items, y.geometry.items) |g, h| {
        try testing.expectEqual(g.removed, h.removed);
        try testing.expectEqual(std.meta.activeTag(g.kind), std.meta.activeTag(h.kind));
    }
}

/// Alone, and with what "As you draw" adds.
const under = [_]tools.Conditions{
    .{},
    .{ .construction = true },
    .{ .copies = .{ .distance = 3, .symmetry = .{ .line = 2, .mirrored = true } } },
    .{ .copies = .{ .symmetry = .{ .centre = .{ .geom = 0, .role = .point }, .copies = 6 } } },
};

test "every tool: let go at any point, it leaves no trace" {
    for (tools.all) |t| for ([_]tools.Escape{ .back, .cancel, .deselect }) |how| for (0..t.example.len + 1) |n| {
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const before = try b.saved();
        defer testing.allocator.free(before);
        const steps = b.h.stepCount();
        try b.play(t, n);
        // All answered, it is being made: escape still abandons it.
        var times: usize = 0;
        while (b.s.escape(how)) times += 1;
        try testing.expectEqual(null, b.s.run.tool);
        try testing.expectEqual(null, try b.settle());
        const levels: usize = if (t.held or n == 0) 1 else switch (how) {
            .back => n + 1,
            .cancel => 2,
            .deselect => 1,
        };
        try testing.expectEqual(levels, times);
        const after = try b.saved();
        defer testing.allocator.free(after);
        try testing.expectEqualSlices(u8, before, after);
        try testing.expectEqual(steps, b.h.stepCount());
    };
}

test "every tool: what was shown last is what is made, in one step, the same undone and done again" {
    for (tools.all) |t| for (under) |c| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        b.conditions = c;
        const before = try b.saved();
        defer testing.allocator.free(before);
        const steps = b.h.stepCount();
        const last = t.example.len - 1;
        try b.play(t, last);
        try testing.expectEqual(steps, b.h.stepCount());
        b.s.aim(b.view(), t.example[last], 0);
        _ = try b.settle();
        const shown = b.s.shown orelse return error.NothingShown;
        b.s.shown = null;
        var kept = shown;
        defer kept.drop();
        try testing.expectEqual(null, b.s.answer(b.view(), t.example[last]));
        try testing.expect((try b.settle()).? == .made);
        try sameSketch(kept.sketch, &b.m.sketches.items[0].sketch);
        // One that only chooses leaves the document as it was.
        try testing.expectEqual(t.only_chooses, kept.chooses != null);
        try testing.expectEqual(if (t.only_chooses) steps else steps + 1, b.h.stepCount());
        // On for another, or let go.
        try testing.expectEqual(if (t.after == .stay) t else null, b.s.run.tool);
        const made = try b.saved();
        defer testing.allocator.free(made);
        if (t.only_chooses) {
            try testing.expectEqualSlices(u8, before, made);
            continue;
        }
        try testing.expect(try b.h.undo(&b.m));
        const undone = try b.saved();
        defer testing.allocator.free(undone);
        try testing.expectEqualSlices(u8, before, undone);
        // Replayed, its sub-actions solve again, to the same.
        try testing.expect(try b.h.redoStep(&b.m));
        const again = try b.saved();
        defer testing.allocator.free(again);
        try testing.expectEqualSlices(u8, made, again);
    };
}

// Begun inside, off the centre: made as ever, and what guides can copy is
// in the other sections. About the centre: held to it, or refused in words.
test "every tool, in a symmetry guide: one step, copied or held, undone whole" {
    for (tools.all) |t| if (!t.held and !t.only_chooses) for ([_]bool{ false, true }) |centred| for ([_]tools.skl.guide.Spec{ .{ .sections = 4 }, .{ .sections = 6, .mirrored = true }, .{ .rotary = false, .mirrored = true } }) |spec| {
        if (centred and t.centred == null) continue;
        errdefer std.debug.print("tool: {s}, centred {}, {any}\n", .{ t.name, centred, spec });
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const first = t.example[0].at;
        const c: tools.Point = if (centred) first else .{ .x = first.x - 37, .y = first.y - 23 };
        _ = try b.h.do(&b.m, .editSketch, .{ 0, .{ .guide = .{ .c = c, .to = .{ .x = c.x + 300, .y = c.y }, .spec = spec } } });
        const before = try b.saved();
        defer testing.allocator.free(before);
        const steps = b.h.stepCount();
        try b.play(t, t.example.len);
        switch ((try b.settle()).?) {
            .refused => |why| {
                try testing.expect(centred and why.len > 0);
                continue;
            },
            .made => {},
        }
        try testing.expectEqual(steps + 1, b.h.stepCount());
        const s = &b.m.sketches.items[0].sketch;
        const y = for (s.symmetries.items) |*y| {
            if (y.guide != null and !y.removed) break y;
        } else return error.TestUnexpectedResult;
        const f = tools.skl.guide.frame(s, y).?;
        try testing.expectApproxEqAbs(c.x, f.c.x, 1e-9);
        try testing.expectApproxEqAbs(300, f.r, 1e-9);
        for (y.whole.items) |g| try testing.expect(!tools.skl.guide.misfit(s, y, g));
        if (centred) try testing.expect(y.whole.items.len > 0);
        try testing.expect(y.members.items.len == 0 or y.images.items.len > 0);
        try testing.expect(try b.h.undo(&b.m));
        const undone = try b.saved();
        defer testing.allocator.free(undone);
        try testing.expectEqualSlices(u8, before, undone);
    };
}

test "every tool: an answer that will not do changes nothing, says why, and is asked again" {
    for (tools.all) |t| {
        const q = t.next(&.{}, &.{}).?;
        if (tools.admits(q.kind, undefined, &.{}, .{ .at = .{ .x = 500, .y = 500 } })) continue;
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        try b.chosenFor(t);
        b.s.choose(t);
        const why = b.s.answer(b.view(), .{ .at = .{ .x = 500, .y = 500 } });
        try testing.expect(why != null and (t.held or why.?.len > 0));
        try testing.expectEqual(t, b.s.run.tool.?);
        try testing.expectEqual(0, b.s.run.n);
    }
}

test "every tool: it says so when a question of it is answered finely, and where that is" {
    const o: tools.Options = .{};
    for (tools.all) |t| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        var some = false;
        for (0..t.example.len) |n| if ((t.next(t.example[0..n], &o) orelse break).fine) |f| {
            some = true;
            if (f.across) |w| try testing.expect(w > 0 and std.math.isFinite(w));
        };
        try testing.expectEqual(t.fine, some);
    }
}

test "every tool: an answer that sizes it is made the size typed; a count stays within its ends" {
    for (tools.all) |t| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        if (t.count) |f| {
            var o: tools.Options = .{};
            const was = f(&o, 0).?.n;
            try testing.expect(f(&o, 1).?.n >= was);
            try testing.expect(f(&o, -1).?.n <= f(&o, 1).?.n);
            const hi = f(&o, 100_000).?.n;
            const lo = f(&o, -200_000).?.n;
            try testing.expect(lo >= 1 and lo <= was and was <= hi);
            if (t.held) continue;
            var b: Bench = undefined;
            try b.init();
            defer b.deinit();
            // The fewest there can be are made too.
            b.conditions.options = o;
            try b.play(t, t.example.len);
            try testing.expect((try b.settle()).? == .made);
        }
        const o: tools.Options = .{};
        for (t.example, 0..) |a, n| {
            const q = t.next(t.example[0..n], &o) orelse break;
            if (q.size != .made) continue;
            var b: Bench = undefined;
            try b.init();
            defer b.deinit();
            try b.play(t, n);
            var x = a;
            x.typed = 1.25;
            b.s.aim(b.view(), x, 0);
            _ = try b.settle();
            const m = if (b.s.shown) |*m| m else return error.TestUnexpectedResult;
            try testing.expectEqual(null, m.refused);
            try testing.expectApproxEqAbs(1.25, m.size.?, 1e-9);
        }
    }
}

test "a step on: to the next whole one, from between two or from one" {
    try testing.expectApproxEqAbs(11, tools.stepped(10.3, 1, true), 1e-9);
    try testing.expectApproxEqAbs(10, tools.stepped(10.3, 1, false), 1e-9);
    try testing.expectApproxEqAbs(9, tools.stepped(10, 1, false), 1e-9);
    try testing.expectApproxEqAbs(0.4, tools.stepped(0.3, 0.1, true), 1e-9);
    try testing.expectApproxEqAbs(-15, tools.stepped(0, 15, false), 1e-9);
}

test "a pattern: its centre in an area, its spacing, then what is left between its tiles" {
    const t = tools.byName("tessellate").?;
    const c = t.example[0];
    const far: tools.Answer = .{ .at = .{ .x = c.at.x + 4, .y = c.at.y } };
    for ([_]struct { tools.Answer, f64 }{
        // Pulled back; no further than a click strays; past it; typed.
        .{ .{ .at = .{ .x = c.at.x, .y = c.at.y + 3 } }, 1 },
        .{ far, 0 },
        .{ .{ .at = .{ .x = c.at.x + 9, .y = c.at.y } }, 0 },
        .{ .{ .at = c.at, .typed = 0.5 }, 0.5 },
    }) |x| {
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        b.s.choose(t);
        // Outside, it is refused, and the centre asked for again.
        try testing.expect(b.s.answer(b.view(), .{ .at = .{ .x = 1000, .y = 1000 } }) != null);
        try testing.expectEqual(0, b.s.run.n);
        // Nothing is shown before there is a centre.
        b.s.aim(b.view(), c, 0);
        _ = try b.settle();
        try testing.expectEqual(null, b.s.shown);
        for ([_]tools.Answer{ c, far, x[0] }) |a| try testing.expectEqual(null, b.s.answer(b.view(), a));
        try testing.expect((try b.settle()).? == .made);
        const s = &b.m.sketches.items[0].sketch;
        const g = s.geometry.items[s.geometry.items.len - 1].kind;
        const made = if (g == .tessellation) g.tessellation else for (s.geometry.items) |k| {
            if (k.kind == .tessellation) break k.kind.tessellation;
        } else return error.TestUnexpectedResult;
        try testing.expectApproxEqAbs(4, s.vars.items[made.spacing], 1e-9);
        try testing.expectApproxEqAbs(x[1], made.gap, 1e-9);
    }
}

test "a pattern's turn: in steps, along an edge, or free; what looks the same is no turn" {
    const t = tools.byName("tessellate").?;
    const c = t.example[0];
    for ([_]struct { tile: u32, to: f64, free: bool = false, typed: ?f64 = null, turn: f64 }{
        .{ .tile = 6, .to = 4, .turn = 0 },
        .{ .tile = 6, .to = 87, .turn = 30 },
        .{ .tile = 6, .to = 118, .turn = 0 },
        .{ .tile = 6, .to = 17, .turn = 15 },
        .{ .tile = 6, .to = 17, .free = true, .turn = 17 },
        .{ .tile = 6, .to = 17, .typed = 37, .turn = 37 },
        .{ .tile = 4, .to = -92, .turn = 0 },
        .{ .tile = 3, .to = 32, .turn = 0 },
        .{ .tile = 3, .to = 1, .turn = 90 },
    }) |x| {
        errdefer std.debug.print("{any}\n", .{x});
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        b.conditions.options.tile = x.tile;
        const r = std.math.degreesToRadians(x.to);
        const out: tools.Answer = .{ .at = .{ .x = c.at.x + 4 * @cos(r), .y = c.at.y + 4 * @sin(r) }, .free = x.free, .typed_way = x.typed };
        b.s.choose(t);
        for ([_]tools.Answer{ c, out, out }) |a| try testing.expectEqual(null, b.s.answer(b.view(), a));
        try testing.expect((try b.settle()).? == .made);
        const s = &b.m.sketches.items[0].sketch;
        const made = for (s.geometry.items) |k| {
            if (k.kind == .tessellation) break k.kind.tessellation;
        } else return error.TestUnexpectedResult;
        try testing.expectApproxEqAbs(x.turn, std.math.radiansToDegrees(s.vars.items[made.angle]), 1e-6);
        try testing.expectApproxEqAbs(4, s.vars.items[made.spacing], 1e-9);
    }
}

test "a sub-action that fails takes the whole run with it" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const before = try b.saved();
    defer testing.allocator.free(before);
    const E = tools.SketchEdit;
    for ([_][2]E{
        .{ .{ .point = .{ .at = .{ .x = 1, .y = 1 } } }, .{ .trim = .{ .g = 99, .at = .{ .x = 0, .y = 0 } } } },
        .{ .{ .drag = .{ .p = .{ .geom = 3, .role = .start }, .to = .{ .x = 5, .y = 5 } } }, .{ .drag = .{ .p = .{ .geom = 99, .role = .start }, .to = .{ .x = 0, .y = 0 } } } },
    }) |edits| {
        try testing.expect(std.meta.isError(b.h.do(&b.m, .editSketchRun, .{ 0, &edits })));
        const after = try b.saved();
        defer testing.allocator.free(after);
        try testing.expectEqualSlices(u8, before, after);
    }
}

test "refused once all is answered: the last is asked again" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("arc_tangent").?;
    try b.play(t, 1);
    // In line with where it leaves.
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 60, .y = 10 } }));
    try testing.expect((try b.settle()).? == .refused);
    try testing.expectEqual(1, b.s.run.n);
    try testing.expect(!b.s.making);
}

test "the document changed while it is made: made again from the sketch as it is then" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("bezier").?;
    try b.play(t, t.example.len);
    const extra = try b.h.do(&b.m, .editSketch, .{ 0, .{ .point = .{ .at = .{ .x = 70, .y = 70 } } } });
    try testing.expect((try b.settle()).? == .made);
    const s = &b.m.sketches.items[0].sketch;
    try testing.expectEqual(.point, std.meta.activeTag(s.geometry.items[extra].kind));
    try testing.expectEqual(.bezier, std.meta.activeTag(s.geometry.items[extra + 1].kind));
}

test "answers given while a result is made are the next run's, in order" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("bezier").?;
    try b.play(t, t.example.len);
    for ([_]f64{ 50, 60 }) |x| try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = x, .y = 0 } }));
    try testing.expectEqual(t.example.len, b.s.run.n);
    try testing.expect((try b.settle()).? == .made);
    try testing.expectEqual(2, b.s.run.n);
    try testing.expectEqual(60, b.s.run.given[1].at.x);
}

test "every tool: drawn by press, drag, release as by clicks; let go where pressed, a click" {
    for (tools.all) |t| if (!t.held) for (0..t.example.len) |first| {
        // Clicked, each press let go where it was.
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        try b.play(t, 0);
        for (t.example) |a| {
            try testing.expectEqual(null, b.s.answer(b.view(), a));
            try testing.expectEqual(null, b.s.release(b.view(), a, std.math.inf(f64)));
        }
        const by_clicks = (try b.settle()).?;
        // From answer `first` on, every other one by letting go.
        var d: Bench = undefined;
        try d.init();
        defer d.deinit();
        try d.play(t, 0);
        for (t.example, 0..) |a, i| {
            if (i > first and (i - first) % 2 == 1) {
                try testing.expectEqual(null, d.s.release(d.view(), a, -1));
                try testing.expectEqual(null, d.s.refused);
            } else try testing.expectEqual(null, d.s.answer(d.view(), a));
        }
        const by_drags = (try d.settle()).?;
        try testing.expectEqual(std.meta.activeTag(by_clicks), std.meta.activeTag(by_drags));
        try sameSketch(&b.m.sketches.items[0].sketch, &d.m.sketches.items[0].sketch);
        // The last press, let go elsewhere, begins nothing more (what goes
        // on from there, goes on to where it is let go).
        const n = d.s.run.n;
        try testing.expectEqual(null, d.s.release(d.view(), .{ .at = .{ .x = 77, .y = 78 } }, -1));
        if (n == 0) try testing.expectEqual(0, d.s.run.n);
    };
}

test "escape while a press is held: letting go then answers nothing" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("bezier").?;
    try b.play(t, 2);
    try testing.expect(b.s.escape(.back));
    try testing.expectEqual(1, b.s.run.n);
    try testing.expectEqual(null, b.s.release(b.view(), .{ .at = .{ .x = 60, .y = 0 } }, -1));
    try testing.expectEqual(1, b.s.run.n);
}

test "a press let go where it was is a click, and moves nothing" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const a = tools.drag.example[0];
    b.s.choose(&tools.drag);
    try testing.expectEqual(null, b.s.answer(b.view(), a));
    b.s.aim(b.view(), .{ .at = .{ .x = 0.1, .y = 10 } }, 1);
    try testing.expect(!b.s.dragging());
    try testing.expectEqual(a, b.s.release(b.view(), .{ .at = .{ .x = 0.1, .y = 10 } }, 1).?);
    try testing.expectEqual(null, b.s.run.tool);
    try testing.expectEqual(null, try b.settle());
}

test "a drag begun and let go while the one before is being made: made after it" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const a = tools.drag.example;
    b.s.choose(&tools.drag);
    try testing.expectEqual(null, b.s.answer(b.view(), a[0]));
    try testing.expectEqual(null, b.s.release(b.view(), a[1], 1));
    try testing.expect(b.s.busy());
    // The other end, taken 5 up; then a click on it.
    const end: tools.On = .{ .point = .{ .geom = 3, .role = .end } };
    b.s.choose(&tools.drag);
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 40, .y = 10 }, .on = end }));
    try testing.expectEqual(null, b.s.release(b.view(), .{ .at = .{ .x = 40, .y = 15 } }, 1));
    try testing.expect((try b.settle()).? == .made);
    try testing.expect((try b.settle()).? == .made);
    const p = try b.m.sketches.items[0].sketch.point(.{ .geom = 3, .role = .end });
    try testing.expectApproxEqAbs(15, p.y, 1e-6);
    try testing.expectEqual(null, b.s.run.tool);
}

test "a dimension's value dragged: only its place changes, within reach, in one step" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    b.conditions.options.reach = 12;
    const s = &b.m.sketches.items[0].sketch;
    const c: tools.skl.ConstraintId = @intCast(s.constraints.items.len - 1);
    const steps = b.h.stepCount();
    const vars = try testing.allocator.dupe(f64, s.vars.items);
    defer testing.allocator.free(vars);
    // Of the level line, 0 to 40 at 10 up: its value taken to (25, 17);
    // then far off, where it stops `reach` past the drawing's edge.
    const top = tools.marks.covers(s).?[1].y;
    for ([_][2]f64{ .{ 17, 7 }, .{ 900, top + 12 - 10 } }) |to| {
        b.s.choose(&tools.drag);
        try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 20, .y = 10 }, .on = .{ .constraint = c } }));
        try testing.expectEqual(.free, b.s.question().?.kind);
        try testing.expectEqual(null, b.s.release(b.view(), .{ .at = .{ .x = 25, .y = to[0] } }, 1));
        try testing.expect((try b.settle()).? == .made);
        const now = &b.m.sketches.items[0].sketch;
        try testing.expectApproxEqAbs(to[1], now.constraints.items[c].place.offset, 1e-9);
        try testing.expectApproxEqAbs(5, now.constraints.items[c].place.text, 1e-9);
        try testing.expectEqualSlices(f64, vars, now.vars.items);
    }
    try testing.expectEqual(steps + 2, b.h.stepCount());
}

test "new widths stand outside the drawing, one past the other; a corner reads its own angle" {
    const a = testing.allocator;
    const marks = tools.marks;
    var s = try tools.skl.Sketch.init(a);
    defer s.deinit(a);
    // A plate 80 by 50, its upper right corner cut; a slot's sides in it.
    const l = try s.addSegment(a, .{ .x = -50, .y = 30 }, .{ .x = -50, .y = -20 }, false);
    const r = try s.addSegment(a, .{ .x = 30, .y = -20 }, .{ .x = 30, .y = 10 }, false);
    const cut = try s.addSegment(a, .{ .x = 30, .y = 10 }, .{ .x = 10, .y = 30 }, false);
    const top = try s.addSegment(a, .{ .x = 10, .y = 30 }, .{ .x = -50, .y = 30 }, false);
    const s0 = try s.addSegment(a, .{ .x = -35, .y = 15 }, .{ .x = -35, .y = -5 }, false);
    const s1 = try s.addSegment(a, .{ .x = -25, .y = -5 }, .{ .x = -25, .y = 15 }, false);
    var at: [2]f64 = undefined;
    for (&at, [2][2]u32{ .{ l, r }, .{ s0, s1 } }) |*y, g| {
        const c = try s.addConstraint(a, .{ .kind = .{ .line_distance = .{ .p = .{ .geom = g[0], .role = .start }, .line = g[1], .value = 0 } }, .driving = false });
        const ms = marks.measure(&s, s.constraints.items[c]).?;
        const off = marks.outside(&s, c, 1, 5, 5).?;
        s.constraints.items[c].place.offset = off;
        y.* = (ms.p0.y + ms.p1.y) / 2 + off * ms.normal.y;
        // Dragged far off, it stops the reach past the plate, not the slot.
        const far = marks.draggedTo(&s, s.constraints.items[c], .{ .x = -30, .y = 900 }, 5, 40).?;
        try testing.expectApproxEqAbs(70, (ms.p0.y + ms.p1.y) / 2 + far.offset * ms.normal.y, 1e-9);
    }
    // Past the plate's top; the slot's own, past the slot's.
    try testing.expectApproxEqAbs(35, at[0], 1e-9);
    try testing.expectApproxEqAbs(20, at[1], 1e-9);
    // Drawn head to tail, the two sides turn 45 degrees; between them is 135.
    const turn = marks.asCorner(&s, .{ .kind = .{ .angle = .{ .a = cut, .b = top, .value = std.math.pi / 4.0 } } });
    try testing.expectApproxEqAbs(3 * std.math.pi / 4.0, turn.kind.angle.value, 1e-9);
    try testing.expectEqual(top, turn.kind.angle.a);
    try testing.expectEqual(cut, turn.kind.angle.b);
}

test "a box chooses points inside it and curves inside whole" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    b.s.choose(&tools.box);
    // Round the short line and the upright one's top; the circle cut.
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 88, .y = 35 } }));
    b.s.aim(b.view(), .{ .at = .{ .x = 4, .y = 5 } }, 1);
    _ = try b.settle();
    const in = b.s.shown.?.chooses.?;
    var curves: usize = 0;
    for (in) |on| switch (on) {
        .curve => |g| {
            curves += 1;
            try testing.expectEqual(5, g);
        },
        .point => |p| try testing.expect(p.geom != 3 or p.role == .end),
        else => return error.NeitherPointNorCurve,
    };
    try testing.expectEqual(1, curves);
    // The end of 3, the top of 4, both of 5, the circle's centre.
    try testing.expectEqual(5 + curves, in.len);
}

test "a polyline goes on from its last point, joined to it" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("polyline").?;
    try b.play(t, t.example.len);
    try testing.expect((try b.settle()).? == .made);
    try testing.expectEqual(1, b.s.run.n);
    const s = &b.m.sketches.items[0].sketch;
    const first: tools.skl.GeomId = @intCast(s.geometry.items.len - 1);
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 60, .y = 30 } }));
    try testing.expect((try b.settle()).? == .made);
    const now = &b.m.sketches.items[0].sketch;
    const p = try now.point(.{ .geom = first, .role = .end });
    const q = try now.point(.{ .geom = first + 1, .role = .start });
    try testing.expectApproxEqAbs(0, tools.dist(p, q), 1e-9);
}

test "a dial goes as far round as the pointer went, either way" {
    for ([_]f64{ 1, -1 }) |way| {
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const t = tools.byName("dial").?;
        b.s.choose(t);
        try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 0, .y = 0 } }));
        try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 10, .y = 0 } }));
        // Three quarters round, in steps.
        for (1..10) |i| {
            const a = way * std.math.pi / 6.0 * @as(f64, @floatFromInt(i));
            b.s.aim(b.view(), .{ .at = .{ .x = 10 * @cos(a), .y = 10 * @sin(a) } }, 0);
        }
        try testing.expectApproxEqAbs(way * 1.5 * std.math.pi, b.s.way.?.by, 1e-9);
    }
}

test "what is copied is chosen first; reflected as well, an axis is asked for" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("radial").?;
    b.conditions.options.reflected = true;
    b.s.choose(t);
    const at: tools.Point = .{ .x = 8, .y = 20 };
    try testing.expect(b.s.answer(b.view(), .{ .at = at }) != null);
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = at, .on = .{ .curve = 5 }, .over = .{ .curve = 5 } }));
    try testing.expectEqual(5, b.s.gathered.?);
    b.conditions.chosen = &.{5};
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 0, .y = 0 } }));
    try testing.expectEqual(.axis, b.s.question().?.kind);
    try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 10, .y = 10 } }));
    try testing.expect((try b.settle()).? == .made);
    try testing.expectEqual(null, b.s.run.tool);
}

/// Answer `i` of `t`'s example on something made for it there: a point, or
/// a line through it. How many constraints the tool makes, those offered of
/// that answer accepted or not.
fn heldWith(t: *const tools.Tool, i: usize, curve: bool, kept: tools.Kept) !usize {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    try b.chosenFor(t);
    b.s.choose(t);
    for (t.example, 0..) |e, k| {
        var a = e;
        a.kept = .{};
        if (k == i) {
            const p = e.at;
            const g = try b.h.do(&b.m, .editSketch, .{ 0, if (curve)
                .{ .segment = .{ .a = .{ .x = p.x - 3, .y = p.y - 37 }, .b = .{ .x = p.x + 3, .y = p.y + 37 } } }
            else
                .{ .point = .{ .at = p } } });
            a.on = if (curve) .{ .curve = g } else .{ .point = .{ .geom = g, .role = .point } };
            a.kept = kept;
            a.lie = .{ .parallel = 5 };
            a.like = if (t.next(t.example[0..i], &.{}).?.offers.like == .radius) 6 else 5;
        }
        try testing.expectEqual(null, b.s.answer(b.view(), a));
    }
    try testing.expect((try b.settle()).? == .made);
    return b.m.sketches.items[0].sketch.constraints.items.len;
}

test "every tool: what its questions offer is made when accepted, not otherwise; and it makes no more" {
    for (tools.all) |t| {
        if (t.held or t.gather != null) continue;
        for (t.example, 0..) |e, i| {
            errdefer std.debug.print("tool: {s}, answer {d}\n", .{ t.name, i });
            const q = t.next(t.example[0..i], &.{}).?;
            // (Others are asked for what they are on.)
            if (q.kind != .place and q.kind != .turn) continue;
            for ([_]bool{ false, true }) |curve| {
                const on: tools.Answer = .{ .at = e.at, .on = if (curve) .{ .curve = 0 } else .{ .point = .{ .geom = 0, .role = .point } } };
                const without = try heldWith(t, i, curve, .{});
                const with = try heldWith(t, i, curve, .{ .on = true });
                try testing.expectEqual(tools.offered(q.offers, on) != null, with > without);
                try testing.expectEqual(q.offers.lie != .nothing, try heldWith(t, i, curve, .{ .lie = true }) > without);
                try testing.expectEqual(q.offers.like != .nothing, try heldWith(t, i, curve, .{ .like = true }) > without);
            }
        }
    }
}

test "what is accepted: with what it is on until it leaves that; a way to lie until it is given" {
    var b: Bench = undefined;
    try b.init();
    defer b.deinit();
    const t = tools.byName("segment").?;
    b.s.choose(t);
    const end: tools.Answer = .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } };
    const first = b.s.question().?.offers;
    try testing.expect(!b.s.taken.accept(first, end, .{}, .lie_on));
    try testing.expect(!b.s.taken.accept(first, end, .{}, .across));
    try testing.expect(b.s.taken.accept(first, end, .{}, .join));
    // Off it and back: to be accepted again.
    b.s.aim(b.view(), .{ .at = .{ .x = 45, .y = 10 } }, 0);
    try testing.expectEqual(tools.On.nothing, b.s.taken.on);
    try testing.expect(b.s.taken.accept(first, end, .{}, .join));
    try testing.expectEqual(null, b.s.answer(b.view(), end));
    try testing.expect(b.s.run.given[0].kept.on);
    try testing.expectEqual(tools.Taken{}, b.s.taken);
    const second = b.s.question().?.offers;
    try testing.expect(b.s.taken.accept(second, end, .{}, .across));
    b.s.aim(b.view(), .{ .at = .{ .x = 45, .y = 30 } }, 0);
    try testing.expectEqual(tools.Lie.across, b.s.taken.lie.?);
    // Again: no longer.
    try testing.expect(b.s.taken.accept(second, end, .{}, .across));
    try testing.expectEqual(null, b.s.taken.lie);
}

test "a point dragged onto another, or onto a curve, is held there only when that is accepted" {
    // The short line's end: to the level line's start, and to the upright one.
    for ([_]tools.Answer{
        .{ .at = .{ .x = 0, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .start } } },
        .{ .at = .{ .x = 20, .y = 25 }, .on = .{ .curve = 4 } },
    }) |to| for ([_]bool{ false, true }) |kept| {
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const before = b.m.sketches.items[0].sketch.constraints.items.len;
        const steps = b.h.stepCount();
        b.s.choose(&tools.drag);
        const p: tools.skl.PointRef = .{ .geom = 5, .role = .end };
        try testing.expectEqual(null, b.s.answer(b.view(), .{ .at = .{ .x = 12, .y = 20 }, .on = .{ .point = p } }));
        const q = b.s.question().?;
        try testing.expect(tools.drag.holds.?(b.view().of, b.s.run.given[0..1], to));
        b.s.aim(b.view(), to, 1);
        if (kept) try testing.expect(b.s.taken.accept(q.offers, to, .{}, tools.offered(q.offers, to).?));
        try testing.expectEqual(null, b.s.release(b.view(), to, 1));
        try testing.expect((try b.settle()).? == .made);
        const s = &b.m.sketches.items[0].sketch;
        try testing.expectEqual(before + @intFromBool(kept), s.constraints.items.len);
        try testing.expectApproxEqAbs(0, tools.dist(to.at, try s.point(p)), 1e-6);
        try testing.expectEqual(steps + 1, b.h.stepCount());
        // Held there, it is not offered again; nor its own other end, ever.
        const from = [_]tools.Answer{.{ .at = to.at, .on = .{ .point = p } }};
        try testing.expectEqual(!kept, tools.drag.holds.?(s, &from, to));
        try testing.expect(!tools.drag.holds.?(s, &from, .{ .at = to.at, .on = .{ .point = .{ .geom = 5, .role = .start } } }));
        try testing.expect(!tools.drag.holds.?(s, &from, .{ .at = to.at, .on = .{ .curve = 5 } }));
        const far = try s.point(.{ .geom = 5, .role = .start });
        try testing.expect(!tools.drag.holds.?(s, &from, .{ .at = far, .on = .{ .curve = 6 } }));
    };
}

test "a line nearly parallel, square, tangent or as long: offered so, put there, and held" {
    const P = tools.Point;
    const Case = struct { from: tools.Answer, near: P, touched: ?tools.skl.GeomId = null, what: tools.Offer, at: P };
    const r = 8;
    for ([_]Case{
        // From the short line's end, straight on; and square to it.
        .{ .from = .{ .at = .{ .x = 12, .y = 20 }, .on = .{ .point = .{ .geom = 5, .role = .end } } }, .near = .{ .x = 30, .y = 20.3 }, .what = .parallel, .at = .{ .x = 30, .y = 20 } },
        .{ .from = .{ .at = .{ .x = 12, .y = 20 }, .on = .{ .point = .{ .geom = 5, .role = .end } } }, .near = .{ .x = 12.3, .y = 40 }, .what = .square, .at = .{ .x = 12, .y = 40 } },
        // By a line only touched: as long as it, 7.
        .{ .from = .{ .at = .{ .x = 50, .y = 50 } }, .near = .{ .x = 50, .y = 57.2 }, .touched = 5, .what = .equal, .at = .{ .x = 50, .y = 57 } },
        // From the circle's side, up; and from below it, to where it touches.
        .{ .from = .{ .at = .{ .x = 85 + r, .y = 10 }, .on = .{ .curve = 6 }, .kept = .{ .on = true } }, .near = .{ .x = 85 + r + 0.5, .y = 30 }, .what = .tangent, .at = .{ .x = 85 + r, .y = 30 } },
        .{ .from = .{ .at = .{ .x = 85 + r, .y = -20 } }, .near = .{ .x = 85 + r + 0.3, .y = 9.5 }, .touched = 6, .what = .tangent, .at = .{ .x = 85 + r, .y = 10 } },
    }) |c| {
        errdefer std.debug.print("{t}\n", .{c.what});
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const s = &b.m.sketches.items[0].sketch;
        const before = s.constraints.items.len;
        b.s.choose(tools.byName("segment").?);
        try testing.expectEqual(null, b.s.answer(b.view(), c.from));
        const o = b.s.question().?.offers;
        const h = tools.relate.hints(s, o, c.from, c.near, .{ .slope = 0.05, .touched = c.touched });
        const t = &b.s.taken;
        try testing.expect(t.accept(o, .{ .at = c.near }, h, c.what));
        const long = if (t.like) |g| tools.relate.size(s, o.like, g) else null;
        const at = tools.relate.place(s, t.lie, c.from, c.near, long, 1);
        try testing.expectApproxEqAbs(0, tools.dist(at, c.at), 1e-6);
        const a: tools.Answer = .{ .at = at, .lie = t.lie, .like = t.like };
        try testing.expectEqual(null, b.s.answer(b.view(), a));
        try testing.expect((try b.settle()).? == .made);
        const now = &b.m.sketches.items[0].sketch;
        // A set of two is two members.
        const made: usize = if (c.what == .parallel or c.what == .equal) 2 else 1;
        try testing.expectEqual(before + made + @as(usize, @intFromBool(c.from.kept.on)), now.constraints.items.len);
        const end = try now.point(.{ .geom = @intCast(now.geometry.items.len - 1), .role = .end });
        try testing.expectApproxEqAbs(0, tools.dist(end, c.at), 1e-6);
        // Far from it, nothing of the kind is.
        const far = tools.relate.hints(s, o, c.from, .{ .x = c.near.x + 60, .y = c.near.y + 45 }, .{ .slope = 0.05, .touched = c.touched });
        try testing.expect(!(tools.Taken{}).acceptable(o, far, c.what));
    }
}

test "every tool: a size typed to be kept is a dimension of what is made, of that size, in the same step" {
    // What has nothing a dimension could be put on, or takes none.
    const none = [_][]const u8{ "line", "ray", "rect_array", "offset", "tessellate", "guide", "polygon", "polar_grid", "dial", "ellipse_axis" };
    for (tools.all) |t| {
        errdefer std.debug.print("tool: {s}\n", .{t.name});
        if (t.held or t.only_chooses) continue;
        const o: tools.Options = .{};
        for (t.example, 0..) |a, n| {
            const q = t.next(t.example[0..n], &o) orelse break;
            if (q.size == .none or n == 0) continue;
            var b: Bench = undefined;
            try b.init();
            defer b.deinit();
            try b.chosenFor(t);
            b.s.choose(t);
            const from = t.example[n - 1].at;
            const first = b.view().of.constraints.items.len;
            for (t.example, 0..) |c, i| {
                var x = c;
                if (i == n) switch (q.size) {
                    .none => unreachable,
                    .made => {
                        x.typed = 1.25;
                        x.held = .{ 1.25, null };
                    },
                    .box => x.held = .{ @abs(a.at.x - t.example[0].at.x) * (if (std.mem.endsWith(u8, t.name, "centre")) @as(f64, 2) else 1), null },
                    .last, .far, .way => x.held = .{ tools.dist(from, a.at), null },
                };
                try testing.expectEqual(null, b.s.answer(b.view(), x));
            }
            const steps = b.h.stepCount();
            const r = (try b.settle()).?;
            if (r != .made) continue;
            try testing.expectEqual(steps + 1, b.h.stepCount());
            const s = &b.m.sketches.items[0].sketch;
            var found = false;
            for (s.constraints.items[first..]) |c| if (c.isDimension() and c.group == tools.skl.group.none) {
                found = true;
            };
            const without = for (none) |x| {
                if (std.mem.eql(u8, x, t.name)) break true;
            } else false;
            try testing.expectEqual(!without, found);
        }
    }
}

test "paste, mirror and radial: where the copies meet is shown, and joined when that is accepted" {
    const at: tools.Point = .{ .x = 12, .y = 20 };
    const Case = struct { name: []const u8, chosen: []const tools.skl.GeomId, answers: []const tools.Answer };
    const cases = [_]Case{
        // Pasted by its start on the line's own end.
        .{ .name = "paste", .chosen = &.{5}, .answers = &.{.{ .at = at }} },
        // Reflected in the upright line, whose end the level one's middle
        // is on: the crossing line's end is on the line.
        .{ .name = "mirror", .chosen = &.{9}, .answers = &.{.{ .at = .{ .x = 12, .y = 21 }, .on = .{ .curve = 10 } }} },
        // A hexagon's side, round the middle of the hexagon.
        .{ .name = "radial", .chosen = &.{5}, .answers = &.{.{ .at = .{ .x = 8.5, .y = 20 + 3.5 * @sqrt(3.0) } }} },
    };
    for (cases) |c| for ([_]bool{ false, true }) |kept| {
        errdefer std.debug.print("tool: {s}, joined {}\n", .{ c.name, kept });
        var b: Bench = undefined;
        try b.init();
        defer b.deinit();
        const t = tools.byName(c.name).?;
        var edits = [_]tools.SketchEdit{
            .{ .segment = .{ .a = .{ .x = 50, .y = 20 }, .b = at } },
            .{ .segment = .{ .a = at, .b = .{ .x = 12, .y = 40 } } },
        };
        if (std.mem.eql(u8, c.name, "mirror")) for (&edits) |e| {
            _ = try b.h.do(&b.m, .editSketch, .{ 0, e });
        };
        const s = &b.m.sketches.items[0].sketch;
        try b.chosenFor(t);
        b.conditions.chosen = if (std.mem.eql(u8, c.name, "mirror")) &.{@intCast(s.geometry.items.len - 2)} else c.chosen;
        b.s.choose(t);
        const before = s.constraints.items.len;
        const dof = (try s.analyse(testing.allocator, b.m.arena.allocator())).dof;
        for (c.answers) |x| {
            var a = x;
            if (std.mem.eql(u8, c.name, "mirror")) a.on = .{ .curve = @intCast(s.geometry.items.len - 1) };
            a.kept.meets = kept;
            b.s.aim(b.view(), a, 0);
            _ = try b.settle();
            if (b.s.wont) |w| std.debug.print("{s}\n", .{w});
            try testing.expect(b.s.shown.?.meets.len > 0);
            try testing.expectEqual(null, b.s.answer(b.view(), a));
        }
        try testing.expect((try b.settle()).? == .made);
        const after = b.m.sketches.items[0].sketch.constraints.items.len;
        const now = (try b.m.sketches.items[0].sketch.analyse(testing.allocator, b.m.arena.allocator())).dof;
        if (kept) try testing.expect(after > before) else try testing.expect(after == before or t.pastes);
        // (Radial makes its centre.)
        const free: usize = if (t.pastes) dof + 4 else if (std.mem.eql(u8, c.name, "radial")) dof + 2 else dof;
        if (kept) try testing.expect(now < free) else try testing.expectEqual(free, now);
    };
}
