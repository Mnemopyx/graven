//! What is written of the open document, a job on one lane (`lib/jobs`): a
//! save, the recovery log, a log's removal. They are done in the order
//! asked, so a log never comes after the save that made it stale.
//! `saver.zig` is the event thread's side.
//!
//! None is given up once it writes a file: told to stop, a save ends before
//! it stages its copy, or not at all.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const staged_save = @import("staged_save.zig");
const log_file = @import("log_file.zig");

const history = layout.history;
const Allocator = std.mem.Allocator;

pub const Lane = jobs.Lane(Work);

/// The document written as its file, through the work folder.
pub const Save = struct {
    /// Its own copy; none once opened.
    doc: ?layout.native.Copy,
    meta: layout.native.archive.Written,
    views: []const u8,
    path: []const u8,
    work_folder: []const u8,
    /// `log_file.baseOf` the file as this part last read or wrote it; null:
    /// whatever is there is written over.
    opened: ?[32]u8,
    /// What is there now is copied here first.
    backup: ?[]const u8,
};

/// The history written as a recovery log.
pub const Log = struct {
    history: history.History.Loan,
    dir: []const u8,
    name: []const u8,
    /// The document's file, and what `log_file.baseOf` made of it.
    path: []const u8,
    base: ?[32]u8,
    writer: history.Writer,
    time: i64,
};

pub const Drop = struct { dir: []const u8, name: []const u8 };

pub const Work = struct {
    /// The names and paths below; the lane's gpa behind it.
    arena: std.heap.ArenaAllocator,
    what: union(enum) { save: Save, log: Log, drop: Drop },

    pub const name = "saving";
    pub const order: jobs.Order = .all;

    pub const Saved = struct {
        outcome: staged_save.Outcome,
        /// `log_file.baseOf` what was written.
        base: [32]u8,
        backed_up: bool,
    };

    pub const Result = union(enum) { save: Saved, log, drop };

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        const io = t.host.io;
        switch (w.what) {
            .save => |*s| return .{ .save = try save(s, t) },
            .log => |*l| {
                const gpa = t.host.gpa;
                try t.at("encoding the recovery log");
                // The document as a whole file of segments: the checkpoint it
                // was opened or last saved with, and every step since.
                const steps = try history.prepareWrite(&l.history.h, gpa, l.writer, l.time, .autosave);
                defer gpa.free(steps);
                try t.check();
                const bytes = try log_file.encode(gpa, l.path, l.base, steps);
                defer gpa.free(bytes);
                try t.at("writing the recovery log");
                try log_file.write(io, l.dir, l.name, bytes);
                return .log;
            },
            .drop => |d| {
                var dir = std.Io.Dir.cwd().openDir(io, d.dir, .{}) catch return .drop;
                defer dir.close(io);
                dir.deleteFile(io, d.name) catch {};
                return .drop;
            },
        }
    }

    fn save(s: *Save, t: *jobs.Task) !Saved {
        const io = t.host.io;
        const gpa = t.host.gpa;
        try t.at("opening its copy of the document");
        var copy = s.doc.?;
        s.doc = null;
        var m = try copy.open();
        defer m.deinit();
        try t.at("encoding the document");
        const bytes = try layout.native.archive.write(gpa, &m, s.meta, s.views);
        defer gpa.free(bytes);
        const base = log_file.baseOf(bytes);
        // From here on it goes through.
        try t.at("writing the document's file");
        const dir = std.Io.Dir.cwd();
        if (std.fs.path.dirname(s.path)) |d| dir.createDirPath(io, d) catch {};
        const backed_up = if (s.backup) |b| if (dir.copyFile(s.path, dir, b, io, .{})) true else |_| false else false;
        return .{ .outcome = staged_save.save(io, s.work_folder, s.path, bytes, s.opened, log_file.baseOf), .base = base, .backed_up = backed_up };
    }

    pub fn deinit(w: *Work) void {
        switch (w.what) {
            .save => |*s| if (s.doc) |*d| d.deinit(),
            .log => |*l| l.history.deinit(),
            .drop => {},
        }
        w.arena.deinit();
    }

    pub fn drop(_: *Result) void {}
};
