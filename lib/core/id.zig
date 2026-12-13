//! IDs (Mnemopyx, 2026-12-13): "I want IDs to look like unpredictable
//! hashes. ... Generate each ID once and preserve it. Don't rely on count
//! or cyclical behavior to re-create matching IDs."
//!
//! An ID is 128 random bits from the system's secure random source, made
//! once, by the action that creates what it names, and recorded as that
//! action's argument: replaying, undoing and loading use the recorded ID
//! and never make one. At this size no ID made anywhere collides with
//! another (two projects merged, a part copied between them), so nothing
//! checks for it. IDs are given only to what is referred to for longer
//! than an edit (tracks, cell content, sheets, objects in a space);
//! everything else is named by its index in its container.

const std = @import("std");

pub const Id = enum(u128) {
    none = 0,
    _,

    /// A new ID: 128 bits from `io`'s cryptographically secure generator
    /// (never `none`). Only an action a user (or an extension, or a script)
    /// asks for makes one.
    pub fn generate(io: std.Io) Id {
        while (true) {
            var b: [16]u8 = undefined;
            io.random(&b);
            const v = std.mem.readInt(u128, &b, .little);
            if (v != 0) return @enumFromInt(v);
        }
    }

    /// `n` new IDs into `out`.
    pub fn generateInto(io: std.Io, out: []Id) void {
        for (out) |*x| x.* = generate(io);
    }

    /// As 32 lower-case hex digits.
    pub fn hex(id: Id) [32]u8 {
        var out: [32]u8 = undefined;
        _ = std.fmt.bufPrint(&out, "{x:0>32}", .{@intFromEnum(id)}) catch unreachable;
        return out;
    }

    /// From 32 hex digits.
    pub fn parse(s: []const u8) ?Id {
        if (s.len != 32) return null;
        return @enumFromInt(std.fmt.parseInt(u128, s, 16) catch return null);
    }

    /// A new ID for something an edit makes, from the active `Source`
    /// (which records it, or gives back the one recorded when the edit is
    /// replayed), or with none active, from the process's secure random
    /// source.
    pub fn fresh() Id {
        if (active) |s| return s.next();
        return generate(std.Io.Threaded.global_single_threaded.io());
    }
};

/// The source of IDs while an edit is done or replayed: whoever applies an
/// edit (the document's history) makes one active around it. Done, it
/// records every ID the edit made (`made`), kept with the edit; replayed
/// (undo, redo, opening a file), it gives those back in order, so every
/// ID is made once and kept however often the edit runs again. An edit
/// recorded before it made IDs, replayed, makes new ones (and records
/// them).
pub const Source = struct {
    gpa: std.mem.Allocator,
    /// The recorded IDs to give back, and how many were given.
    replay: []const Id = &.{},
    at: usize = 0,
    /// IDs made (not given back) while active.
    made: std.ArrayList(Id) = .empty,

    pub fn deinit(s: *Source) void {
        s.made.deinit(s.gpa);
    }

    pub fn next(s: *Source) Id {
        if (s.at < s.replay.len) {
            defer s.at += 1;
            return s.replay[s.at];
        }
        const id = Id.generate(std.Io.Threaded.global_single_threaded.io());
        s.made.append(s.gpa, id) catch {};
        return id;
    }

    /// Every ID the edit used: those given back, then those made.
    pub fn used(s: *const Source, a: std.mem.Allocator) std.mem.Allocator.Error![]Id {
        const out = try a.alloc(Id, s.at + s.made.items.len);
        @memcpy(out[0..s.at], s.replay[0..s.at]);
        @memcpy(out[s.at..], s.made.items);
        return out;
    }
};

/// The source `Id.fresh` takes from, while an edit is applied (one
/// thread applies a document's edits).
pub threadlocal var active: ?*Source = null;

test "ids: random, distinct, as hex and back" {
    const a = Id.generate(std.testing.io);
    const b = Id.generate(std.testing.io);
    try std.testing.expect(a != b and a != .none);
    try std.testing.expectEqual(a, Id.parse(&a.hex()).?);
    try std.testing.expectEqual(@as(?Id, null), Id.parse("xyz"));
}

test "ids: an edit's IDs recorded, then given back when it is replayed" {
    var live: Source = .{ .gpa = std.testing.allocator };
    defer live.deinit();
    active = &live;
    const x = Id.fresh();
    const y = Id.fresh();
    active = null;
    const kept = try live.used(std.testing.allocator);
    defer std.testing.allocator.free(kept);
    var again: Source = .{ .gpa = std.testing.allocator, .replay = kept };
    defer again.deinit();
    active = &again;
    defer active = null;
    try std.testing.expectEqual(x, Id.fresh());
    try std.testing.expectEqual(y, Id.fresh());
    // Past what was recorded: new, and recorded.
    const z = Id.fresh();
    try std.testing.expect(z != x and z != y);
    try std.testing.expectEqual(@as(usize, 1), again.made.items.len);
}
