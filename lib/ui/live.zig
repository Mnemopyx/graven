//! The live track: one sequence of tile instances (`lib/core`
//! `Sequence`), made a view configuration's in place when the active view
//! changes (Mnemopyx, 2026-12-15: "changing between active views should
//! be a live reconfiguration of the same underlying sequence and track
//! structure"). Tiles the two configurations share keep their instance
//! and their place; only the difference is removed, moved or inserted.
//!
//! An instance's identity is its tile's name, the same in every view, so
//! a gap is "the gap after Snap to grid" wherever it stands.

const std = @import("std");
const core = @import("graven_core");
const track = @import("track.zig");
const Tile = track.Tile;
const Layout = track.Layout;

pub const Live = struct {
    seq: core.Sequence(void),
    /// Each instance's tile (in the layout, which outlives it).
    tile_of: std.AutoHashMapUnmanaged(core.Id, *const Tile) = .empty,
    /// The configuration it is made as now ("" for none yet).
    view: []const u8 = "",

    pub fn init(gpa: std.mem.Allocator) !Live {
        return .{ .seq = try core.Sequence(void).init(gpa) };
    }

    pub fn deinit(l: *Live, gpa: std.mem.Allocator) void {
        l.seq.deinit(gpa);
        l.tile_of.deinit(gpa);
        l.* = undefined;
    }

    /// Tile `t`'s instance: by its name.
    pub fn instanceId(t: *const Tile) core.Id {
        const lo = std.hash.Wyhash.hash(0, t.name);
        const hi = std.hash.Wyhash.hash(0x9e37_79b9, t.name);
        const v = (@as(u128, hi) << 64) | lo;
        return @enumFromInt(if (v == 0) 1 else v);
    }

    pub fn len(l: *const Live) u32 {
        return l.seq.len();
    }

    /// The instance at `i`, and its tile.
    pub fn at(l: *const Live, i: u32) struct { id: core.Id, tile: *const Tile } {
        const id = l.seq.at(i);
        return .{ .id = id, .tile = l.tile_of.get(id).? };
    }

    /// Made view `name`'s configuration of `layout`, in place: what the
    /// view lacks removed, then each of its tiles moved to its place or
    /// inserted there. A name twice in one view: the first. An unknown
    /// view empties it.
    pub fn reconfigure(l: *Live, gpa: std.mem.Allocator, layout: *const Layout, name: []const u8) !void {
        const v = layout.view(name);
        var want: std.ArrayList(core.Id) = .empty;
        defer want.deinit(gpa);
        if (v) |vv| for (vv.tiles) |*t| {
            const id = instanceId(t);
            if (std.mem.indexOfScalar(core.Id, want.items, id) != null) continue;
            try want.append(gpa, id);
            try l.tile_of.put(gpa, id, t);
        };
        var i: u32 = l.seq.len();
        while (i > 0) {
            i -= 1;
            if (std.mem.indexOfScalar(core.Id, want.items, l.seq.at(i)) == null) try l.seq.remove(gpa, i, 1);
        }
        for (want.items, 0..) |id, k| {
            const to: u32 = @intCast(k);
            if (to < l.seq.len() and l.seq.at(to) == id) continue;
            if (l.seq.indexOf(id)) |j| {
                try l.seq.move(gpa, j, 1, to);
            } else try l.seq.insert(gpa, to, &.{id});
        }
        l.view = if (v) |vv| vv.name else "";
    }
};

test "a view change reconfigures the same sequence: shared tiles stay, the rest change" {
    const gpa = std.testing.allocator;
    const text =
        \\[ribbon]
        \\common = ["|", "layers", "@extensions"]
        \\[view]
        \\canvas = ["zoom", "shape", "+common"]
        \\sketch = ["point", "line", "+common", "finish"]
        \\sheet = ["add-row", "layers"]
    ;
    var layout = try Layout.parse(gpa, text, null);
    defer layout.deinit();
    var l = try Live.init(gpa);
    defer l.deinit(gpa);
    try l.reconfigure(gpa, &layout, "canvas");
    try std.testing.expectEqual(@as(u32, 5), l.len());
    const layers = l.seq.at(3);
    const ext = l.seq.at(4);
    const g0 = l.seq.generation;
    try l.reconfigure(gpa, &layout, "sketch");
    try std.testing.expectEqualStrings("sketch", l.view);
    try std.testing.expectEqual(@as(u32, 6), l.len());
    // The shared tiles are the same instances, now after the sketch's.
    try std.testing.expectEqual(layers, l.seq.at(3));
    try std.testing.expectEqual(ext, l.seq.at(4));
    try std.testing.expectEqualStrings("finish", l.at(5).tile.name);
    try std.testing.expect(l.seq.generation > g0);
    try l.reconfigure(gpa, &layout, "sheet");
    try std.testing.expectEqual(@as(u32, 2), l.len());
    try std.testing.expectEqual(layers, l.seq.at(1));
    // The same view again changes nothing.
    const g1 = l.seq.generation;
    try l.reconfigure(gpa, &layout, "sheet");
    try std.testing.expectEqual(g1, l.seq.generation);
    try l.reconfigure(gpa, &layout, "nothing");
    try std.testing.expectEqual(@as(u32, 0), l.len());
}
