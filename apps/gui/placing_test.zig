//! The canvas laid out on its lane: it is what laying it out on the spot
//! gives, and what is older than the document never leads out of it.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const testdata = @import("graven_testdata");
const placing = @import("placing.zig");
const testing = std.testing;
const io = testing.io;

fn noWake() void {}

/// A flow through three panels, more text than the first two hold.
fn story(gpa: std.mem.Allocator, words: usize) !layout.model.Model {
    var m: layout.model.Model = .init(gpa);
    errdefer m.deinit();
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    var before: ?layout.model.Parent = null;
    for ([_][]const u8{ "one", "two", "three" }) |n| {
        const p: layout.model.Parent = .{ .panel = try m.addPanel(n, 200, 100) };
        _ = try m.addTracks(p, .{ .name = n, .origin = .{ .x = 10, .y = 90 }, .style = body, .count = 4, .length = 6, .pitch = 10 });
        if (before) |b| try m.threadTracks(b, 0, p, 0) else for (0..words) |i| {
            _ = try m.insertRun(p, 0, i, .{ .style = m.refFor(layout.model.TextStyle, body), .content = "HOD ADD " });
        }
        before = p;
    }
    return m;
}

fn setterOf(gpa: std.mem.Allocator) !*layout.laid.Setter {
    const face = try layout.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    return .make(gpa, &.{face}, null);
}

fn work(gpa: std.mem.Allocator, m: *const layout.model.Model, setter: *layout.laid.Setter) !placing.Work {
    return .{ .gpa = gpa, .of = .{ .generation = 1, .revision = m.revision }, .doc = try .take(gpa, m), .setter = setter.use(), .start = &.{} };
}

/// Waits for what `lane` has under way.
fn done(lane: *placing.Lane) !placing.Work.Result {
    const d = while (true) {
        if (lane.takeWithin(std.time.ns_per_s)) |d| break d;
    };
    return d.result;
}

test "a layout on its lane is what laying it out on the spot gives" {
    const gpa = testing.allocator;
    var host: jobs.Host = .{ .gpa = gpa, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: placing.Lane = .init(&host);
    defer lane.deinit();
    const setter = try setterOf(gpa);
    defer setter.letGo();
    var m = try story(gpa, 30);
    defer m.deinit();
    const face = try layout.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*layout.Face{face};
    var labels: layout.Labels = .init(gpa, &faces);
    defer labels.deinit();
    const here = try layout.place.solveAll(gpa, &m, &labels);
    defer {
        for (here) |*p| p.deinit();
        gpa.free(here);
    }
    // One cancelled first: nothing of it comes.
    _ = try lane.post(try work(gpa, &m, setter));
    lane.cancel();
    _ = try lane.post(try work(gpa, &m, setter));
    var r = try done(&lane);
    defer placing.Work.drop(&r);
    // The text does go on into the second and third panels.
    try testing.expect(r.laid.entries.len >= 2);
    try testing.expectEqual(here.len, r.laid.placed.items.len);
    for (here, r.laid.placed.items) |p, q| {
        try testing.expectEqual(p.labels.len, q.labels.len);
        for (p.labels, q.labels) |x, y| try testing.expectEqual(x.origin, y.origin);
        try testing.expectEqual(p.bounds, q.bounds);
    }
}

/// Every place `placed` names, looked up in `m`: a wrong one is caught by
/// the lists' own bounds.
fn walk(m: *const layout.model.Model, placed: []const layout.place.Placed) !void {
    try testing.expectEqual(m.parentCount(), placed.len);
    for (placed, 0..) |p, k| {
        const at = m.parentAt(k);
        for (p.labels) |l| if (l.run) |r| {
            const item = m.flowItems(r.parent, r.region)[r.item];
            _ = item.what.run.content[r.from..][0..r.len];
            _ = m.regionsIn(at)[l.member.?];
        };
        for (p.tracks) |t| {
            _ = m.regionsIn(t.flow_parent)[t.region];
            _ = m.regionsIn(at)[t.member];
        }
        for (p.items) |i| _ = m.flowItems(i.flow_parent, i.region)[i.index];
        for (p.flows) |f| _ = m.regionsIn(f.flow_parent)[f.region];
    }
}

test "a layout older than the document names nothing the document lacks" {
    const gpa = testing.allocator;
    const setter = try setterOf(gpa);
    defer setter.letGo();
    var m = try story(gpa, 30);
    defer m.deinit();
    var copy: layout.native.Copy = try .take(gpa, &m);
    const laid = try setter.lay(try copy.open(), &.{}, null);
    defer laid.deinit();
    laid.show();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    try walk(&m, (try laid.fit(a, &m, true)).placed);
    // As it is, nothing is left out.
    const same = try laid.fit(a, &m, false);
    try walk(&m, same.placed);
    for (same.placed, laid.placed.items) |p, q| {
        try testing.expectEqual(q.labels.len, p.labels.len);
        try testing.expectEqual(q.tracks.len, p.tracks.len);
    }
    // Text cut short, a panel gone before the others, and a new one.
    const f = m.trackFlow(.{ .panel = 0 }, 0).?;
    const flow = m.flows.items[m.flowIndex(f.id).?];
    flow.items.shrinkRetainingCapacity(7);
    flow.items.items[3].what.run.content = "HO";
    try walk(&m, (try laid.fit(a, &m, false)).placed);
    _ = try m.addPanel("four", 50, 50);
    try walk(&m, (try laid.fit(a, &m, false)).placed);
    m.removePanel(1);
    const after = try laid.fit(a, &m, false);
    try walk(&m, after.placed);
    try testing.expect(after.placed[m.parentSlot(.{ .panel = 0 })].tracks.len > 0);
    try testing.expectEqual(0, after.placed[m.parentSlot(.{ .panel = 2 })].tracks.len);
}

test "renders of a layout still shown outlive a style's change" {
    const gpa = testing.allocator;
    const setter = try setterOf(gpa);
    defer setter.letGo();
    var m = try story(gpa, 5);
    defer m.deinit();
    const lay = struct {
        fn f(g: std.mem.Allocator, s: *layout.laid.Setter, x: *const layout.model.Model) !*layout.laid.Laid {
            var copy: layout.native.Copy = try .take(g, x);
            return s.lay(try copy.open(), &.{}, null);
        }
    }.f;
    const first = try lay(gpa, setter, &m);
    first.show();
    m.styles.items[0].cap_height = 6;
    const second = try lay(gpa, setter, &m);
    // (Freed, these would be the allocator's to complain of.)
    var drawn: usize = 0;
    for (first.placed.items) |p| for (p.labels) |l| {
        drawn += l.render.items.len;
    };
    try testing.expect(drawn > 0);
    try testing.expect(setter.labels.dropped.items.len > 0);
    first.deinit();
    second.show();
    const third = try lay(gpa, setter, &m);
    defer third.deinit();
    try testing.expectEqual(0, setter.labels.dropped.items.len);
    second.deinit();
}

test "renders of a layout held outlive those shown after it" {
    const gpa = testing.allocator;
    const setter = try setterOf(gpa);
    defer setter.letGo();
    var m = try story(gpa, 5);
    defer m.deinit();
    const lay = struct {
        fn f(g: std.mem.Allocator, s: *layout.laid.Setter, x: *const layout.model.Model) !*layout.laid.Laid {
            var copy: layout.native.Copy = try .take(g, x);
            return s.lay(try copy.open(), &.{}, null);
        }
    }.f;
    const first = try lay(gpa, setter, &m);
    first.show();
    const held = first.hold();
    first.deinit();
    for (0..3) |k| {
        m.styles.items[0].cap_height = 6 + @as(f64, @floatFromInt(k));
        const l = try lay(gpa, setter, &m);
        l.show();
        l.deinit();
    }
    // (Freed, these would be the allocator's to complain of.)
    var drawn: usize = 0;
    for (held.placed.items) |p| for (p.labels) |l| {
        for (l.render.items) |i| drawn += @intFromBool(i == .glyph);
    };
    try testing.expect(drawn > 0);
    held.release();
    const last = try lay(gpa, setter, &m);
    defer last.deinit();
    try testing.expectEqual(0, setter.labels.dropped.items.len);
}

test "a copy of the document is what writing it out and reading it back gives" {
    const gpa = testing.allocator;
    for ([_][]const u8{ "hp15c", "pc-keyboard", "hex-tiles", "eurorack" }) |n| {
        errdefer std.debug.print("{s}\n", .{n});
        const path = try std.fmt.allocPrint(gpa, "examples/{s}.gnf", .{n});
        defer gpa.free(path);
        const file = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited);
        defer gpa.free(file);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var copy: layout.native.Copy = undefined;
        const read = blk: {
            // Gone before the copy is opened: they share nothing.
            var r = try layout.native.archive.read(gpa, arena.allocator(), file);
            defer r.model.deinit();
            copy = try .take(gpa, &r.model);
            errdefer copy.deinit();
            const bytes = try layout.native.encode(gpa, &r.model);
            defer gpa.free(bytes);
            break :blk try layout.native.decode(gpa, bytes);
        };
        var want = read;
        defer want.deinit();
        var second = copy.again(gpa) catch |e| {
            copy.deinit();
            return e;
        };
        var first = copy.open() catch |e| {
            second.deinit();
            return e;
        };
        defer first.deinit();
        var other = try second.open();
        defer other.deinit();
        const wanted = try layout.native.encode(gpa, &want);
        defer gpa.free(wanted);
        for ([_]*layout.model.Model{ &first, &other }) |m| {
            const got = try layout.native.encode(gpa, m);
            defer gpa.free(got);
            try testing.expectEqualSlices(u8, wanted, got);
        }
    }
}
