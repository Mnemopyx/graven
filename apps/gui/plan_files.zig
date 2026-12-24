//! A plan's files made and written, a job on a lane of its own (`lib/jobs`;
//! Mnemopyx, 2026-12-24: STEP goes to the background). It works from a copy
//! of the document, laid out again with faces of its own, so the document
//! may be edited, or another opened, while it goes on; what it writes is
//! the document as it was when asked.
//!
//! Each part's print as 3MF and STEP, a drawing for each operation that
//! cuts or engraves it, sheets and beds (`layout.produce.each`). Told to
//! stop, it leaves the files that are whole, and none that is not.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const occt3d = @import("graven_occt3d");

const ObjectId = layout.model.ObjectId;

pub const Lane = jobs.Lane(Work);

/// A 3D reference's file, for the beds that print it.
pub const Ref = struct { path: []const u8, up: layout.model.Up3d, scale: f64 };

pub const Work = struct {
    /// The names and paths below; the lane's gpa behind it.
    arena: std.heap.ArenaAllocator,
    plan: ObjectId,
    /// The document, its own copy; none once opened.
    doc: ?layout.native.Copy,
    setter: *layout.laid.Setter,
    start: []const layout.place.Handoff,
    /// The folder written to, which is there.
    dir: []const u8,
    /// By the document's 3D references; read by `mesh`, which may be called
    /// from any thread and keeps what it returns.
    refs: []const Ref = &.{},
    mesh: *const fn (r: Ref, tolerance: f64) ?layout.threemf.Mesh = noMesh,

    pub const name = "plan files";
    pub const order: jobs.Order = .all;

    pub const Result = struct {
        arena: std.heap.ArenaAllocator,
        plan: ObjectId,
        /// The plan's name, the folder.
        name: []const u8 = "",
        dir: []const u8 = "",
        files: usize = 0,
        bytes: u64 = 0,
        /// The last that could not be made.
        failed: ?[]const u8 = null,
        ns: u64 = 0,
    };

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        const gpa = t.host.gpa;
        const from = t.host.now(t.host.io);
        const stop: layout.place.Stop = .{ .ctx = t, .asked = jobs.Task.hook };
        try t.at("opening its copy of the document");
        var doc = w.doc.?;
        w.doc = null;
        const m = try doc.open();
        // (`lay` checks first of all, and lets the document go if need be.)
        t.doing.store("laying out the document", .monotonic);
        const laid = try w.setter.lay(m, w.start, stop);
        defer laid.deinit();

        var r: Result = .{ .arena = .init(gpa), .plan = w.plan };
        errdefer drop(&r);
        const plan = laid.model.plans.items[laid.model.planIndex(w.plan) orelse return error.NoPlan].*;
        r.name = try r.arena.allocator().dupe(u8, plan.name);
        r.dir = try r.arena.allocator().dupe(u8, w.dir);

        // One part's (or operation's) at a time is kept.
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        var writing: Writing = .{ .w = w, .t = t, .stop = stop, .r = &r, .scratch = &scratch };
        try t.at("making the plan's files");
        try layout.produce.each(&scratch, &laid.model, plan, laid.placed.items, w.setter.faces, &writing);
        r.ns = t.host.now(t.host.io) - from;
        return r;
    }

    pub fn deinit(w: *Work) void {
        if (w.doc) |*d| d.deinit();
        w.setter.letGo();
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        r.arena.deinit();
    }

    fn noMesh(_: Ref, _: f64) ?layout.threemf.Mesh {
        return null;
    }
};

/// What `produce.each` hands on, written.
const Writing = struct {
    w: *Work,
    t: *jobs.Task,
    stop: layout.place.Stop,
    r: *Work.Result,
    scratch: *std.heap.ArenaAllocator,

    pub const Error = std.mem.Allocator.Error || error{Canceled};

    pub fn check(x: *Writing) Error!void {
        try x.t.at("making the plan's files");
    }

    pub fn file(x: *Writing, f: layout.produce.File) Error!void {
        try x.t.at("writing the plan's files");
        const path = try std.fs.path.join(x.scratch.allocator(), &.{ x.w.dir, f.name });
        std.Io.Dir.cwd().writeFile(x.t.host.io, .{ .sub_path = path, .data = f.data }) catch return x.failed(f.name);
        x.r.files += 1;
        x.r.bytes += f.data.len;
    }

    /// A part's print as solids: STEP.
    pub fn solids(x: *Writing, slabs: []const layout.fab.Slab, part: []const u8, stem: []const u8) Error!void {
        const a = x.scratch.allocator();
        try x.t.at("writing a part as STEP");
        const path = try std.fmt.allocPrint(a, "{s}/{s}.step", .{ x.w.dir, stem });
        const bytes = occt3d.writeStep(x.t.host.gpa, a, x.t.host.io, slabs, part, path, x.stop) catch |err| switch (err) {
            error.Canceled, error.OutOfMemory => |e| return e,
            error.Occt => return x.failed(std.fs.path.basename(path)),
        };
        x.r.files += 1;
        x.r.bytes += bytes;
    }

    pub fn failed(x: *Writing, what: []const u8) Error!void {
        x.r.failed = try x.r.arena.allocator().dupe(u8, what);
    }

    pub fn references(x: *Writing, tolerance: f64) Error![]const ?layout.threemf.Mesh {
        const out = try x.scratch.allocator().alloc(?layout.threemf.Mesh, x.w.refs.len);
        for (x.w.refs, out) |r, *o| {
            try x.t.at("reading a 3D reference");
            o.* = x.w.mesh(r, tolerance);
        }
        return out;
    }
};
