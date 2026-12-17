//! A counted B+ tree (Mnemopyx, 2026-12-13: the B-tree in a file of its
//! own, knowing nothing of what it holds). It keeps a sequence of keys in
//! order. Keys are opaque `u32` handles chosen by the caller, each at most
//! once in the tree; the tree never looks at them.
//!
//! Every node keeps how many keys lie under it, so the key at a position
//! (`at`) and the position of a key (`rank`) are O(log n), and so are
//! inserting and removing anywhere. Each key may also carry a **summary**
//! (any type with a zero and an associative `add`: a size, a width, a
//! count of filled cells), and every node keeps the sum of the summaries
//! under it, so a running total up to a position (`prefix`) and the
//! position where a running total passes a value (`seek`) are O(log n)
//! too. A tree with no summary is `CountedTree(void)`.
//!
//! Each leaf knows its parent and each key its leaf, so `rank` walks up
//! from the key. Leaves left empty are taken out; nodes are not merged.
//! `verify` checks every invariant; tests call it after each change.
//! (After DataSpread's hierarchical positional mapping and Zed's SumTree:
//! the research doc in the blueprint.)

const std = @import("std");
const Allocator = std.mem.Allocator;

/// Children per inner node, keys per leaf.
pub const cap = 32;
const nil = std.math.maxInt(u32);

/// A tree of keys, each with a `Summary`. `Summary` is `void`, or a type
/// with `pub const zero: Summary` and `pub fn add(Summary, Summary) Summary`
/// (associative; `zero` its identity).
pub fn CountedTree(comptime Summary: type) type {
    return struct {
        const Tree = @This();
        const has_sum = Summary != void;

        const Node = struct {
            parent: u32 = nil,
            leaf: bool,
            n: u8 = 0,
            /// Keys under it.
            count: u32 = 0,
            /// The sum of the summaries under it.
            sum: Summary = zero(),
            /// A leaf's keys, or an inner node's children (node indices).
            keys: [cap]u32 = undefined,
            /// A leaf's keys' summaries, by slot.
            vals: [cap]Summary = undefined,
        };

        nodes: std.ArrayList(Node) = .empty,
        root: u32 = 0,
        /// Per key, the leaf holding it (nil: not in the tree).
        leaf_of: std.ArrayList(u32) = .empty,

        /// An empty tree; it makes its root at its first insert, so it
        /// can be a field's default.
        pub const empty: Tree = .{};

        pub fn init(gpa: Allocator) Allocator.Error!Tree {
            _ = gpa;
            return .empty;
        }

        pub fn deinit(t: *Tree, gpa: Allocator) void {
            t.nodes.deinit(gpa);
            t.leaf_of.deinit(gpa);
        }

        fn zero() Summary {
            return if (has_sum) Summary.zero else {};
        }

        fn add(x: Summary, y: Summary) Summary {
            return if (has_sum) Summary.add(x, y) else {};
        }

        /// How many keys.
        pub fn len(t: *const Tree) u32 {
            if (t.nodes.items.len == 0) return 0;
            return t.nodes.items[t.root].count;
        }

        /// The sum of every key's summary.
        pub fn total(t: *const Tree) Summary {
            if (t.nodes.items.len == 0) return zero();
            return t.nodes.items[t.root].sum;
        }

        /// Whether `key` is in the tree.
        pub fn contains(t: *const Tree, key: u32) bool {
            return key < t.leaf_of.items.len and t.leaf_of.items[key] != nil;
        }

        /// The key at position `pos` (0-based, below `len()`).
        pub fn at(t: *const Tree, pos: u32) u32 {
            std.debug.assert(pos < t.len());
            const f = t.find(pos);
            return t.nodes.items[f.leaf].keys[f.slot];
        }

        /// The keys in order, one by one: O(1) a key on average (a leaf's
        /// keys in turn, then up to the next leaf), so a whole pass is
        /// O(n) where `at` for each would be O(n log n). The tree must not
        /// change while it runs.
        pub const Iterator = struct {
            t: *const Tree,
            node: u32,
            slot: u8 = 0,

            pub fn next(it: *Iterator) ?u32 {
                const nodes = it.t.nodes.items;
                while (it.node != nil) {
                    const nd = &nodes[it.node];
                    if (nd.leaf and it.slot < nd.n) {
                        defer it.slot += 1;
                        return nd.keys[it.slot];
                    }
                    // Up until a node has a child after the one come from,
                    // then down its leftmost side.
                    var child = it.node;
                    var p = nd.parent;
                    it.node = nil;
                    while (p != nil) {
                        const pn = &nodes[p];
                        const k = std.mem.indexOfScalar(u32, pn.keys[0..pn.n], child).?;
                        if (k + 1 < pn.n) {
                            it.node = it.t.leftmost(pn.keys[k + 1]);
                            it.slot = 0;
                            break;
                        }
                        child = p;
                        p = pn.parent;
                    }
                }
                return null;
            }
        };

        pub fn iterator(t: *const Tree) Iterator {
            if (t.nodes.items.len == 0) return .{ .t = t, .node = nil };
            return .{ .t = t, .node = t.leftmost(t.root) };
        }

        fn leftmost(t: *const Tree, from: u32) u32 {
            var c = from;
            while (!t.nodes.items[c].leaf and t.nodes.items[c].n > 0) c = t.nodes.items[c].keys[0];
            return c;
        }

        /// The position of `key` now; null if it is not in the tree.
        pub fn rank(t: *const Tree, key: u32) ?u32 {
            if (!t.contains(key)) return null;
            var node = t.leaf_of.items[key];
            const lf = &t.nodes.items[node];
            var pos: u32 = @intCast(std.mem.indexOfScalar(u32, lf.keys[0..lf.n], key).?);
            while (t.nodes.items[node].parent != nil) {
                const parent = t.nodes.items[node].parent;
                const pn = &t.nodes.items[parent];
                for (pn.keys[0..pn.n]) |c| {
                    if (c == node) break;
                    pos += t.nodes.items[c].count;
                }
                node = parent;
            }
            return pos;
        }

        /// The summary `key` carries.
        pub fn summaryOf(t: *const Tree, key: u32) Summary {
            const lf = &t.nodes.items[t.leaf_of.items[key]];
            return lf.vals[std.mem.indexOfScalar(u32, lf.keys[0..lf.n], key).?];
        }

        /// The sum of the summaries of the first `pos` keys.
        pub fn prefix(t: *const Tree, pos: u32) Summary {
            std.debug.assert(pos <= t.len());
            var acc = zero();
            if (t.nodes.items.len == 0) return acc;
            var node = t.root;
            var p = pos;
            while (!t.nodes.items[node].leaf) {
                const nd = &t.nodes.items[node];
                for (nd.keys[0..nd.n]) |c| {
                    const k = t.nodes.items[c].count;
                    if (p < k) {
                        node = c;
                        break;
                    }
                    acc = add(acc, t.nodes.items[c].sum);
                    p -= k;
                } else return acc;
            }
            const lf = &t.nodes.items[node];
            for (lf.vals[0..p]) |v| acc = add(acc, v);
            return acc;
        }

        /// The first position whose key does not lie wholly before the
        /// target: `before(ctx, acc, next)` says whether something whose
        /// summary is `next`, starting where the running total is `acc`,
        /// ends before it (for an offset `y` in sizes: `acc + next <= y`).
        /// `before` must hold for a prefix of the keys and then fail.
        /// Returns `len()` when every key lies before.
        pub fn seek(t: *const Tree, ctx: anytype, comptime before: fn (@TypeOf(ctx), Summary, Summary) bool) u32 {
            var acc = zero();
            var pos: u32 = 0;
            if (t.nodes.items.len == 0) return 0;
            var node = t.root;
            while (!t.nodes.items[node].leaf) {
                const nd = &t.nodes.items[node];
                for (nd.keys[0..nd.n]) |c| {
                    const cn = &t.nodes.items[c];
                    if (!before(ctx, acc, cn.sum)) {
                        node = c;
                        break;
                    }
                    acc = add(acc, cn.sum);
                    pos += cn.count;
                } else return pos;
            }
            const lf = &t.nodes.items[node];
            for (lf.vals[0..lf.n]) |v| {
                if (!before(ctx, acc, v)) return pos;
                acc = add(acc, v);
                pos += 1;
            }
            return pos;
        }

        /// Inserts `key` (not in the tree) before position `pos` (`len()`:
        /// at the end), carrying summary `s`.
        pub fn insert(t: *Tree, gpa: Allocator, pos: u32, key: u32, s: Summary) Allocator.Error!void {
            std.debug.assert(pos <= t.len());
            std.debug.assert(!t.contains(key));
            if (key >= t.leaf_of.items.len) try t.leaf_of.appendNTimes(gpa, nil, key + 1 - t.leaf_of.items.len);
            if (t.nodes.items.len == 0) try t.nodes.append(gpa, .{ .leaf = true });
            // The leaf and the slot in it.
            var node = t.root;
            var p = pos;
            while (!t.nodes.items[node].leaf) {
                const nd = &t.nodes.items[node];
                var chosen: ?u32 = null;
                for (nd.keys[0..nd.n], 0..) |c, ci| {
                    const k = t.nodes.items[c].count;
                    // At the end of a child: stay in it if it is the last.
                    if (p < k or (p == k and ci == nd.n - 1)) {
                        chosen = c;
                        break;
                    }
                    p -= k;
                }
                node = chosen.?;
            }
            if (t.nodes.items[node].n == cap) {
                const right = try t.split(gpa, node);
                const left_n = t.nodes.items[node].n;
                if (p > left_n) {
                    p -= left_n;
                    node = right;
                }
            }
            const lf = &t.nodes.items[node];
            std.mem.copyBackwards(u32, lf.keys[p + 1 .. lf.n + 1], lf.keys[p..lf.n]);
            std.mem.copyBackwards(Summary, lf.vals[p + 1 .. lf.n + 1], lf.vals[p..lf.n]);
            lf.keys[p] = key;
            lf.vals[p] = s;
            lf.n += 1;
            t.leaf_of.items[key] = node;
            var up = node;
            while (up != nil) : (up = t.nodes.items[up].parent) t.nodes.items[up].count += 1;
            t.resum(node);
        }

        /// Removes the key at position `pos`; returns it.
        pub fn remove(t: *Tree, pos: u32) u32 {
            std.debug.assert(pos < t.len());
            const f = t.find(pos);
            const node = f.leaf;
            const p = f.slot;
            const lf = &t.nodes.items[node];
            const key = lf.keys[p];
            std.mem.copyForwards(u32, lf.keys[p .. lf.n - 1], lf.keys[p + 1 .. lf.n]);
            std.mem.copyForwards(Summary, lf.vals[p .. lf.n - 1], lf.vals[p + 1 .. lf.n]);
            lf.n -= 1;
            t.leaf_of.items[key] = nil;
            var up = node;
            while (up != nil) : (up = t.nodes.items[up].parent) t.nodes.items[up].count -= 1;
            t.resum(node);
            // Empty nodes (not the root) taken out of their parents.
            var x = node;
            while (t.nodes.items[x].n == 0 and t.nodes.items[x].parent != nil) {
                const parent = t.nodes.items[x].parent;
                const pn = &t.nodes.items[parent];
                const i = std.mem.indexOfScalar(u32, pn.keys[0..pn.n], x).?;
                std.mem.copyForwards(u32, pn.keys[i .. pn.n - 1], pn.keys[i + 1 .. pn.n]);
                pn.n -= 1;
                x = parent;
            }
            // A root with one inner child: the child becomes the root.
            while (!t.nodes.items[t.root].leaf and t.nodes.items[t.root].n == 1) {
                t.root = t.nodes.items[t.root].keys[0];
                t.nodes.items[t.root].parent = nil;
            }
            if (!t.nodes.items[t.root].leaf and t.nodes.items[t.root].n == 0) {
                t.nodes.items[t.root] = .{ .leaf = true };
            }
            return key;
        }

        /// Gives `key` a new summary; the sums above it follow.
        pub fn setSummary(t: *Tree, key: u32, s: Summary) void {
            const node = t.leaf_of.items[key];
            const lf = &t.nodes.items[node];
            lf.vals[std.mem.indexOfScalar(u32, lf.keys[0..lf.n], key).?] = s;
            t.resum(node);
        }

        const Found = struct { leaf: u32, slot: u32 };

        fn find(t: *const Tree, pos: u32) Found {
            var node = t.root;
            var p = pos;
            while (!t.nodes.items[node].leaf) {
                const nd = &t.nodes.items[node];
                for (nd.keys[0..nd.n]) |c| {
                    const k = t.nodes.items[c].count;
                    if (p < k) {
                        node = c;
                        break;
                    }
                    p -= k;
                } else unreachable;
            }
            return .{ .leaf = node, .slot = p };
        }

        /// The sums from `node` up to the root, made again.
        fn resum(t: *Tree, node: u32) void {
            if (!has_sum) return;
            var x = node;
            while (x != nil) : (x = t.nodes.items[x].parent) t.nodes.items[x].sum = t.sumOf(x);
        }

        fn sumOf(t: *const Tree, x: u32) Summary {
            const nd = &t.nodes.items[x];
            var acc = zero();
            if (nd.leaf) {
                for (nd.vals[0..nd.n]) |v| acc = add(acc, v);
            } else {
                for (nd.keys[0..nd.n]) |c| acc = add(acc, t.nodes.items[c].sum);
            }
            return acc;
        }

        fn newNode(t: *Tree, gpa: Allocator, nd: Node) Allocator.Error!u32 {
            try t.nodes.append(gpa, nd);
            return @intCast(t.nodes.items.len - 1);
        }

        /// Splits full node `x` in two (its upper half a new node after it
        /// in its parent, the parent split first if full); returns the new
        /// node.
        fn split(t: *Tree, gpa: Allocator, x: u32) Allocator.Error!u32 {
            if (t.nodes.items[x].parent == nil) {
                const r = try t.newNode(gpa, .{ .leaf = false, .n = 1, .count = t.nodes.items[x].count, .sum = t.nodes.items[x].sum });
                t.nodes.items[r].keys[0] = x;
                t.nodes.items[x].parent = r;
                t.root = r;
            } else if (t.nodes.items[t.nodes.items[x].parent].n == cap) {
                _ = try t.split(gpa, t.nodes.items[x].parent);
            }
            const parent = t.nodes.items[x].parent;
            const half = cap / 2;
            const y = try t.newNode(gpa, .{ .leaf = t.nodes.items[x].leaf, .parent = parent });
            const xn = &t.nodes.items[x];
            const yn = &t.nodes.items[y];
            @memcpy(yn.keys[0 .. xn.n - half], xn.keys[half..xn.n]);
            if (yn.leaf) @memcpy(yn.vals[0 .. xn.n - half], xn.vals[half..xn.n]);
            yn.n = xn.n - half;
            xn.n = half;
            var moved: u32 = 0;
            for (yn.keys[0..yn.n]) |k| {
                if (yn.leaf) {
                    t.leaf_of.items[k] = y;
                    moved += 1;
                } else {
                    t.nodes.items[k].parent = y;
                    moved += t.nodes.items[k].count;
                }
            }
            yn.count = moved;
            xn.count -= moved;
            if (has_sum) {
                yn.sum = t.sumOf(y);
                xn.sum = t.sumOf(x);
            }
            const pn = &t.nodes.items[parent];
            const i = std.mem.indexOfScalar(u32, pn.keys[0..pn.n], x).?;
            std.mem.copyBackwards(u32, pn.keys[i + 2 .. pn.n + 1], pn.keys[i + 1 .. pn.n]);
            pn.keys[i + 1] = y;
            pn.n += 1;
            return y;
        }

        pub const Invalid = error{Invalid};

        /// Checks every invariant: each node reachable once from the root,
        /// its parent link, its count and its sum those of what is under
        /// it, only the root empty, every key in the leaf `leaf_of` names
        /// and no key twice, every leaf at the same depth.
        pub fn verify(t: *const Tree) Invalid!void {
            var seen_keys: u32 = 0;
            var leaf_depth: ?u32 = null;
            if (t.nodes.items.len == 0) {
                for (t.leaf_of.items) |lf| if (lf != nil) return error.Invalid;
                return;
            }
            const r = &t.nodes.items[t.root];
            if (r.parent != nil) return error.Invalid;
            const c = try t.check(t.root, 0, &leaf_depth, &seen_keys);
            if (c != r.count) return error.Invalid;
            var in_tree: u32 = 0;
            for (t.leaf_of.items, 0..) |lf, key| {
                if (lf == nil) continue;
                in_tree += 1;
                const nd = &t.nodes.items[lf];
                if (!nd.leaf or std.mem.indexOfScalar(u32, nd.keys[0..nd.n], @intCast(key)) == null) return error.Invalid;
            }
            if (in_tree != seen_keys) return error.Invalid;
        }

        fn check(t: *const Tree, x: u32, depth: u32, leaf_depth: *?u32, seen: *u32) Invalid!u32 {
            const nd = &t.nodes.items[x];
            if (nd.n == 0 and x != t.root) return error.Invalid;
            if (nd.n > cap) return error.Invalid;
            var count: u32 = 0;
            if (nd.leaf) {
                if (leaf_depth.*) |d| {
                    if (d != depth) return error.Invalid;
                } else leaf_depth.* = depth;
                for (nd.keys[0..nd.n]) |k| {
                    if (k >= t.leaf_of.items.len or t.leaf_of.items[k] != x) return error.Invalid;
                }
                count = nd.n;
                seen.* += nd.n;
            } else for (nd.keys[0..nd.n]) |c| {
                if (t.nodes.items[c].parent != x) return error.Invalid;
                count += try t.check(c, depth + 1, leaf_depth, seen);
            }
            if (count != nd.count) return error.Invalid;
            if (has_sum and !std.meta.eql(t.sumOf(x), nd.sum)) return error.Invalid;
            return count;
        }
    };
}

/// A summary of sizes (points, mm: whatever the client measures in).
pub const Size = struct {
    size: f64 = 0,
    pub const zero: Size = .{};
    pub fn add(x: Size, y: Size) Size {
        return .{ .size = x.size + y.size };
    }
};

test "counted tree: positions and keys through inserts and removals, checked each step" {
    const ga = std.testing.allocator;
    var t = try CountedTree(void).init(ga);
    defer t.deinit(ga);
    var model: std.ArrayList(u32) = .empty;
    defer model.deinit(ga);
    var prng = std.Random.DefaultPrng.init(12);
    const rnd = prng.random();
    var next: u32 = 0;
    for (0..3000) |_| {
        if (model.items.len > 0 and rnd.uintLessThan(u8, 3) == 0) {
            const pos = rnd.uintLessThan(u32, @intCast(model.items.len));
            const key = t.remove(pos);
            try std.testing.expectEqual(model.orderedRemove(pos), key);
            try std.testing.expect(!t.contains(key));
        } else {
            const pos = rnd.uintLessThan(u32, @intCast(model.items.len + 1));
            try t.insert(ga, pos, next, {});
            try model.insert(ga, pos, next);
            next += 1;
        }
        try t.verify();
        try std.testing.expectEqual(@as(u32, @intCast(model.items.len)), t.len());
        var it = t.iterator();
        for (model.items) |key| try std.testing.expectEqual(key, it.next().?);
        try std.testing.expectEqual(null, it.next());
    }
    for (model.items, 0..) |key, i| {
        try std.testing.expectEqual(key, t.at(@intCast(i)));
        try std.testing.expectEqual(@as(?u32, @intCast(i)), t.rank(key));
    }
    while (t.len() > 0) {
        _ = t.remove(t.len() / 2);
        try t.verify();
    }
}

test "counted tree with sizes: running totals, seeking an offset, a size changed" {
    const ga = std.testing.allocator;
    var t = try CountedTree(Size).init(ga);
    defer t.deinit(ga);
    // 1000 rows, row i i+1 high.
    for (0..1000) |i| try t.insert(ga, @intCast(i), @intCast(i), .{ .size = @floatFromInt(i + 1) });
    try t.verify();
    try std.testing.expectEqual(@as(f64, 500500), t.total().size);
    // Rows 0..9 come to 55.
    try std.testing.expectEqual(@as(f64, 55), t.prefix(10).size);
    const Before = struct {
        fn f(y: f64, acc: Size, next: Size) bool {
            return acc.size + next.size <= y;
        }
    };
    // y = 55 is where row 10 starts; 54.9 is in row 9.
    try std.testing.expectEqual(@as(u32, 10), t.seek(@as(f64, 55), Before.f));
    try std.testing.expectEqual(@as(u32, 9), t.seek(@as(f64, 54.9), Before.f));
    try std.testing.expectEqual(@as(u32, 1000), t.seek(@as(f64, 1e9), Before.f));
    // Row 3 made 100 high: everything after moves down 96.
    t.setSummary(3, .{ .size = 100 });
    try t.verify();
    try std.testing.expectEqual(@as(f64, 55 + 96), t.prefix(10).size);
    try std.testing.expectEqual(@as(f64, 100), t.summaryOf(3).size);
    _ = t.remove(3);
    try t.verify();
    try std.testing.expectEqual(@as(f64, 500500 - 4), t.total().size);
}
