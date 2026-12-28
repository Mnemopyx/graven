//! A plan's files (or one panel's 3MF) made and written, a job on a lane of its own (`lib/jobs`;
//! Mnemopyx, 2026-12-24: STEP goes to the background). The document may be
//! edited, or another opened, while it goes on; what it writes is the
//! document as it was when asked.
//!
//! It is handed the canvas's layout as shown (`layout.laid.Laid.hold`), with
//! the copy of the document that was laid out: neither ever changes, so the
//! event thread copies nothing and nothing waits. From it the job first
//! copies what the prints need, their outlines, heights and colours
//! (Mnemopyx, 2026-12-26; `layout.produce.printsOf`); each part's 3MF and
//! STEP are made from those alone. When the plan makes nothing else, the
//! layout is let go before the first is written; the rest (a drawing for
//! each operation that cuts or engraves a part, sheets and beds:
//! `layout.produce.each`) is made from it, before the prints. Told to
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
    /// Or, with `panel_path`, the panel that is written there as 3MF.
    plan: ObjectId,
    panel_path: ?[]const u8 = null,
    /// The document laid out, held; none once let go.
    laid: ?*layout.laid.Laid,
    /// The folder written to, which is there.
    dir: []const u8,
    /// By the document's 3D references; read by `mesh`, which may be called
    /// from any thread and keeps what it returns.
    refs: []const Ref = &.{},
    /// The generated objects the plan prints.
    objects: []const layout.produce.PrintedMesh = &.{},
    mesh: *const fn (r: Ref, tolerance: f64) ?layout.threemf.Mesh = noMesh,

    pub const name = "plan files";
    pub const order: jobs.Order = .all;

    pub const Result = struct {
        arena: std.heap.ArenaAllocator,
        plan: ObjectId,
        /// One panel's 3MF, not a plan's files.
        panel: bool = false,
        /// The plan's name, the folder. (One panel's: its file's.)
        name: []const u8 = "",
        dir: []const u8 = "",
        files: usize = 0,
        bytes: u64 = 0,
        /// The last that could not be made.
        failed: ?[]const u8 = null,
        /// The last print whose edges could not be rounded.
        square: ?[]const u8 = null,
        ns: u64 = 0,
    };

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        const gpa = t.host.gpa;
        const from = t.host.now(t.host.io);
        const stop: layout.place.Stop = .{ .ctx = t, .asked = jobs.Task.hook };
        var r: Result = .{ .arena = .init(gpa), .plan = w.plan };
        errdefer drop(&r);
        r.dir = try r.arena.allocator().dupe(u8, w.dir);

        // One part's (or operation's) at a time is kept.
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        var writing: Writing = .{ .w = w, .t = t, .stop = stop, .r = &r, .scratch = &scratch, .rounding = .{ .gpa = gpa, .stop = stop } };
        if (w.panel_path) |path| {
            try w.onePanel(&writing, path);
            r.ns = t.host.now(t.host.io) - from;
            return r;
        }
        // What the prints are made from: all of it the job's own.
        var own: std.heap.ArenaAllocator = .init(gpa);
        defer own.deinit();
        const got = try w.fromLaid(t, own.allocator(), &scratch, &writing);
        try layout.produce.eachPrint(&scratch, got.prints, &writing);
        for (w.objects) |o| {
            defer _ = scratch.reset(.retain_capacity);
            try writing.check();
            const f = layout.produce.objectFile(scratch.allocator(), o, got.meta) catch |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                try writing.failed(o.name);
                continue;
            };
            try writing.file(f);
        }
        r.ns = t.host.now(t.host.io) - from;
        return r;
    }

    fn onePanel(w: *Work, writing: *Writing, path: []const u8) !void {
        const gpa = writing.t.host.gpa;
        const laid = w.laid.?;
        writing.r.panel = true;
        writing.r.name = try writing.r.arena.allocator().dupe(u8, std.fs.path.basename(path));
        try writing.t.at("making a panel's 3MF");
        const faces = try laid.ownFaces(gpa);
        defer layout.laid.freeFaces(gpa, faces);
        const m = &laid.model;
        const panel = m.panelIndex(w.plan) orelse return error.NoPanel;
        const placed = &laid.placed.items[m.parentSlot(.{ .panel = panel })];
        var f = layout.produce.panel3mf(writing.scratch.allocator(), m, panel, placed, faces, .bottom, writing.rounder()) catch |err| {
            try writing.t.at("making a panel's 3MF");
            return err;
        };
        f.name = std.fs.path.basename(path);
        try writing.file(f);
    }

    /// All that needs the layout, which is then let go: the prints copied
    /// out of it into `a`, and the files made from it written.
    fn fromLaid(w: *Work, t: *jobs.Task, a: std.mem.Allocator, scratch: *std.heap.ArenaAllocator, writing: *Writing) !struct { prints: []const layout.produce.Print, meta: layout.threemf.Meta } {
        const gpa = t.host.gpa;
        const laid = w.laid.?;
        defer {
            laid.release();
            w.laid = null;
        }
        try t.at("copying what the prints are made from");
        const faces = try laid.ownFaces(gpa);
        defer layout.laid.freeFaces(gpa, faces);
        const m = &laid.model;
        const plan = m.plans.items[m.planIndex(w.plan) orelse return error.NoPlan].*;
        writing.r.name = try writing.r.arena.allocator().dupe(u8, plan.name);
        const prints = try layout.produce.printsOf(gpa, a, m, plan, laid.placed.items, faces);
        if (!layout.produce.onlyPrints(m, plan)) try layout.produce.each(scratch, m, plan, laid.placed.items, faces, writing);
        var meta = try layout.produce.threemfMeta(a, m);
        inline for (@typeInfo(layout.threemf.Meta).@"struct".field_names) |f| @field(meta, f) = try a.dupe(u8, @field(meta, f));
        return .{ .prints = prints, .meta = meta };
    }

    pub fn deinit(w: *Work) void {
        if (w.laid) |l| l.release();
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        r.arena.deinit();
    }

    fn noMesh(_: Ref, _: f64) ?layout.threemf.Mesh {
        return null;
    }
};

/// What `produce.eachPrint` and `each` hand on, written.
const Writing = struct {
    w: *Work,
    t: *jobs.Task,
    stop: layout.place.Stop,
    r: *Work.Result,
    scratch: *std.heap.ArenaAllocator,

    rounding: occt3d.Rounding,

    pub const Error = std.mem.Allocator.Error || error{Canceled};

    pub fn rounder(x: *Writing) layout.produce.Rounder {
        return x.rounding.rounder();
    }

    pub fn check(x: *Writing) Error!void {
        try x.t.at("making the plan's files");
    }

    pub fn file(x: *Writing, f: layout.produce.File) Error!void {
        try x.t.at("writing the plan's files");
        const path = try std.fs.path.join(x.scratch.allocator(), &.{ x.w.dir, f.name });
        std.Io.Dir.cwd().writeFile(x.t.host.io, .{ .sub_path = path, .data = f.data }) catch return x.failed(f.name);
        if (f.square) x.r.square = try x.r.arena.allocator().dupe(u8, f.name);
        x.r.files += 1;
        x.r.bytes += f.data.len;
    }

    /// A part's print as solids: STEP.
    pub fn solids(x: *Writing, body: layout.fab.Body, part: []const u8, stem: []const u8) Error!void {
        const a = x.scratch.allocator();
        try x.t.at("writing a part as STEP");
        const path = try std.fmt.allocPrint(a, "{s}/{s}.step", .{ x.w.dir, stem });
        const bytes = occt3d.writeStep(x.t.host.gpa, a, x.t.host.io, body, part, path, x.stop) catch |err| switch (err) {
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
