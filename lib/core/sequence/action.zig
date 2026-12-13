//! A sequence's actions: the layer through which Graven changes a
//! sequence (Mnemopyx, 2026-12-13: "the Action interface is a separate
//! layer on this ... Modification of the model instance in Graven is
//! through actions that employ struct member calls").
//!
//! An `Action` is plain data, every new ID among its arguments, so a
//! record of actions replays to the same sequence and `codec.zig` writes
//! it. Its tags are numbered and only ever appended to, so records stay
//! readable. `apply` calls the model's function and gives the action that
//! undoes it, worked out by reading the sequence before the change.
//! `program` gives the fewest actions that make the sequence as it is:
//! what a save file holds.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;

pub fn Actions(comptime Seq: type) type {
    return struct {
        pub const Tag = enum(u16) { insert = 1, remove = 2, move = 3 };

        pub const Action = union(Tag) {
            /// `Seq.insert`: members `ids` before index `at`.
            insert: struct { at: u32, ids: []const Id },
            /// `Seq.remove`: `n` members from index `at`.
            remove: struct { at: u32, n: u32 },
            /// `Seq.move`: `n` members from `from` to before `to` of the
            /// rest.
            move: struct { from: u32, n: u32, to: u32 },
        };

        pub const Error = Seq.Error;

        /// Carries out `act` on `s`, whose memory is `gpa`'s (the
        /// allocator it was made with). With `inverse`, appends the
        /// actions that undo it (applied in order), made in `a`. Refused whole: nothing changed, nothing appended.
        pub fn apply(s: *Seq, gpa: Allocator, act: Action, a: Allocator, inverse: ?*std.ArrayList(Action)) Error!void {
            const undo: ?Action = if (inverse != null) switch (act) {
                .insert => |x| .{ .remove = .{ .at = x.at, .n = @intCast(x.ids.len) } },
                .remove => |x| blk: {
                    if (@as(u64, x.at) + x.n > s.len()) return error.OutOfRange;
                    const ids = try a.alloc(Id, x.n);
                    s.slice(x.at, ids);
                    break :blk .{ .insert = .{ .at = x.at, .ids = ids } };
                },
                .move => |x| .{ .move = .{ .from = x.to, .n = x.n, .to = x.from } },
            } else null;
            switch (act) {
                .insert => |x| try s.insert(gpa, x.at, x.ids),
                .remove => |x| try s.remove(gpa, x.at, x.n),
                .move => |x| try s.move(gpa, x.from, x.n, x.to),
            }
            if (inverse) |list| try list.append(a, undo.?);
        }

        /// The fewest actions that make `s` from an empty sequence: one
        /// insert of every member, in order (none when it is empty).
        pub fn program(s: *const Seq, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
            if (s.len() == 0) return;
            const ids = try a.alloc(Id, s.len());
            s.slice(0, ids);
            try out.append(a, .{ .insert = .{ .at = 0, .ids = ids } });
        }
    };
}

test "sequence: random actions, refused ones, record, replay, program and undo" {
    const S = @import("model.zig").Sequence(void);
    const A = Actions(S);
    const Gen = struct {
        prng: std.Random.DefaultPrng,
        pub fn next(g: *@This(), s: *const S, a: Allocator) !?A.Action {
            const rnd = g.prng.random();
            return switch (rnd.uintLessThan(u8, 6)) {
                0 => .{ .remove = .{ .at = rnd.uintLessThan(u32, s.len() + 1), .n = 2 } },
                1 => .{ .move = .{ .from = rnd.uintLessThan(u32, s.len() + 1), .n = 2, .to = rnd.uintLessThan(u32, s.len() + 1) } },
                // A member already there: refused.
                2 => if (s.len() > 0) .{ .insert = .{ .at = 0, .ids = try a.dupe(Id, &.{s.at(rnd.uintLessThan(u32, s.len()))}) } } else null,
                else => blk: {
                    const ids = try a.alloc(Id, rnd.uintLessThan(usize, 4) + 1);
                    Id.generateInto(std.testing.io, ids);
                    break :blk .{ .insert = .{ .at = rnd.uintLessThan(u32, s.len() + 1), .ids = ids } };
                },
            };
        }
    };
    var gen: Gen = .{ .prng = .init(7) };
    try @import("../exercise.zig").exercise(S, A, &gen, 800);
}
