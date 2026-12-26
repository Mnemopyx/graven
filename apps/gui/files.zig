//! Files read and written off the event thread (`lib/jobs`): the one way
//! the GUI imports, opens and exports (Mnemopyx, 2026-12-26: more on the
//! common frameworks). The event thread says what is wanted and shows what
//! came of it; the disk, and working out what a file says or is to say, are
//! the job's. A new one is a struct:
//!
//!     const Figure = struct {
//!         name: []const u8,                      // what it is to do (copied)
//!         pub const Got = layout.svg.Result;
//!         pub fn read(w: *Figure, j: *Job) !Got  // on the lane: `j.bytes`, `j.refuse`
//!         pub fn give(w: *Figure, j: *Job, got: Got) void   // on the event thread
//!     };
//!     files.read(Figure, path, .{ .name = … });
//!
//!     const Table = struct {
//!         from: files.Document,                  // the document as it was when asked
//!         pub fn make(w: *Table, j: *Job) ![]const u8       // on the lane
//!         pub fn done(w: *Table, j: *Job) void   // on the event thread: written
//!         pub fn deinit(w: *Table) void
//!     };
//!     files.write(Table, path, .{ .from = try .take() });
//!
//! What a job allocates from `j.a` lasts until it has been given. What was
//! read is for the document it was asked for: with another open by then it
//! is let go, and said (`pub const any_document = true;` for what is not for
//! one). Nothing is given while something is being tried on the canvas.
//!
//! Files are read by one lane and written by another, each in the order
//! asked: an import does not wait for a long export. What `make` gives is
//! written beside its place first and moved there whole (`write` in its
//! place writes the file itself: a part's own staged save, OCCT's files);
//! Graven waits for it before it quits.
//!
//! `lib/jobs/files_test.zig` refuses other reading and writing in the GUI's sources.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const app = @import("main.zig");
const doc = @import("doc.zig");
const redraw = @import("redraw.zig");
const off_thread = @import("off_thread.zig");
const canvas_run = @import("canvas/run.zig");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

/// A file being read or written: what a job works with, and what its
/// answer is given with.
pub const Job = struct {
    /// Lasts until the answer has been given.
    a: Allocator,
    /// Its own copy.
    path: []const u8,
    /// The lane's, while it works; no use to the event thread.
    t: *jobs.Task = undefined,
    /// Why there is no answer.
    why: ?[]const u8 = null,
    /// What was written, bytes, and how long it all took.
    size: u64 = 0,
    ns: u64 = 0,

    /// The most read or written between two checks.
    const piece = 1 << 20;

    pub fn base(j: *const Job) []const u8 {
        return std.fs.path.basename(j.path);
    }

    pub fn stem(j: *const Job) []const u8 {
        return std.fs.path.stem(j.path);
    }

    pub fn io(j: *const Job) std.Io {
        return j.t.host.io;
    }

    /// The end of it, `text` told in its place (a literal, or from `a`).
    pub fn refuse(j: *Job, text: []const u8) error{Refused} {
        j.why = text;
        return error.Refused;
    }

    /// The whole of its file, of at most `limit` bytes.
    pub fn bytes(j: *Job, limit: usize) ![]u8 {
        return j.bytesOf(j.path, limit);
    }

    pub fn bytesOf(j: *Job, path: []const u8, limit: usize) ![]u8 {
        try j.t.at("reading a file");
        const f = try Dir.cwd().openFile(j.io(), path, .{});
        defer f.close(j.io());
        const st = try f.stat(j.io());
        if (st.kind == .directory) return error.IsDir;
        if (st.size > limit) return error.TooBig;
        // (A file being written to, or one of no size of its own, may hold
        // more than it said.)
        var out: std.ArrayList(u8) = .empty;
        try out.ensureTotalCapacityPrecise(j.a, @intCast(st.size + 1));
        while (true) {
            try j.t.at("reading a file");
            if (out.items.len > limit) return error.TooBig;
            try out.ensureUnusedCapacity(j.a, 1);
            const room = out.unusedCapacitySlice();
            const n = try f.readPositionalAll(j.io(), room[0..@min(room.len, piece)], out.items.len);
            if (n == 0) return out.items;
            out.items.len += n;
        }
    }

    /// `data` written as the file at `path`, whole or not at all.
    pub fn put(j: *Job, path: []const u8, data: []const u8) !void {
        try j.t.at("writing a file");
        var f = try Dir.cwd().createFileAtomic(j.io(), path, .{ .replace = true, .make_path = true });
        defer f.deinit(j.io());
        var at: usize = 0;
        while (at < data.len) {
            const n = @min(piece, data.len - at);
            try f.file.writePositionalAll(j.io(), data[at..][0..n], at);
            at += n;
            try j.t.at("writing a file");
        }
        try f.replace(j.io());
        j.size += data.len;
    }

    fn unread(j: *const Job, err: anyerror) []const u8 {
        return j.why orelse switch (err) {
            error.OutOfMemory => "There is not enough memory to read that file. ",
            error.TooBig => "That file is too big for Graven to read. ",
            else => "That file could not be read. ",
        };
    }

    fn unwritten(j: *const Job, err: anyerror) []const u8 {
        return j.why orelse switch (err) {
            error.OutOfMemory => "There is not enough memory to write that file. ",
            error.NoSpaceLeft => "There is not enough room there for the file: nothing was written. ",
            else => "That file could not be written. ",
        };
    }
};

/// The document as it was when asked, for what is written from it.
pub const Document = struct {
    copy: ?layout.native.Copy,
    m: layout.Model = undefined,
    failed: bool = false,

    pub fn take() !Document {
        canvas_run.settle();
        return .{ .copy = try .take(doc.state.gpa, &doc.state.model) };
    }

    /// On the job's thread, once.
    pub fn open(d: *Document) !*layout.Model {
        var c = d.copy.?;
        d.copy = null;
        d.m = c.open() catch |err| {
            d.failed = true;
            return err;
        };
        return &d.m;
    }

    pub fn deinit(d: *Document) void {
        if (d.copy) |*c| c.deinit() else if (!d.failed) d.m.deinit();
    }
};

// The lanes ------------------------------------------------------------------

/// Either kind, its type gone.
const Any = struct {
    job: Job,
    arena: std.heap.ArenaAllocator,
    /// The document it was asked for.
    generation: u64,
    run: *const fn (*Any) anyerror!void,
    give: *const fn (*Any, ?anyerror) void,
    /// What `run` made and nobody took goes with the rest.
    free: *const fn (*Any) void,
    any_document: bool,
    failed: ?anyerror = null,
};

const Work = struct {
    any: ?*Any,

    pub const name = "a file";
    pub const order: jobs.Order = .all;
    pub const Result = *Any;

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        const x = w.any.?;
        const from = t.host.now(t.host.io);
        x.job.t = t;
        x.run(x) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            x.failed = err;
        };
        x.job.ns = t.host.now(t.host.io) - from;
        w.any = null;
        return x;
    }

    pub fn deinit(w: *Work) void {
        if (w.any) |x| x.free(x);
    }

    pub fn drop(r: *Result) void {
        r.*.free(r.*);
    }
};

const Lane = jobs.Lane(Work);
/// One lane, and how many of its files are not given yet.
const Side = struct { lane: ?Lane = null, pending: usize = 0 };
var reads: Side = .{};
var writes: Side = .{};

/// Reads the file at `path` as `R` does, `how` what it is to do (its own
/// `[]const u8` fields are copied; it is let go with its `deinit`, if any).
pub fn read(comptime R: type, path: []const u8, how: R) void {
    const S = struct {
        any: Any,
        w: R,
        got: ?R.Got = null,

        fn of(x: *Any) *@This() {
            return @alignCast(@fieldParentPtr("any", x));
        }
        fn run(x: *Any) anyerror!void {
            const s = of(x);
            s.got = try s.w.read(&x.job);
        }
        fn give(x: *Any, err: ?anyerror) void {
            const s = of(x);
            if (err) |e| {
                const why = x.job.unread(e);
                return if (@hasDecl(R, "refused")) s.w.refused(&x.job, why) else app.tell(why);
            }
            const got = s.got.?;
            s.got = null;
            s.w.give(&x.job, got);
        }
        fn free(x: *Any) void {
            const s = of(x);
            if (@hasDecl(R, "drop")) if (s.got) |*g| R.drop(g);
            if (@hasDecl(R, "deinit")) s.w.deinit();
            var arena = x.arena;
            arena.deinit();
        }
    };
    begin(S, R, &reads, path, how, @hasDecl(R, "any_document"), .{ "That file could not be read. ", "Reading {s}. " });
}

/// Writes the file at `path` as `W` makes it: `make`, the bytes; or
/// `write`, which writes it itself.
pub fn write(comptime W: type, path: []const u8, how: W) void {
    const S = struct {
        any: Any,
        w: W,

        fn of(x: *Any) *@This() {
            return @alignCast(@fieldParentPtr("any", x));
        }
        fn run(x: *Any) anyerror!void {
            const s = of(x);
            if (@hasDecl(W, "make"))
                try x.job.put(x.job.path, try s.w.make(&x.job))
            else
                try s.w.write(&x.job);
        }
        fn give(x: *Any, err: ?anyerror) void {
            if (err) |e| return app.say(.warning, x.job.unwritten(e));
            of(x).w.done(&x.job);
        }
        fn free(x: *Any) void {
            if (@hasDecl(W, "deinit")) of(x).w.deinit();
            var arena = x.arena;
            arena.deinit();
        }
    };
    begin(S, W, &writes, path, how, true, .{ "That file could not be written. ", "Writing {s}. " });
}

fn begin(comptime S: type, comptime T: type, side: *Side, path: []const u8, how: T, any_document: bool, comptime said: [2][]const u8) void {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    const s = made: {
        const a = arena.allocator();
        const s = a.create(S) catch break :made null;
        s.* = .{ .w = how, .any = undefined };
        const own = a.dupe(u8, path) catch break :made null;
        inline for (@typeInfo(T).@"struct".field_names, @typeInfo(T).@"struct".field_types) |n, F| {
            if (F == []const u8) @field(s.w, n) = a.dupe(u8, @field(how, n)) catch break :made null;
        }
        s.any = .{
            .job = .{ .a = undefined, .path = own },
            .arena = arena,
            .generation = doc.doc_generation,
            .run = S.run,
            .give = S.give,
            .free = S.free,
            .any_document = any_document,
        };
        s.any.job.a = s.any.arena.allocator();
        break :made s;
    } orelse {
        var w = how;
        if (@hasDecl(T, "deinit")) w.deinit();
        arena.deinit();
        return app.tell(said[0]);
    };
    if (side.lane == null) side.lane = .init(off_thread.host());
    const l = &side.lane.?;
    // (The lane lets it go when it cannot be posted.)
    _ = l.post(.{ .any = &s.any }) catch return app.tell(said[0]);
    side.pending += 1;
    // A small file is done at once: a quarter of a frame at most.
    if (!canvas_run.trying()) while (l.takeWithin(off_thread.host().limit_ns / 4)) |d| give(side, d);
    if (side.pending > 0) app.sayFmt(.info, said[1], .{std.fs.path.basename(path)});
}

fn give(side: *Side, d: Lane.Done) void {
    side.pending -= 1;
    const x = d.result catch return;
    defer x.free(x);
    if (x.failed == null and !x.any_document and x.generation != doc.doc_generation) {
        app.sayFmt(.warning, "{s} was read for a document that is no longer open: it was not used. ", .{x.job.base()});
        return;
    }
    x.give(x, x.failed);
    redraw.ask();
}

/// Once a frame: what is done given.
pub fn take() void {
    if (canvas_run.trying()) return;
    for ([_]*Side{ &reads, &writes }) |x| if (x.lane) |*l| while (l.take()) |d| give(x, d);
}

/// Whether a file is being read or written, or is still to be given.
pub fn busy() bool {
    return reads.pending + writes.pending > 0;
}

/// Whether one is being written: Graven quits after it.
pub fn writing() bool {
    return writes.pending > 0;
}

/// Everything asked for done and given, here and now. Only for what no
/// person waits at: what the environment asks for at start (`GRAVEN_…`),
/// and tests.
pub fn finish() void {
    for ([_]*Side{ &reads, &writes }) |x| while (x.pending > 0) {
        if (x.lane.?.takeWithin(std.time.ns_per_s)) |d| give(x, d);
    };
}

/// At the end, before the host they work on: what is being written is
/// finished, what is being read is not.
pub fn deinit() void {
    if (writes.lane) |*l| while (l.busy()) {
        if (l.takeWithin(std.time.ns_per_s)) |d| if (d.result) |x| x.free(x) else |_| {};
    };
    for ([_]*Side{ &reads, &writes }) |x| {
        if (x.lane) |*l| l.deinit();
        x.* = .{};
    }
}

/// Where what was imported came from, for the document: its file, relative
/// to the document's folder, its hash, and when; null when it has no place.
pub fn sourceOf(a: Allocator, path: []const u8, sha256: []const u8) ?layout.model.FlowSource {
    const abs = std.fs.path.resolve(a, &.{path}) catch path;
    const dir: ?[]const u8 = if (doc.file_path) |fp| std.fs.path.dirname(std.fs.path.resolve(a, &.{fp}) catch fp) else null;
    const uri = layout.import.sourceUri(a, abs, dir) catch return null;
    return if (uri.len == 0) null else .{ .uri = uri, .sha256 = sha256, .imported = app.nowSeconds() };
}
