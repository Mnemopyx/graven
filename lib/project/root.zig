//! A Graven project (the owner, 2026-11-28): the top level, above parts. A
//! project is a folder holding a project file, `graven-project.toml`, at
//! its root: the project's metadata (name, description, authors, licence,
//! version), its parts (each a `.gnf` file, one part each), the other
//! files that go with it (fonts, images), and links to files distributed
//! separately (by URI: a font that may not or need not be shipped with it),
//! each pinned by its SHA-256 so what is fetched is what was meant.
//!
//! The file is TOML, in the subset `graven_config` reads: each part, file
//! and link is a table of its own under `parts.`, `files.` and `links.`,
//! named by a key (kebab-case), since arrays of tables are not read:
//!
//!     [project]
//!     name = "Calculator front"
//!     authors = ["…"]
//!     licence = "CC-BY-4.0"
//!
//!     [parts.keypad]
//!     file = "keypad.gnf"
//!
//!     [files.inter-medium]
//!     path = "fonts/Inter-Medium.otf"
//!     role = "font"
//!     sha256 = "…"
//!
//!     [links.some-font]
//!     uri = "https://…/SomeFont.otf"
//!     role = "font"
//!     sha256 = "…"
//!     note = "Bought separately: put it in fonts/"
//!
//! Keys Graven does not know are kept and written back.

const std = @import("std");
const config = @import("graven_config");
const toml = config.toml;
const Allocator = std.mem.Allocator;

/// The project file's name, at the project folder's root.
pub const file_name = "graven-project.toml";

/// What a file or a link is for.
pub const Role = enum {
    font,
    image,
    figure,
    sheet,
    other,

    pub fn parse(s: []const u8) Role {
        return std.meta.stringToEnum(Role, s) orelse .other;
    }
};

pub const Part = struct {
    /// Its table's key (kebab-case).
    key: []const u8,
    /// The part's file, relative to the project folder.
    file: []const u8,
    description: []const u8 = "",
    /// Its number in the project, from 1, kept for the part's life and
    /// never reused: the high bits of its sheets' keys when another part's
    /// formulas refer to them (`graven_sheet.cells.refs.SheetKey`). 0 until given.
    number: u16 = 0,
    /// A part, or a workbook: a document holding sheets alone, in order
    /// (Mnemopyx, 2026-12-13: sheets live in projects, alone or grouped
    /// into workbooks of sequential sheets).
    kind: PartKind = .part,
};

pub const PartKind = enum {
    part,
    workbook,

    pub fn parse(s: []const u8) PartKind {
        return std.meta.stringToEnum(PartKind, s) orelse .part;
    }
};

/// A file shipped in the project folder.
pub const File = struct {
    key: []const u8,
    path: []const u8,
    role: Role = .other,
    /// Hex; empty when not pinned.
    sha256: []const u8 = "",
    licence: []const u8 = "",
};

/// A file not shipped: where it is fetched from, and what it must be.
pub const Link = struct {
    key: []const u8,
    uri: []const u8,
    role: Role = .other,
    sha256: []const u8 = "",
    licence: []const u8 = "",
    /// For a person: how to get it where it cannot be fetched.
    note: []const u8 = "",
};

pub const Project = struct {
    arena: std.heap.ArenaAllocator,
    name: []const u8 = "",
    description: []const u8 = "",
    authors: []const []const u8 = &.{},
    /// An SPDX expression.
    licence: []const u8 = "",
    version: []const u8 = "",
    parts: std.ArrayList(Part) = .empty,
    files: std.ArrayList(File) = .empty,
    links: std.ArrayList(Link) = .empty,
    /// The guide followed in this project (plan 11), by key; "" none.
    guide: []const u8 = "",
    /// Its steps ticked by hand ("<chapter>.<step>"): only those no check
    /// in the document can see.
    guide_ticked: std.ArrayList([]const u8) = .empty,
    /// Keys Graven does not know, kept to be written back.
    unknown: std.ArrayList(toml.Entry) = .empty,

    pub fn init(gpa: Allocator) Project {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(p: *Project) void {
        p.arena.deinit();
        p.* = undefined;
    }

    fn a(p: *Project) Allocator {
        return p.arena.allocator();
    }

    /// A copy of `s` the project owns.
    pub fn own(p: *Project, s: []const u8) Allocator.Error![]const u8 {
        return p.a().dupe(u8, s);
    }

    /// Adds part file `file` (relative to the folder) under a key made from
    /// its name, unique among the parts. Returns its index.
    pub fn addPart(p: *Project, file: []const u8) Allocator.Error!usize {
        var kb: [64]u8 = undefined;
        const base = std.fs.path.stem(file);
        const key = try p.uniqueKey(keyFrom(&kb, base), .parts);
        try p.parts.append(p.a(), .{ .key = key, .file = try p.own(file), .number = p.nextNumber() });
        return p.parts.items.len - 1;
    }

    /// The number a new part gets: one past the highest held.
    fn nextNumber(p: *const Project) u16 {
        var n: u16 = 0;
        for (p.parts.items) |pt| n = @max(n, pt.number);
        return n + 1;
    }

    /// Numbers the parts read without one (a file from before numbers),
    /// in their order.
    fn numberParts(p: *Project) void {
        for (p.parts.items) |*pt| if (pt.number == 0) {
            pt.number = p.nextNumber();
        };
    }

    /// The part whose file is `file`, if any.
    pub fn partOf(p: *const Project, file: []const u8) ?usize {
        for (p.parts.items, 0..) |pt, i| if (std.mem.eql(u8, pt.file, file)) return i;
        return null;
    }

    /// Whether a guide step's tick (`key`) is saved.
    pub fn ticked(p: *const Project, key: []const u8) bool {
        for (p.guide_ticked.items) |t| if (std.mem.eql(u8, t, key)) return true;
        return false;
    }

    /// Ticks or unticks a guide step by hand.
    pub fn setTicked(p: *Project, key: []const u8, on: bool) Allocator.Error!void {
        for (p.guide_ticked.items, 0..) |t, i| if (std.mem.eql(u8, t, key)) {
            if (!on) _ = p.guide_ticked.orderedRemove(i);
            return;
        };
        if (on) try p.guide_ticked.append(p.a(), try p.own(key));
    }

    const Kind = enum { parts, files, links };

    fn taken(p: *const Project, key: []const u8, kind: Kind) bool {
        switch (kind) {
            inline else => |k| for (@field(p, @tagName(k)).items) |e| {
                if (std.mem.eql(u8, e.key, key)) return true;
            },
        }
        return false;
    }

    fn uniqueKey(p: *Project, base: []const u8, kind: Kind) Allocator.Error![]const u8 {
        if (!p.taken(base, kind)) return p.own(base);
        var n: usize = 2;
        while (true) : (n += 1) {
            const k = try std.fmt.allocPrint(p.a(), "{s}-{d}", .{ base, n });
            if (!p.taken(k, kind)) return k;
        }
    }

    /// The project file's text.
    pub fn toText(p: *const Project, gpa: Allocator) Allocator.Error![]u8 {
        var d = toml.Doc.init(gpa);
        defer d.deinit();
        try putStr(&d, "project.name", p.name);
        try putStr(&d, "project.description", p.description);
        if (p.authors.len > 0) {
            const vs = try d.arena.allocator().alloc(toml.Value, p.authors.len);
            for (p.authors, vs) |s, *v| v.* = .{ .string = s };
            try d.set("project.authors", .{ .array = vs });
        }
        try putStr(&d, "project.licence", p.licence);
        try putStr(&d, "project.version", p.version);
        var kb: [160]u8 = undefined;
        for (p.parts.items) |pt| {
            try d.set(path(&kb, "parts", pt.key, "file"), .{ .string = pt.file });
            try putStr(&d, path(&kb, "parts", pt.key, "description"), pt.description);
            if (pt.number > 0) try d.set(path(&kb, "parts", pt.key, "number"), .{ .integer = pt.number });
            if (pt.kind != .part) try d.set(path(&kb, "parts", pt.key, "kind"), .{ .string = @tagName(pt.kind) });
        }
        for (p.files.items) |f| {
            try d.set(path(&kb, "files", f.key, "path"), .{ .string = f.path });
            try d.set(path(&kb, "files", f.key, "role"), .{ .string = @tagName(f.role) });
            try putStr(&d, path(&kb, "files", f.key, "sha256"), f.sha256);
            try putStr(&d, path(&kb, "files", f.key, "licence"), f.licence);
        }
        for (p.links.items) |l| {
            try d.set(path(&kb, "links", l.key, "uri"), .{ .string = l.uri });
            try d.set(path(&kb, "links", l.key, "role"), .{ .string = @tagName(l.role) });
            try putStr(&d, path(&kb, "links", l.key, "sha256"), l.sha256);
            try putStr(&d, path(&kb, "links", l.key, "licence"), l.licence);
            try putStr(&d, path(&kb, "links", l.key, "note"), l.note);
        }
        try putStr(&d, "guide.key", p.guide);
        if (p.guide_ticked.items.len > 0) {
            const vs = try d.arena.allocator().alloc(toml.Value, p.guide_ticked.items.len);
            for (p.guide_ticked.items, vs) |s, *v| v.* = .{ .string = s };
            try d.set("guide.ticked", .{ .array = vs });
        }
        for (p.unknown.items) |e| try d.set(e.key, e.value);
        return d.toText(gpa);
    }
};

fn putStr(d: *toml.Doc, key: []const u8, s: []const u8) Allocator.Error!void {
    if (s.len > 0) try d.set(key, .{ .string = s });
}

fn path(buf: []u8, table: []const u8, key: []const u8, field: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "{s}.{s}.{s}", .{ table, key, field }) catch "";
}

/// A table key from a name: lower case, letters and digits, runs of
/// anything else one hyphen.
pub fn keyFrom(buf: []u8, name: []const u8) []const u8 {
    var n: usize = 0;
    var dash = false;
    for (name) |c| {
        if (n + 1 >= buf.len) break;
        if (std.ascii.isAlphanumeric(c)) {
            if (dash and n > 0) {
                buf[n] = '-';
                n += 1;
            }
            dash = false;
            buf[n] = std.ascii.toLower(c);
            n += 1;
        } else dash = true;
    }
    if (n == 0) return "part";
    return buf[0..n];
}

pub const ParseError = toml.ParseError;

/// Reads a project file's text.
pub fn parse(gpa: Allocator, text: []const u8, diag: ?*toml.Diagnostic) ParseError!Project {
    var d = try toml.parse(gpa, text, diag);
    defer d.deinit();
    var p: Project = .init(gpa);
    errdefer p.deinit();
    const a = p.a();
    for (d.entries.items) |e| {
        var it = std.mem.splitScalar(u8, e.key, '.');
        const table = it.next() orelse continue;
        const str: ?[]const u8 = if (e.value == .string) try a.dupe(u8, e.value.string) else null;
        if (std.mem.eql(u8, table, "project")) {
            const field = it.rest();
            if (std.mem.eql(u8, field, "authors") and e.value == .array) {
                var list: std.ArrayList([]const u8) = .empty;
                for (e.value.array) |v| if (v == .string) try list.append(a, try a.dupe(u8, v.string));
                p.authors = list.items;
                continue;
            }
            if (str) |s| {
                if (std.mem.eql(u8, field, "name")) {
                    p.name = s;
                    continue;
                } else if (std.mem.eql(u8, field, "description")) {
                    p.description = s;
                    continue;
                } else if (std.mem.eql(u8, field, "licence") or std.mem.eql(u8, field, "license")) {
                    p.licence = s;
                    continue;
                } else if (std.mem.eql(u8, field, "version")) {
                    p.version = s;
                    continue;
                }
            }
        } else if (std.mem.eql(u8, table, "guide")) {
            const field = it.rest();
            if (std.mem.eql(u8, field, "key")) if (str) |s| {
                p.guide = s;
                continue;
            };
            if (std.mem.eql(u8, field, "ticked") and e.value == .array) {
                for (e.value.array) |v| if (v == .string) try p.guide_ticked.append(a, try a.dupe(u8, v.string));
                continue;
            }
        } else if (std.mem.eql(u8, table, "parts") or std.mem.eql(u8, table, "files") or std.mem.eql(u8, table, "links")) {
            const key = it.next() orelse continue;
            const field = it.rest();
            if (str) |s| if (try setField(&p, table, key, field, s)) continue;
            if (e.value == .integer and std.mem.eql(u8, table, "parts") and std.mem.eql(u8, field, "number") and e.value.integer > 0 and e.value.integer <= max_part_number) {
                const pt = for (p.parts.items) |*x| {
                    if (std.mem.eql(u8, x.key, key)) break x;
                } else blk: {
                    try p.parts.append(a, .{ .key = try a.dupe(u8, key), .file = "" });
                    break :blk &p.parts.items[p.parts.items.len - 1];
                };
                pt.number = @intCast(e.value.integer);
                continue;
            }
        }
        // Not Graven's: kept as it was.
        try p.unknown.append(a, .{ .key = try a.dupe(u8, e.key), .value = try dupeValue(a, e.value) });
    }
    p.numberParts();
    return p;
}

/// The highest part number: a sheet key holds it in 10 bits.
pub const max_part_number = 1023;

fn setField(p: *Project, table: []const u8, key: []const u8, field: []const u8, s: []const u8) Allocator.Error!bool {
    const a = p.a();
    if (std.mem.eql(u8, table, "parts")) {
        const e = for (p.parts.items) |*x| {
            if (std.mem.eql(u8, x.key, key)) break x;
        } else blk: {
            try p.parts.append(a, .{ .key = try a.dupe(u8, key), .file = "" });
            break :blk &p.parts.items[p.parts.items.len - 1];
        };
        if (std.mem.eql(u8, field, "file")) e.file = s else if (std.mem.eql(u8, field, "description")) e.description = s else if (std.mem.eql(u8, field, "kind")) e.kind = .parse(s) else return false;
        return true;
    }
    if (std.mem.eql(u8, table, "files")) {
        const e = for (p.files.items) |*x| {
            if (std.mem.eql(u8, x.key, key)) break x;
        } else blk: {
            try p.files.append(a, .{ .key = try a.dupe(u8, key), .path = "" });
            break :blk &p.files.items[p.files.items.len - 1];
        };
        if (std.mem.eql(u8, field, "path")) e.path = s else if (std.mem.eql(u8, field, "role")) e.role = .parse(s) else if (std.mem.eql(u8, field, "sha256")) e.sha256 = s else if (std.mem.eql(u8, field, "licence") or std.mem.eql(u8, field, "license")) e.licence = s else return false;
        return true;
    }
    const e = for (p.links.items) |*x| {
        if (std.mem.eql(u8, x.key, key)) break x;
    } else blk: {
        try p.links.append(a, .{ .key = try a.dupe(u8, key), .uri = "" });
        break :blk &p.links.items[p.links.items.len - 1];
    };
    if (std.mem.eql(u8, field, "uri")) e.uri = s else if (std.mem.eql(u8, field, "role")) e.role = .parse(s) else if (std.mem.eql(u8, field, "sha256")) e.sha256 = s else if (std.mem.eql(u8, field, "licence") or std.mem.eql(u8, field, "license")) e.licence = s else if (std.mem.eql(u8, field, "note")) e.note = s else return false;
    return true;
}

fn dupeValue(a: Allocator, v: toml.Value) Allocator.Error!toml.Value {
    return switch (v) {
        .string => |s| .{ .string = try a.dupe(u8, s) },
        .array => |xs| blk: {
            const out = try a.alloc(toml.Value, xs.len);
            for (xs, out) |x, *o| o.* = try dupeValue(a, x);
            break :blk .{ .array = out };
        },
        else => v,
    };
}

/// The project folder holding `file_path` (its folder or one above it,
/// whichever first holds a project file), if any: the folder's path, owned
/// by `gpa`.
pub fn folderOf(gpa: Allocator, io: std.Io, file_path: []const u8) ?[]u8 {
    var dir: ?[]const u8 = std.fs.path.dirname(file_path);
    var hops: usize = 0;
    while (dir) |d| : (hops += 1) {
        if (hops > 32) break;
        const candidate = std.fs.path.join(gpa, &.{ d, file_name }) catch return null;
        defer gpa.free(candidate);
        if (std.Io.Dir.cwd().access(io, candidate, .{})) |_| {
            return gpa.dupe(u8, d) catch null;
        } else |_| {}
        dir = std.fs.path.dirname(d);
    }
    return null;
}

/// Linked files, once fetched, are kept in a cache shared by every
/// project: `<cache>/links/<sha256>/<name>`, the name the URI's last path
/// segment. A file is found by its hash, so two projects linking the same
/// font share one copy, and a changed file at the URI is never taken for it.
pub const LinkState = enum {
    /// No SHA-256 given: it is pinned when first fetched.
    unpinned,
    /// Pinned, not in the cache.
    missing,
    /// In the cache and its hash checked.
    ok,
    /// In the cache, but not what its hash says (it is not used).
    mismatch,
};

/// The file name a link is kept under: the URI's last path segment, its
/// query and fragment left off ("file" when it has none).
pub fn linkName(uri: []const u8) []const u8 {
    var u = uri;
    if (std.mem.indexOfAny(u8, u, "?#")) |i| u = u[0..i];
    const slash = std.mem.lastIndexOfScalar(u8, u, '/') orelse return if (u.len > 0) u else "file";
    const name = u[slash + 1 ..];
    // Not a file name: the URI ends in a slash or names only a host.
    if (name.len == 0 or std.mem.endsWith(u8, u[0..slash], ":/")) return "file";
    return name;
}

/// The cache folder for files with hash `sha256` (hex).
pub fn linkDir(a: Allocator, cache_root: []const u8, sha256: []const u8) Allocator.Error![]u8 {
    return std.fs.path.join(a, &.{ cache_root, "links", sha256 });
}

/// Where `link` is kept in the cache; null when it is not pinned.
pub fn linkPath(a: Allocator, cache_root: []const u8, link: Link) Allocator.Error!?[]u8 {
    if (link.sha256.len == 0) return null;
    return try std.fs.path.join(a, &.{ cache_root, "links", link.sha256, linkName(link.uri) });
}

/// The SHA-256 of `bytes`, in lower-case hex.
pub fn sha256Hex(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

/// Whether hex hashes `x` and `y` are the same, whatever their case.
pub fn sameHash(x: []const u8, y: []const u8) bool {
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, x, " "), std.mem.trim(u8, y, " "));
}

/// What the cache holds for `link`: its file read and its hash checked.
pub fn linkState(a: Allocator, io: std.Io, cache_root: []const u8, link: Link) LinkState {
    const file = (linkPath(a, cache_root, link) catch return .missing) orelse return .unpinned;
    defer a.free(file);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 30)) catch return .missing;
    defer a.free(bytes);
    const got = sha256Hex(bytes);
    return if (sameHash(&got, link.sha256)) .ok else .mismatch;
}

pub const StoreError = error{ HashMismatch, CannotWrite } || Allocator.Error;

/// Keeps `bytes`, fetched for `link`, in the cache, when they are what its
/// hash says; an unpinned link is pinned to them. Returns their hash (hex,
/// owned by `a`), to be written into the project when it was unpinned.
pub fn storeLink(a: Allocator, io: std.Io, cache_root: []const u8, link: Link, bytes: []const u8) StoreError![]u8 {
    const got = sha256Hex(bytes);
    if (link.sha256.len > 0 and !sameHash(&got, link.sha256)) return error.HashMismatch;
    const dir = try linkDir(a, cache_root, &got);
    defer a.free(dir);
    std.Io.Dir.cwd().createDirPath(io, dir) catch return error.CannotWrite;
    const file = try std.fs.path.join(a, &.{ dir, linkName(link.uri) });
    defer a.free(file);
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = bytes }) catch return error.CannotWrite;
    return a.dupe(u8, &got);
}

/// The folders, besides `<project>/fonts`, that the fonts of the project
/// at `root` are in: the folders of its font files, and the cache folders
/// of its font links that are fetched and check out. Allocated from `a`
/// (an arena); empty when the project file cannot be read.
pub fn fontDirs(a: Allocator, io: std.Io, root: []const u8, cache_root: ?[]const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const file = try std.fs.path.join(a, &.{ root, file_name });
    const text = std.Io.Dir.cwd().readFileAlloc(io, file, a, .limited(4 << 20)) catch return out.items;
    var p = parse(a, text, null) catch return out.items;
    defer p.deinit();
    const own_fonts = try std.fs.path.join(a, &.{ root, "fonts" });
    for (p.files.items) |f| {
        if (f.role != .font) continue;
        const d = try std.fs.path.join(a, &.{ root, std.fs.path.dirname(f.path) orelse "." });
        if (std.mem.eql(u8, d, own_fonts) or contains(out.items, d)) continue;
        try out.append(a, d);
    }
    if (cache_root) |c| for (p.links.items) |l| {
        if (l.role != .font or linkState(a, io, c, l) != .ok) continue;
        const d = try linkDir(a, c, l.sha256);
        if (!contains(out.items, d)) try out.append(a, d);
    };
    return out.items;
}

fn contains(list: []const []const u8, s: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, s)) return true;
    return false;
}

const testing = std.testing;

test "a project file read and written again keeps its metadata, parts, files, links and unknown keys" {
    const text =
        \\[project]
        \\name = "Calculator front"
        \\description = "A keypad and its plate"
        \\authors = ["A. Maker", "B. Maker"]
        \\licence = "CC-BY-4.0"
        \\version = "0.1"
        \\
        \\[parts.keypad]
        \\file = "parts/keypad.gnf"
        \\
        \\[parts.plate]
        \\file = "parts/plate.gnf"
        \\description = "Engraved"
        \\
        \\[files.inter-medium]
        \\path = "fonts/Inter-Medium.otf"
        \\role = "font"
        \\sha256 = "abc"
        \\licence = "OFL-1.1"
        \\
        \\[links.some-font]
        \\uri = "https://example.com/SomeFont.otf"
        \\role = "font"
        \\sha256 = "def"
        \\note = "Bought separately"
        \\
        \\[extra]
        \\kept = true
        \\
    ;
    var p = try parse(testing.allocator, text, null);
    defer p.deinit();
    try testing.expectEqualStrings("Calculator front", p.name);
    try testing.expectEqual(2, p.authors.len);
    try testing.expectEqual(2, p.parts.items.len);
    try testing.expectEqualStrings("parts/plate.gnf", p.parts.items[1].file);
    try testing.expectEqualStrings("Engraved", p.parts.items[1].description);
    try testing.expectEqual(Role.font, p.files.items[0].role);
    try testing.expectEqualStrings("https://example.com/SomeFont.otf", p.links.items[0].uri);
    try testing.expectEqual(1, p.unknown.items.len);
    const out = try p.toText(testing.allocator);
    defer testing.allocator.free(out);
    var q = try parse(testing.allocator, out, null);
    defer q.deinit();
    try testing.expectEqualStrings(p.description, q.description);
    try testing.expectEqualStrings(p.links.items[0].note, q.links.items[0].note);
    try testing.expectEqual(p.parts.items.len, q.parts.items.len);
    try testing.expectEqual(1, q.unknown.items.len);
}

test "parts added by file get unique keys" {
    var p: Project = .init(testing.allocator);
    defer p.deinit();
    _ = try p.addPart("parts/Key Pad.gnf");
    _ = try p.addPart("other/key-pad.gnf");
    try testing.expectEqualStrings("key-pad", p.parts.items[0].key);
    try testing.expectEqualStrings("key-pad-2", p.parts.items[1].key);
    try testing.expectEqual(@as(?usize, 1), p.partOf("other/key-pad.gnf"));
    try testing.expectEqual(@as(u16, 1), p.parts.items[0].number);
    try testing.expectEqual(@as(u16, 2), p.parts.items[1].number);
}

test "a workbook is listed with its kind" {
    var p = try parse(testing.allocator, "[parts.book-1]\nfile = \"book-1.gnf\"\nkind = \"workbook\"\n", null);
    defer p.deinit();
    try testing.expectEqual(PartKind.workbook, p.parts.items[0].kind);
    const text = try p.toText(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "kind = \"workbook\"") != null);
}

test "part numbers are kept in the project file and never reused" {
    var p = try parse(testing.allocator, "[parts.a]\nfile = \"a.gnf\"\nnumber = 5\n\n[parts.b]\nfile = \"b.gnf\"\n", null);
    defer p.deinit();
    try testing.expectEqual(@as(u16, 5), p.parts.items[0].number);
    try testing.expectEqual(@as(u16, 6), p.parts.items[1].number);
    _ = try p.addPart("c.gnf");
    try testing.expectEqual(@as(u16, 7), p.parts.items[2].number);
    try testing.expectEqual(@as(usize, 0), p.unknown.items.len);
}

test "a linked file is kept by its hash, checked when read back, and a changed one refused" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    try testing.expectEqualStrings("SomeFont.otf", linkName("https://example.com/fonts/SomeFont.otf?v=2"));
    try testing.expectEqualStrings("file", linkName("https://example.com/"));
    var link: Link = .{ .key = "f", .uri = "https://example.com/f/A.otf", .role = .font };
    try testing.expectEqual(LinkState.unpinned, linkState(testing.allocator, io, root, link));
    const pin = try storeLink(testing.allocator, io, root, link, "font bytes");
    defer testing.allocator.free(pin);
    link.sha256 = pin;
    try testing.expectEqual(LinkState.ok, linkState(testing.allocator, io, root, link));
    try testing.expectError(error.HashMismatch, storeLink(testing.allocator, io, root, link, "other bytes"));
    // The cached file changed under it: no longer taken.
    const file = (try linkPath(testing.allocator, root, link)).?;
    defer testing.allocator.free(file);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = "tampered" });
    try testing.expectEqual(LinkState.mismatch, linkState(testing.allocator, io, root, link));
}

test "a guide's key and its hand ticks are kept in the project file" {
    const gpa = std.testing.allocator;
    var p: Project = .init(gpa);
    defer p.deinit();
    p.guide = "board-game";
    try p.setTicked("board.1", true);
    try p.setTicked("money.2", true);
    try p.setTicked("board.1", false);
    const text = try p.toText(gpa);
    defer gpa.free(text);
    var q = try parse(gpa, text, null);
    defer q.deinit();
    try std.testing.expectEqualStrings("board-game", q.guide);
    try std.testing.expect(q.ticked("money.2") and !q.ticked("board.1"));
    try std.testing.expectEqual(@as(usize, 0), q.unknown.items.len);
}
