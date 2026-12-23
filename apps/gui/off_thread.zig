//! What the GUI's background work shares (`lib/jobs`): the host every lane
//! is made with, and what it says of work that did not check for
//! cancellation (Mnemopyx, 2026-12-23: indicated as a problem), in the Log
//! pane in developer mode and on standard error always.

const std = @import("std");
const builtin = @import("builtin");
const dvui = @import("dvui");
const jobs = @import("graven_jobs");
const app = @import("main.zig");
const doc = @import("doc.zig");
const maturity = @import("maturity.zig");

var made: ?jobs.Host = null;

/// The program's host, for `Lane.init`. The event thread's to call.
pub fn host() *jobs.Host {
    if (made == null) made = .{
        .gpa = doc.state.gpa,
        .io = dvui.io,
        .wake = app.wakeGui,
        // A Debug build is some ten times slower: a frame of an optimised
        // one is what is meant.
        .limit_ns = std.time.ns_per_s / 60 * @as(u64, if (builtin.mode == .debug) 10 else 1),
    };
    return &made.?;
}

/// Once a frame: a drain not told yet is.
pub fn tick() void {
    const h = if (made) |*h| h else return;
    while (h.news()) |d| {
        const ms = @as(f64, @floatFromInt(d.worst_ns)) / 1e6;
        std.log.warn("{s} went {d:.0} ms without a cancel check, {s}", .{ d.job, ms, d.doing });
        if (maturity.on or maturity.forced) app.msg_log.post(.warning, std.fmt.allocPrint(dvui.currentWindow().arena(), "Background work went {d:.0} ms without a cancel check: {s}, {s}.", .{ ms, d.job, d.doing }) catch return, app.nowSeconds());
    }
}

/// At the end, every lane ended first.
pub fn deinit() void {
    if (made) |*h| h.deinit();
    made = null;
}
