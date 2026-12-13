//! Actions as bytes (Mnemopyx, 2026-12-13: every operation on the logical
//! models is an action, recorded for undo and replay, and the save file is
//! a minimal program of them). An action is plain data: integers, floats
//! (their bits), fixed arrays, enums
//! (an `Id` among them), booleans, structs, tagged unions, optionals and
//! slices of these. `encode` writes one by reflection over its type and
//! `decode` reads it back, so an action's argument struct is its record:
//! nothing is written by hand per action.
//!
//! The bytes: integers and enums little-endian at their size (an enum at
//! its tag type's), booleans one byte, a union its tag (u16) then its
//! payload, an optional one byte (0 none, 1 some) then its value, a slice
//! its length (u32) then its items, a struct its fields in order.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub fn encode(comptime T: type, v: T, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
    switch (@typeInfo(T)) {
        .int => {
            var b: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &b, v, .little);
            try out.appendSlice(gpa, &b);
        },
        .float => |f| try encode(@Int(.unsigned, f.bits), @bitCast(v), gpa, out),
        .array => |a| for (v) |x| try encode(a.child, x, gpa, out),
        .bool => try out.append(gpa, @intFromBool(v)),
        .@"enum" => |e| try encode(e.tag_type, @intFromEnum(v), gpa, out),
        .@"struct" => |s| inline for (s.field_names, s.field_types) |name, F| try encode(F, @field(v, name), gpa, out),
        .@"union" => |u| {
            const Tag = u.tag_type.?;
            try encode(u16, @intFromEnum(@as(Tag, v)), gpa, out);
            switch (v) {
                inline else => |payload| try encode(@TypeOf(payload), payload, gpa, out),
            }
        },
        .optional => |o| if (v) |x| {
            try out.append(gpa, 1);
            try encode(o.child, x, gpa, out);
        } else try out.append(gpa, 0),
        .pointer => |p| {
            comptime std.debug.assert(p.size == .slice);
            try encode(u32, @intCast(v.len), gpa, out);
            for (v) |x| try encode(p.child, x, gpa, out);
        },
        .void => {},
        else => @compileError("not an action type: " ++ @typeName(T)),
    }
}

pub const Error = Allocator.Error || error{BadRecord};

/// Reads a `T` from the front of `r`, slices made in `a` (an arena kept
/// as long as the value is).
pub fn decode(comptime T: type, a: Allocator, r: *Reader) Error!T {
    switch (@typeInfo(T)) {
        .int => return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .little),
        .float => |f| return @bitCast(try decode(@Int(.unsigned, f.bits), a, r)),
        .array => |ar| {
            var v: T = undefined;
            for (&v) |*x| x.* = try decode(ar.child, a, r);
            return v;
        },
        .bool => return switch ((try r.take(1))[0]) {
            0 => false,
            1 => true,
            else => error.BadRecord,
        },
        .@"enum" => |e| {
            const raw = try decode(e.tag_type, a, r);
            if (e.mode == .exhaustive) return std.enums.fromInt(T, raw) orelse error.BadRecord;
            return @enumFromInt(raw);
        },
        .@"struct" => |s| {
            var v: T = undefined;
            inline for (s.field_names, s.field_types) |name, F| @field(v, name) = try decode(F, a, r);
            return v;
        },
        .@"union" => |u| {
            const Tag = u.tag_type.?;
            const tag = std.enums.fromInt(Tag, try decode(u16, a, r)) orelse return error.BadRecord;
            switch (tag) {
                inline else => |t| {
                    const P = @FieldType(T, @tagName(t));
                    return @unionInit(T, @tagName(t), try decode(P, a, r));
                },
            }
        },
        .optional => |o| return switch ((try r.take(1))[0]) {
            0 => null,
            1 => try decode(o.child, a, r),
            else => error.BadRecord,
        },
        .pointer => |p| {
            comptime std.debug.assert(p.size == .slice);
            const n = try decode(u32, a, r);
            if (n > r.s.len - r.i) return error.BadRecord;
            const xs = try a.alloc(p.child, n);
            for (xs) |*x| x.* = try decode(p.child, a, r);
            return xs;
        },
        .void => return {},
        else => @compileError("not an action type: " ++ @typeName(T)),
    }
}

pub const Reader = struct {
    s: []const u8,
    i: usize = 0,

    pub fn take(r: *Reader, n: usize) error{BadRecord}![]const u8 {
        if (r.s.len - r.i < n) return error.BadRecord;
        defer r.i += n;
        return r.s[r.i..][0..n];
    }

    pub fn done(r: *const Reader) bool {
        return r.i == r.s.len;
    }
};

test "codec: an action written and read back" {
    const Id = @import("id.zig").Id;
    const A = union(enum) {
        insert: struct { at: u32, ids: []const Id },
        remove: struct { at: u32, n: u32 },
        note: ?bool,
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const ids = [_]Id{ Id.generate(std.testing.io), Id.generate(std.testing.io) };
    const xs = [_]A{ .{ .insert = .{ .at = 3, .ids = &ids } }, .{ .remove = .{ .at = 1, .n = 2 } }, .{ .note = true }, .{ .note = null } };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    for (xs) |x| try encode(A, x, std.testing.allocator, &out);
    var r: Reader = .{ .s = out.items };
    for (xs) |x| {
        const y = try decode(A, arena.allocator(), &r);
        try std.testing.expectEqual(std.meta.activeTag(x), std.meta.activeTag(y));
        switch (x) {
            .insert => |i| {
                try std.testing.expectEqual(i.at, y.insert.at);
                try std.testing.expectEqualSlices(Id, i.ids, y.insert.ids);
            },
            .remove => |m| try std.testing.expectEqual(m, y.remove),
            .note => |n| try std.testing.expectEqual(n, y.note),
        }
    }
    try std.testing.expect(r.done());
}
