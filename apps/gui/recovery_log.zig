//! The recovery log (Mnemopyx, 2026-12-13): a part's file changes only
//! when the user saves; until then, what was done since the last save is
//! kept in the work folder (`settings/work_folder.zig`), on this
//! computer's own disk, written off the drawing thread. If Graven ends
//! without closing, the next run finds the log and, when the user opens
//! that file, offers the changes back, but only if the file is exactly
//! the one the log was recorded against (its SHA-256): applying them to
//! anything modified since makes no sense.
//!
//! A log file, `<work>/instances/<this run>/<name>.log`:
//!
//!     "GNFLOG1\n"
//!     u32 path length, path (empty: an untitled part)
//!     [32]u8 the SHA-256 of the file it applies to (zeros: none)
//!     u64 where its bytes go in that file (all ones: they are a whole file)
//!     u64 bytes' length, the bytes (a segment of unsaved steps, or a file)
//!     [32]u8 the SHA-256 of everything before it
//!
//! Each is written beside itself and renamed over (the work folder is
//! local, where a rename holds). A run's folder is held by a lock while it
//! runs (`platform.Instance`); folders whose lock nobody holds were left by
//! a run that ended without closing, and their logs are moved to
//! `<work>/recovered/` at start.

const std = @import("std");
const dvui = @import("dvui");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const work_folder = @import("settings/work_folder.zig");

const history = layout.history;
const Sha256 = std.crypto.hash.sha2.Sha256;
const magic = "GNFLOG1\n";
const whole: u64 = std.math.maxInt(u64);

/// How often the log is brought up to date, in seconds (0: never), from
/// the settings (`files.recovery_seconds`).
pub var every_seconds: u32 = 2;

/// This run's folder in the work folder; null when it could not be had
/// (then there is no log, and Settings says why).
var instance: ?platform.Instance = null;

/// Why there is no log, for Settings.
pub var trouble: ?[]const u8 = null;

var started = false;

/// `start`, once: on the first frame, or when a file is opened before it.
pub fn ensureStarted() void {
    if (started) return;
    started = true;
    if (!@import("builtin").is_test) start();
}

/// What `app.tell` shows stays here (it keeps the slice).
var msg_buf: [1024]u8 = undefined;

/// The logs found at start, by the file they are for.
const Found = struct { path: []u8, log: []u8 };
var found: std.ArrayList(Found) = .empty;

/// The log the open recovery prompt came from: removed once answered.
pub var offered: ?[]u8 = null;

fn gpa() std.mem.Allocator {
    return std.heap.page_allocator;
}

/// At start: this run's folder, and what runs that ended without closing
/// left (moved to `recovered/`). Says what was found.
pub fn start() void {
    const io = dvui.io;
    const a = gpa();
    const work = a.dupe(u8, work_folder.path(a)) catch return;
    defer a.free(work);
    if (!work_folder.current().writable) {
        trouble = "The work folder cannot be written: there is no recovery log. Choose another in Settings › General.";
        return;
    }
    instance = platform.Instance.begin(io, a, work) catch {
        trouble = "Graven could not make its folder in the work folder: there is no recovery log.";
        return;
    };
    const recovered = std.fs.path.join(a, &.{ work, "recovered" }) catch return;
    defer a.free(recovered);
    _ = platform.makeFolder(io, recovered);
    // What runs that ended without closing left.
    const left = platform.leftInstances(io, a, work) catch &.{};
    defer {
        for (left) |p| a.free(p);
        a.free(left);
    }
    for (left) |dir_path| {
        moveLogs(dir_path, recovered);
        std.Io.Dir.cwd().deleteTree(io, dir_path) catch {};
    }
    index(recovered);
    if (found.items.len == 0) return;
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(a);
    for (found.items, 0..) |f, k| {
        if (k > 0) names.appendSlice(a, ", ") catch {};
        names.appendSlice(a, if (f.path.len > 0) std.fs.path.basename(f.path) else "an untitled part") catch {};
    }
    app.tell(std.fmt.bufPrint(&msg_buf, "Graven ended without saving changes to {s}. They are offered back when you open them. ", .{names.items}) catch "Graven ended without saving some changes: they are offered back when you open their files. ");
}

fn moveLogs(dir_path: []const u8, into: []const u8) void {
    const io = dvui.io;
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var into_dir = std.Io.Dir.cwd().openDir(io, into, .{}) catch return;
    defer into_dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".log")) continue;
        // A name of its own there: another run's may have the same.
        var r: [4]u8 = undefined;
        io.random(&r);
        var nb: [300]u8 = undefined;
        const to = std.fmt.bufPrint(&nb, "{s}-{s}", .{ std.fmt.bytesToHex(r, .lower), e.name }) catch continue;
        dir.rename(e.name, into_dir, to, io) catch {};
    }
}

/// Reads what `recovered/` holds into `found`. An untitled part's log
/// becomes a file there to open.
fn index(recovered: []const u8) void {
    const io = dvui.io;
    const a = gpa();
    var dir = std.Io.Dir.cwd().openDir(io, recovered, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".log")) continue;
        const full = std.fs.path.join(a, &.{ recovered, e.name }) catch continue;
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, full, a, .limited(1 << 30)) catch {
            a.free(full);
            continue;
        };
        defer a.free(bytes);
        const l = parse(bytes) orelse {
            a.free(full);
            continue;
        };
        if (l.path.len == 0) {
            // Untitled: a whole file, kept beside the logs to be opened.
            var nb: [300]u8 = undefined;
            const name = std.fmt.bufPrint(&nb, "{s}.gnf", .{e.name[0 .. e.name.len - 4]}) catch e.name;
            if (l.at == whole) dir.writeFile(io, .{ .sub_path = name, .data = l.bytes }) catch {};
            dir.deleteFile(io, e.name) catch {};
            a.free(full);
            app.tell(std.fmt.bufPrint(&msg_buf, "An untitled part's unsaved work is kept as {s} in the work folder's recovered folder: open it there. ", .{name}) catch "An untitled part's unsaved work was kept in the work folder. ");
            continue;
        }
        const path = a.dupe(u8, l.path) catch {
            a.free(full);
            continue;
        };
        found.append(a, .{ .path = path, .log = full }) catch {};
    }
}

const Log = struct { path: []const u8, base: [32]u8, at: u64, bytes: []const u8 };

fn parse(bytes: []const u8) ?Log {
    if (bytes.len < magic.len + 4 + 32 + 16 + 32 or !std.mem.eql(u8, bytes[0..magic.len], magic)) return null;
    const body = bytes[0 .. bytes.len - 32];
    var sum: [32]u8 = undefined;
    Sha256.hash(body, &sum, .{});
    if (!std.mem.eql(u8, &sum, bytes[bytes.len - 32 ..])) return null;
    var at: usize = magic.len;
    const pl = std.mem.readInt(u32, body[at..][0..4], .little);
    at += 4;
    if (at + pl + 32 + 16 > body.len) return null;
    const path = body[at .. at + pl];
    at += pl;
    const base = body[at..][0..32].*;
    at += 32;
    const where = std.mem.readInt(u64, body[at..][0..8], .little);
    at += 8;
    const n = std.mem.readInt(u64, body[at..][0..8], .little);
    at += 8;
    if (at + n != body.len) return null;
    return .{ .path = path, .base = base, .at = where, .bytes = body[at..] };
}

fn encode(a: std.mem.Allocator, path: []const u8, base: ?[32]u8, at: ?u64, bytes: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    try out.appendSlice(a, magic);
    var b4: [4]u8 = undefined;
    std.mem.writeInt(u32, &b4, @intCast(path.len), .little);
    try out.appendSlice(a, &b4);
    try out.appendSlice(a, path);
    try out.appendSlice(a, &(base orelse @as([32]u8, @splat(0))));
    var b8: [8]u8 = undefined;
    std.mem.writeInt(u64, &b8, at orelse whole, .little);
    try out.appendSlice(a, &b8);
    std.mem.writeInt(u64, &b8, bytes.len, .little);
    try out.appendSlice(a, &b8);
    try out.appendSlice(a, bytes);
    var sum: [32]u8 = undefined;
    Sha256.hash(out.items, &sum, .{});
    try out.appendSlice(a, &sum);
    return out.toOwnedSlice(a);
}

// The open part ----------------------------------------------------------------

/// The SHA-256 of `bytes`: what a log is recorded against.
pub fn hashOf(bytes: []const u8) [32]u8 {
    var sum: [32]u8 = undefined;
    Sha256.hash(bytes, &sum, .{});
    return sum;
}

/// What a log for file `bytes` is recorded against: an archive's entry
/// hashes (`archive.entriesKey`), else the whole file's SHA-256.
pub fn baseOf(bytes: []const u8) [32]u8 {
    return history.entriesKey(gpa(), bytes) orelse hashOf(bytes);
}

/// The file at `path` as it is now: the open part's base. (After an open,
/// a save, or anything else that wrote it.)
pub fn noteBase(path: []const u8) void {
    const a = gpa();
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, a, .limited(1 << 30)) catch {
        doc.log_base = null;
        return;
    };
    defer a.free(bytes);
    doc.log_base = baseOf(bytes);
}

/// The log's name for the open part: from its file's path, or a random
/// one an untitled part keeps.
fn nameFor(buf: []u8) []const u8 {
    if (doc.file_path) |p| {
        const h = hashOf(p);
        return std.fmt.bufPrint(buf, "{s}.log", .{std.fmt.bytesToHex(h[0..8].*, .lower)}) catch "part.log";
    }
    if (doc.log_name == null) {
        var r: [8]u8 = undefined;
        dvui.io.random(&r);
        doc.log_name = r;
    }
    return std.fmt.bufPrint(buf, "untitled-{s}.log", .{std.fmt.bytesToHex(doc.log_name.?, .lower)}) catch "untitled.log";
}

const State = doc.LogState;

fn stateNow() State {
    const m = doc.hist.mark();
    return .{ .len = m.len, .last = m.last, .redo = doc.hist.redo.items.len };
}

/// Each frame: when the open part has changed since its log was written
/// (and `every_seconds` have passed), the log is written again; when it
/// has nothing unsaved, its log goes.
pub fn tick(id: dvui.Id) void {
    // Once, on the first frame (the settings read, a window up).
    ensureStarted();
    if (instance == null or every_seconds == 0) return;
    if (app.canvas_prompt) return;
    const due = dvui.timerDone(id);
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, @intCast(@as(u64, every_seconds) * std.time.us_per_s));
    if (!due) return;
    const now = stateNow();
    if (doc.logged) |l| if (std.meta.eql(l, now)) return;
    var nb: [64]u8 = undefined;
    const name = nameFor(&nb);
    if (!doc.hist.isDirty()) {
        drop(name);
        doc.logged = now;
        return;
    }
    // What a save would add to the file as it was opened or last saved:
    // the steps since, or the whole file when it cannot be appended to.
    const fresh = doc.file_path == null or doc.log_base == null or doc.log_fresh;
    var w = history.prepareWrite(&doc.hist, doc.state.gpa, app.thisRun(), app.nowSeconds(), .autosave, fresh) catch return;
    defer w.deinit(doc.state.gpa);
    const path = doc.file_path orelse "";
    const bytes = encode(gpa(), path, if (path.len > 0) doc.log_base else null, w.at, w.bytes) catch return;
    if (!submit(name, bytes)) {
        gpa().free(bytes);
        return; // Busy: tried again at the next tick.
    }
    doc.logged = now;
}

/// The open part's log removed (saved, or its changes thrown away).
pub fn dropCurrent() void {
    var nb: [64]u8 = undefined;
    drop(nameFor(&nb));
    doc.logged = null;
}

fn drop(name: []const u8) void {
    const inst = instance orelse return;
    var dir = std.Io.Dir.cwd().openDir(dvui.io, inst.path, .{}) catch return;
    defer dir.close(dvui.io);
    dir.deleteFile(dvui.io, name) catch {};
}

/// At the end of a run that closed every part: its folder goes.
pub fn finish() void {
    if (instance) |*i| i.end(dvui.io, gpa());
    instance = null;
}

// Writing, off the drawing thread ------------------------------------------------

var busy: std.atomic.Value(bool) = .init(false);

/// Hands `bytes` (from `gpa()`, freed by the writer) to a thread that
/// writes them as log `name`. False when a write is still going.
fn submit(name: []const u8, bytes: []u8) bool {
    const inst = instance orelse return false;
    if (busy.swap(true, .acquire)) return false;
    const a = gpa();
    const dir = a.dupe(u8, inst.path) catch {
        busy.store(false, .release);
        return false;
    };
    const nm = a.dupe(u8, name) catch {
        a.free(dir);
        busy.store(false, .release);
        return false;
    };
    const t = std.Thread.spawn(.{}, writeLog, .{ dir, nm, bytes }) catch {
        a.free(dir);
        a.free(nm);
        busy.store(false, .release);
        return false;
    };
    t.detach();
    return true;
}

fn writeLog(dir_path: []u8, name: []u8, bytes: []u8) void {
    const io = dvui.io;
    const a = gpa();
    defer {
        a.free(dir_path);
        a.free(name);
        a.free(bytes);
        busy.store(false, .release);
    }
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{}) catch return;
    defer dir.close(io);
    var tb: [80]u8 = undefined;
    const tmp = std.fmt.bufPrint(&tb, "{s}.writing", .{name}) catch return;
    {
        var f = dir.createFile(io, tmp, .{}) catch return;
        defer f.close(io);
        f.writePositionalAll(io, bytes, 0) catch return;
        f.sync(io) catch {};
    }
    dir.rename(tmp, dir, name, io) catch {};
}

// Offered back ---------------------------------------------------------------

/// What opening `path` (read as `bytes`) should open: with a log left for
/// it, recorded against exactly these bytes, the file with the log's
/// steps after it as unsaved work (from `a`; `offered` set). A log
/// recorded against another version is set aside, and said so. Null:
/// `bytes` as they are.
pub fn recover(a: std.mem.Allocator, path: []const u8, bytes: []const u8) ?[]u8 {
    ensureStarted();
    const io = dvui.io;
    const k = for (found.items, 0..) |f, i| {
        if (std.mem.eql(u8, f.path, path)) break i;
    } else return null;
    const f = found.orderedRemove(k);
    defer gpa().free(f.path);
    const log_bytes = std.Io.Dir.cwd().readFileAlloc(io, f.log, gpa(), .limited(1 << 30)) catch {
        gpa().free(f.log);
        return null;
    };
    defer gpa().free(log_bytes);
    const l = parse(log_bytes) orelse {
        gpa().free(f.log);
        return null;
    };
    if (!std.mem.eql(u8, &l.base, &baseOf(bytes))) {
        setAside(f.log);
        app.tell("Unsaved changes were found for this file, recorded against an earlier version of it; the file has changed since, so they were not applied (kept in the work folder's set-aside folder). ");
        return null;
    }
    const out = if (l.at == whole) a.dupe(u8, l.bytes) catch return null else blk: {
        if (l.at > bytes.len) return null;
        const o = a.alloc(u8, l.at + l.bytes.len) catch return null;
        @memcpy(o[0..l.at], bytes[0..l.at]);
        @memcpy(o[l.at..], l.bytes);
        break :blk o;
    };
    if (offered) |o| gpa().free(o);
    offered = f.log;
    return out;
}

/// The offered log answered (kept or thrown away): it goes.
pub fn answered() void {
    const o = offered orelse return;
    std.Io.Dir.cwd().deleteFile(dvui.io, o) catch {};
    gpa().free(o);
    offered = null;
}

fn setAside(log_path: []u8) void {
    const io = dvui.io;
    const a = gpa();
    defer a.free(log_path);
    const work = work_folder.path(a);
    const aside = std.fs.path.join(a, &.{ work, "set-aside" }) catch return;
    defer a.free(aside);
    _ = platform.makeFolder(io, aside);
    const to = std.fs.path.join(a, &.{ aside, std.fs.path.basename(log_path) }) catch return;
    defer a.free(to);
    std.Io.Dir.cwd().rename(log_path, std.Io.Dir.cwd(), to, io) catch {};
}

test "a log reads back as written, and a changed byte fails it" {
    const a = std.testing.allocator;
    const base = hashOf("the file");
    const bytes = try encode(a, "/p/part.gnf", base, 8, "steps");
    defer a.free(bytes);
    const l = parse(bytes).?;
    try std.testing.expectEqualStrings("/p/part.gnf", l.path);
    try std.testing.expectEqual(base, l.base);
    try std.testing.expectEqual(8, l.at);
    try std.testing.expectEqualStrings("steps", l.bytes);
    bytes[magic.len + 6] ^= 1;
    try std.testing.expect(parse(bytes) == null);
}
