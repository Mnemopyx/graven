//! The canvas kept laid out (`placing.zig` does the work, on its lane): the
//! document posted when it changed, and what comes back shown.
//!
//! `doc.state.solved` is what everything reads, by `Model.parentSlot`. It
//! goes with the document as it is, whatever it was made from: while a
//! layout takes longer than a frame, the last one stands, fitted to what the
//! document has now (`layout.laid.Laid.fit`). What must not be old, such as an
//! export, asks `current` first.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const off_thread = @import("off_thread.zig");
const placing = @import("placing.zig");

var lane: ?placing.Lane = null;
/// The faces and renders of the document open, in the fonts it is in.
var setter: ?*layout.laid.Setter = null;
var setter_of: struct { generation: u64 = 0, fonts: u64 = 0 } = .{};
/// The last posted, and whether it failed (it is not tried again until
/// something changes).
var posted: ?placing.Of = null;
var failed = false;
/// How long the last took: one that would not come in time is not waited
/// for.
var last_ns: u64 = 0;
/// Goes up when the face table changes (`facesChanged`).
pub var fonts: u64 = 0;
/// Counts what `doc.state.solved` has been: what is worked out from it is
/// kept while this stays the same (the flow's caret stops).
pub var serial: u64 = 0;

fn now() placing.Of {
    return .{ .generation = doc.doc_generation, .revision = doc.state.model.revision, .fonts = fonts };
}

/// Whether what is laid out is the document as it is.
pub fn current() bool {
    return doc.state.laid != null and doc.state.placed_rev == doc.state.model.revision;
}

/// Whether a layout of the document as it is, is still to come.
pub fn behind() bool {
    return doc.state.labels != null and !current() and !failed;
}

/// Once a frame, before anything reads it: the document laid out.
pub fn update() !void {
    if (lane) |*l| if (l.take()) |d| try took(d);
    if (posted == null or !std.meta.eql(posted.?, now())) {
        try post();
        // A quarter of a frame at most, and only where that has been enough.
        const patience = off_thread.host().limit_ns / 4;
        if (last_ns <= patience) if (lane.?.takeWithin(patience)) |d| try took(d);
    }
    try fit();
}

fn post() !void {
    const gpa = doc.state.gpa;
    if (lane == null) lane = .init(off_thread.host());
    if (setter == null or setter_of.generation != doc.doc_generation or setter_of.fonts != fonts) {
        const s: *layout.laid.Setter = try .make(gpa, &doc.state.faces, if (doc.resolved) |*r| r else null);
        if (setter) |old| old.letGo();
        setter = s;
        setter_of = .{ .generation = doc.doc_generation, .fonts = fonts };
        last_ns = 0;
    }
    const encoded = try layout.native.encode(gpa, &doc.state.model);
    const start = gpa.dupe(layout.place.Handoff, if (doc.state.laid) |l| l.entries else &.{}) catch |err| {
        gpa.free(encoded);
        return err;
    };
    posted = now();
    failed = false;
    // (The work is the lane's, whether or not it can be posted.)
    _ = lane.?.post(.{ .gpa = gpa, .of = posted.?, .doc = encoded, .setter = setter.?.use(), .start = start }) catch |err| {
        failed = true;
        std.log.warn("canvas layout not posted: {s}", .{@errorName(err)});
    };
}

/// A layout done: shown, unless it is of another document or in other fonts.
fn took(d: placing.Lane.Done) !void {
    var r = d.result catch |err| {
        if (err == error.Canceled) return;
        failed = true;
        std.log.warn("canvas layout failed: {s}", .{@errorName(err)});
        return;
    };
    last_ns = r.ns;
    if (r.of.generation != doc.doc_generation or r.of.fonts != fonts) return placing.Work.drop(&r);
    clear();
    doc.state.laid = r.laid;
    r.laid.show();
    doc.state.placed_rev = r.of.revision;
    doc.state.solve_ms = @as(f64, @floatFromInt(r.ns)) / 1e6;
    r.log();
    try fit();
    if (current()) app.laidOut();
}

/// What is laid out, for the document as it is now.
fn fit() !void {
    const l = doc.state.laid orelse return;
    if (doc.state.fitted_rev == doc.state.model.revision) return;
    _ = doc.state.fitted.reset(.retain_capacity);
    const f = try l.fit(doc.state.fitted.allocator(), &doc.state.model, current());
    serial += 1;
    doc.state.solved = f.placed;
    doc.state.intrusions = f.intrusions;
    doc.state.panel_issues = f.panel_issues;
    doc.state.layer_issues = f.layer_issues;
    doc.state.fitted_rev = doc.state.model.revision;
}

/// Nothing is laid out: another document, or other fonts.
pub fn clear() void {
    doc.state.solved = &.{};
    doc.state.intrusions = &.{};
    doc.state.panel_issues = &.{};
    doc.state.layer_issues = &.{};
    doc.state.placed_rev = std.math.maxInt(u64);
    doc.state.fitted_rev = std.math.maxInt(u64);
    serial += 1;
    // They hold the placement's renders.
    app.forgetFlat();
    if (doc.state.laid) |l| l.deinit();
    doc.state.laid = null;
}

/// Another document: what is under way for the last one is not wanted.
pub fn forget() void {
    if (lane) |*l| l.cancel();
    clear();
    posted = null;
    failed = false;
}

/// At the end, before the host it works on.
pub fn deinit() void {
    if (lane) |*l| l.deinit();
    lane = null;
    clear();
    doc.state.fitted.deinit();
    doc.state.fitted = .init(doc.state.gpa);
    if (setter) |s| s.letGo();
    setter = null;
    posted = null;
    failed = false;
    last_ns = 0;
}
