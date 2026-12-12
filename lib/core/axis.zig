//! One axis of a grid (rows or columns): a sequence of tracks, each with
//! an ID it keeps for its life (Mnemopyx, 2026-12-12: a cell is named by
//! its tracks, never by its position). A counted B+ tree: leaves hold
//! track IDs in order, every node the number of tracks under it, so the
//! position of a track (`rank`) and the track at a position (`at`) are
//! O(log n), and so are inserting and removing tracks anywhere. Each leaf
//! knows its parent and each track its leaf, so `rank` walks up from the
//! track. (After DataSpread's hierarchical positional mapping and Zed's
//! SumTree; see the research doc in the blueprint.)
//!
//! Removed tracks' IDs are never used again. Leaves left empty are taken
//! out; leaves are not merged (a sheet's edits rarely leave many thin).

const std = @import("std");
const Allocator = std.mem.Allocator;

/// A track's ID on its axis: kept for its life, never reused.
pub const TrackId = enum(u32) { none = 0, _ };

/// Children per node, tracks per leaf.
const cap = 32;
const nil = std.math.maxInt(u32);

const Node = struct {
    parent: u32 = nil,
    leaf: bool,
    n: u8 = 0,
    /// Tracks under it.
    count: u32 = 0,
    /// A leaf's track IDs, or an inner node's children (node indices).
    keys: [cap]u32 = undefined,
};

pub const Axis = struct {
    gpa: Allocator,
    nodes: std.ArrayList(Node) = .empty,
    root: u32 = 0,
    /// Per track ID, the leaf holding it (nil: removed).
    leaf_of: std.ArrayList(u32) = .empty,

    pub fn init(gpa: Allocator) Allocator.Error!Axis {
        var a: Axis = .{ .gpa = gpa };
        try a.nodes.append(gpa, .{ .leaf = true });
        // ID 0 is `none`.
        try a.leaf_of.append(gpa, nil);
        return a;
    }

    /// An axis of tracks `ids`, in that order, as a client kept them (a
    /// sheet's rows and columns, saved with it); `next` above every ID
    /// given (new tracks are numbered from it).
    pub fn initIds(gpa: Allocator, ids: []const u32, next: u32) Allocator.Error!Axis {
        var a = try init(gpa);
        errdefer a.deinit();
        try a.leaf_of.appendNTimes(gpa, nil, @max(next, 1) - 1);
        for (ids, 0..) |id, k| {
            std.debug.assert(id != 0 and id < a.leaf_of.items.len and a.leaf_of.items[id] == nil);
            try a.insertOne(@intCast(k), id);
        }
        return a;
    }

    pub fn deinit(a: *Axis) void {
        a.nodes.deinit(a.gpa);
        a.leaf_of.deinit(a.gpa);
    }

    /// How many tracks.
    pub fn len(a: *const Axis) u32 {
        return a.nodes.items[a.root].count;
    }

    /// The track at position `pos` (0-based).
    pub fn at(a: *const Axis, pos: u32) TrackId {
        std.debug.assert(pos < a.len());
        var node = a.root;
        var p = pos;
        while (true) {
            const nd = &a.nodes.items[node];
            if (nd.leaf) return @enumFromInt(nd.keys[p]);
            for (nd.keys[0..nd.n]) |c| {
                const k = a.nodes.items[c].count;
                if (p < k) {
                    node = c;
                    break;
                }
                p -= k;
            } else unreachable;
        }
    }

    /// The position of track `id` now (null: removed, or never made).
    pub fn rank(a: *const Axis, id: TrackId) ?u32 {
        const i = @intFromEnum(id);
        if (i >= a.leaf_of.items.len) return null;
        var node = a.leaf_of.items[i];
        if (node == nil) return null;
        const lf = &a.nodes.items[node];
        var pos: u32 = @intCast(std.mem.indexOfScalar(u32, lf.keys[0..lf.n], i).?);
        while (a.nodes.items[node].parent != nil) {
            const parent = a.nodes.items[node].parent;
            const pn = &a.nodes.items[parent];
            for (pn.keys[0..pn.n]) |c| {
                if (c == node) break;
                pos += a.nodes.items[c].count;
            }
            node = parent;
        }
        return pos;
    }

    /// Whether track `id` is on the axis.
    pub fn has(a: *const Axis, id: TrackId) bool {
        return a.rank(id) != null;
    }

    /// Inserts `n` new tracks before position `pos` (`len()`: at the end);
    /// returns the first one's ID (the others follow it, in order).
    pub fn insert(a: *Axis, pos: u32, n: u32) Allocator.Error!TrackId {
        std.debug.assert(pos <= a.len());
        const first: u32 = @intCast(a.leaf_of.items.len);
        try a.leaf_of.ensureUnusedCapacity(a.gpa, n);
        for (0..n) |k| {
            const id: u32 = @intCast(a.leaf_of.items.len);
            a.leaf_of.appendAssumeCapacity(nil);
            try a.insertOne(pos + @as(u32, @intCast(k)), id);
        }
        return @enumFromInt(first);
    }

    /// Removes the track at position `pos`; returns its ID.
    pub fn remove(a: *Axis, pos: u32) TrackId {
        std.debug.assert(pos < a.len());
        var node = a.root;
        var p = pos;
        while (!a.nodes.items[node].leaf) {
            const nd = &a.nodes.items[node];
            for (nd.keys[0..nd.n]) |c| {
                const k = a.nodes.items[c].count;
                if (p < k) {
                    node = c;
                    break;
                }
                p -= k;
            } else unreachable;
        }
        const lf = &a.nodes.items[node];
        const id = lf.keys[p];
        std.mem.copyForwards(u32, lf.keys[p .. lf.n - 1], lf.keys[p + 1 .. lf.n]);
        lf.n -= 1;
        a.leaf_of.items[id] = nil;
        var up = node;
        while (up != nil) : (up = a.nodes.items[up].parent) a.nodes.items[up].count -= 1;
        // Empty nodes (not the root) taken out of their parents.
        var x = node;
        while (a.nodes.items[x].n == 0 and a.nodes.items[x].parent != nil) {
            const parent = a.nodes.items[x].parent;
            const pn = &a.nodes.items[parent];
            const i = std.mem.indexOfScalar(u32, pn.keys[0..pn.n], x).?;
            std.mem.copyForwards(u32, pn.keys[i .. pn.n - 1], pn.keys[i + 1 .. pn.n]);
            pn.n -= 1;
            x = parent;
        }
        // A root with one inner child: the child becomes the root.
        while (!a.nodes.items[a.root].leaf and a.nodes.items[a.root].n == 1) {
            a.root = a.nodes.items[a.root].keys[0];
            a.nodes.items[a.root].parent = nil;
        }
        if (!a.nodes.items[a.root].leaf and a.nodes.items[a.root].n == 0) {
            a.nodes.items[a.root] = .{ .leaf = true };
        }
        return @enumFromInt(id);
    }

    fn newNode(a: *Axis, nd: Node) Allocator.Error!u32 {
        try a.nodes.append(a.gpa, nd);
        return @intCast(a.nodes.items.len - 1);
    }

    fn insertOne(a: *Axis, pos: u32, id: u32) Allocator.Error!void {
        // The leaf and the position in it.
        var node = a.root;
        var p = pos;
        while (!a.nodes.items[node].leaf) {
            const nd = &a.nodes.items[node];
            var chosen: ?u32 = null;
            for (nd.keys[0..nd.n], 0..) |c, ci| {
                const k = a.nodes.items[c].count;
                // At the end of a child: stay in it if it is the last.
                if (p < k or (p == k and ci == nd.n - 1)) {
                    chosen = c;
                    break;
                }
                p -= k;
            }
            node = chosen.?;
        }
        if (a.nodes.items[node].n == cap) {
            const right = try a.split(node);
            const left_n = a.nodes.items[node].n;
            if (p > left_n) {
                p -= left_n;
                node = right;
            }
        }
        const lf = &a.nodes.items[node];
        std.mem.copyBackwards(u32, lf.keys[p + 1 .. lf.n + 1], lf.keys[p..lf.n]);
        lf.keys[p] = id;
        lf.n += 1;
        a.leaf_of.items[id] = node;
        var up = node;
        while (up != nil) : (up = a.nodes.items[up].parent) a.nodes.items[up].count += 1;
    }

    /// Splits full node `x` in two (its upper half a new node after it in
    /// its parent, the parent split first if full); returns the new node.
    fn split(a: *Axis, x: u32) Allocator.Error!u32 {
        if (a.nodes.items[x].parent == nil) {
            const r = try a.newNode(.{ .leaf = false, .n = 1, .count = a.nodes.items[x].count });
            a.nodes.items[r].keys[0] = x;
            a.nodes.items[x].parent = r;
            a.root = r;
        } else if (a.nodes.items[a.nodes.items[x].parent].n == cap) {
            _ = try a.split(a.nodes.items[x].parent);
        }
        const parent = a.nodes.items[x].parent;
        const half = cap / 2;
        const y = try a.newNode(.{ .leaf = a.nodes.items[x].leaf, .parent = parent });
        const xn = &a.nodes.items[x];
        const yn = &a.nodes.items[y];
        @memcpy(yn.keys[0 .. xn.n - half], xn.keys[half..xn.n]);
        yn.n = xn.n - half;
        xn.n = half;
        var moved: u32 = 0;
        for (yn.keys[0..yn.n]) |k| {
            if (yn.leaf) {
                a.leaf_of.items[k] = y;
                moved += 1;
            } else {
                a.nodes.items[k].parent = y;
                moved += a.nodes.items[k].count;
            }
        }
        yn.count = moved;
        xn.count -= moved;
        const pn = &a.nodes.items[parent];
        const i = std.mem.indexOfScalar(u32, pn.keys[0..pn.n], x).?;
        std.mem.copyBackwards(u32, pn.keys[i + 2 .. pn.n + 1], pn.keys[i + 1 .. pn.n]);
        pn.keys[i + 1] = y;
        pn.n += 1;
        return y;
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
