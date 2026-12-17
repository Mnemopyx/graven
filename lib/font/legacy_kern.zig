//! A legacy `kern` table made from a font's GPOS kerning.
//!
//! Text set by FreeType's own kerning (FT_Get_Kerning, as DVUI's text
//! does) reads only the old `kern` table; most current fonts keep their
//! kerning in GPOS alone, so that text comes out unkerned and its spacing
//! uneven. `withKern` measures the font's pair kerning by shaping (HarfBuzz,
//! GPOS) over the characters text mostly uses, and returns the font with a
//! `kern` table of those pairs added, for such a reader.

const std = @import("std");
const Face = @import("face.zig").Face;
const Allocator = std.mem.Allocator;

/// The characters whose pairs are measured: printable ASCII, Latin-1,
/// Latin Extended-A, and general punctuation (dashes, quotes, ellipsis).
const ranges = [_][2]u21{ .{ 0x20, 0x7e }, .{ 0xa0, 0x17f }, .{ 0x2010, 0x2027 }, .{ 0x2039, 0x203a } };

/// Pairs per subtable: a subtable's length is 16 bits (14 header bytes,
/// 6 a pair).
const per_subtable = (0xffff - 14) / 6;

const Pair = struct { left: u16, right: u16, value: i16 };

/// `bytes` (one sfnt face, not a collection) with a `kern` table of its
/// GPOS pair kerning added, from `gpa`; null when it already has a `kern`
/// table, kerns none of these pairs, or cannot be read: use it as it is.
pub fn withKern(gpa: Allocator, bytes: []const u8) ?[]u8 {
    if (bytes.len < 12) return null;
    const version = std.mem.readInt(u32, bytes[0..4], .big);
    if (version != 0x00010000 and version != 0x4f54544f and version != 0x74727565) return null;
    if (tableRecord(bytes, "kern") != null) return null;
    if (tableRecord(bytes, "GPOS") == null) return null;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const pairs = measure(a, bytes) catch return null;
    if (pairs.len == 0) return null;
    const table = kernTable(a, pairs) catch return null;
    return addTable(gpa, bytes, "kern", table) catch null;
}

fn tableRecord(bytes: []const u8, tag: *const [4]u8) ?usize {
    const n = std.mem.readInt(u16, bytes[4..6], .big);
    for (0..n) |i| {
        const at = 12 + 16 * i;
        if (at + 16 > bytes.len) return null;
        if (std.mem.eql(u8, bytes[at..][0..4], tag)) return at;
    }
    return null;
}

/// Every pair of the measured characters the font kerns, by glyph, in
/// font units, sorted as a `kern` table's search needs.
fn measure(a: Allocator, bytes: []const u8) ![]Pair {
    const face = try Face.init(std.heap.c_allocator, bytes, 0);
    defer face.deinit();
    var cps: std.ArrayListUnmanaged(u21) = .empty;
    for (ranges) |r| {
        var cp = r[0];
        // Not the soft hyphen: shaping hides it (no advance), and some
        // faces draw it with the space's glyph.
        while (cp <= r[1]) : (cp += 1) if (cp != 0xad and face.glyph(cp) != null) try cps.append(a, cp);
    }
    const space_gid: u32 = face.glyph(' ') orelse 0xffff_ffff;
    var seen: std.AutoHashMapUnmanaged(u32, i16) = .empty;
    var text: std.ArrayListUnmanaged(u8) = .empty;
    var buf: [4]u8 = undefined;
    // One run per character: it between every other ("a b a c a d … a"),
    // so each run gives its pairs both ways. Contextual alternates and
    // ligatures off: pairs as they meet in plain text.
    for (cps.items) |left| {
        text.clearRetainingCapacity();
        const ln = try std.unicode.utf8Encode(left, &buf);
        try text.appendSlice(a, buf[0..ln]);
        for (cps.items) |right| {
            const rn = try std.unicode.utf8Encode(right, &buf);
            try text.appendSlice(a, buf[0..rn]);
            const n2 = try std.unicode.utf8Encode(left, &buf);
            try text.appendSlice(a, buf[0..n2]);
        }
        const shaped = try face.shape(a, text.items, .{ .extra = "-calt -dlig -ccmp -locl" });
        defer a.free(shaped);
        if (shaped.len != 2 * cps.items.len + 1) continue;
        for (shaped[0 .. shaped.len - 1], shaped[1..]) |g, next| {
            const k = g.advance - face.advance(g.gid) + next.x_offset;
            if (k == 0 or g.gid > 0xffff or next.gid > 0xffff) continue;
            // Not against a space: a word space keeps its width (Manrope
            // kerns "L " so tight that "CELL STYLE" read as one word).
            if (g.gid == space_gid or next.gid == space_gid) continue;
            const key = (g.gid << 16) | next.gid;
            try seen.put(a, key, @intCast(std.math.clamp(k, -32768, 32767)));
        }
    }
    const out = try a.alloc(Pair, seen.count());
    var it = seen.iterator();
    var i: usize = 0;
    while (it.next()) |e| : (i += 1) out[i] = .{ .left = @intCast(e.key_ptr.* >> 16), .right = @truncate(e.key_ptr.*), .value = e.value_ptr.* };
    std.mem.sortUnstable(Pair, out, {}, struct {
        fn lt(_: void, x: Pair, y: Pair) bool {
            return (@as(u32, x.left) << 16 | x.right) < (@as(u32, y.left) << 16 | y.right);
        }
    }.lt);
    return out;
}

/// A version 0 `kern` table: horizontal format 0 subtables of `pairs`,
/// split where a subtable's 16-bit length would overflow.
fn kernTable(a: Allocator, pairs: []const Pair) ![]u8 {
    const n_sub = (pairs.len + per_subtable - 1) / per_subtable;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    try put16(a, &out, 0);
    try put16(a, &out, @intCast(n_sub));
    var start: usize = 0;
    while (start < pairs.len) : (start += per_subtable) {
        const part = pairs[start..@min(pairs.len, start + per_subtable)];
        const n: u16 = @intCast(part.len);
        var sr: u16 = 1;
        var sel: u16 = 0;
        while (sr * 2 <= n) : (sel += 1) sr *= 2;
        try put16(a, &out, 0); // subtable version
        try put16(a, &out, @intCast(14 + 6 * part.len));
        try put16(a, &out, 0x0001); // horizontal, format 0
        try put16(a, &out, n);
        try put16(a, &out, sr * 6);
        try put16(a, &out, sel);
        try put16(a, &out, n * 6 - sr * 6);
        for (part) |p| {
            try put16(a, &out, p.left);
            try put16(a, &out, p.right);
            try put16(a, &out, @bitCast(p.value));
        }
    }
    return out.items;
}

fn put16(a: Allocator, out: *std.ArrayListUnmanaged(u8), v: u16) !void {
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, v, .big);
    try out.appendSlice(a, &b);
}

/// `bytes` with table `tag` added: the directory rewritten, sorted by tag,
/// every table copied 4-byte aligned.
fn addTable(gpa: Allocator, bytes: []const u8, tag: *const [4]u8, table: []const u8) ![]u8 {
    const n = std.mem.readInt(u16, bytes[4..6], .big);
    const Rec = struct { tag: [4]u8, sum: u32, data: []const u8 };
    var recs = try gpa.alloc(Rec, n + 1);
    defer gpa.free(recs);
    var size: usize = 12 + 16 * (@as(usize, n) + 1);
    for (0..n) |i| {
        const r = bytes[12 + 16 * i ..][0..16];
        const off = std.mem.readInt(u32, r[8..12], .big);
        const len = std.mem.readInt(u32, r[12..16], .big);
        if (off + len > bytes.len) return error.InvalidFont;
        recs[i] = .{ .tag = r[0..4].*, .sum = std.mem.readInt(u32, r[4..8], .big), .data = bytes[off..][0..len] };
        size += std.mem.alignForward(usize, len, 4);
    }
    recs[n] = .{ .tag = tag.*, .sum = checksum(table), .data = table };
    size += std.mem.alignForward(usize, table.len, 4);
    std.mem.sortUnstable(Rec, recs, {}, struct {
        fn lt(_: void, x: Rec, y: Rec) bool {
            return std.mem.order(u8, &x.tag, &y.tag) == .lt;
        }
    }.lt);
    const out = try gpa.alloc(u8, size);
    @memset(out, 0);
    @memcpy(out[0..4], bytes[0..4]);
    const nt: u16 = n + 1;
    var sr: u16 = 1;
    var sel: u16 = 0;
    while (sr * 2 <= nt) : (sel += 1) sr *= 2;
    std.mem.writeInt(u16, out[4..6], nt, .big);
    std.mem.writeInt(u16, out[6..8], sr * 16, .big);
    std.mem.writeInt(u16, out[8..10], sel, .big);
    std.mem.writeInt(u16, out[10..12], nt * 16 - sr * 16, .big);
    var at: usize = 12 + 16 * @as(usize, nt);
    for (recs, 0..) |r, i| {
        const d = out[12 + 16 * i ..][0..16];
        @memcpy(d[0..4], &r.tag);
        std.mem.writeInt(u32, d[4..8], r.sum, .big);
        std.mem.writeInt(u32, d[8..12], @intCast(at), .big);
        std.mem.writeInt(u32, d[12..16], @intCast(r.data.len), .big);
        @memcpy(out[at..][0..r.data.len], r.data);
        at += std.mem.alignForward(usize, r.data.len, 4);
    }
    return out;
}

fn checksum(data: []const u8) u32 {
    var sum: u32 = 0;
    var i: usize = 0;
    while (i < data.len) : (i += 4) {
        var w: [4]u8 = .{ 0, 0, 0, 0 };
        const m = @min(4, data.len - i);
        @memcpy(w[0..m], data[i..][0..m]);
        sum +%= std.mem.readInt(u32, &w, .big);
    }
    return sum;
}

test "a kern table from GPOS: a font with none gains one, its pairs sorted" {
    const testdata = @import("graven_testdata");
    const gpa = std.testing.allocator;
    const out = withKern(gpa, testdata.truetype) orelse return;
    defer gpa.free(out);
    const at = tableRecord(out, "kern").?;
    const off = std.mem.readInt(u32, out[at + 8 ..][0..4], .big);
    try std.testing.expectEqual(@as(u16, 0), std.mem.readInt(u16, out[off..][0..2], .big));
    // Still a font HarfBuzz reads, its other tables kept.
    const f = try Face.init(gpa, out, 0);
    defer f.deinit();
    try std.testing.expect(f.glyph('A') != null);
}
