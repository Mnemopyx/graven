//! Saving through the work folder (Mnemopyx, 2026-12-13, blueprint
//! "Saving"): the destination is treated as a blob store, where only whole
//! files written and read back can be relied on (a sync folder, a network
//! share, a card that fills up). So nothing is renamed or appended there:
//!
//!  1. The archive is written to `<work>/pending/<name>.gnf`, synced, read
//!     back and its SHA-256 checked; `<name>.dest` beside it names where it
//!     goes. Together they are a transfer pending.
//!  2. The destination as it is now must be the file this part was opened
//!     from (`log_file.baseOf`): otherwise someone else changed it, and it is not
//!     overwritten (`conflict`).
//!  3. It must have room: the new size against the old file's size and the
//!     space free there.
//!  4. The destination is overwritten, synced, read back and checked.
//!  5. Only then does the pending transfer go.
//!
//! A transfer cut off (a crash, the medium removed) leaves the staged copy
//! whole; opening that file again offers to finish it (`pendingFor`).
//!
//! It waits for the disk: a job's to call (`saving.zig`), but for the
//! choices about a pending transfer when a file is opened.

const std = @import("std");
const platform = @import("graven_platform");

const Sha256 = std.crypto.hash.sha2.Sha256;

fn gpa() std.mem.Allocator {
    return std.heap.page_allocator;
}

pub fn hashOf(bytes: []const u8) [32]u8 {
    var h: [32]u8 = undefined;
    Sha256.hash(bytes, &h, .{});
    return h;
}

pub const Outcome = enum {
    /// Written and checked.
    saved,
    /// The destination was changed by someone else since it was opened
    /// (or last saved): not written. The staged copy is dropped.
    conflict,
    /// Not enough room at the destination: nothing there was touched.
    no_room,
    /// The work folder could not hold the staged copy: nothing written.
    no_stage,
    /// Writing the destination failed, or it did not read back the same;
    /// the staged copy is kept, pending, to finish later.
    transfer_failed,
};

/// The pending transfer's name for destination `path` (its path's hash).
fn stageName(buf: []u8, path: []const u8) []const u8 {
    const h = hashOf(path);
    return std.fmt.bufPrint(buf, "{s}", .{std.fmt.bytesToHex(h[0..8].*, .lower)}) catch "part";
}

fn pendingDir(io: std.Io, a: std.mem.Allocator, work: []const u8) ?[]u8 {
    const dir = std.fs.path.join(a, &.{ work, "pending" }) catch return null;
    if (!platform.makeFolder(io, dir)) {
        a.free(dir);
        return null;
    }
    return dir;
}

/// Reads the file at `path` whole; null when it is not there (or cannot
/// be read: `unreadable` says which).
fn readAll(io: std.Io, a: std.mem.Allocator, path: []const u8, unreadable: *bool) ?[]u8 {
    unreadable.* = false;
    return std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 31)) catch |err| {
        unreadable.* = err != error.FileNotFound;
        return null;
    };
}

/// Writes `bytes` over the file at `path` (made when missing), synced.
fn overwrite(io: std.Io, path: []const u8, bytes: []const u8) bool {
    const f = std.Io.Dir.cwd().createFile(io, path, .{ .truncate = true }) catch return false;
    defer f.close(io);
    f.writePositionalAll(io, bytes, 0) catch return false;
    f.sync(io) catch return false;
    return true;
}

/// Whether the file at `path` now holds exactly what hashes to `want`.
fn readsBack(io: std.Io, path: []const u8, want: [32]u8) bool {
    var bad = false;
    const back = readAll(io, gpa(), path, &bad) orelse return false;
    defer gpa().free(back);
    return std.mem.eql(u8, &hashOf(back), &want);
}

/// Saves `bytes` to `path` through work folder `work`. `opened` is
/// what `keyOf` made of the file as this part last read or wrote it (null:
/// a new file, or Save As: whatever is there is replaced, as the user
/// chose).
pub fn save(io: std.Io, work: []const u8, path: []const u8, bytes: []const u8, opened: ?[32]u8, keyOf: *const fn (bytes: []const u8) [32]u8) Outcome {
    const a = gpa();
    const want = hashOf(bytes);
    // 1. Staged and checked.
    const dir = pendingDir(io, a, work) orelse return .no_stage;
    defer a.free(dir);
    var nb: [32]u8 = undefined;
    const name = stageName(&nb, path);
    const staged = std.fmt.allocPrint(a, "{s}/{s}.gnf", .{ dir, name }) catch return .no_stage;
    defer a.free(staged);
    const dest_note = std.fmt.allocPrint(a, "{s}/{s}.dest", .{ dir, name }) catch return .no_stage;
    defer a.free(dest_note);
    if (!overwrite(io, staged, bytes) or !readsBack(io, staged, want) or !overwrite(io, dest_note, path)) {
        drop(io, staged, dest_note);
        return .no_stage;
    }
    // 2. The destination is still the file this part came from.
    var unreadable = false;
    const there = readAll(io, a, path, &unreadable);
    defer if (there) |t| a.free(t);
    if (opened) |o| {
        const same = if (there) |t| std.mem.eql(u8, &keyOf(t), &o) else !unreadable;
        if (!same) {
            drop(io, staged, dest_note);
            return .conflict;
        }
    }
    // 3. Room for it there.
    const old_len: u64 = if (there) |t| t.len else 0;
    if (platform.folderStorage(std.fs.path.dirname(path) orelse ".").free) |free| {
        if (bytes.len > free + old_len) {
            drop(io, staged, dest_note);
            return .no_room;
        }
    }
    // 4. Overwritten, read back.
    if (!overwrite(io, path, bytes) or !readsBack(io, path, want)) return .transfer_failed;
    // 5. Done.
    drop(io, staged, dest_note);
    return .saved;
}

fn drop(io: std.Io, staged: []const u8, dest_note: []const u8) void {
    std.Io.Dir.cwd().deleteFile(io, staged) catch {};
    std.Io.Dir.cwd().deleteFile(io, dest_note) catch {};
}

/// A transfer left pending for `path`: the staged archive's bytes (from
/// `a`), else null.
pub fn pendingFor(io: std.Io, work: []const u8, a: std.mem.Allocator, path: []const u8) ?[]u8 {
    const dir = pendingDir(io, gpa(), work) orelse return null;
    defer gpa().free(dir);
    var nb: [32]u8 = undefined;
    const name = stageName(&nb, path);
    var pb: [4096]u8 = undefined;
    const note = std.fmt.bufPrint(&pb, "{s}/{s}.dest", .{ dir, name }) catch return null;
    var bad = false;
    const dest = readAll(io, gpa(), note, &bad) orelse return null;
    defer gpa().free(dest);
    if (!std.mem.eql(u8, dest, path)) return null;
    const staged = std.fmt.bufPrint(&pb, "{s}/{s}.gnf", .{ dir, name }) catch return null;
    return readAll(io, a, staged, &bad);
}

/// Finishes the transfer pending for `path`: its staged bytes written
/// there and checked, then the transfer dropped.
pub fn finishPending(io: std.Io, work: []const u8, path: []const u8) bool {
    const a = gpa();
    const bytes = pendingFor(io, work, a, path) orelse return false;
    defer a.free(bytes);
    if (!overwrite(io, path, bytes) or !readsBack(io, path, hashOf(bytes))) return false;
    dropPending(io, work, path);
    return true;
}

/// Forgets the transfer pending for `path`.
pub fn dropPending(io: std.Io, work: []const u8, path: []const u8) void {
    const a = gpa();
    const dir = pendingDir(io, a, work) orelse return;
    defer a.free(dir);
    var nb: [32]u8 = undefined;
    const name = stageName(&nb, path);
    var b1: [4096]u8 = undefined;
    var b2: [4096]u8 = undefined;
    drop(io, std.fmt.bufPrint(&b1, "{s}/{s}.gnf", .{ dir, name }) catch return, std.fmt.bufPrint(&b2, "{s}/{s}.dest", .{ dir, name }) catch return);
}
