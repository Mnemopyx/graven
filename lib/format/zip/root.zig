//! ZIP archives (APPNOTE 6.3), the parts Graven needs: one disk, no zip64,
//! no encryption; entries stored or deflated (`graven_format_zip`). The
//! container under Graven's native archive (`native/archive.zig`, Mnemopyx
//! 2026-12-13), and under 3MF, a board house's Gerbers, Excel workbooks and
//! extension packages: nothing else in Graven reads or writes a zip.
//! Only std.

const std = @import("std");
const Allocator = std.mem.Allocator;

const cd_sig = "PK\x01\x02";
const local_sig = "PK\x03\x04";
const end_sig = "PK\x05\x06";

/// Whether `bytes` start as a zip does (a local file header).
pub fn isZip(bytes: []const u8) bool {
    return bytes.len >= 4 and std.mem.eql(u8, bytes[0..4], local_sig);
}

fn le16(b: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, b[at..][0..2], .little);
}

fn le32(b: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, b[at..][0..4], .little);
}

/// An entry of a zip: how its data is held, and the data as held.
pub const Entry = struct {
    name: []const u8,
    /// 0 stored, 8 deflated.
    method: u16,
    data: []const u8,
    size: usize,
    crc: u32,
};

/// The entries of a zip, from its central directory.
pub const Entries = struct {
    zip: []const u8,
    at: usize,
    left: usize,

    pub fn init(zip: []const u8) ?Entries {
        if (zip.len < 22) return null;
        // The end record: at the end, after a comment of up to 64 KiB.
        var e: usize = zip.len - 22;
        while (true) {
            if (std.mem.eql(u8, zip[e .. e + 4], end_sig)) break;
            if (e == 0 or zip.len - e > 22 + 0xffff) return null;
            e -= 1;
        }
        const count = le16(zip, e + 10);
        const cd = le32(zip, e + 16);
        if (cd > zip.len) return null;
        return .{ .zip = zip, .at = cd, .left = count };
    }

    /// The next entry; null at the end, or where the zip is damaged
    /// (`complete` tells which).
    pub fn next(it: *Entries) ?Entry {
        if (it.left == 0) return null;
        const z = it.zip;
        const h = it.at;
        if (h + 46 > z.len or !std.mem.eql(u8, z[h .. h + 4], cd_sig)) return null;
        const method = le16(z, h + 10);
        const crc = le32(z, h + 16);
        const csize = le32(z, h + 20);
        const size = le32(z, h + 24);
        const nlen = le16(z, h + 28);
        const xlen = le16(z, h + 30);
        const clen = le16(z, h + 32);
        const local = le32(z, h + 42);
        if (h + 46 + nlen > z.len) return null;
        const name = z[h + 46 .. h + 46 + nlen];
        // Its data follows its local header (whose own name and extra
        // lengths may differ from the central directory's).
        if (local + 30 > z.len or !std.mem.eql(u8, z[local .. local + 4], local_sig)) return null;
        const start = local + 30 + le16(z, local + 26) + le16(z, local + 28);
        if (start + csize > z.len) return null;
        it.at = h + 46 + nlen + xlen + clen;
        it.left -= 1;
        return .{ .name = name, .method = method, .data = z[start .. start + csize], .size = size, .crc = crc };
    }

    pub fn complete(it: *const Entries) bool {
        return it.left == 0;
    }
};

/// The entry named `name` in `zip`, if it has one.
pub fn entry(zip: []const u8, name: []const u8) ?Entry {
    var it = Entries.init(zip) orelse return null;
    while (it.next()) |e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

pub const ReadError = error{ OutOfMemory, Unsupported, Corrupt };

/// Entry `e`'s contents, always a new allocation from `a`, inflated when
/// deflated, and checked against its CRC.
pub fn read(a: Allocator, e: Entry) ReadError![]u8 {
    switch (e.method) {
        0 => {
            if (std.hash.Crc32.hash(e.data) != e.crc) return error.Corrupt;
            return a.dupe(u8, e.data);
        },
        8 => {
            const out = try a.alloc(u8, e.size);
            errdefer a.free(out);
            var in: std.Io.Reader = .fixed(e.data);
            var window: [std.compress.flate.max_window_len]u8 = undefined;
            var d: std.compress.flate.Decompress = .init(&in, .raw, &window);
            d.reader.readSliceAll(out) catch return error.Corrupt;
            if (std.hash.Crc32.hash(out) != e.crc) return error.Corrupt;
            return out;
        },
        else => return error.Unsupported,
    }
}

/// Entry `e`'s contents without copying them where they are held stored:
/// then a slice of the zip itself; else inflated, as `read`.
pub fn view(a: Allocator, e: Entry) ReadError![]const u8 {
    if (e.method != 0) return read(a, e);
    if (std.hash.Crc32.hash(e.data) != e.crc) return error.Corrupt;
    return e.data;
}

/// A file to put in a zip.
pub const File = struct {
    name: []const u8,
    data: []const u8,
    /// Deflate it (kept stored when that is no smaller).
    deflate: bool = true,
};

/// A zip of `files`, in that order. Entries carry no time (1980-01-01), so
/// the same files make the same bytes.
pub fn write(a: Allocator, files: []const File) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    const heads = try a.alloc(Head, files.len);
    defer a.free(heads);
    var packed_bufs: std.ArrayList([]u8) = .empty;
    defer {
        for (packed_bufs.items) |p| a.free(p);
        packed_bufs.deinit(a);
    }
    for (files, heads) |f, *h| {
        var method: u16 = 0;
        var held: []const u8 = f.data;
        if (f.deflate and f.data.len > 64) {
            const d = try deflate(a, f.data);
            if (d.len < f.data.len) {
                try packed_bufs.append(a, d);
                method = 8;
                held = d;
            } else a.free(d);
        }
        h.* = .{ .name = f.name, .method = method, .crc = std.hash.Crc32.hash(f.data), .csize = @intCast(held.len), .size = @intCast(f.data.len), .offset = @intCast(out.items.len) };
        try header(a, &out, false, h.*);
        try out.appendSlice(a, f.name);
        try out.appendSlice(a, held);
    }
    const cd: u32 = @intCast(out.items.len);
    for (heads) |h| {
        try header(a, &out, true, h);
        try out.appendSlice(a, h.name);
    }
    const cd_len: u32 = @intCast(out.items.len - cd);
    try out.appendSlice(a, end_sig);
    try put(a, &out, u16, 0);
    try put(a, &out, u16, 0);
    try put(a, &out, u16, @intCast(files.len));
    try put(a, &out, u16, @intCast(files.len));
    try put(a, &out, u32, cd_len);
    try put(a, &out, u32, cd);
    try put(a, &out, u16, 0);
    return out.toOwnedSlice(a);
}

const Head = struct { name: []const u8, method: u16, crc: u32, csize: u32, size: u32, offset: u32 };

fn deflate(a: Allocator, data: []const u8) Allocator.Error![]u8 {
    var raw: std.Io.Writer.Allocating = try .initCapacity(a, data.len / 2 + 64);
    errdefer raw.deinit();
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var c = std.compress.flate.Compress.init(&raw.writer, &window, .raw, .default) catch return error.OutOfMemory;
    c.writer.writeAll(data) catch return error.OutOfMemory;
    c.finish() catch return error.OutOfMemory;
    return raw.toOwnedSlice();
}

fn header(a: Allocator, out: *std.ArrayList(u8), central: bool, h: Head) Allocator.Error!void {
    try out.appendSlice(a, if (central) cd_sig else local_sig);
    if (central) try put(a, out, u16, 20); // made by
    try put(a, out, u16, 20); // needed
    try put(a, out, u16, 0x0800); // flags: names in UTF-8
    try put(a, out, u16, h.method);
    try put(a, out, u16, 0); // time
    try put(a, out, u16, 0x21); // date: 1980-01-01
    try put(a, out, u32, h.crc);
    try put(a, out, u32, h.csize);
    try put(a, out, u32, h.size);
    try put(a, out, u16, @intCast(h.name.len));
    try put(a, out, u16, 0); // extra
    if (central) {
        try put(a, out, u16, 0); // comment
        try put(a, out, u16, 0); // disk
        try put(a, out, u16, 0); // internal attributes
        try put(a, out, u32, 0); // external attributes
        try put(a, out, u32, h.offset);
    }
}

fn put(a: Allocator, out: *std.ArrayList(u8), comptime T: type, v: T) Allocator.Error!void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, v, .little);
    try out.appendSlice(a, &b);
}

test "zip: written, read back, stored and deflated" {
    const a = std.testing.allocator;
    var long_buf: [700]u8 = undefined;
    for (&long_buf, 0..) |*c, i| c.* = "graven "[i % 7];
    const long: []const u8 = &long_buf;
    const z = try write(a, &.{ .{ .name = "a.txt", .data = "short" }, .{ .name = "dir/b.bin", .data = long } });
    defer a.free(z);
    try std.testing.expect(isZip(z));
    var it = Entries.init(z).?;
    const e1 = it.next().?;
    try std.testing.expectEqualStrings("a.txt", e1.name);
    try std.testing.expectEqual(@as(u16, 0), e1.method);
    const e2 = it.next().?;
    try std.testing.expectEqual(@as(u16, 8), e2.method);
    const back = try read(a, e2);
    defer a.free(back);
    try std.testing.expectEqualStrings(long, back);
    try std.testing.expect(it.next() == null and it.complete());
    const again = try write(a, &.{ .{ .name = "a.txt", .data = "short" }, .{ .name = "dir/b.bin", .data = long } });
    defer a.free(again);
    try std.testing.expectEqualSlices(u8, z, again);
}
