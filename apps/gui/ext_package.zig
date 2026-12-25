//! How an extension is packaged (the owner, 2026-12-07): an extension is
//! a .zip file. Its source lives in a directory (`extensions/<id>/`:
//! `main.zig` or `main.ts`, `extension.toml`, its resource files); the build packs it
//! into `<id>.zip` holding
//!
//!   extension.toml   its metadata (`[extension]`: id, name, version,
//!                    kind, description, and `module`: the file name of
//!                    its module in the zip), the host interfaces and
//!                    their versions it was written for (`[api]`), and
//!                    its resources by name (`[resources]`: name = file)
//!   <module>.wasm    the module, under the name `module` gives
//!   <files>          every other file of its directory (its .zig and .ts
//!                    sources apart), by its path there; `[resources]` gives some
//!                    of them a role by name
//!
//! The build stores the entries uncompressed, so what Graven reads itself
//! (the toml, the icon, the schema, the module) is a slice of the zip's
//! bytes; zips made by other tools, deflated, are read too (`read`).
//! Resource names with a role: `icon` (Style B SVG, ext_icon_rules.zig)
//! and `schema` (its operations, MCP-tool shaped: {"operations": [{name,
//! title, description, inputSchema}]}).
//!
//! Used by build.zig, the GUI (wasm_widgets.zig), the CLI and the
//! packing tool; only std.

const std = @import("std");

pub const toml_name = "extension.toml";

// Zip (APPNOTE 6.3), the parts an extension needs: one disk, no zip64, no
// encryption; entries stored or deflated.

const cd_sig = "PK\x01\x02";
const local_sig = "PK\x03\x04";
const end_sig = "PK\x05\x06";

fn le16(b: []const u8, at: usize) u16 {
    return @as(u16, b[at]) | @as(u16, b[at + 1]) << 8;
}

fn le32(b: []const u8, at: usize) u32 {
    return @as(u32, le16(b, at)) | @as(u32, le16(b, at + 2)) << 16;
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

/// The entry named `name` in zip `zip`, if it has one (works at compile
/// time too).
pub fn entry(zip: []const u8, name: []const u8) ?Entry {
    @setEvalBranchQuota(10_000_000);
    var it = Entries.init(zip) orelse return null;
    while (it.next()) |e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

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

    pub fn next(it: *Entries) ?Entry {
        if (it.left == 0) return null;
        const z = it.zip;
        const h = it.at;
        if (h + 46 > z.len or !std.mem.eql(u8, z[h .. h + 4], cd_sig)) return null;
        const method = le16(z, h + 10);
        const crc = le32(z, h + 16);
        const csize = le32(z, h + 20);
        const usize_ = le32(z, h + 24);
        const nlen = le16(z, h + 28);
        const xlen = le16(z, h + 30);
        const clen = le16(z, h + 32);
        const local = le32(z, h + 42);
        if (h + 46 + nlen > z.len) return null;
        const name = z[h + 46 .. h + 46 + nlen];
        it.at = h + 46 + nlen + xlen + clen;
        it.left -= 1;
        // Its data follows its local header (whose own name and extra
        // lengths may differ from the central directory's).
        if (local + 30 > z.len or !std.mem.eql(u8, z[local .. local + 4], local_sig)) return null;
        const start = local + 30 + le16(z, local + 26) + le16(z, local + 28);
        if (start + csize > z.len) return null;
        return .{ .name = name, .method = method, .data = z[start .. start + csize], .size = usize_, .crc = crc };
    }
};

pub const ReadError = error{ OutOfMemory, Unsupported, Corrupt };

/// Entry `e`'s contents: its data itself when stored, else inflated into
/// memory from `a` (checked against its CRC).
pub fn read(a: std.mem.Allocator, e: Entry) ReadError![]const u8 {
    switch (e.method) {
        0 => return e.data,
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

/// A zip of `files` (name, contents), every entry stored.
pub fn writeStored(a: std.mem.Allocator, files: []const [2][]const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    var offsets = try a.alloc(u32, files.len);
    defer a.free(offsets);
    for (files, 0..) |f, k| {
        offsets[k] = @intCast(out.items.len);
        try header(a, &out, local_sig, f, 0);
        try out.appendSlice(a, f[0]);
        try out.appendSlice(a, f[1]);
    }
    const cd: u32 = @intCast(out.items.len);
    for (files, 0..) |f, k| {
        try header(a, &out, cd_sig, f, offsets[k]);
        try out.appendSlice(a, f[0]);
    }
    const cd_len: u32 = @intCast(out.items.len - cd);
    try out.appendSlice(a, end_sig);
    try put16(a, &out, 0);
    try put16(a, &out, 0);
    try put16(a, &out, @intCast(files.len));
    try put16(a, &out, @intCast(files.len));
    try put32(a, &out, cd_len);
    try put32(a, &out, cd);
    try put16(a, &out, 0);
    return out.toOwnedSlice(a);
}

fn header(a: std.mem.Allocator, out: *std.ArrayList(u8), sig: []const u8, f: [2][]const u8, offset: u32) !void {
    const central = std.mem.eql(u8, sig, cd_sig);
    try out.appendSlice(a, sig);
    if (central) try put16(a, out, 20); // made by
    try put16(a, out, 20); // needed
    try put16(a, out, 0x0800); // flags: names in UTF-8
    try put16(a, out, 0); // stored
    try put16(a, out, 0); // time
    try put16(a, out, 0x21); // date: 1980-01-01
    try put32(a, out, std.hash.Crc32.hash(f[1]));
    try put32(a, out, @intCast(f[1].len));
    try put32(a, out, @intCast(f[1].len));
    try put16(a, out, @intCast(f[0].len));
    try put16(a, out, 0); // extra
    if (central) {
        try put16(a, out, 0); // comment
        try put16(a, out, 0); // disk
        try put16(a, out, 0); // internal attributes
        try put32(a, out, 0); // external attributes
        try put32(a, out, offset);
    }
}

fn put16(a: std.mem.Allocator, out: *std.ArrayList(u8), v: u16) !void {
    try out.appendSlice(a, &.{ @truncate(v), @truncate(v >> 8) });
}

fn put32(a: std.mem.Allocator, out: *std.ArrayList(u8), v: u32) !void {
    try put16(a, out, @truncate(v));
    try put16(a, out, @truncate(v >> 16));
}

// extension.toml -------------------------------------------------------------

/// A string value in `[section]` of TOML text `text`, found plainly (one
/// `key = "value"` a line, no escapes): enough for the metadata a
/// built-in's id, name and kind are taken from when Graven is built. The
/// GUI reads the whole file with its TOML reader.
pub fn tomlString(text: []const u8, section: []const u8, key: []const u8) ?[]const u8 {
    @setEvalBranchQuota(1_000_000);
    var in_section = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (line[0] == '[') {
            in_section = line.len == section.len + 2 and std.mem.eql(u8, line[1 .. line.len - 1], section);
            continue;
        }
        if (!in_section) continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, line[0..eq], " \t"), key)) continue;
        const v = std.mem.trim(u8, line[eq + 1 ..], " \t");
        if (v.len < 2 or v[0] != '"') return null;
        const end = std.mem.indexOfScalarPos(u8, v, 1, '"') orelse return null;
        return v[1..end];
    }
    return null;
}

/// The host interfaces (import modules) and their versions, "major.minor".
/// An extension asking for one runs when the major versions match and
/// Graven's minor version is at least the one it asks for.
pub const api_versions = [_]struct { module: []const u8, version: []const u8 }{
    .{ .module = "graven", .version = "1.0" },
    .{ .module = "graven_app", .version = "1.0" },
    .{ .module = "graven_geom", .version = "1.0" },
    .{ .module = "zparades", .version = "1.0" },
};

/// Why an extension asking for `module` at `wanted` cannot run here; null:
/// it can.
pub fn apiProblem(buf: []u8, module: []const u8, wanted: []const u8) ?[]const u8 {
    const have = for (api_versions) |v| {
        if (std.mem.eql(u8, v.module, module)) break v.version;
    } else return std.fmt.bufPrint(buf, "it asks for {s}, which Graven does not have", .{module}) catch "unknown interface";
    const w = majorMinor(wanted) orelse return std.fmt.bufPrint(buf, "its version of {s} is not major.minor: {s}", .{ module, wanted }) catch "bad version";
    const h = majorMinor(have).?;
    if (w[0] != h[0] or w[1] > h[1])
        return std.fmt.bufPrint(buf, "it was written for {s} {s}; Graven has {s}", .{ module, wanted, have }) catch "version mismatch";
    return null;
}

fn majorMinor(v: []const u8) ?[2]u32 {
    const dot = std.mem.indexOfScalar(u8, v, '.') orelse return null;
    return .{
        std.fmt.parseInt(u32, v[0..dot], 10) catch return null,
        std.fmt.parseInt(u32, v[dot + 1 ..], 10) catch return null,
    };
}

test "ext_package: a stored zip, read back; toml fields; api versions" {
    const a = std.testing.allocator;
    const toml =
        \\# a comment
        \\[extension]
        \\id = "probe"
        \\name = "A probe"
        \\[api]
        \\graven_app = "1.0"
    ;
    const zip = try writeStored(a, &.{ .{ toml_name, toml }, .{ "probe.wasm", "\x00asm\x01\x00\x00\x00" } });
    defer a.free(zip);
    const t = entry(zip, toml_name).?;
    try std.testing.expectEqualStrings(toml, try read(a, t));
    try std.testing.expectEqual(@as(usize, 8), entry(zip, "probe.wasm").?.size);
    try std.testing.expect(entry(zip, "nothing") == null);
    try std.testing.expectEqualStrings("probe", tomlString(toml, "extension", "id").?);
    try std.testing.expectEqualStrings("A probe", tomlString(toml, "extension", "name").?);
    try std.testing.expect(tomlString(toml, "extension", "kind") == null);
    try std.testing.expect(tomlString(toml, "api", "id") == null);
    var buf: [96]u8 = undefined;
    try std.testing.expect(apiProblem(&buf, "graven_app", "1.0") == null);
    try std.testing.expect(apiProblem(&buf, "graven_app", "1.9") != null);
    try std.testing.expect(apiProblem(&buf, "graven_app", "2.0") != null);
    try std.testing.expect(apiProblem(&buf, "graven_net", "1.0") != null);
}

test "ext_package: a deflated zip from another tool" {
    const a = std.testing.allocator;
    var raw: std.Io.Writer.Allocating = try .initCapacity(a, 1024);
    defer raw.deinit();
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var c = try std.compress.flate.Compress.init(&raw.writer, &window, .raw, .default);
    try c.writer.writeAll("hello hello hello hello");
    try c.finish();
    const data = raw.written();
    const e: Entry = .{ .name = "h.txt", .method = 8, .data = data, .size = 23, .crc = std.hash.Crc32.hash("hello hello hello hello") };
    const out = try read(a, e);
    defer a.free(out);
    try std.testing.expectEqualStrings("hello hello hello hello", out);
}
