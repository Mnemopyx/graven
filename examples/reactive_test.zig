//! The reactive model over the example documents: a change signals what it
//! is a change to, and nothing else.

const std = @import("std");
const layout = @import("graven_layout");
const testing = std.testing;
const Reactive = layout.reactive.Reactive;
const Model = layout.Model;
const ObjectId = layout.model.ObjectId;

const files = .{ "pc-keyboard.gnf", "hp15c.gnf" };

/// Those signalled since last asked.
fn heard(r: *Reactive, m: *const Model) !std.AutoArrayHashMapUnmanaged(ObjectId, void) {
    try r.sync(m);
    var out: std.AutoArrayHashMapUnmanaged(ObjectId, void) = .empty;
    errdefer out.deinit(testing.allocator);
    for (r.take()) |id| try out.put(testing.allocator, id, {});
    return out;
}

fn quiet(r: *Reactive, m: *const Model) !void {
    var s = try heard(r, m);
    defer s.deinit(testing.allocator);
    try testing.expectEqual(0, s.count());
}

/// The grid tile `id` is in, if it is in one.
fn gridOf(m: *const Model, id: ObjectId) ObjectId {
    for (m.panels.items) |p| for (p.grids.items) |g| for (g.instances.items) |i| {
        if (layout.model.refId(i.tile) == id) return g.id;
    };
    return .none;
}

test "reactive: an example, its copy and what undo gives back signal only what changed" {
    const gpa = testing.allocator;
    inline for (files) |f| {
        var o = try layout.history.openFile(gpa, @embedFile(f));
        defer {
            o.model.deinit();
            o.history.deinit();
        }
        const m = &o.model;
        const h = &o.history;
        try m.syncSheets();
        var r: Reactive = .init(gpa);
        defer r.deinit();
        {
            var all = try heard(&r, m);
            defer all.deinit(gpa);
            try testing.expectEqual(r.parts.count(), all.count());
        }
        try quiet(&r, m);
        // A tool's preview is a copy, every object of it elsewhere.
        {
            var c: layout.native.Copy = try .take(gpa, m);
            var x = try c.open();
            defer x.deinit();
            try quiet(&r, &x);
        }
        try quiet(&r, m);
        // One tile: itself, and nothing beside or around it.
        const tile = m.tiles.items[3].id;
        const holder = gridOf(m, tile);
        const before = r.wholeOf(m.spaces.items[0].id);
        try h.do(m, .setTileSize, .{ tile, 10, 10 });
        for (0..2) |_| {
            var s = try heard(&r, m);
            defer s.deinit(gpa);
            try testing.expect(s.contains(tile));
            try testing.expect(!s.contains(holder));
            var tiles: usize = 0;
            for (m.tiles.items) |t| tiles += @intFromBool(s.contains(t.id));
            try testing.expectEqual(1, tiles);
            try testing.expect(s.count() < 8);
            // What it is in knows.
            try testing.expect(r.wholeOf(m.spaces.items[0].id) > before);
            _ = try h.undo(m);
        }
        // A prototype: its tiles.
        const proto = m.tile(tile).protoId();
        try m.setName(proto, "Another");
        var s = try heard(&r, m);
        defer s.deinit(gpa);
        for (m.tiles.items) |t| if (t.protoId() == proto) try testing.expect(s.contains(t.id));
        try testing.expect(!s.contains(m.styles.items[0].id));
    }
}

test "reactive: a legend from a sheet's cell signals its own key" {
    const gpa = testing.allocator;
    var o = try layout.history.openFile(gpa, @embedFile("pc-keyboard.gnf"));
    defer {
        o.model.deinit();
        o.history.deinit();
    }
    const m = &o.model;
    try m.syncSheets();
    var r: Reactive = .init(gpa);
    defer r.deinit();
    try r.sync(m);
    _ = r.take();
    const tile = m.tiles.items[8];
    try o.history.do(m, .setTileTrackText, .{ tile.id, layout.model.refId(tile.flows.items[0].track), "Q" });
    var s = try heard(&r, m);
    defer s.deinit(gpa);
    try testing.expect(s.contains(tile.id));
    for (m.tiles.items) |t| if (t.id != tile.id) try testing.expect(!s.contains(t.id));
}
