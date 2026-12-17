//! A sequence (Mnemopyx, 2026-12-13: the primitive logical container):
//! members in order, each named by an `Id` kept for its life and by its
//! 0-based index now. Sheets in a book, pages in an article, tiles in a
//! track, and each axis of a grid are sequences.
//!
//! It knows nothing of what its members are. Their order is a counted
//! tree (`counted_tree.zig`), so index to ID and ID to index are O(log n),
//! and so are inserting, removing and moving anywhere. A client that needs
//! running totals (a row's offset from its height) gives the sequence a
//! `Summary` type and sets each member's summary; the logical model itself
//! never reads one (`Sequence(void)`).
//!
//! This file is the model: the struct, its reads and its operations as
//! plain functions (Mnemopyx, 2026-12-13: "basic operations on the model
//! live as functions within the model's struct"). Views read it through a
//! const pointer. Graven changes it only through `action.zig`, which
//! calls these functions, gives each change's inverse for undo, and gives
//! the program that re-creates it for saving.
//!
//! Every operation checks first and changes nothing when it refuses; when
//! it succeeds it bumps `generation`, which derived caches compare.

const std = @import("std");
const Allocator = std.mem.Allocator;
const counted_tree = @import("../counted_tree.zig");
const Id = @import("../id.zig").Id;

pub fn Sequence(comptime Summary: type) type {
    return struct {
        const Seq = @This();
        const Tree = counted_tree.CountedTree(Summary);

        /// The order, by handle (a member's slot in `ids`: in memory only,
        /// never saved, never a name).
        tree: Tree,
        /// Each handle's ID (`.none`: a free handle).
        ids: std.ArrayList(Id) = .empty,
        handle_of: std.AutoHashMapUnmanaged(Id, u32) = .empty,
        free: std.ArrayList(u32) = .empty,
        /// Bumped by every operation that changes the members or their
        /// order (an undo is an operation too); not by `setSummary`,
        /// which sets derived data.
        generation: u64 = 0,

        pub const Error = Allocator.Error || error{ OutOfRange, Duplicate };

        /// An empty sequence (nothing allocated), for a field's default.
        pub const empty: Seq = .{ .tree = .empty };

        pub fn init(gpa: Allocator) Allocator.Error!Seq {
            _ = gpa;
            return .empty;
        }

        pub fn deinit(s: *Seq, gpa: Allocator) void {
            s.tree.deinit(gpa);
            s.ids.deinit(gpa);
            s.handle_of.deinit(gpa);
            s.free.deinit(gpa);
        }

        pub fn len(s: *const Seq) u32 {
            return s.tree.len();
        }

        /// The member at index `i` (below `len()`).
        pub fn at(s: *const Seq, i: u32) Id {
            return s.ids.items[s.tree.at(i)];
        }

        /// The members in order, one by one (O(n) for a whole pass).
        /// The sequence must not change while it runs.
        pub const Iterator = struct {
            it: Tree.Iterator,
            ids: []const Id,
            /// How many it has given.
            index: u32 = 0,

            pub fn next(i: *Iterator) ?Id {
                const h = i.it.next() orelse return null;
                i.index += 1;
                return i.ids[h];
            }
        };

        pub fn iterator(s: *const Seq) Iterator {
            return .{ .it = s.tree.iterator(), .ids = s.ids.items };
        }

        /// The index of member `id` now; null if it is not a member.
        pub fn indexOf(s: *const Seq, id: Id) ?u32 {
            const h = s.handle_of.get(id) orelse return null;
            return s.tree.rank(h);
        }

        pub fn contains(s: *const Seq, id: Id) bool {
            return s.handle_of.contains(id);
        }

        /// Member `id`'s summary (a client's: its size, say).
        pub fn summaryOf(s: *const Seq, id: Id) Summary {
            return s.tree.summaryOf(s.handle_of.get(id).?);
        }

        pub fn setSummary(s: *Seq, id: Id, v: Summary) void {
            s.tree.setSummary(s.handle_of.get(id).?, v);
        }

        /// The summaries of the first `i` members together.
        pub fn prefix(s: *const Seq, i: u32) Summary {
            return s.tree.prefix(i);
        }

        /// See `CountedTree.seek`.
        pub fn seek(s: *const Seq, ctx: anytype, comptime before: fn (@TypeOf(ctx), Summary, Summary) bool) u32 {
            return s.tree.seek(ctx, before);
        }

        /// Inserts `ids` (none already a member, none twice) before the member
        /// at `index` (`len()`: at the end), in that order.
        pub fn insert(s: *Seq, gpa: Allocator, index: u32, ids: []const Id) Error!void {
            if (index > s.len()) return error.OutOfRange;
            for (ids, 0..) |id, k| {
                if (id == .none or s.contains(id)) return error.Duplicate;
                for (ids[0..k]) |o| if (o == id) return error.Duplicate;
            }
            try s.handle_of.ensureUnusedCapacity(gpa, @intCast(ids.len));
            for (ids, 0..) |id, k| try s.put(gpa, index + @as(u32, @intCast(k)), id);
            s.generation += 1;
        }

        /// Removes `n` members from `index` on.
        pub fn remove(s: *Seq, gpa: Allocator, index: u32, n: u32) Error!void {
            if (@as(u64, index) + n > s.len()) return error.OutOfRange;
            try s.free.ensureUnusedCapacity(gpa, n);
            for (0..n) |_| s.take(index);
            s.generation += 1;
        }

        /// Moves `n` members from index `from` to stand before the member
        /// now at index `to` of what is left once they are out (`len() -
        /// n`: at the end).
        pub fn move(s: *Seq, gpa: Allocator, from: u32, n: u32, to: u32) Error!void {
            if (@as(u64, from) + n > s.len() or to > s.len() - n) return error.OutOfRange;
            const moved = try gpa.alloc(Id, n);
            defer gpa.free(moved);
            for (moved, 0..) |*id, k| id.* = s.at(from + @as(u32, @intCast(k)));
            try s.free.ensureUnusedCapacity(gpa, n);
            for (0..n) |_| s.take(from);
            for (moved, 0..) |id, k| try s.put(gpa, to + @as(u32, @intCast(k)), id);
            s.generation += 1;
        }

        /// The members from `index` on, `out.len` of them, into `out`.
        pub fn slice(s: *const Seq, index: u32, out: []Id) void {
            for (out, 0..) |*id, k| id.* = s.at(index + @as(u32, @intCast(k)));
        }

        fn put(s: *Seq, gpa: Allocator, i: u32, id: Id) Allocator.Error!void {
            const h: u32 = if (s.free.pop()) |f| f else blk: {
                try s.ids.append(gpa, .none);
                break :blk @intCast(s.ids.items.len - 1);
            };
            s.ids.items[h] = id;
            try s.handle_of.put(gpa, id, h);
            try s.tree.insert(gpa, i, h, if (Summary == void) {} else Summary.zero);
        }

        fn take(s: *Seq, i: u32) void {
            const h = s.tree.remove(i);
            _ = s.handle_of.remove(s.ids.items[h]);
            s.ids.items[h] = .none;
            s.free.appendAssumeCapacity(h);
        }

        /// Whether `o` has the same members in the same order.
        pub fn eql(s: *const Seq, o: *const Seq) bool {
            if (s.len() != o.len()) return false;
            for (0..s.len()) |i| if (s.at(@intCast(i)) != o.at(@intCast(i))) return false;
            return true;
        }

        pub const Invalid = error{Invalid};

        /// The tree's invariants, and every member's handle and ID agreeing.
        pub fn verify(s: *const Seq) Invalid!void {
            try s.tree.verify();
            if (s.handle_of.count() != s.len()) return error.Invalid;
            var it = s.handle_of.iterator();
            while (it.next()) |e| {
                if (s.ids.items[e.value_ptr.*] != e.key_ptr.*) return error.Invalid;
                if (!s.tree.contains(e.value_ptr.*)) return error.Invalid;
            }
        }
    };
}
