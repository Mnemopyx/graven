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
//! It changes only through its `Action`s, each plain data: inserting
//! takes the new members' IDs as arguments, made once by whoever asks for
//! the insert (`Id.generate`), so replaying a record makes the same
//! sequence. `program` gives the fewest actions that make it as it is
//! (what a save file holds).

const std = @import("std");
const Allocator = std.mem.Allocator;
const counted_tree = @import("counted_tree.zig");
const Id = @import("id.zig").Id;

pub fn Sequence(comptime Summary: type) type {
    return struct {
        const Seq = @This();
        const Tree = counted_tree.CountedTree(Summary);

        gpa: Allocator,
        /// The order, by handle (a member's slot in `ids`: in memory only,
        /// never saved, never a name).
        tree: Tree,
        /// Each handle's ID (`.none`: a free handle).
        ids: std.ArrayList(Id) = .empty,
        handle_of: std.AutoHashMapUnmanaged(Id, u32) = .empty,
        free: std.ArrayList(u32) = .empty,

        pub const Action = union(enum) {
            /// Members `ids` (new to the sequence) inserted before index
            /// `at` (the length: at the end), in that order.
            insert: struct { at: u32, ids: []const Id },
            /// `n` members removed from index `at` on.
            remove: struct { at: u32, n: u32 },
            /// `n` members from index `from` moved to stand before the
            /// member now at index `to` of what is left once they are out.
            move: struct { from: u32, n: u32, to: u32 },
        };

        pub const ApplyError = Allocator.Error || error{ OutOfRange, Duplicate };

        pub fn init(gpa: Allocator) Allocator.Error!Seq {
            return .{ .gpa = gpa, .tree = try .init(gpa) };
        }

        pub fn deinit(s: *Seq) void {
            s.tree.deinit();
            s.ids.deinit(s.gpa);
            s.handle_of.deinit(s.gpa);
            s.free.deinit(s.gpa);
        }

        pub fn len(s: *const Seq) u32 {
            return s.tree.len();
        }

        /// The member at index `i` (below `len()`).
        pub fn at(s: *const Seq, i: u32) Id {
            return s.ids.items[s.tree.at(i)];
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

        /// Carries out `act`. Refused whole (nothing changed) when it names
        /// an index past the end or inserts a member already there.
        pub fn apply(s: *Seq, act: Action) ApplyError!void {
            switch (act) {
                .insert => |ins| {
                    if (ins.at > s.len()) return error.OutOfRange;
                    for (ins.ids, 0..) |id, k| {
                        if (id == .none or s.contains(id)) return error.Duplicate;
                        for (ins.ids[0..k]) |o| if (o == id) return error.Duplicate;
                    }
                    for (ins.ids, 0..) |id, k| try s.put(ins.at + @as(u32, @intCast(k)), id);
                },
                .remove => |rm| {
                    if (@as(u64, rm.at) + rm.n > s.len()) return error.OutOfRange;
                    for (0..rm.n) |_| try s.take(rm.at);
                },
                .move => |mv| {
                    if (@as(u64, mv.from) + mv.n > s.len() or mv.to > s.len() - mv.n) return error.OutOfRange;
                    var moved: std.ArrayList(Id) = .empty;
                    defer moved.deinit(s.gpa);
                    for (0..mv.n) |k| try moved.append(s.gpa, s.at(mv.from + @as(u32, @intCast(k))));
                    for (0..mv.n) |_| try s.take(mv.from);
                    for (moved.items, 0..) |id, k| try s.put(mv.to + @as(u32, @intCast(k)), id);
                },
            }
        }

        fn put(s: *Seq, i: u32, id: Id) Allocator.Error!void {
            const h: u32 = if (s.free.pop()) |f| f else blk: {
                try s.ids.append(s.gpa, .none);
                break :blk @intCast(s.ids.items.len - 1);
            };
            s.ids.items[h] = id;
            try s.handle_of.put(s.gpa, id, h);
            try s.tree.insert(i, h, if (Summary == void) {} else Summary.zero);
        }

        fn take(s: *Seq, i: u32) Allocator.Error!void {
            const h = s.tree.remove(i);
            _ = s.handle_of.remove(s.ids.items[h]);
            s.ids.items[h] = .none;
            try s.free.append(s.gpa, h);
        }

        /// The fewest actions that make this sequence from an empty one:
        /// one insert of every member, in order (none when it is empty).
        /// The IDs are allocated in `a`.
        pub fn program(s: *const Seq, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
            if (s.len() == 0) return;
            const ids = try a.alloc(Id, s.len());
            for (ids, 0..) |*id, i| id.* = s.at(@intCast(i));
            try out.append(a, .{ .insert = .{ .at = 0, .ids = ids } });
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

test "sequence: random edits recorded, replayed into a new one, and its program, give the same members" {
    const ga = std.testing.allocator;
    const codec = @import("codec.zig");
    const S = Sequence(void);
    var s = try S.init(ga);
    defer s.deinit();
    var log: std.ArrayList(u8) = .empty;
    defer log.deinit(ga);
    var prng = std.Random.DefaultPrng.init(7);
    const rnd = prng.random();
    for (0..600) |_| {
        var ids: [4]Id = undefined;
        const act: S.Action = switch (rnd.uintLessThan(u8, 4)) {
            0 => if (s.len() >= 2) .{ .remove = .{ .at = rnd.uintLessThan(u32, s.len() - 1), .n = 2 } } else continue,
            1 => if (s.len() >= 3) blk: {
                const from = rnd.uintLessThan(u32, s.len() - 2);
                break :blk .{ .move = .{ .from = from, .n = 2, .to = rnd.uintLessThan(u32, s.len() - 1) } };
            } else continue,
            else => blk: {
                const n = rnd.uintLessThan(usize, 4) + 1;
                Id.generateInto(std.testing.io, ids[0..n]);
                break :blk .{ .insert = .{ .at = rnd.uintLessThan(u32, s.len() + 1), .ids = ids[0..n] } };
            },
        };
        try s.apply(act);
        try s.verify();
        try codec.encode(S.Action, act, ga, &log);
    }
    // Replayed from the record.
    var arena: std.heap.ArenaAllocator = .init(ga);
    defer arena.deinit();
    var t = try S.init(ga);
    defer t.deinit();
    var r: codec.Reader = .{ .s = log.items };
    while (!r.done()) try t.apply(try codec.decode(S.Action, arena.allocator(), &r));
    try t.verify();
    try std.testing.expect(s.eql(&t));
    // Made again from its program.
    var prog: std.ArrayList(S.Action) = .empty;
    try s.program(arena.allocator(), &prog);
    var u = try S.init(ga);
    defer u.deinit();
    for (prog.items) |act| try u.apply(act);
    try std.testing.expect(s.eql(&u));
    for (0..s.len()) |i| try std.testing.expectEqual(@as(?u32, @intCast(i)), u.indexOf(s.at(@intCast(i))));
    // Refused: a member twice, an index past the end.
    try std.testing.expectError(error.Duplicate, u.apply(.{ .insert = .{ .at = 0, .ids = &.{s.at(0)} } }));
    try std.testing.expectError(error.OutOfRange, u.apply(.{ .remove = .{ .at = u.len(), .n = 1 } }));
}
