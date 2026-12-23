//! Reflow across panels, a job on a lane of its own (`lib/jobs`, whose
//! example to copy this is), in batches.
//!
//! An edit reflows every panel at once, each with where threads entered it
//! last time (`entries`), so editing stays immediate. Where that moved
//! where a thread goes on into another panel, the panels downstream are
//! behind: the GUI posts a batch, a snapshot of the document as it is
//! then, and the job works out where every thread now enters each panel
//! (`layout.place.handoffs`). What is posted while one runs waits as the
//! next batch, a later one replacing an earlier (the lane's order,
//! `.newest`), so a burst of edits becomes a few batches. When one is
//! done, the GUI takes its handoffs and reflows the panels with them.
//! Another document opened: the batch is cancelled.
//!
//! The job has its own faces (a face's outline cache is not shared
//! safely) and its own copy of the document, so nothing it reads changes
//! under it.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");

const Handoff = layout.place.Handoff;

pub const Lane = jobs.Lane(Batch);

/// A batch: the document as it was (encoded), faces for it, and the
/// handoffs known before (a first guess).
pub const Batch = struct {
    /// Used on the lane's thread too.
    gpa: std.mem.Allocator,
    doc: []u8,
    faces: []*layout.Face,
    start: []Handoff,

    pub const name = "reflow";
    pub const order: jobs.Order = .newest;

    /// Where threads enter each panel, as of the document given.
    pub const Result = struct {
        gpa: std.mem.Allocator,
        entries: []Handoff,
    };

    pub fn run(b: *Batch, t: *jobs.Task) !Result {
        try t.at("reading its copy of the document");
        var m = try layout.native.decode(b.gpa, b.doc);
        defer m.deinit();
        var labels: layout.Labels = .init(b.gpa, b.faces);
        defer labels.deinit();
        try t.at("laying out a panel");
        return .{ .gpa = b.gpa, .entries = try layout.place.handoffsUntil(b.gpa, &m, &labels, b.start, .{ .ctx = t, .asked = jobs.Task.hook }) };
    }

    pub fn deinit(b: *Batch) void {
        b.gpa.free(b.doc);
        for (b.faces) |f| f.deinit();
        b.gpa.free(b.faces);
        b.gpa.free(b.start);
    }

    pub fn drop(r: *Result) void {
        r.gpa.free(r.entries);
    }
};
