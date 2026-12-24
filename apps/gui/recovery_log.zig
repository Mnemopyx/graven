//! The recovery log (Mnemopyx, 2026-12-13): a part's file changes only
//! when the user saves; until then, what was done since the last save is
//! kept in the work folder (`settings/work_folder.zig`), on this
//! computer's own disk, written in the background (`saver.zig`). If Graven ends
//! without closing, the next run finds the log and, when the user opens
//! that file, offers the changes back, but only if the file is exactly
//! the one the log was recorded against (its SHA-256): applying them to
//! anything modified since makes no sense.
//!
//! (`log_file.zig` is its form.)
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
const log_file = @import("log_file.zig");
const saver = @import("saver.zig");

const history = layout.history;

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

/// The logs of documents never saved, the latest first: listed on the start
/// screen (Mnemopyx, 2026-12-24).
pub const Untitled = struct {
    log: []u8,
    /// When it was last written, in seconds since 1970 (UTC).
    time: i64,
};
pub var untitled: std.ArrayList(Untitled) = .empty;

/// The log the open document came from: kept until a log of its own is
/// written, it is saved, or it is thrown away.
var from: ?struct { log: []u8, generation: u64 } = null;
/// The document the last log was asked for.
var log_of: u64 = 0;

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

/// Reads what `recovered/` holds into `found` and `untitled`.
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
        const l = log_file.parse(bytes) orelse {
            a.free(full);
            continue;
        };
        if (l.path.len == 0) {
            if (l.at != log_file.whole) {
                a.free(full);
                continue;
            }
            const time = if (dir.statFile(io, e.name, .{})) |st| st.mtime.toSeconds() else |_| 0;
            untitled.append(a, .{ .log = full, .time = time }) catch a.free(full);
            continue;
        }
        const path = a.dupe(u8, l.path) catch {
            a.free(full);
            continue;
        };
        found.append(a, .{ .path = path, .log = full }) catch {};
    }
    std.mem.sort(Untitled, untitled.items, {}, struct {
        fn later(_: void, x: Untitled, y: Untitled) bool {
            return x.time > y.time;
        }
    }.later);
}

/// The document file in untitled log `k`, from `a`; null when it cannot be
/// read.
pub fn untitledBytes(a: std.mem.Allocator, k: usize) ?[]u8 {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, untitled.items[k].log, gpa(), .limited(1 << 30)) catch return null;
    defer gpa().free(bytes);
    const l = log_file.parse(bytes) orelse return null;
    return a.dupe(u8, l.bytes) catch null;
}

/// Untitled log `k` is the open document from here on.
pub fn untitledOpened(k: usize) void {
    letGo(false);
    from = .{ .log = untitled.orderedRemove(k).log, .generation = doc.doc_generation };
}

/// A log asked for was written: what the open document came from is in it.
pub fn written() void {
    if (from) |f| if (f.generation == log_of) letGo(true);
}

fn letGo(delete: bool) void {
    const f = from orelse return;
    from = null;
    if (delete) std.Io.Dir.cwd().deleteFile(dvui.io, f.log) catch {};
    gpa().free(f.log);
}

// The open part ----------------------------------------------------------------

/// The file at `path` as it is now: the open part's base. (After an open,
/// a save, or anything else that wrote it.)
pub fn noteBase(path: []const u8) void {
    const a = gpa();
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, a, .limited(1 << 30)) catch {
        doc.log_base = null;
        return;
    };
    defer a.free(bytes);
    doc.log_base = log_file.baseOf(bytes);
}

/// The log's name for the open part: from its file's path, or a random
/// one an untitled part keeps.
fn nameFor(buf: []u8) []const u8 {
    if (doc.file_path) |p| {
        const h = log_file.hashOf(p);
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
    const inst = instance orelse return;
    if (every_seconds == 0) return;
    if (app.canvas_prompt) return;
    const due = dvui.timerDone(id);
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, @intCast(@as(u64, every_seconds) * std.time.us_per_s));
    if (!due) return;
    // A save, or the last log, is still being written: at the next tick.
    if (saver.busy()) return;
    const now = stateNow();
    if (doc.logged) |l| if (std.meta.eql(l, now)) return;
    var nb: [64]u8 = undefined;
    const name = nameFor(&nb);
    if (!doc.hist.isDirty()) {
        drop(name);
        doc.logged = now;
        return;
    }
    saver.log(inst.path, name) catch return;
    log_of = doc.doc_generation;
    doc.logged = now;
}

/// The open part's log removed (saved, or its changes thrown away).
pub fn dropCurrent() void {
    var nb: [64]u8 = undefined;
    drop(nameFor(&nb));
    doc.logged = null;
    if (from) |f| if (f.generation == doc.doc_generation) letGo(true);
}

/// (After whatever is being written, so a log on its way goes too.)
fn drop(name: []const u8) void {
    const inst = instance orelse return;
    saver.dropLog(inst.path, name) catch {};
}

/// At the end of a run that closed every part, the last write done
/// (`saver.busy`): its folder goes.
pub fn finish() void {
    if (instance) |*i| i.end(dvui.io, gpa());
    instance = null;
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
    const l = log_file.parse(log_bytes) orelse {
        gpa().free(f.log);
        return null;
    };
    if (!std.mem.eql(u8, &l.base, &log_file.baseOf(bytes))) {
        setAside(f.log);
        app.tell("Unsaved changes were found for this file, recorded against an earlier version of it; the file has changed since, so they were not applied (kept in the work folder's set-aside folder). ");
        return null;
    }
    // Logs are whole files (appended segments are no longer written).
    if (l.at != log_file.whole) return null;
    const out = a.dupe(u8, l.bytes) catch return null;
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

/// The offered log, for the file at `path`, not answered: offered again
/// when that is next opened.
pub fn unanswered(path: []const u8) void {
    const o = offered orelse return;
    offered = null;
    const own = gpa().dupe(u8, path) catch return;
    found.append(gpa(), .{ .path = own, .log = o }) catch {};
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
