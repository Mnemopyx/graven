//! How an extension is packaged (the owner, 2026-12-07): each extension
//! is a directory (`extensions/<id>/`) holding its source (`main.zig`),
//! its configuration (`extension.toml`: its metadata, the host interfaces
//! and their versions it was written for, the resources packaged with it)
//! and those resources. The build appends the metadata (as JSON) and every
//! declared resource to the module as custom sections, so one .wasm file
//! is the whole extension. Resources are named in `[resources]`; some
//! names have a role Graven reads itself, any other goes in as
//! `graven.res/<name>`, which the extension reads back by that name
//! (`graven_app.resource`).
//!
//! Used by build.zig, the GUI (wasm_widgets.zig) and the CLI; only std.

const std = @import("std");

/// Resource names with a section of their own, read by Graven.
pub const known = [_]struct { name: []const u8, section: []const u8 }{
    // The metadata, written by the build from extension.toml: {"id",
    // "name", "version", "kind", "description", "api": {module: "M.m"},
    // "resources": [names]}. kind "geometry": it declares operations whose
    // results are generated objects; "widgets": it draws its own.
    .{ .name = "manifest", .section = "graven.manifest" },
    // Its icon, Style B (ext_icon_rules.zig).
    .{ .name = "icon", .section = "graven.icon" },
    // Its operations, MCP-tool shaped: {"operations": [{name, title,
    // description, inputSchema}]}.
    .{ .name = "schema", .section = "graven.schema" },
};

pub const res_prefix = "graven.res/";

/// The section resource `name` goes in (`buf` holds a made-up one).
pub fn sectionFor(buf: []u8, name: []const u8) []const u8 {
    for (known) |k| if (std.mem.eql(u8, k.name, name)) return k.section;
    return std.fmt.bufPrint(buf, "{s}{s}", .{ res_prefix, name }) catch name;
}

/// The host interfaces (import modules) and their versions, "major.minor".
/// An extension asking for one runs when the major versions match and
/// Graven's minor version is at least the one it asks for.
pub const api_versions = [_]struct { module: []const u8, version: []const u8 }{
    .{ .module = "graven", .version = "1.0" },
    .{ .module = "graven_app", .version = "1.0" },
    .{ .module = "graven_geom", .version = "1.0" },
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

/// Custom section `name` of WebAssembly module `wasm`, if it has one.
/// Works at compile time too.
pub fn customSection(wasm: []const u8, name: []const u8) ?[]const u8 {
    @setEvalBranchQuota(1_000_000);
    if (wasm.len < 8 or !std.mem.eql(u8, wasm[0..4], "\x00asm")) return null;
    var i: usize = 8;
    while (i < wasm.len) {
        const id = wasm[i];
        i += 1;
        const size = leb(wasm, &i) orelse return null;
        if (size > wasm.len - i) return null;
        const body = wasm[i .. i + size];
        i += size;
        if (id != 0) continue;
        var j: usize = 0;
        const n = leb(body, &j) orelse continue;
        if (n > body.len - j) continue;
        if (std.mem.eql(u8, body[j .. j + n], name)) return body[j + n ..];
    }
    return null;
}

fn leb(s: []const u8, i: *usize) ?usize {
    var v: usize = 0;
    var shift: u6 = 0;
    while (i.* < s.len) {
        const b = s[i.*];
        i.* += 1;
        v |= @as(usize, b & 0x7f) << shift;
        if (b & 0x80 == 0) return v;
        if (shift >= 28) return null;
        shift += 7;
    }
    return null;
}

/// A string member of the module's manifest, found plainly (no escapes):
/// enough for its id, name and kind, at compile time.
pub fn manifestField(wasm: []const u8, key: []const u8) ?[]const u8 {
    @setEvalBranchQuota(1_000_000);
    const m = customSection(wasm, "graven.manifest") orelse return null;
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, m, i, "\"")) |q| {
        const end = std.mem.indexOfScalarPos(u8, m, q + 1, '"') orelse return null;
        const k = m[q + 1 .. end];
        i = end + 1;
        // A key: a colon follows (after spaces).
        var c = i;
        while (c < m.len and (m[c] == ' ' or m[c] == '\n' or m[c] == '\t' or m[c] == '\r')) c += 1;
        if (c >= m.len or m[c] != ':') continue;
        c += 1;
        while (c < m.len and (m[c] == ' ' or m[c] == '\n' or m[c] == '\t' or m[c] == '\r')) c += 1;
        if (!std.mem.eql(u8, k, key)) continue;
        if (c >= m.len or m[c] != '"') return null;
        const vend = std.mem.indexOfScalarPos(u8, m, c + 1, '"') orelse return null;
        return m[c + 1 .. vend];
    }
    return null;
}

test "ext_package: sections and the manifest" {
    const man = "{\"id\": \"probe\", \"name\": \"A probe\"}";
    const wasm = "\x00asm\x01\x00\x00\x00" ++ "\x00" ++ [_]u8{@intCast(1 + 15 + man.len)} ++ "\x0fgraven.manifest" ++ man;
    try std.testing.expectEqualStrings("probe", manifestField(wasm, "id").?);
    try std.testing.expectEqualStrings("A probe", manifestField(wasm, "name").?);
    try std.testing.expect(manifestField(wasm, "kind") == null);
    var buf: [96]u8 = undefined;
    try std.testing.expectEqualStrings("graven.res/board", sectionFor(&buf, "board"));
    try std.testing.expectEqualStrings("graven.icon", sectionFor(&buf, "icon"));
    try std.testing.expect(apiProblem(&buf, "graven_app", "1.0") == null);
    try std.testing.expect(apiProblem(&buf, "graven_app", "1.9") != null);
    try std.testing.expect(apiProblem(&buf, "graven_app", "2.0") != null);
    try std.testing.expect(apiProblem(&buf, "graven_net", "1.0") != null);
}
