//! The interface's language: catalogues of what differs from the
//! registry's English, and the chain they are read through (decided
//! 2026-12-02, the owner: US English is the base; regional Englishes are
//! sparse overlays, never word swaps).
//!
//! The registry (`elements.zig`) and the code hold US English. A
//! catalogue (`i18n/<tag>.toml`, compiled in) holds only what a language
//! says differently, whole strings written by a person:
//!
//!     parent = "en-001"                 # optional: read after this one
//!     [ids]                             # elements, by id (and "id:tip")
//!     "colour.choose" = "Choose a colour"
//!     [texts]                           # other text, by its US English
//!     "Imported {d} color{s}." = "Imported {d} colour{s}."
//!
//! A language reads its catalogues down a chain, then the registry. The
//! chain follows CLDR's parent locales (as ICU4X's fallbacker gives them,
//! checked 2026-12-02): en-GB, en-AU, en-NZ, en-IE, en-IN, en-ZA … go
//! through en-001 (International English) to en; en-CA and en-US go
//! straight to en. A catalogue may name a `parent` of its own where
//! spelling and CLDR differ: Canadian English spells colour and centre
//! as en-001 does, so en-CA's catalogue reads en-001's after its own.
//!
//! A text's overlay keeps its placeholders, the same ones in the same
//! order (`format` checks; one that does not is passed over), so the
//! values still go in where the code puts them.
//!
//! Window-free, so it is tested on its own. Later: ICU4X's fallbacker in
//! place of `cldrParent`, user catalogues in `<data>/interface/`, other
//! languages (see the i18n plan).

const std = @import("std");
const toml = @import("graven_config").toml;

/// The catalogues compiled in: (tag, TOML).
pub const builtin_sources = [_]struct { []const u8, []const u8 }{
    .{ "en-001", @embedFile("i18n/en-001.toml") },
    .{ "en-CA", @embedFile("i18n/en-CA.toml") },
};

/// The languages offered by name, the system's choice first ("" for it).
pub const offered = [_]struct { tag: []const u8, name: []const u8 }{
    .{ .tag = "", .name = "Automatic" },
    .{ .tag = "en-US", .name = "English (United States)" },
    .{ .tag = "en-CA", .name = "English (Canada)" },
    .{ .tag = "en-AU", .name = "English (Australia)" },
    .{ .tag = "en-GB", .name = "English (United Kingdom)" },
};

pub const Catalogue = struct {
    tag: []const u8,
    parent: ?[]const u8 = null,
    ids: std.StringHashMapUnmanaged([]const u8) = .empty,
    texts: std.StringHashMapUnmanaged([]const u8) = .empty,
};

/// Catalogues loaded, and the language in use.
pub const Set = struct {
    arena: std.heap.ArenaAllocator,
    catalogues: std.ArrayList(Catalogue) = .empty,
    /// The language in use, as a tag ("en-GB").
    tag_buf: [24]u8 = undefined,
    tag: []const u8 = "en-US",
    /// The catalogues read for it, in order.
    chain: [8]*const Catalogue = undefined,
    chain_len: usize = 0,
    /// Bumped whenever the language changes.
    revision: u64 = 0,

    pub fn init(gpa: std.mem.Allocator) Set {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(s: *Set) void {
        s.arena.deinit();
    }

    /// Reads catalogue `tag` from TOML `text` (problems: the entry or the
    /// file is passed over).
    pub fn add(s: *Set, tag: []const u8, source: []const u8) !void {
        const a = s.arena.allocator();
        var doc = toml.parse(a, source, null) catch return error.Invalid;
        var c: Catalogue = .{ .tag = try a.dupe(u8, tag) };
        for (doc.entries.items) |e| {
            if (e.value != .string) continue;
            if (std.mem.eql(u8, e.key, "parent")) {
                c.parent = e.value.string;
            } else if (std.mem.startsWith(u8, e.key, "ids.")) {
                try c.ids.put(a, try keyText(a, e.key["ids.".len..]), e.value.string);
            } else if (std.mem.startsWith(u8, e.key, "texts.")) {
                try c.texts.put(a, try keyText(a, e.key["texts.".len..]), e.value.string);
            }
        }
        _ = &doc;
        try s.catalogues.append(a, c);
        s.setLanguage(s.tag);
    }

    /// Every built-in catalogue.
    pub fn addBuiltins(s: *Set) void {
        for (builtin_sources) |b| s.add(b[0], b[1]) catch {};
    }

    pub fn find(s: *const Set, tag: []const u8) ?*const Catalogue {
        for (s.catalogues.items) |*c| if (std.ascii.eqlIgnoreCase(c.tag, tag)) return c;
        return null;
    }

    /// Uses language `tag` ("en-GB", "en_GB", "en"): its chain of
    /// catalogues from then on.
    pub fn setLanguage(s: *Set, tag: []const u8) void {
        const t = normalize(&s.tag_buf, tag);
        s.tag = t;
        s.chain_len = 0;
        s.revision +%= 1;
        var buf: [24]u8 = undefined;
        var cur: ?[]const u8 = t;
        var steps: usize = 0;
        while (cur) |c| : (steps += 1) {
            if (steps > 12) break;
            if (c.ptr != &buf) std.mem.copyForwards(u8, buf[0..c.len], c);
            const here = buf[0..c.len];
            if (s.find(here)) |cat| {
                var seen = false;
                for (s.chain[0..s.chain_len]) |x| seen = seen or x == cat;
                if (!seen and s.chain_len < s.chain.len) {
                    s.chain[s.chain_len] = cat;
                    s.chain_len += 1;
                }
                if (cat.parent) |p| {
                    cur = p;
                    continue;
                }
            }
            cur = cldrParent(here);
        }
    }

    /// Element `id`'s text (or a tooltip's, "id:tip") in the language in
    /// use, if a catalogue says it differently.
    pub fn idText(s: *const Set, key: []const u8) ?[]const u8 {
        for (s.chain[0..s.chain_len]) |c| if (c.ids.get(key)) |v| return v;
        return null;
    }

    /// `us` (US English, as the code writes it) in the language in use.
    pub fn text(s: *const Set, us: []const u8) []const u8 {
        if (s.chain_len == 0) return us;
        for (s.chain[0..s.chain_len]) |c| if (c.texts.get(us)) |v| return v;
        return us;
    }
};

/// A key as the TOML reader keeps it: one with a dot in it still quoted,
/// its escapes as written.
fn keyText(a: std.mem.Allocator, k: []const u8) ![]const u8 {
    if (k.len < 2 or k[0] != '"' or k[k.len - 1] != '"') return k;
    const inner = k[1 .. k.len - 1];
    if (std.mem.indexOfScalar(u8, inner, '\\') == null) return inner;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < inner.len) : (i += 1) {
        if (inner[i] == '\\' and i + 1 < inner.len) {
            i += 1;
            try out.append(a, switch (inner[i]) {
                'n' => '\n',
                't' => '\t',
                else => inner[i],
            });
        } else try out.append(a, inner[i]);
    }
    return out.items;
}

/// The set the interface reads (main.zig's, set at start); null: US
/// English as written.
pub var current: ?*Set = null;

/// `us` in the interface's language.
pub fn text(us: []const u8) []const u8 {
    const s = current orelse return us;
    return s.text(us);
}

/// Element `key`'s overlay in the interface's language, if any.
pub fn id(key: []const u8) ?[]const u8 {
    const s = current orelse return null;
    return s.idText(key);
}

/// `std.fmt.bufPrint(buf, f, args)` with `f` in the interface's language.
pub fn format(buf: []u8, comptime f: []const u8, args: anytype) []const u8 {
    var w: std.Io.Writer = .fixed(buf);
    print(&w, f, args) catch {};
    return w.buffered();
}

/// `std.fmt.allocPrint(a, f, args)` with `f` in the interface's language.
pub fn allocPrint(a: std.mem.Allocator, comptime f: []const u8, args: anytype) std.mem.Allocator.Error![]u8 {
    var w: std.Io.Writer.Allocating = .init(a);
    print(&w.writer, f, args) catch return error.OutOfMemory;
    return w.toOwnedSlice();
}

/// `w.print(f, args)` with `f` in the interface's language: the overlay's
/// words, each value printed as `f` prints it.
pub fn print(w: *std.Io.Writer, comptime f: []const u8, args: anytype) std.Io.Writer.Error!void {
    const over = text(f);
    if (over.ptr == f.ptr) return w.print(f, args);
    const specs = comptime placeholders(f);
    if (countPlaceholders(over) != specs.len) return w.print(f, args);
    var rest = over;
    inline for (specs, 0..) |spec, i| {
        const p = nextPlaceholder(rest).?;
        try writeLiteral(w, rest[0..p.start]);
        try w.print(spec, .{args[i]});
        rest = rest[p.end..];
    }
    try writeLiteral(w, rest);
}

/// A `std.fmt` string's placeholders, each as a format of its own ("{d:.1}").
fn placeholders(comptime f: []const u8) []const []const u8 {
    comptime {
        @setEvalBranchQuota(100_000);
        var out: []const []const u8 = &.{};
        var i: usize = 0;
        while (i < f.len) : (i += 1) {
            if (f[i] == '{') {
                if (i + 1 < f.len and f[i + 1] == '{') {
                    i += 1;
                    continue;
                }
                const end = std.mem.indexOfScalarPos(u8, f, i, '}').?;
                out = out ++ &[_][]const u8{f[i .. end + 1]};
                i = end;
            } else if (f[i] == '}') i += 1;
        }
        return out;
    }
}

const Span = struct { start: usize, end: usize };

fn nextPlaceholder(s: []const u8) ?Span {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] == '{') {
            if (i + 1 < s.len and s[i + 1] == '{') {
                i += 1;
                continue;
            }
            const end = std.mem.indexOfScalarPos(u8, s, i, '}') orelse return null;
            return .{ .start = i, .end = end + 1 };
        } else if (s[i] == '}') i += 1;
    }
    return null;
}

fn countPlaceholders(s: []const u8) usize {
    var n: usize = 0;
    var rest = s;
    while (nextPlaceholder(rest)) |p| : (n += 1) rest = rest[p.end..];
    return n;
}

/// `s` with `{{` and `}}` as single braces.
fn writeLiteral(w: *std.Io.Writer, s: []const u8) !void {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        try w.writeByte(s[i]);
        if ((s[i] == '{' or s[i] == '}') and i + 1 < s.len and s[i + 1] == s[i]) i += 1;
    }
}

/// "en_gb" → "en-GB", "EN" → "en"; cut to `buf`.
pub fn normalize(buf: []u8, tag: []const u8) []const u8 {
    var n: usize = 0;
    var part: usize = 0;
    for (tag) |c0| {
        if (n >= buf.len) break;
        if (c0 == '.' or c0 == '@') break;
        var c = c0;
        if (c == '_') c = '-';
        if (c == '-') {
            part += 1;
            buf[n] = '-';
            n += 1;
            continue;
        }
        // Language lower case; a two-letter region upper case.
        buf[n] = if (part == 0) std.ascii.toLower(c) else std.ascii.toUpper(c);
        n += 1;
    }
    return buf[0..n];
}

/// Regions whose English is CLDR's International English (en-001), as
/// CLDR's parentLocales has them.
const en_001_regions = [_][]const u8{
    "150", "AG", "AI", "AT", "AU", "BB", "BE", "BM", "BS", "BW", "BZ", "CC", "CH", "CK", "CM", "CX", "CY", "CZ", "DE",
    "DG",  "DK", "DM", "ER", "ES", "FI", "FJ", "FK", "FM", "FR", "GB", "GD", "GG", "GH", "GI", "GM", "GS", "GY", "HK",
    "HU",  "ID", "IE", "IL", "IM", "IN", "IO", "IT", "JE", "JM", "KE", "KI", "KN", "KY", "LC", "LR", "LS", "MG", "MO",
    "MS",  "MT", "MU", "MV", "MW", "MY", "NA", "NF", "NG", "NL", "NO", "NR", "NU", "NZ", "PG", "PK", "PL", "PN", "PT",
    "PW",  "RO", "RW", "SB", "SC", "SD", "SE", "SG", "SH", "SI", "SK", "SL", "SS", "SX", "SZ", "TC", "TK", "TO", "TT",
    "TV",  "TZ", "UG", "VC", "VG", "VU", "WS", "ZA", "ZM", "ZW",
};

/// The locale `tag` falls back to (CLDR's parent locales, the part that
/// matters for the catalogues Graven has); null after the language.
pub fn cldrParent(tag: []const u8) ?[]const u8 {
    const dash = std.mem.lastIndexOfScalar(u8, tag, '-') orelse return null;
    const lang = tag[0 .. std.mem.indexOfScalar(u8, tag, '-').?];
    const region = tag[dash + 1 ..];
    if (std.mem.eql(u8, lang, "en") and dash == lang.len) {
        if (std.mem.eql(u8, region, "001")) return "en";
        for (en_001_regions) |r| if (std.mem.eql(u8, r, region)) return "en-001";
    }
    return tag[0..dash];
}

const testing = std.testing;

test "chains: Commonwealth English through en-001, Canada through its own then en-001, the US straight to en" {
    var buf: [24]u8 = undefined;
    try testing.expectEqualStrings("en-GB", normalize(&buf, "en_gb.UTF-8"));
    try testing.expectEqualStrings("en-001", cldrParent("en-AU").?);
    try testing.expectEqualStrings("en-001", cldrParent("en-GB").?);
    try testing.expectEqualStrings("en", cldrParent("en-CA").?);
    try testing.expectEqualStrings("en", cldrParent("en-US").?);
    try testing.expectEqualStrings("en", cldrParent("en-001").?);
    try testing.expectEqual(null, cldrParent("en"));
    try testing.expectEqualStrings("de", cldrParent("de-AT").?);

    var s = Set.init(testing.allocator);
    defer s.deinit();
    try s.add("en-001", "[ids]\n\"colour.choose\" = \"Choose a colour\"\n[texts]\n\"Imported {d} color{s}.\" = \"Imported {d} colour{s}.\"\n\"Center\" = \"Centre\"\n");
    try s.add("en-CA", "parent = \"en-001\"\n[texts]\n\"Center\" = \"Centre (CA)\"\n");
    s.setLanguage("en-US");
    try testing.expectEqual(0, s.chain_len);
    try testing.expectEqualStrings("Center", s.text("Center"));
    s.setLanguage("en-AU");
    try testing.expectEqualStrings("Choose a colour", s.idText("colour.choose").?);
    try testing.expectEqualStrings("Centre", s.text("Center"));
    s.setLanguage("en-CA");
    try testing.expectEqual(2, s.chain_len);
    try testing.expectEqualStrings("Centre (CA)", s.text("Center"));
    try testing.expectEqualStrings("Choose a colour", s.idText("colour.choose").?);
    s.setLanguage("de");
    try testing.expectEqual(null, s.idText("colour.choose"));

    // Formatting: the overlay's words, the code's values.
    s.setLanguage("en-GB");
    current = &s;
    defer current = null;
    var b: [64]u8 = undefined;
    try testing.expectEqualStrings("Imported 3 colours.", format(&b, "Imported {d} color{s}.", .{ 3, "s" }));
    try testing.expectEqualStrings("Imported 1 colour.", format(&b, "Imported {d} color{s}.", .{ 1, "" }));
    try testing.expectEqualStrings("Imported 2 color", format(&b, "Imported {d} color", .{2}));
}

test "the built-in catalogues parse" {
    var s = Set.init(testing.allocator);
    defer s.deinit();
    s.addBuiltins();
    try testing.expectEqual(builtin_sources.len, s.catalogues.items.len);
}
