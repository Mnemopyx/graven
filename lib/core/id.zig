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
};

test "ids: random, distinct, as hex and back" {
    const a = Id.generate(std.testing.io);
    const b = Id.generate(std.testing.io);
    try std.testing.expect(a != b and a != .none);
    try std.testing.expectEqual(a, Id.parse(&a.hex()).?);
    try std.testing.expectEqual(@as(?Id, null), Id.parse("xyz"));
}
