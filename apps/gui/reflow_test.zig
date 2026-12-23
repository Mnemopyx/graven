//! Reflow on its lane: what it hands over is what working it out on the
//! spot gives, and a batch cancelled hands over nothing.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const testdata = @import("graven_testdata");
const reflow = @import("reflow.zig");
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

fn batch(gpa: std.mem.Allocator, m: *const layout.model.Model) !reflow.Batch {
    const faces = try gpa.alloc(*layout.Face, 1);
    faces[0] = try layout.Face.init(gpa, testdata.truetype, 0);
    return .{ .gpa = gpa, .doc = try layout.native.encode(gpa, m), .faces = faces, .start = &.{} };
}

test "reflow on its lane gives the handoffs worked out on the spot" {
    const gpa = testing.allocator;
    var host: jobs.Host = .{ .gpa = gpa, .io = io, .wake = noWake };
    defer host.deinit();
    var lane: reflow.Lane = .init(&host);
    defer lane.deinit();
    var m = try story(gpa, 30);
    defer m.deinit();
    const face = try layout.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*layout.Face{face};
    var labels: layout.Labels = .init(gpa, &faces);
    defer labels.deinit();
    const here = try layout.place.handoffs(gpa, &m, &labels, &.{});
    defer gpa.free(here);
    // The text does go on into the second and third panels.
    try testing.expect(here.len >= 2);
    // One cancelled first: nothing of it comes.
    _ = try lane.post(try batch(gpa, &m));
    lane.cancel();
    const ticket = try lane.post(try batch(gpa, &m));
    const d = while (true) {
        if (lane.take()) |d| break d;
        std.Thread.yield() catch {};
    };
    try testing.expectEqual(ticket, d.ticket);
    var r = try d.result;
    defer reflow.Batch.drop(&r);
    try testing.expect(layout.place.sameHandoffs(here, r.entries));
}
