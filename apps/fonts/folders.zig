//! Font folders a document's fonts are found in before the installed ones:
//! a `fonts` folder beside the document (the examples' `examples/fonts`),
//! then the `fonts` folder of the project the document is in (the folder
//! above it holding `graven-project.toml`), the folders of the font files
//! it lists and the cache folders of its fetched font links (each checked
//! against its SHA-256), then `$GRAVEN_FONTS`, else a `fonts` folder beside the executable when
//! there is one (a packaged build, such as the Windows one), else a `fonts`
//! folder in the working folder (the math packages' fonts, from
//! scripts/fetch-fonts.py). The GUI and the CLI
//! both look there first, so a document sets the same in either.
//!
//! Every font in those folders is loaded and named by family and style
//! (as the font search describes it): a catalog for `fonts.resolve`, alone
//! or joined before the installed fonts' (`fonts.join`).

const std = @import("std");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const glyphic = @import("graven_glyphic");
const fontsearch = @import("graven_fontsearch");
const project = @import("graven_project");

const Allocator = std.mem.Allocator;

/// The folder of the project document `doc_path` is in (the nearest folder
/// above it holding a project file), or null. From `a`.
pub fn projectOf(a: Allocator, io: std.Io, doc_path: []const u8) ?[]const u8 {
    return project.folderOf(a, io, doc_path);
}

/// The folders for the document at `doc_path` (null: no document), in
/// order, without repeats; allocated from `a`.
pub fn dirsFor(a: Allocator, io: std.Io, doc_path: ?[]const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (doc_path) |p| {
        const beside = try std.fs.path.join(a, &.{ std.fs.path.dirname(p) orelse ".", "fonts" });
        try out.append(a, beside);
        if (project.folderOf(a, io, p)) |root| {
            const own = try std.fs.path.join(a, &.{ root, "fonts" });
            if (!std.mem.eql(u8, own, beside)) try out.append(a, own);
            // Its font files elsewhere in it, and its fetched font links.
            const cache = platform.appDir(a, .cache) catch null;
            for (try project.fontDirs(a, io, root, cache)) |d| try out.append(a, d);
        }
    }
    const set = platform.env("GRAVEN_FONTS") orelse "";
    const shared: []const u8 = if (set.len > 0) set else try besideExe(a, io) orelse "fonts";
    for (out.items) |o| {
        if (std.mem.eql(u8, o, shared) or (std.mem.eql(u8, o, "./fonts") and std.mem.eql(u8, shared, "fonts"))) break;
    } else try out.append(a, shared);
    return out.items;
}

/// The `fonts` folder beside the executable, when there is one.
fn besideExe(a: Allocator, io: std.Io) Allocator.Error!?[]const u8 {
    const dir = std.process.executableDirPathAlloc(io, a) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    const path = try std.fs.path.join(a, &.{ dir, "fonts" });
    var d = std.Io.Dir.cwd().openDir(io, path, .{}) catch return null;
    d.close(io);
    return path;
}

/// Fonts loaded and named: every font in some folders, or font files.
pub const Folders = struct {
    arena: std.heap.ArenaAllocator,
    faces: std.ArrayList(*layout.Face) = .empty,
    bytes: std.ArrayList([]u8) = .empty,
    names: std.ArrayList(layout.model.FontName) = .empty,
    /// What each face is, as measured, for glyphic's matching.
    described: std.ArrayList(glyphic.fontspec.Described) = .empty,

    pub fn init(gpa: Allocator) Folders {
        return .{ .arena = .init(gpa) };
    }

    /// Adds every .ttf and .otf in folder `path` (none when it is not
    /// there), in name order, so the result does not depend on the order
    /// the file system lists them in.
    pub fn addDir(d: *Folders, gpa: Allocator, io: std.Io, path: []const u8) !void {
        var dir = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return;
        defer dir.close(io);
        const a = d.arena.allocator();
        var files: std.ArrayList([]const u8) = .empty;
        var it = dir.iterate();
        while (try it.next(io)) |entry| {
            const ext = std.fs.path.extension(entry.name);
            if (!std.ascii.eqlIgnoreCase(ext, ".ttf") and !std.ascii.eqlIgnoreCase(ext, ".otf")) continue;
            try files.append(a, try a.dupe(u8, entry.name));
        }
        std.mem.sort([]const u8, files.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.order(u8, x, y) == .lt;
            }
        }.lt);
        for (files.items) |name| {
            const bytes = try dir.readFileAlloc(io, name, gpa, .limited(64 << 20));
            d.add(gpa, bytes, name) catch continue;
        }
    }

    /// Adds the font file at `path`; one that cannot be read is an error.
    pub fn addFile(d: *Folders, gpa: Allocator, io: std.Io, path: []const u8) !void {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 << 20));
        try d.add(gpa, bytes, std.fs.path.basename(path));
    }

    /// Adds a font held in memory (a face built into the program), copied,
    /// unless a face of its family and style is already here.
    pub fn addBytes(d: *Folders, gpa: Allocator, bytes: []const u8, file: []const u8) !void {
        const own = try gpa.dupe(u8, bytes);
        const before = d.names.items.len;
        try d.add(gpa, own, file);
        const new = d.names.items[before];
        for (d.names.items[0..before]) |n| if (n.eql(new)) {
            // Already here (a fonts folder holds it): the copy dropped.
            d.names.items.len = before;
            d.described.items.len = before;
            d.faces.items[before].deinit();
            d.faces.items.len = before;
            gpa.free(d.bytes.items[before]);
            d.bytes.items.len = before;
            return;
        };
    }

    fn add(d: *Folders, gpa: Allocator, bytes: []u8, file: []const u8) !void {
        const a = d.arena.allocator();
        const face = layout.Face.init(gpa, bytes, 0) catch |err| {
            gpa.free(bytes);
            return err;
        };
        const r = try fontsearch.describe(a, face, "", file, 0, 0);
        try d.faces.append(a, face);
        try d.bytes.append(a, bytes);
        try d.names.append(a, .{ .family = r.family, .style = r.style });
        try d.described.append(a, glyphic.fontspec.measured(r.family, r.style, r.weight, r.width, r.italic));
    }

    pub fn catalog(d: *Folders) layout.fonts.Catalog {
        return .{ .names = d.names.items, .described = d.described.items, .ctx = d, .load = struct {
            fn f(ctx: *anyopaque, index: usize) ?*layout.Face {
                const self: *Folders = @ptrCast(@alignCast(ctx));
                return self.faces.items[index];
            }
        }.f };
    }

    pub fn deinit(d: *Folders, gpa: Allocator) void {
        for (d.faces.items) |f| f.deinit();
        for (d.bytes.items) |b| gpa.free(b);
        d.arena.deinit();
    }
};

test "a document's folders: beside it, then the shared one, once each" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    if (platform.env("GRAVEN_FONTS") != null) return;
    const dirs = try dirsFor(a, std.testing.io, "examples/hp15c.graven");
    try std.testing.expectEqual(@as(usize, 2), dirs.len);
    try std.testing.expectEqualStrings("examples/fonts", dirs[0]);
    try std.testing.expectEqualStrings("fonts", dirs[1]);
    try std.testing.expectEqual(@as(usize, 1), (try dirsFor(a, std.testing.io, "doc.graven")).len);
    try std.testing.expectEqual(@as(usize, 1), (try dirsFor(a, std.testing.io, null)).len);
}
