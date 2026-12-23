//! The canvas laid out, a job on a lane of its own (`lib/jobs`, whose
//! example to copy this is): every space and panel placed, threads followed
//! from one to the next, and the checks on it (`layout.laid`).
//!
//! The GUI posts a copy of the document as it is (`native.Copy`) when it
//! changed, and stays a part of a frame for the answer:
//! most layouts are that short, and show at once. A longer one comes to a
//! later frame, what was laid out before standing meanwhile. What is posted
//! while one runs waits, a later one replacing an earlier (the lane's
//! order, `.newest`), so a burst of edits becomes a few layouts.
//!
//! The setter keeps the faces and the label renders from one layout to the
//! next; only the lane's thread uses it.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");

const Handoff = layout.place.Handoff;
const Laid = layout.laid.Laid;
const Setter = layout.laid.Setter;

pub const Lane = jobs.Lane(Work);

/// Which document, as it was when.
pub const Of = struct {
    generation: u64,
    revision: u64,
    /// The fonts it is set in (`Resolved.hash`).
    fonts: u64 = 0,
};

pub const Work = struct {
    gpa: std.mem.Allocator,
    of: Of,
    /// The document, its own copy; none once opened.
    doc: ?layout.native.Copy,
    setter: *Setter,
    /// Where threads entered each parent when last laid out: a first guess.
    start: []Handoff,

    pub const name = "canvas layout";
    pub const order: jobs.Order = .newest;

    pub const Result = struct {
        of: Of,
        laid: *Laid,
        /// How long it took, and the flow pass's stages of that
        /// (`place.stage_ns`), with the paragraphs laid from their kept
        /// setting.
        ns: u64,
        stages: [5]i128,
        kept: usize,

        /// GRAVEN_SOLVE_LOG set: said.
        pub fn log(r: *const Result) void {
            if (@import("graven_platform").env("GRAVEN_SOLVE_LOG") == null) return;
            const ms = struct {
                fn f(ns: i128) f64 {
                    return @as(f64, @floatFromInt(ns)) / 1e6;
                }
            }.f;
            std.debug.print("solve {d:.1} ms: pieces {d:.1} sizes {d:.1} setting {d:.1} emit {d:.1}, {d} paragraphs kept\n", .{ ms(r.ns), ms(r.stages[0]), ms(r.stages[1]), ms(r.stages[2]), ms(r.stages[3]), r.kept });
        }
    };

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        const from = t.host.now(t.host.io);
        try t.at("opening its copy of the document");
        var doc = w.doc.?;
        w.doc = null;
        var m = try doc.open();
        begun(t) catch |err| {
            m.deinit();
            return err;
        };
        layout.place.stage_ns = @splat(0);
        layout.place.para_kept_hits = 0;
        const laid = try w.setter.lay(m, w.start, .{ .ctx = t, .asked = jobs.Task.hook });
        return .{ .of = w.of, .laid = laid, .ns = t.host.now(t.host.io) - from, .stages = layout.place.stage_ns, .kept = layout.place.para_kept_hits };
    }

    /// The laying out begun. GRAVEN_LAYOUT_DELAY=ms: every layout takes that much longer, to see
    /// what the app is like while one is under way.
    fn begun(t: *jobs.Task) error{Canceled}!void {
        try t.at("laying out the canvas");
        const ms = std.fmt.parseInt(u32, @import("graven_platform").env("GRAVEN_LAYOUT_DELAY") orelse return, 10) catch return;
        for (0..ms) |_| {
            try t.check();
            t.host.io.sleep(.fromMilliseconds(1), .awake) catch return;
        }
    }

    pub fn deinit(w: *Work) void {
        if (w.doc) |*d| d.deinit();
        w.setter.letGo();
        w.gpa.free(w.start);
    }

    pub fn drop(r: *Result) void {
        r.laid.deinit();
    }
};
