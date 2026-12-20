//! Cell output formats (Mnemopyx, 2026-12-14): each declared as an
//! extension declares an operation, a name, a title and a JSON Schema of
//! its settings (`formats.json`, the `inputSchema` shape of extension
//! schemas), so the interface shows their settings with the extensions'
//! own form. Here: the declarations read (names, settings, defaults) and a
//! cell's format resolved from its style's facets: `format` names the
//! format, `format.<setting>` each setting, each inherited on its own
//! (cell > row > column > sheet > workbook, `style.zig`).

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The declarations, as the interface reads them too.
pub const schema_json = @embedFile("formats.json");

/// The built-in formats (an extension's later: unknown names read as
/// general).
pub const Format = enum { general, number, currency, percent, scientific, date, text, colour };

pub const Setting = struct { key: []const u8, default: []const u8 };

pub const Def = struct {
    format: Format,
    name: []const u8,
    title: []const u8,
    settings: []const Setting,
};

var parsed: ?[]const Def = null;

/// Every declared format, in order (read once).
pub fn defs() []const Def {
    if (parsed) |d| return d;
    parsed = parse(std.heap.page_allocator, schema_json) catch &.{};
    return parsed.?;
}

fn parse(a: Allocator, text: []const u8) ![]const Def {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, a, text, .{});
    const list = (root.object.get("operations") orelse return error.Schema).array;
    var out: std.ArrayList(Def) = .empty;
    for (list.items) |o| {
        const name = (o.object.get("name") orelse continue).string;
        const f = std.meta.stringToEnum(Format, name) orelse continue;
        const title = if (o.object.get("title")) |t| t.string else name;
        var settings: std.ArrayList(Setting) = .empty;
        if (o.object.get("inputSchema")) |s| if (s.object.get("properties")) |props| {
            var it = props.object.iterator();
            while (it.next()) |e| {
                const d = e.value_ptr.object.get("default") orelse continue;
                const v: []const u8 = switch (d) {
                    .string => |x| x,
                    .integer => |x| try std.fmt.allocPrint(a, "{d}", .{x}),
                    .float => |x| try std.fmt.allocPrint(a, "{d}", .{x}),
                    .bool => |x| if (x) "yes" else "no",
                    else => continue,
                };
                try settings.append(a, .{ .key = e.key_ptr.*, .default = v });
            }
        };
        try out.append(a, .{ .format = f, .name = name, .title = title, .settings = settings.items });
    }
    return out.items;
}

pub fn def(f: Format) Def {
    for (defs()) |d| if (d.format == f) return d;
    return .{ .format = f, .name = @tagName(f), .title = @tagName(f), .settings = &.{} };
}

/// Format `name`'s, null when none is declared so.
pub fn byName(name: []const u8) ?Format {
    for (defs()) |d| if (std.ascii.eqlIgnoreCase(d.name, name)) return d.format;
    return null;
}

pub const Negatives = enum { minus, parentheses };
pub const DatePattern = enum { iso, us, eu, long };

/// A cell's format, every setting resolved (inherited or default).
pub const Resolved = struct {
    format: Format = .general,
    decimals: u8 = 2,
    thousands: bool = true,
    negatives: Negatives = .minus,
    symbol: []const u8 = "$",
    /// The currency's sign after the amount (1.234,50 €), not before.
    symbol_after: bool = false,
    pattern: DatePattern = .iso,
    /// Colour: the value written over the colour it names.
    label: bool = true,
};

/// Format `f` with its settings read by `get` (a setting's value as the
/// style holds it, or null: the declaration's default).
pub fn resolve(f: Format, ctx: anytype, comptime get: fn (@TypeOf(ctx), []const u8) ?[]const u8) Resolved {
    var r: Resolved = .{ .format = f };
    const d = def(f);
    const S = struct {
        fn val(dd: Def, c: @TypeOf(ctx), key: []const u8) []const u8 {
            if (get(c, key)) |v| return std.mem.trim(u8, v, " ");
            for (dd.settings) |s| if (std.mem.eql(u8, s.key, key)) return s.default;
            return "";
        }
    };
    if (std.fmt.parseInt(u8, S.val(d, ctx, "decimals"), 10)) |n| {
        r.decimals = @min(n, 12);
    } else |_| r.decimals = 0;
    r.thousands = !isNo(S.val(d, ctx, "thousands"));
    r.negatives = if (std.mem.eql(u8, S.val(d, ctx, "negatives"), "(1)")) .parentheses else .minus;
    const sym = S.val(d, ctx, "symbol");
    r.symbol = if (std.mem.eql(u8, sym, "none")) "" else sym;
    r.symbol_after = std.mem.eql(u8, S.val(d, ctx, "placement"), "after");
    const p = S.val(d, ctx, "pattern");
    r.label = !isNo(S.val(d, ctx, "label"));
    r.pattern = if (std.mem.eql(u8, p, "m/d/yyyy")) .us else if (std.mem.eql(u8, p, "d/m/yyyy")) .eu else if (std.mem.eql(u8, p, "d mmm yyyy")) .long else .iso;
    return r;
}

/// Setting `key` of `r` as the style writes it (`buf` for decimals).
pub fn settingText(r: Resolved, key: []const u8, buf: []u8) []const u8 {
    if (std.mem.eql(u8, key, "decimals")) return std.fmt.bufPrint(buf, "{d}", .{r.decimals}) catch "2";
    if (std.mem.eql(u8, key, "thousands")) return writeFlag(r.thousands);
    if (std.mem.eql(u8, key, "negatives")) return if (r.negatives == .parentheses) "(1)" else "-1";
    if (std.mem.eql(u8, key, "symbol")) return if (r.symbol.len == 0) "none" else r.symbol;
    if (std.mem.eql(u8, key, "placement")) return if (r.symbol_after) "after" else "before";
    if (std.mem.eql(u8, key, "label")) return writeFlag(r.label);
    if (std.mem.eql(u8, key, "pattern")) return switch (r.pattern) {
        .iso => "yyyy-mm-dd",
        .us => "m/d/yyyy",
        .eu => "d/m/yyyy",
        .long => "d mmm yyyy",
    };
    return "";
}

fn isNo(v: []const u8) bool {
    return std.ascii.eqlIgnoreCase(v, "no") or std.ascii.eqlIgnoreCase(v, "false") or std.mem.eql(u8, v, "0");
}

/// A setting's value as written in the style: yes/no for a flag.
pub fn writeFlag(on: bool) []const u8 {
    return if (on) "yes" else "no";
}

test "formats: declared once, settings with defaults" {
    try std.testing.expect(defs().len >= 8);
    try std.testing.expectEqual(Format.colour, byName("colour").?);
    const n = def(.number);
    try std.testing.expectEqualStrings("Number", n.title);
    const none = struct {
        fn f(_: void, _: []const u8) ?[]const u8 {
            return null;
        }
    }.f;
    const r = resolve(.currency, {}, none);
    try std.testing.expectEqual(@as(u8, 2), r.decimals);
    try std.testing.expectEqualStrings("$", r.symbol);
    try std.testing.expectEqual(@as(u8, 0), resolve(.percent, {}, none).decimals);
    try std.testing.expectEqual(Format.scientific, byName("Scientific").?);
}
