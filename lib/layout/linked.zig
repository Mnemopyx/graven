//! Linked images (the owner, 2026-12-04): a part in a project keeps its
//! images as files in the project's folder, by path and SHA-256, the way
//! 3D references are kept; a part in no project keeps their bytes in its
//! own file. A linked image's bytes are never written into the part: they
//! are read from its file when the part is opened, checked against the
//! hash it was linked with, and kept here, by hash, for the run. A file
//! that is missing or no longer matches is not used, and is reported, so
//! an asset swapped on disk never slips into a design unseen.
//!
//! The store outlives any one model (undo makes the model again from its
//! checkpoint; `Model.restoreDerived` takes the bytes back from here).

const std = @import("std");
const model = @import("model.zig");
const Model = model.Model;
const Allocator = std.mem.Allocator;

/// Bytes by SHA-256 (hex), for the run: never freed.
var store: std.StringHashMapUnmanaged([]const u8) = .empty;
var store_lock: std.atomic.Value(bool) = .init(false);
const store_gpa = std.heap.page_allocator;

pub fn sha256Hex(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

/// Keeps `bytes` for the run; their hash (hex).
pub fn put(bytes: []const u8) [64]u8 {
    const h = sha256Hex(bytes);
    lock();
    defer unlock();
    if (store.get(&h) == null) {
        const key = store_gpa.dupe(u8, &h) catch return h;
        const val = store_gpa.dupe(u8, bytes) catch return h;
        store.put(store_gpa, key, val) catch {};
    }
    return h;
}

/// The bytes kept with hash `sha256` (hex), if any.
pub fn get(sha256: []const u8) ?[]const u8 {
    if (sha256.len == 0) return null;
    var buf: [64]u8 = undefined;
    if (sha256.len != buf.len) return null;
    const key = std.ascii.lowerString(&buf, sha256);
    lock();
    defer unlock();
    return store.get(key);
}

fn lock() void {
    while (store_lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

fn unlock() void {
    store_lock.store(false, .release);
}

pub const State = enum {
    /// Read and matching its hash: used.
    ok,
    /// Not there (or not readable): not shown, not made.
    missing,
    /// There, but not the file it was linked with: not used.
    changed,
};

/// A linked image whose file could not be used.
pub const Problem = struct {
    /// An image file (fills) or a placed reference image.
    kind: enum { image_file, reference },
    id: model.ObjectId,
    name: []const u8,
    path: []const u8,
    state: State,
    /// The file's hash as it is now (changed only).
    now: [64]u8 = @splat('0'),
};

/// `path` (a linked image's, relative to `dir`, or absolute) as a path to
/// read. From `a`.
pub fn resolve(a: Allocator, dir: []const u8, path: []const u8) Allocator.Error![]const u8 {
    if (std.fs.path.isAbsolute(path) or dir.len == 0) return a.dupe(u8, path);
    return std.fs.path.join(a, &.{ dir, path });
}

/// Reads model `m`'s linked images from their files, relative to `dir`
/// (the part's folder): each matching its hash is kept and used; each
/// missing or changed is left without bytes and listed. The problems
/// (names and paths from `m`) are allocated from `a`.
pub fn load(m: *Model, a: Allocator, io: std.Io, dir: []const u8) Allocator.Error![]Problem {
    var problems: std.ArrayList(Problem) = .empty;
    for (m.image_files.items) |*f| {
        if (f.path.len == 0) continue;
        if (try check(a, io, dir, f.path, f.sha256)) |p| {
            f.data = &.{};
            try problems.append(a, .{ .kind = .image_file, .id = f.id, .name = f.name, .path = f.path, .state = p.state, .now = p.now });
        } else f.data = get(f.sha256) orelse &.{};
    }
    for (m.spaces.items) |*sp| for (sp.images.items) |*im| {
        if (im.path.len == 0) continue;
        if (try check(a, io, dir, im.path, im.sha256)) |p| {
            im.data = &.{};
            try problems.append(a, .{ .kind = .reference, .id = im.id, .name = m.nameOf(im), .path = im.path, .state = p.state, .now = p.now });
        } else im.data = get(im.sha256) orelse &.{};
    };
    return problems.toOwnedSlice(a);
}

/// Null when the file at `path` matches `sha256` (and is kept); else why not.
fn check(a: Allocator, io: std.Io, dir: []const u8, path: []const u8, sha256: []const u8) Allocator.Error!?struct { state: State, now: [64]u8 } {
    const full = try resolve(a, dir, path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, full, a, .limited(256 << 20)) catch
        return .{ .state = .missing, .now = @splat('0') };
    const h = sha256Hex(bytes);
    if (!std.ascii.eqlIgnoreCase(&h, sha256)) return .{ .state = .changed, .now = h };
    _ = put(bytes);
    return null;
}

/// Writes model `m`'s embedded images into folder `images_dir` (made if
/// needed) and returns what each would be linked as: its path relative to
/// `base_dir` and its hash. A file already there with the same bytes is
/// used as it is; a different one of that name gets " 2", " 3" … From `a`.
pub const ToLink = struct { kind: enum { image_file, reference }, space: usize = 0, index: usize, path: []const u8, sha256: [64]u8 };

pub fn writeOut(m: *const Model, a: Allocator, io: std.Io, base_dir: []const u8, images_dir: []const u8) ![]ToLink {
    var out: std.ArrayList(ToLink) = .empty;
    for (m.image_files.items, 0..) |f, i| {
        if (f.path.len > 0 or f.data.len == 0) continue;
        const name = if (f.source.len > 0) f.source else f.name;
        const p = try writeOne(a, io, base_dir, images_dir, name, f.data);
        try out.append(a, .{ .kind = .image_file, .index = i, .path = p.path, .sha256 = p.sha256 });
    }
    for (m.spaces.items, 0..) |sp, s| for (sp.images.items, 0..) |im, i| {
        if (im.path.len > 0 or im.data.len == 0) continue;
        const p = try writeOne(a, io, base_dir, images_dir, m.nameOf(im), im.data);
        try out.append(a, .{ .kind = .reference, .space = s, .index = i, .path = p.path, .sha256 = p.sha256 });
    };
    return out.toOwnedSlice(a);
}

/// Image `bytes` as a file in `images_dir` named after `name` (its
/// extension from its bytes when it has none): written unless the same
/// bytes are there; its path relative to `base_dir` and its hash.
pub fn writeOne(a: Allocator, io: std.Io, base_dir: []const u8, images_dir: []const u8, name: []const u8, bytes: []const u8) !struct { path: []const u8, sha256: [64]u8 } {
    const h = put(bytes);
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, images_dir);
    const ext_in = std.fs.path.extension(name);
    const stem = std.fs.path.basename(name[0 .. name.len - ext_in.len]);
    const png = bytes.len >= 8 and std.mem.eql(u8, bytes[0..8], "\x89PNG\r\n\x1a\n");
    const ext = if (ext_in.len > 0) ext_in else if (png) ".png" else ".jpg";
    var k: usize = 1;
    while (k < 1000) : (k += 1) {
        const file = if (k == 1) try std.fmt.allocPrint(a, "{s}{s}", .{ stem, ext }) else try std.fmt.allocPrint(a, "{s} {d}{s}", .{ stem, k, ext });
        const full = try std.fs.path.join(a, &.{ images_dir, file });
        if (cwd.readFileAlloc(io, full, a, .limited(256 << 20))) |there| {
            if (!std.mem.eql(u8, &sha256Hex(there), &h)) continue;
        } else |_| {
            try cwd.writeFile(io, .{ .sub_path = full, .data = bytes });
        }
        return .{ .path = try relative(a, base_dir, full), .sha256 = h };
    }
    return error.NameTaken;
}

/// `path` relative to `base_dir`, forward slashes. From `a`.
pub fn relative(a: Allocator, base_dir: []const u8, path: []const u8) ![]const u8 {
    if (base_dir.len == 0) return a.dupe(u8, path);
    const rel = std.fs.path.relativeAlloc(a, ".", null, base_dir, path) catch return a.dupe(u8, path);
    for (rel) |*c| if (c.* == '\\') {
        c.* = '/';
    };
    return rel;
}

test "kept bytes come back by hash, in either case" {
    const h = put("not really a png");
    try std.testing.expectEqualStrings("not really a png", get(&h).?);
    var up: [64]u8 = undefined;
    _ = std.ascii.upperString(&up, &h);
    try std.testing.expect(get(&up) != null);
    try std.testing.expect(get("") == null);
}
