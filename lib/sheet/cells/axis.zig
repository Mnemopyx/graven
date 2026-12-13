//! One axis of the sheets' grid (rows or columns): a sequence of tracks,
//! each with an ID it keeps for its life (Mnemopyx, 2026-12-12: a cell is
//! named by its tracks, never by its position), held in order by a
//! counted tree (`counted_tree.zig`), so the position of a track (`rank`)
//! and the track at a position (`at`) are O(log n), and so are inserting
//! and removing tracks anywhere.
//!
//! These IDs are the sheets' numbered ones (removed tracks' IDs never
//! used again). The new logical grid (`sequence.zig`, `table.zig`) names
//! tracks by random IDs instead (Mnemopyx, 2026-12-13); sheets move onto
//! it in a later stage.

const std = @import("std");
const Allocator = std.mem.Allocator;
const counted_tree = @import("graven_core").counted_tree;

/// A track's ID on its axis: kept for its life, never reused.
pub const TrackId = enum(u32) { none = 0, _ };

pub const Axis = struct {
    gpa: Allocator,
    tree: Tree,
    /// The ID the next new track gets.
    next: u32 = 1,

    const Tree = counted_tree.CountedTree(void);

    pub fn init(gpa: Allocator) Allocator.Error!Axis {
        return .{ .gpa = gpa, .tree = try .init(gpa) };
    }

    /// An axis of tracks `ids`, in that order, as a client kept them (a
    /// sheet's rows and columns, saved with it); `next` above every ID
    /// given (new tracks are numbered from it).
    pub fn initIds(gpa: Allocator, ids: []const u32, next: u32) Allocator.Error!Axis {
        var a = try init(gpa);
        errdefer a.deinit();
        a.next = @max(next, 1);
        for (ids, 0..) |id, k| {
            std.debug.assert(id != 0 and id < a.next and !a.tree.contains(id));
            try a.tree.insert(a.gpa, @intCast(k), id, {});
        }
        return a;
    }

    pub fn deinit(a: *Axis) void {
        a.tree.deinit(a.gpa);
    }

    /// How many tracks.
    pub fn len(a: *const Axis) u32 {
        return a.tree.len();
    }

    /// The track at position `pos` (0-based).
    pub fn at(a: *const Axis, pos: u32) TrackId {
        return @enumFromInt(a.tree.at(pos));
    }

    /// The position of track `id` now (null: removed, or never made).
    pub fn rank(a: *const Axis, id: TrackId) ?u32 {
        return a.tree.rank(@intFromEnum(id));
    }

    /// Whether track `id` is on the axis.
    pub fn has(a: *const Axis, id: TrackId) bool {
        return a.tree.contains(@intFromEnum(id));
    }

    /// Inserts `n` new tracks before position `pos` (`len()`: at the end);
    /// returns the first one's ID (the others follow it, in order).
    pub fn insert(a: *Axis, pos: u32, n: u32) Allocator.Error!TrackId {
        std.debug.assert(pos <= a.len());
        const first = a.next;
        for (0..n) |k| {
            try a.tree.insert(a.gpa, pos + @as(u32, @intCast(k)), a.next, {});
            a.next += 1;
        }
        return @enumFromInt(first);
    }

    /// Removes the track at position `pos`; returns its ID.
    pub fn remove(a: *Axis, pos: u32) TrackId {
        return @enumFromInt(a.tree.remove(pos));
    }
};

test "axis: positions and IDs through inserts and removals" {
    const ga = std.testing.allocator;
    var a = try Axis.init(ga);
    defer a.deinit();
    var model: std.ArrayList(TrackId) = .empty;
    defer model.deinit(ga);
    var prng = std.Random.DefaultPrng.init(12);
    const rnd = prng.random();
    const first = try a.insert(0, 100);
    for (0..100) |i| try model.append(ga, @enumFromInt(@intFromEnum(first) + i));
    for (0..4000) |_| {
        if (model.items.len > 0 and rnd.uintLessThan(u8, 3) == 0) {
            const pos = rnd.uintLessThan(u32, @intCast(model.items.len));
            const id = a.remove(pos);
            try std.testing.expectEqual(model.orderedRemove(pos), id);
            try std.testing.expect(!a.has(id));
        } else {
            const pos = rnd.uintLessThan(u32, @intCast(model.items.len + 1));
            const n = rnd.uintLessThan(u32, 5) + 1;
            const id = try a.insert(pos, n);
            for (0..n) |k| try model.insert(ga, pos + k, @enumFromInt(@intFromEnum(id) + k));
        }
        try std.testing.expectEqual(@as(u32, @intCast(model.items.len)), a.len());
    }
    for (model.items, 0..) |id, i| {
        try std.testing.expectEqual(id, a.at(@intCast(i)));
        try std.testing.expectEqual(@as(?u32, @intCast(i)), a.rank(id));
    }
    // Emptied and filled again.
    while (a.len() > 0) _ = a.remove(a.len() / 2);
    const again = try a.insert(0, 3);
    try std.testing.expectEqual(@as(?u32, 2), a.rank(@enumFromInt(@intFromEnum(again) + 2)));
}
