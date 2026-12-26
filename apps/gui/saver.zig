//! Saving, the event thread's side (Mnemopyx, 2026-12-24: saving goes to
//! the background; `saving.zig` is the job): what is to be saved handed
//! over, and what came of it told. The document goes on being edited
//! meanwhile: what is saved is the document as it was when asked, and it
//! stays unsaved (`History.isDirty`) until the file is written.
//!
//! One save is under way at a time. Asked again before it is done, the
//! document is saved again after it, as it is then: what the file must be
//! for that is what the first wrote.

const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const off_thread = @import("off_thread.zig");
const saving = @import("saving.zig");
const recovery_log = @import("recovery_log.zig");
const canvas_run = @import("canvas/run.zig");
const work_folder = @import("settings/work_folder.zig");

const Allocator = std.mem.Allocator;

/// What follows a save, once it is done.
pub const Then = union(enum) {
    tell,
    /// The file it could not be saved to opened: this was the copy of mine
    /// made first.
    open: []const u8,
    /// Theirs was written over.
    wrote_over,
};

pub const Request = struct {
    path: []const u8,
    /// Over whatever is there, though changed elsewhere.
    force: bool = false,
    /// What is there copied here first.
    backup: ?[]const u8 = null,
    then: Then = .tell,
};

/// A request of its own.
const Asked = struct {
    arena: std.heap.ArenaAllocator,
    r: Request,

    fn init(r: Request) Allocator.Error!Asked {
        var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        return .{ .r = .{
            .path = try a.dupe(u8, r.path),
            .force = r.force,
            .backup = if (r.backup) |b| try a.dupe(u8, b) else null,
            .then = switch (r.then) {
                .open => |p| .{ .open = try a.dupe(u8, p) },
                else => r.then,
            },
        }, .arena = arena };
    }
};

const Under = struct {
    ticket: saving.Lane.Ticket,
    generation: u64,
    asked: Asked,
    /// To the file the document came from.
    same: bool,
    was_read_only: bool,
};

var lane: ?saving.Lane = null;
var under: ?Under = null;
/// To be saved once that is done.
var next: ?Asked = null;
/// A file to open once it is written.
var to_open: ?[]u8 = null;

/// Saves the document as it is now (or once the save under way is done).
/// Whether it will be: false when it could not be begun, and said.
pub fn save(r: Request) bool {
    const same = isFile(r.path);
    // A read-only file is never written over (the owner, 2026-12-04);
    // written under another name, the copy is writable.
    if (same and doc.hist.read_only) {
        app.tell("This file is read-only: save it under another name. ");
        return false;
    }
    const asked = Asked.init(r) catch return cannot();
    if (under != null) {
        if (next) |*n| n.arena.deinit();
        next = asked;
        return true;
    }
    begin(asked, same) catch return cannot();
    return true;
}

fn cannot() bool {
    app.tell("The document could not be made ready to write. ");
    return false;
}

fn isFile(path: []const u8) bool {
    return if (doc.file_path) |p| std.mem.eql(u8, p, path) else false;
}

/// (`asked` is let go when it fails.)
fn begin(asked: Asked, same: bool) !void {
    var mine = asked;
    errdefer mine.arena.deinit();
    const gpa = doc.state.gpa;
    try ready();
    // The views as they are, written with it.
    doc.hist.views = app.encodeViews();
    const work = blk: {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const what: saving.Save = .{
            .meta = .{
                .read_only = same and doc.hist.read_only,
                .title = try a.dupe(u8, doc.hist.title),
                .description = try a.dupe(u8, doc.hist.description),
            },
            .views = try a.dupe(u8, doc.hist.views),
            .path = try a.dupe(u8, mine.r.path),
            .work_folder = try a.dupe(u8, work_folder.path(a)),
            .opened = if (same and !mine.r.force) doc.log_base else null,
            .backup = if (mine.r.backup) |b| try a.dupe(u8, b) else null,
            // (A save that waited for another begins at any time, part way
            // through a drag too.)
            .doc = try layout.native.Copy.take(gpa, canvas_run.committed()),
        };
        break :blk saving.Work{ .arena = arena, .what = .{ .save = what } };
    };
    const ticket = try lane.?.post(work);
    under = .{ .ticket = ticket, .generation = doc.doc_generation, .asked = mine, .same = same, .was_read_only = doc.hist.read_only };
    doc.hist.saveBegun();
    app.tell("Saving. ");
}

fn ready() !void {
    if (lane == null) lane = .init(off_thread.host());
}

/// Whether the document as it stands is being saved, or is about to be:
/// nothing would be lost by waiting for it.
pub fn savingThis() bool {
    const u = under orelse return false;
    if (u.generation != doc.doc_generation) return false;
    if (next != null) return true;
    const s = doc.hist.saving orelse return false;
    return std.meta.eql(s, doc.hist.mark());
}

/// Whether that save is to `path`, and not one asked for besides.
pub fn savingThisTo(path: []const u8) bool {
    return next == null and savingThis() and std.mem.eql(u8, under.?.asked.r.path, path);
}

/// Whether a save, or the recovery log, is under way.
pub fn busy() bool {
    if (under != null) return true;
    return if (lane) |*l| l.busy() else false;
}

/// Whether a save is.
pub fn saves() bool {
    return under != null;
}

/// Whether `path` is being written: then it is opened once it is whole.
pub fn openLater(path: []const u8) bool {
    const u = under orelse return false;
    if (!std.mem.eql(u8, u.asked.r.path, path)) return false;
    const own = doc.state.gpa.dupe(u8, path) catch return false;
    if (to_open) |p| doc.state.gpa.free(p);
    to_open = own;
    return true;
}

/// Once a frame: what is done told.
pub fn take() void {
    const l = if (lane) |*l| l else return;
    while (l.take()) |d| {
        if (under != null and under.?.ticket == d.ticket) {
            var u = under.?;
            under = null;
            defer u.asked.arena.deinit();
            const saved: ?saving.Work.Saved = if (d.result) |r| r.save else |_| null;
            done(&u, saved);
            redraw.ask();
        } else if (d.result) |r| {
            if (r == .log) recovery_log.written();
        } else |_| {
            // A log that could not be written: tried again.
            doc.logged = null;
        }
    }
}

fn done(u: *Under, saved: ?saving.Work.Saved) void {
    const written = saved != null and saved.?.outcome == .saved;
    if (to_open) |p| if (std.mem.eql(u8, p, u.asked.r.path)) {
        to_open = null;
        defer doc.state.gpa.free(p);
        app.openDocument(p);
    };
    const name = std.fs.path.basename(u.asked.r.path);
    // The document it was of is closed: only a failure is worth saying.
    if (u.generation != doc.doc_generation) {
        if (next) |*n| n.arena.deinit();
        next = null;
        if (!written) app.sayFmt(.warning, "The save of {s}, closed since, did not reach its file. ", .{name});
        return;
    }
    if (!written) {
        doc.hist.saving = null;
        if (next) |*n| n.arena.deinit();
        next = null;
        const s = saved orelse {
            app.saveFailed();
            _ = cannot();
            return;
        };
        // (What was to follow the save waits for the user's choice.)
        if (s.outcome == .conflict) {
            app.contention = .save;
            return;
        }
        app.saveFailed();
        app.tell(switch (s.outcome) {
            .no_room => "There is not enough room there for the file: nothing was written. ",
            .no_stage => "The work folder could not hold the save, so nothing was written: check it in Settings › General. ",
            else => "The file could not be written there. The save is kept in the work folder and offered again when you open the file. ",
        });
        return;
    }
    // Saved: the history as it was when asked is the file's, and what the
    // recovery log is recorded against from now on is what was written.
    doc.hist.saveDone();
    doc.log_base = saved.?.base;
    recovery_log.dropCurrent();
    if (!u.same) doc.hist.read_only = false;
    app.setFilePath(u.asked.r.path);
    switch (u.asked.r.then) {
        .tell => app.tell(if (u.was_read_only and !u.same) "Saved as a writable copy. " else "Saved. "),
        .wrote_over => if (saved.?.backed_up)
            app.sayFmt(.info, "Written over it. Theirs is kept as {s}. ", .{std.fs.path.basename(u.asked.r.backup.?)})
        else
            app.tell("Written over it. "),
        .open => |theirs| {
            if (next) |*n| n.arena.deinit();
            next = null;
            // (Edited meanwhile: asked about, as when any file is left.)
            app.openDocumentSaying(theirs, std.fmt.allocPrint(dvui.currentWindow().arena(), "Opened theirs. Your version is saved as {s}. ", .{name}) catch null);
            return;
        },
    }
    if (next) |n| {
        next = null;
        begin(n, isFile(n.r.path)) catch {
            app.saveFailed();
            _ = cannot();
        };
        return;
    }
    app.afterSave();
}

/// The recovery log of the open document written as `name` in `dir`.
pub fn log(dir: []const u8, name: []const u8) !void {
    try ready();
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    const work = blk: {
        errdefer arena.deinit();
        const a = arena.allocator();
        const path = doc.file_path orelse "";
        const own_dir = try a.dupe(u8, dir);
        const own_name = try a.dupe(u8, name);
        const own_path = try a.dupe(u8, path);
        break :blk saving.Work{ .what = .{ .log = .{
            .history = try doc.hist.lend(),
            .dir = own_dir,
            .name = own_name,
            .path = own_path,
            .base = if (path.len > 0) doc.log_base else null,
            .writer = app.thisRun(),
            .time = app.nowSeconds(),
        } }, .arena = arena };
    };
    _ = try lane.?.post(work);
}

/// Log `name` in `dir` removed, after what is being written.
pub fn dropLog(dir: []const u8, name: []const u8) !void {
    try ready();
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    const work = blk: {
        errdefer arena.deinit();
        const a = arena.allocator();
        const own_dir = try a.dupe(u8, dir);
        const own_name = try a.dupe(u8, name);
        break :blk saving.Work{ .what = .{ .drop = .{ .dir = own_dir, .name = own_name } }, .arena = arena };
    };
    _ = try lane.?.post(work);
}

/// At the end, before the host it works on: what was asked for is written
/// first, waited for here (closing Graven waits for it frame by frame:
/// `busy`).
pub fn deinit() void {
    if (lane) |*l| {
        while (l.busy()) _ = l.takeWithin(std.time.ns_per_s);
        l.deinit();
    }
    lane = null;
    if (under) |*u| u.asked.arena.deinit();
    under = null;
    if (next) |*n| n.arena.deinit();
    next = null;
    if (to_open) |p| doc.state.gpa.free(p);
    to_open = null;
}
