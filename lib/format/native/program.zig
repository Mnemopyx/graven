//! An archive entry as an action program (the owner, 2026-12-10 and
//! 2026-12-16, blueprint "Saving": the save file is the minimal list of
//! actions that makes the document as it is, with no history; the
//! recovery log holds the actions since).
//!
//! An entry is a list of actions, each named by its action's name (a hash
//! of it, so a name, not a number, is what stays fixed), with a version of
//! its own and its arguments:
//!
//!     magic "GNP\x01"
//!     u32 count
//!     count × { u32 name hash, u16 version, u32 length, length bytes }
//!
//! Opening runs them in order. Stage 1 (2026-12-16) writes each entry as
//! one literal make action per object, `make.<kind>`, carrying the
//! object's fields as the model's reflection writes them: the naive
//! "one build call per element" the owner set as the starting point. As
//! each kind moves onto models that can give their own fewest actions
//! (`lib/core`'s `program`), its entry becomes those actions instead, and
//! a reader that meets an older version of an action migrates it.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const magic = "GNP\x01";

pub const Error = error{ BadProgram, UnknownAction, TooNew, TooOld };

/// The hash an action is named by in a program.
pub fn nameHash(comptime name: []const u8) u32 {
    @setEvalBranchQuota(10_000);
    return comptime std.hash.Fnv1a_32.hash(name);
}

/// One action of a program: its name's hash, its version, its arguments.
pub const Action = struct {
    name: u32,
    version: u16,
    args: []const u8,
};

/// A program of `actions`, allocated from `a`.
pub fn write(a: Allocator, actions: []const Action) Allocator.Error![]u8 {
    var n: usize = magic.len + 4;
    for (actions) |act| n += 10 + act.args.len;
    const out = try a.alloc(u8, n);
    @memcpy(out[0..magic.len], magic);
    var i: usize = magic.len;
    std.mem.writeInt(u32, out[i..][0..4], @intCast(actions.len), .little);
    i += 4;
    for (actions) |act| {
        std.mem.writeInt(u32, out[i..][0..4], act.name, .little);
        std.mem.writeInt(u16, out[i + 4 ..][0..2], act.version, .little);
        std.mem.writeInt(u32, out[i + 6 ..][0..4], @intCast(act.args.len), .little);
        i += 10;
        @memcpy(out[i..][0..act.args.len], act.args);
        i += act.args.len;
    }
    return out;
}

/// The actions of program `bytes`, in order (no copying: each `args`
/// points into `bytes`).
pub const Iterator = struct {
    bytes: []const u8,
    left: u32,
    i: usize,

    pub fn next(it: *Iterator) Error!?Action {
        if (it.left == 0) {
            if (it.i != it.bytes.len) return error.BadProgram;
            return null;
        }
        if (it.bytes.len - it.i < 10) return error.BadProgram;
        const name = std.mem.readInt(u32, it.bytes[it.i..][0..4], .little);
        const version = std.mem.readInt(u16, it.bytes[it.i + 4 ..][0..2], .little);
        const len = std.mem.readInt(u32, it.bytes[it.i + 6 ..][0..4], .little);
        it.i += 10;
        if (it.bytes.len - it.i < len) return error.BadProgram;
        const args = it.bytes[it.i..][0..len];
        it.i += len;
        it.left -= 1;
        return .{ .name = name, .version = version, .args = args };
    }
};

/// Whether `bytes` are a program.
pub fn isProgram(bytes: []const u8) bool {
    return bytes.len >= magic.len + 4 and std.mem.eql(u8, bytes[0..magic.len], magic);
}

pub fn iterate(bytes: []const u8) Error!Iterator {
    if (!isProgram(bytes)) return error.BadProgram;
    return .{ .bytes = bytes, .left = std.mem.readInt(u32, bytes[magic.len..][0..4], .little), .i = magic.len + 4 };
}

/// Checks an action's version against the one this reader writes:
/// newer is refused; older would be migrated (none yet: refused).
pub fn checkVersion(got: u16, current: u16) Error!void {
    if (got > current) return error.TooNew;
    if (got < current) return error.TooOld;
}

test "program: actions written and read back in order" {
    const a = std.testing.allocator;
    const acts = [_]Action{
        .{ .name = nameHash("make.document"), .version = 1, .args = "doc" },
        .{ .name = nameHash("make.sketches"), .version = 1, .args = "" },
        .{ .name = nameHash("make.flows"), .version = 3, .args = "flow bytes" },
    };
    const bytes = try write(a, &acts);
    defer a.free(bytes);
    var it = try iterate(bytes);
    for (acts) |want| {
        const got = (try it.next()).?;
        try std.testing.expectEqual(want.name, got.name);
        try std.testing.expectEqual(want.version, got.version);
        try std.testing.expectEqualStrings(want.args, got.args);
    }
    try std.testing.expect(try it.next() == null);
    try std.testing.expectError(error.BadProgram, iterate("GNP\x01\x02"));
    // Truncated.
    var bad = try iterate(bytes[0 .. bytes.len - 1]);
    _ = try bad.next();
    _ = try bad.next();
    try std.testing.expectError(error.BadProgram, bad.next());
}
