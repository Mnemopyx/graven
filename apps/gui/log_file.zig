//! The recovery log's file (`recovery_log.zig` says what it is for):
//!
//! `<work>/instances/<this run>/<name>.log`:
//!
//!     "GNFLOG1\n"
//!     u32 path length, path (empty: an untitled part)
//!     [32]u8 the SHA-256 of the file it applies to (zeros: none)
//!     u64 all ones (once: where its bytes went in that file; now always a whole file)
//!     u64 bytes' length, the bytes (a segment of unsaved steps, or a file)
//!     [32]u8 the SHA-256 of everything before it

const std = @import("std");
const layout = @import("graven_layout");

const Sha256 = std.crypto.hash.sha2.Sha256;
const magic = "GNFLOG1\n";
pub const whole: u64 = std.math.maxInt(u64);

pub const Log = struct { path: []const u8, base: [32]u8, at: u64, bytes: []const u8 };

pub fn parse(bytes: []const u8) ?Log {
    if (bytes.len < magic.len + 4 + 32 + 16 + 32 or !std.mem.eql(u8, bytes[0..magic.len], magic)) return null;
    const body = bytes[0 .. bytes.len - 32];
    var sum: [32]u8 = undefined;
    Sha256.hash(body, &sum, .{});
    if (!std.mem.eql(u8, &sum, bytes[bytes.len - 32 ..])) return null;
    var at: usize = magic.len;
    const pl = std.mem.readInt(u32, body[at..][0..4], .little);
    at += 4;
    if (at + pl + 32 + 16 > body.len) return null;
    const path = body[at .. at + pl];
    at += pl;
    const base = body[at..][0..32].*;
    at += 32;
    const where = std.mem.readInt(u64, body[at..][0..8], .little);
    at += 8;
    const n = std.mem.readInt(u64, body[at..][0..8], .little);
    at += 8;
    if (at + n != body.len) return null;
    return .{ .path = path, .base = base, .at = where, .bytes = body[at..] };
}

pub fn encode(a: std.mem.Allocator, path: []const u8, base: ?[32]u8, bytes: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    try out.appendSlice(a, magic);
    var b4: [4]u8 = undefined;
    std.mem.writeInt(u32, &b4, @intCast(path.len), .little);
    try out.appendSlice(a, &b4);
    try out.appendSlice(a, path);
    try out.appendSlice(a, &(base orelse @as([32]u8, @splat(0))));
    var b8: [8]u8 = undefined;
    std.mem.writeInt(u64, &b8, whole, .little);
    try out.appendSlice(a, &b8);
    std.mem.writeInt(u64, &b8, bytes.len, .little);
    try out.appendSlice(a, &b8);
    try out.appendSlice(a, bytes);
    var sum: [32]u8 = undefined;
    Sha256.hash(out.items, &sum, .{});
    try out.appendSlice(a, &sum);
    return out.toOwnedSlice(a);
}

/// The SHA-256 of `bytes`: what a log is recorded against.
pub fn hashOf(bytes: []const u8) [32]u8 {
    var sum: [32]u8 = undefined;
    Sha256.hash(bytes, &sum, .{});
    return sum;
}

/// What a log for file `bytes` is recorded against: an archive's entry
/// hashes (`archive.entriesKey`), else the whole file's SHA-256.
pub fn baseOf(bytes: []const u8) [32]u8 {
    return layout.history.entriesKey(std.heap.page_allocator, bytes) orelse hashOf(bytes);
}

/// Written as `name` in folder `dir_path`: beside itself, then renamed over.
pub fn write(io: std.Io, dir_path: []const u8, name: []const u8, bytes: []const u8) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{});
    defer dir.close(io);
    var tb: [80]u8 = undefined;
    const tmp = try std.fmt.bufPrint(&tb, "{s}.writing", .{name});
    {
        var f = try dir.createFile(io, tmp, .{});
        defer f.close(io);
        try f.writePositionalAll(io, bytes, 0);
        f.sync(io) catch {};
    }
    try dir.rename(tmp, dir, name, io);
}

test "a log reads back as written, and a changed byte fails it" {
    const a = std.testing.allocator;
    const base = hashOf("the file");
    const bytes = try encode(a, "/p/part.gnf", base, "steps");
    defer a.free(bytes);
    const l = parse(bytes).?;
    try std.testing.expectEqualStrings("/p/part.gnf", l.path);
    try std.testing.expectEqual(base, l.base);
    try std.testing.expectEqual(whole, l.at);
    try std.testing.expectEqualStrings("steps", l.bytes);
    bytes[magic.len + 6] ^= 1;
    try std.testing.expect(parse(bytes) == null);
}
