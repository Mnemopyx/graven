//! Work done off the event thread (`graven_jobs`; Mnemopyx, 2026-12-23: the
//! event system stays responsive, and shares no thread with what blocks for
//! more than about a frame). Anything that may take that long is a job, and
//! this is the only place that starts threads for them
//! (`threads_test.zig` refuses others).
//!
//! A job is a struct: its fields what it works from (its own copies: the
//! event thread goes on changing the document), and
//!
//!     pub const name = "canvas layout";          // said when it is late
//!     pub const Result = …;
//!     pub fn run(w: *Work, t: *Task) !Result     // on the lane's thread
//!     pub fn deinit(w: *Work) void               // what it works from
//!     pub fn drop(r: *Result) void               // a result nobody took
//!     pub const order: Order = .newest;          // or `.all`
//!
//! and a `Lane` of it has a thread. The event thread posts to the lane and
//! takes what is done (`post`, `take`, `cancel`: none waits for the work).
//! One job runs at a time; of `.newest` jobs the last posted replaces one
//! waiting, but does not stop the one running: were it to, a slow job would
//! never finish while the pointer moved, and nothing would be shown.
//!
//! **Long work checks for cancellation**: `run` calls `t.check()` on each
//! pass of its loops (`t.at("…")` first says what it is at). Work that can
//! only be left to drain is a problem (Mnemopyx, 2026-12-23), so the time
//! between checks is measured, and one longer than a frame is a `Drain`,
//! told to the host by name whether or not anyone declared it.
//!
//! `apps/gui/placing.zig` is the example to copy.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Order = enum {
    /// Only the last posted matters (a preview, a layout).
    newest,
    /// Each is done, in the order posted (changes to the document).
    all,
};

/// Work that went longer than a frame without a check.
pub const Drain = struct {
    /// The job's name, and what it was at.
    job: []const u8,
    doing: []const u8,
    worst_ns: u64,
    times: u32,
    /// Handed out by `news` since `worst_ns` last doubled.
    told: bool = false,
};

/// What every lane shares: the program makes one, and it stays put.
pub const Host = struct {
    /// Used from every thread.
    gpa: Allocator,
    io: std.Io,
    /// Wakes the event thread, from any thread: there is something to take.
    wake: *const fn () void,
    /// The longest a job may go without a check: a frame at 60 Hz.
    limit_ns: u64 = std.time.ns_per_s / 60,
    now: *const fn (io: std.Io) u64 = awake,
    mutex: std.Io.Mutex = .init,
    drains: std.ArrayList(Drain) = .empty,

    pub fn deinit(h: *Host) void {
        h.drains.deinit(h.gpa);
    }

    fn awake(io: std.Io) u64 {
        return @intCast(std.Io.Timestamp.now(io, .awake).nanoseconds);
    }

    fn drained(h: *Host, job: []const u8, doing: []const u8, ns: u64) void {
        h.mutex.lockUncancelable(h.io);
        defer h.mutex.unlock(h.io);
        for (h.drains.items) |*d| if (std.mem.eql(u8, d.job, job) and std.mem.eql(u8, d.doing, doing)) {
            d.times += 1;
            if (ns >= 2 * d.worst_ns) d.told = false;
            d.worst_ns = @max(d.worst_ns, ns);
            return;
        };
        h.drains.append(h.gpa, .{ .job = job, .doing = doing, .worst_ns = ns, .times = 1 }) catch {};
    }

    /// A drain not told yet, or twice as long as when it was: each comes
    /// once, so it can be polled every frame.
    pub fn news(h: *Host) ?Drain {
        h.mutex.lockUncancelable(h.io);
        defer h.mutex.unlock(h.io);
        for (h.drains.items) |*d| if (!d.told) {
            d.told = true;
            return d.*;
        };
        return null;
    }
};

/// A job as it runs: what `run` checks with.
pub const Task = struct {
    host: *Host,
    job: []const u8,
    stop: std.atomic.Value(bool) = .init(false),
    doing: std.atomic.Value([*:0]const u8) = .init(""),
    last: u64,

    /// Whether to go on: `error.Canceled` when its result is no longer
    /// wanted. Costs a clock reading: once a pass, not once an item of a
    /// tight loop.
    pub fn check(t: *Task) error{Canceled}!void {
        if (t.asked()) return error.Canceled;
    }

    /// As `check`, as a yes or no.
    pub fn asked(t: *Task) bool {
        const now = t.host.now(t.host.io);
        const gap = now -| t.last;
        if (gap > t.host.limit_ns) t.host.drained(t.job, std.mem.span(t.doing.load(.monotonic)), gap);
        t.last = now;
        return t.stop.load(.acquire);
    }

    /// What it is at from here on, for what is said when it is late.
    /// A check too.
    pub fn at(t: *Task, comptime doing: [:0]const u8) error{Canceled}!void {
        try t.check();
        t.doing.store(doing.ptr, .monotonic);
    }

    /// `asked` for a library's own hook (zparades' `Stop`:
    /// `.{ .ctx = task, .asked = jobs.Task.hook }`).
    pub fn hook(ctx: *anyopaque) bool {
        const t: *Task = @ptrCast(@alignCast(ctx));
        return t.asked();
    }
};

/// A thread that does `Work`, one at a time. It stays where it is once
/// posted to. Its functions are for one thread, the event thread's.
pub fn Lane(comptime Work: type) type {
    return struct {
        const Self = @This();
        const order: Order = if (@hasDecl(Work, "order")) Work.order else .newest;

        pub const Ticket = u64;
        pub const Done = struct { ticket: Ticket, result: anyerror!Work.Result };
        /// Told to stop, and still going.
        pub const Finishing = struct { job: []const u8, doing: []const u8, ns: u64 };

        const Item = struct { ticket: Ticket, work: Work };

        host: *Host,
        mutex: std.Io.Mutex = .init,
        cond: std.Io.Condition = .init,
        /// Something is in `done`.
        made: std.Io.Condition = .init,
        thread: ?std.Thread = null,
        waiting: std.ArrayList(Item) = .empty,
        done: std.ArrayList(Done) = .empty,
        /// The one running, its thread's: read only with the lock held.
        running: ?*Task = null,
        stopped_at: u64 = 0,
        tickets: Ticket = 0,
        closing: bool = false,

        pub fn init(host: *Host) Self {
            return .{ .host = host };
        }

        /// Gives the lane `work`, its own from here on (let go even when
        /// this fails). The ticket tells its result from others'.
        pub fn post(l: *Self, work: Work) (Allocator.Error || error{NoThread})!Ticket {
            const gpa = l.host.gpa;
            const io = l.host.io;
            var w = work;
            errdefer w.deinit();
            var old: std.ArrayList(Item) = .empty;
            defer letGo(gpa, &old);
            l.mutex.lockUncancelable(io);
            defer l.mutex.unlock(io);
            // Room for each result, so one is never lost for want of it.
            try l.done.ensureTotalCapacity(gpa, l.done.items.len + l.waiting.items.len + 2);
            try l.waiting.ensureUnusedCapacity(gpa, 1);
            if (order == .newest) {
                try old.appendSlice(gpa, l.waiting.items);
                l.waiting.clearRetainingCapacity();
            }
            if (l.thread == null) l.thread = std.Thread.spawn(.{}, loop, .{l}) catch return error.NoThread;
            l.tickets += 1;
            l.waiting.appendAssumeCapacity(.{ .ticket = l.tickets, .work = w });
            l.cond.signal(io);
            return l.tickets;
        }

        /// A finished job's result, the oldest first, each once: the
        /// caller's. Of `.newest` jobs only the last to finish is kept.
        pub fn take(l: *Self) ?Done {
            l.mutex.lockUncancelable(l.host.io);
            defer l.mutex.unlock(l.host.io);
            return if (l.done.items.len == 0) null else l.done.orderedRemove(0);
        }

        /// As `take`, staying up to `ns` for what is under way to be done:
        /// for work that is most often much shorter than a frame, so that
        /// it shows in the frame that asked for it. `ns` is a part of a
        /// frame, never more; what takes longer comes to a later `take`.
        pub fn takeWithin(l: *Self, ns: u64) ?Done {
            const io = l.host.io;
            const end = l.host.now(io) + @min(ns, l.host.limit_ns);
            l.mutex.lockUncancelable(io);
            defer l.mutex.unlock(io);
            while (l.done.items.len == 0 and (l.running != null or l.waiting.items.len > 0)) {
                const at = l.host.now(io);
                if (at >= end) return null;
                l.made.waitTimeout(io, &l.mutex, .{ .duration = .{ .clock = .awake, .raw = .fromNanoseconds(end - at) } }) catch return null;
            }
            return if (l.done.items.len == 0) null else l.done.orderedRemove(0);
        }

        /// Nothing posted so far is wanted: what waits is let go, results
        /// not taken dropped, and the one running told to stop. It does
        /// not wait for that one (`finishing`).
        pub fn cancel(l: *Self) void {
            const io = l.host.io;
            l.mutex.lockUncancelable(io);
            var old = l.waiting;
            l.waiting = .empty;
            var unwanted = l.done;
            l.done = .empty;
            if (l.running) |t| if (!t.stop.swap(true, .acq_rel)) {
                l.stopped_at = l.host.now(io);
            };
            l.mutex.unlock(io);
            letGo(l.host.gpa, &old);
            for (unwanted.items) |*d| dropDone(d);
            unwanted.deinit(l.host.gpa);
        }

        /// Whether a job is running (and wanted) or waiting.
        pub fn busy(l: *Self) bool {
            l.mutex.lockUncancelable(l.host.io);
            defer l.mutex.unlock(l.host.io);
            if (l.waiting.items.len > 0) return true;
            return if (l.running) |t| !t.stop.load(.monotonic) else false;
        }

        /// The stopped job that holds up what waits, if one does: to be
        /// said, when it has gone on for longer than a moment.
        pub fn finishing(l: *Self) ?Finishing {
            l.mutex.lockUncancelable(l.host.io);
            defer l.mutex.unlock(l.host.io);
            const t = l.running orelse return null;
            if (l.waiting.items.len == 0 or !t.stop.load(.monotonic)) return null;
            return .{ .job = Work.name, .doing = std.mem.span(t.doing.load(.monotonic)), .ns = l.host.now(l.host.io) -| l.stopped_at };
        }

        /// Ends the lane, at the end of the program (or a test): the one
        /// call that waits, for the job running to stop.
        pub fn deinit(l: *Self) void {
            l.cancel();
            l.mutex.lockUncancelable(l.host.io);
            l.closing = true;
            l.cond.signal(l.host.io);
            l.mutex.unlock(l.host.io);
            if (l.thread) |t| t.join();
            l.waiting.deinit(l.host.gpa);
            l.done.deinit(l.host.gpa);
            l.* = undefined;
        }

        fn letGo(gpa: Allocator, items: *std.ArrayList(Item)) void {
            for (items.items) |*i| i.work.deinit();
            items.deinit(gpa);
        }

        fn dropDone(d: *Done) void {
            if (d.result) |*r| Work.drop(r) else |_| {}
        }

        fn loop(l: *Self) void {
            const io = l.host.io;
            while (true) {
                l.mutex.lockUncancelable(io);
                while (l.waiting.items.len == 0 and !l.closing) l.cond.waitUncancelable(io, &l.mutex);
                if (l.closing) return l.mutex.unlock(io);
                var item = l.waiting.orderedRemove(0);
                var task: Task = .{ .host = l.host, .job = Work.name, .last = l.host.now(io) };
                l.running = &task;
                l.mutex.unlock(io);

                var done: Done = .{ .ticket = item.ticket, .result = item.work.run(&task) };
                // What came after its last check counts as well.
                _ = task.asked();
                item.work.deinit();

                var old: ?Done = null;
                l.mutex.lockUncancelable(io);
                l.running = null;
                // Stopped while it ran: whatever it made is not wanted.
                const wanted = !task.stop.load(.monotonic);
                if (wanted) {
                    if (order == .newest and l.done.items.len > 0) old = l.done.pop();
                    // (`post` made room; `cancel` took it only with this stopped.)
                    l.done.appendAssumeCapacity(done);
                    l.made.signal(io);
                }
                l.mutex.unlock(io);
                if (!wanted) dropDone(&done);
                if (old) |*o| dropDone(o);
                l.host.wake();
            }
        }
    };
}

test {
    _ = @import("lane_test.zig");
    _ = @import("threads_test.zig");
}
