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
//! bytes; zips made by other tools, deflated, are read too.
//! Resource names with a role: `icon` (Style B SVG, ext_icon_rules.zig)
//! and `schema` (its operations, MCP-tool shaped: {"operations": [{name,
//! title, description, inputSchema}]}).
//!
//! Used by the GUI (wasm_widgets.zig), the CLI and the packing tool; the
//! ZIP and TOML in it are lib/format's.

const std = @import("std");
/// How a package is read and written.
pub const zip = @import("graven_format_zip");
const toml = @import("graven_format_toml");

pub const toml_name = "extension.toml";

/// The metadata in an extension's extension.toml, once read (its strings
/// are in `doc`).
pub const Metadata = struct {
    doc: toml.Doc,
    id: []const u8,
    /// Its module's file name in the zip.
    module: []const u8,
    name: []const u8,
    kind: []const u8,
    version: []const u8,
    description: []const u8,

    /// Of the zip `pkg`; else `why` says what is wrong with it.
    pub fn read(a: std.mem.Allocator, pkg: []const u8, why: *[]const u8) error{Refused}!Metadata {
        const e = zip.entry(pkg, toml_name) orelse return no(why, "it holds no extension.toml");
        const text = zip.view(a, e) catch return no(why, "its extension.toml could not be unpacked");
        return parse(a, text, why);
    }

    fn parse(a: std.mem.Allocator, text: []const u8, why: *[]const u8) error{Refused}!Metadata {
        var doc = toml.parse(a, text, null) catch return no(why, "its extension.toml could not be read");
        errdefer doc.deinit();
        const id = string(&doc, "extension.id") orelse "";
        if (id.len == 0) return no(why, "its extension.toml names no [extension] id");
        for (id) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_' or ch == '.')) return no(why, "its id has characters a file name cannot hold");
        return .{
            .doc = doc,
            .id = id,
            .module = string(&doc, "extension.module") orelse return no(why, "its extension.toml names no [extension] module"),
            .name = string(&doc, "extension.name") orelse id,
            .kind = string(&doc, "extension.kind") orelse "widgets",
            .version = string(&doc, "extension.version") orelse "",
            .description = string(&doc, "extension.description") orelse "",
        };
    }

    /// The file it names for resource `name` (`[resources]`).
    pub fn resource(m: *const Metadata, name: []const u8) ?[]const u8 {
        var kb: [128]u8 = undefined;
        return string(&m.doc, std.fmt.bufPrint(&kb, "resources.{s}", .{name}) catch return null);
    }

    fn no(why: *[]const u8, what: []const u8) error{Refused} {
        why.* = what;
        return error.Refused;
    }
};

/// A string of `doc`'s, or null when `key` is none.
fn string(doc: *const toml.Doc, key: []const u8) ?[]const u8 {
    const v = doc.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

/// The host interfaces (import modules) and their versions, "major.minor".
/// An extension asking for one runs when the major versions match and
/// Graven's minor version is at least the one it asks for.
pub const api_versions = [_]struct { module: []const u8, version: []const u8 }{
    .{ .module = "graven", .version = "1.0" },
    .{ .module = "graven_app", .version = "1.0" },
    .{ .module = "graven_tool", .version = "1.0" },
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

test "ext_package: the metadata in a package's extension.toml; api versions" {
    const a = std.testing.allocator;
    const text =
        \\# a comment
        \\[extension]
        \\id = "probe"
        \\name = "A probe"
        \\module = "probe.wasm"
        \\[resources]
        \\icon = "icon.svg"
    ;
    const pkg = try zip.write(a, &.{ .{ .name = toml_name, .data = text, .deflate = false }, .{ .name = "probe.wasm", .data = "\x00asm\x01\x00\x00\x00" } });
    defer a.free(pkg);
    var why: []const u8 = "";
    var m: Metadata = try .read(a, pkg, &why);
    defer m.doc.deinit();
    try std.testing.expectEqualStrings("probe", m.id);
    try std.testing.expectEqualStrings("A probe", m.name);
    try std.testing.expectEqualStrings("widgets", m.kind);
    try std.testing.expectEqualStrings("icon.svg", m.resource("icon").?);
    try std.testing.expect(m.resource("schema") == null);
    try std.testing.expectError(error.Refused, Metadata.parse(a, "[extension]\nname = \"No id\"\n", &why));
    try std.testing.expectEqualStrings("its extension.toml names no [extension] id", why);
    var buf: [96]u8 = undefined;
    try std.testing.expect(apiProblem(&buf, "graven_app", "1.0") == null);
    try std.testing.expect(apiProblem(&buf, "graven_app", "1.9") != null);
    try std.testing.expect(apiProblem(&buf, "graven_app", "2.0") != null);
    try std.testing.expect(apiProblem(&buf, "graven_net", "1.0") != null);
}
