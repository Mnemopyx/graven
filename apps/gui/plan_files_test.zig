//! A plan's files written on their lane: each whole, as the document was
//! when asked; none that is not, however late it is told to stop.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const testdata = @import("graven_testdata");
const plan_files = @import("plan_files.zig");
const M = layout.model;
const testing = std.testing;
const io = testing.io;

fn noWake() void {}

/// A plate that one plan prints, and cuts from sheet.
fn plate(gpa: std.mem.Allocator) !struct { m: M.Model, plan: M.ObjectId } {
    var m: M.Model = .init(gpa);
    errdefer m.deinit();
    _ = try m.startCanvas(.mm);
    const pi = try m.placePanel("plate", .{ .space = m.spaceRef(0), .w = M.measure.mm(40), .h = M.measure.mm(20) }, .{ .x = 0, .y = 0 });
    const fdm = m.refFor(M.Process, try m.addProcess(M.process.builtin("Generic FDM, 0.4 mm nozzle").?));
    const laser = m.refFor(M.Process, try m.addProcess(M.process.builtin("Generic CO2 laser cutter").?));
    try m.setPanelFab(pi, .{ .thickness = M.lengthMm(2), .process = fdm, .layers = &.{
        .{ .name = "Base", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = M.measure.mm(2), .op = .{ .add = .{ .name = "black", .color = .hex("#202020") } } },
    } });
    const panel = m.refFor(M.Face, m.panels.items[pi].id);
    const target: []const M.manufacture.Target = &.{.{ .panel = panel, .layer = "Base" }};
    const plan = try m.addPlan(.{ .name = "Make", .parts = &.{.{ .panel = panel }}, .operations = &.{
        .{ .name = "Print", .process = fdm, .targets = target },
        .{ .name = "Cut", .process = laser, .targets = target },
    } });
    return .{ .m = m, .plan = plan };
}

fn work(gpa: std.mem.Allocator, m: *const layout.model.Model, plan: layout.model.ObjectId, dir: []const u8) !plan_files.Work {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const own = try arena.allocator().dupe(u8, dir);
    const face = try layout.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const setter: *layout.laid.Setter = try .make(gpa, &.{face}, null);
    defer setter.letGo();
    var copy: layout.native.Copy = try .take(gpa, m);
    const laid = try setter.lay(try copy.open(), &.{}, null);
    // (The canvas shows it, then something else: the job's hold is its own.)
    defer laid.deinit();
    laid.show();
    return .{ .arena = arena, .plan = plan, .laid = laid.hold(), .dir = own };
}

test "a plan's files on their lane are the document's as it was, each whole" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = path_buf[0..try tmp.dir.realPath(io, &path_buf)];
    var host: jobs.Host = .{ .gpa = gpa, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: plan_files.Lane = .init(&host);
    defer lane.deinit();
    var p = try plate(gpa);
    defer p.m.deinit();
    const w = try work(gpa, &p.m, p.plan, dir);
    // Gone from the document before it can have begun.
    try p.m.removePlan(p.plan);
    _ = try lane.post(w);
    const d = while (true) {
        if (lane.takeWithin(std.time.ns_per_s)) |d| break d;
    };
    var r = try d.result;
    defer plan_files.Work.drop(&r);
    try testing.expectEqualStrings("Make", r.name);
    try testing.expectEqual(null, r.failed);
    try testing.expectEqual(3, r.files);
    for ([_][2][]const u8{ .{ "plate.3mf", "PK" }, .{ "plate.step", "ISO-10303-21;" }, .{ "plate 2 Cut.svg", "<svg" } }) |f| {
        const got = try tmp.dir.readFileAlloc(io, f[0], gpa, .limited(1 << 20));
        defer gpa.free(got);
        try testing.expect(std.mem.startsWith(u8, got, f[1]));
    }
}

test "a plan that only prints is written, the document gone" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = path_buf[0..try tmp.dir.realPath(io, &path_buf)];
    var host: jobs.Host = .{ .gpa = gpa, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: plan_files.Lane = .init(&host);
    defer lane.deinit();
    const w = blk: {
        var p = try plate(gpa);
        defer p.m.deinit();
        var mp = p.m.plans.items[0].*;
        mp.operations = mp.operations[0..1];
        try p.m.setPlan(p.plan, mp);
        break :blk try work(gpa, &p.m, p.plan, dir);
    };
    _ = try lane.post(w);
    const d = while (true) {
        if (lane.takeWithin(std.time.ns_per_s)) |d| break d;
    };
    var r = try d.result;
    defer plan_files.Work.drop(&r);
    try testing.expectEqual(null, r.failed);
    try testing.expectEqual(2, r.files);
    for ([_][2][]const u8{ .{ "plate.3mf", "PK" }, .{ "plate.step", "ISO-10303-21;" } }) |f| {
        const got = try tmp.dir.readFileAlloc(io, f[0], gpa, .limited(1 << 20));
        defer gpa.free(got);
        try testing.expect(std.mem.startsWith(u8, got, f[1]));
    }
}

/// A host whose clock stops the job at its `at`th look at it.
const Stopping = struct {
    var at: usize = 0;
    var seen: usize = 0;
    var task: ?*jobs.Task = null;

    fn now(_: std.Io) u64 {
        seen += 1;
        if (seen == at) task.?.stop.store(true, .release);
        return 0;
    }
};

test "told to stop at any check, a plan's job leaves whole files and no leak" {
    const gpa = testing.allocator;
    var host: jobs.Host = .{ .gpa = gpa, .io = io, .wake = noWake, .now = Stopping.now };
    defer host.deinit();
    var p = try plate(gpa);
    defer p.m.deinit();
    var k: usize = 2;
    while (true) : (k += 1) {
        var tmp = testing.tmpDir(.{ .iterate = true });
        defer tmp.cleanup();
        var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const dir = path_buf[0..try tmp.dir.realPath(io, &path_buf)];
        var w = try work(gpa, &p.m, p.plan, dir);
        defer w.deinit();
        var task: jobs.Task = .{ .host = &host, .job = plan_files.Work.name, .last = 0 };
        Stopping.task = &task;
        Stopping.seen = 0;
        Stopping.at = k;
        const got = w.run(&task);
        var it = tmp.dir.iterate();
        while (try it.next(io)) |e| {
            const text = try tmp.dir.readFileAlloc(io, e.name, gpa, .limited(1 << 20));
            defer gpa.free(text);
            if (std.mem.endsWith(u8, e.name, ".step")) try testing.expect(std.mem.endsWith(u8, std.mem.trimEnd(u8, text, "\n"), "END-ISO-10303-21;"));
        }
        if (got) |r| {
            var x = r;
            plan_files.Work.drop(&x);
            // Every look but the last few (its time taken) can stop it.
            try testing.expect(k > 15);
            break;
        } else |err| try testing.expectEqual(error.Canceled, err);
    }
}

test "a print's rounded edges are in its 3MF, a closed mesh" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = path_buf[0..try tmp.dir.realPath(io, &path_buf)];
    var host: jobs.Host = .{ .gpa = gpa, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: plan_files.Lane = .init(&host);
    defer lane.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var p = try plate(gpa);
    defer p.m.deinit();
    // A thinner layer on the first, so its solid is joined of two.
    var pf = p.m.panels.items[0].part.fab;
    pf.layers = &.{ pf.layers[0], .{ .name = "Lip", .source = .edge, .surface = .base_top, .dir = .up, .depth = M.measure.mm(1), .op = pf.layers[0].op } };
    var mp = p.m.plans.items[0].*;
    const target: []const M.manufacture.Target = &.{ mp.operations[0].targets[0], .{ .panel = mp.parts[0].panel, .layer = "Lip" } };
    mp.operations = &.{.{ .name = "Print", .process = mp.operations[0].process, .targets = target }};
    try p.m.setPanelFab(0, pf);
    try p.m.setPlan(p.plan, mp);

    var volumes: [3]f64 = undefined;
    for (&volumes, [_][]const M.FabEdges{ &.{}, &.{.{ .name = "Edges", .face = .{ .layer = 1, .top = true }, .kind = .fillet, .size = 0.5 }}, &.{.{ .name = "Edges", .face = .{ .layer = 1, .top = true }, .kind = .chamfer, .size = 0.5 }} }, 0..) |*v, edges, k| {
        var f = p.m.panels.items[0].part.fab;
        f.edges = edges;
        try p.m.setPanelFab(0, f);
        var w = try work(gpa, &p.m, p.plan, dir);
        // The last as Export panel as 3MF writes it.
        if (k == 2) {
            w.panel_path = try std.fs.path.join(w.arena.allocator(), &.{ dir, "plate.3mf" });
            w.plan = p.m.panels.items[0].id;
        }
        _ = try lane.post(w);
        const d = while (true) {
            if (lane.takeWithin(std.time.ns_per_s)) |d| break d;
        };
        var r = try d.result;
        defer plan_files.Work.drop(&r);
        try testing.expectEqual(null, r.failed);
        try testing.expectEqual(null, r.square);
        const read = try layout.threemf.read.read3mf(a, try tmp.dir.readFileAlloc(io, "plate.3mf", a, .limited(1 << 24)));
        const vertices = try a.alloc([3]f64, read.pos.len);
        for (read.pos, vertices) |q, *to| to.* = .{ q[0], q[1], q[2] };
        const mesh: layout.threemf.Mesh = .{ .vertices = vertices, .triangles = read.tris };
        try testing.expect(try layout.threemf.closed(a, mesh));
        v.* = layout.threemf.volume(mesh);
    }
    try testing.expectApproxEqAbs(40.0 * 20 * 3, volumes[0], 1e-3);
    // Off each edge a triangle, off the four corners a pyramid twice counted.
    try testing.expectApproxEqAbs(volumes[0] - (0.125 * 120 - 4 * 0.125 / 3.0), volumes[2], 1e-3);
    // A fillet takes 1 - π/4 of the square, a little less as flat facets
    // lie inside the arc.
    try testing.expect(volumes[1] < volumes[0] - 6 and volumes[1] > volumes[2]);
}
