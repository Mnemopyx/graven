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
//!     pub const order: Order = .newest;          // or `.all`, `.newest_first`
//!     pub const threads = 1;                     // as many jobs at a time
//!
//! and a `Lane` of it has its thread (or `threads` of them). The event thread posts to the lane and
//! takes what is done (`post`, `take`, `cancel`: none waits for the work).
//! A lane's jobs run one at a time, unless it has more threads; of `.newest` jobs the last posted replaces one
//! waiting, but does not stop the one running: were it to, a slow job would
//! never finish while the pointer moved, and nothing would be shown.
//!
//! **Long work checks for cancellation**: `run` calls `t.check()` on each
//! pass of its loops (`t.at("…")` first says what it is at). Work that can
//! only be left to drain is a problem (Mnemopyx, 2026-12-23), so the time
//! between checks is measured, and one longer than a frame is a `Drain`,
//! told to the host by name whether or not anyone declared it. Waiting is
//! not work: a job that waits for a time does so with `t.pause`, which ends
//! at once when it is told to stop, and one that waits on something outside
//! the program (a server, another program) says so with `t.outside`.
//!
//! `apps/gui/placing.zig` is the example to copy.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Order = enum {
    /// Only the last posted matters (a preview, a layout).
    newest,
    /// Each is done, in the order posted (changes to the document).
    all,
    /// Each is done, the last posted first: what was asked for last is the
    /// likeliest to be looked at still (glyphs).
    newest_first,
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
    /// The lane's, to be woken from a pause by.
    mutex: ?*std.Io.Mutex = null,
    stopped: ?*std.Io.Condition = null,
    /// How what it is running is ended (`endedBy`); the lane's lock's.
    end: ?End = null,

    /// Ends what a job runs that cannot check for itself (a Wasm module's
    /// loop), from another thread, without waiting.
    pub const End = struct {
        ctx: *anyopaque,
        f: *const fn (ctx: *anyopaque) void,
        /// By when it is ended though its result is wanted; the lane's
        /// `take`, once a frame, looks.
        by: u64 = std.math.maxInt(u64),
    };

    /// From here to `endedByNone`, being told to stop ends what runs by
    /// `f`, and so does its going on for `ns`.
    pub fn endedBy(t: *Task, ctx: *anyopaque, f: *const fn (ctx: *anyopaque) void, ns: u64) error{Canceled}!void {
        try t.check();
        const m = t.mutex.?;
        m.lockUncancelable(t.host.io);
        defer m.unlock(t.host.io);
        // (Told between the check and here: nothing would end it.)
        if (t.stop.load(.acquire)) return error.Canceled;
        t.end = .{ .ctx = ctx, .f = f, .by = t.last +| ns };
    }

    /// Nothing is running that needs it. What ran was no drain: it could
    /// be ended.
    pub fn endedByNone(t: *Task) void {
        const m = t.mutex.?;
        m.lockUncancelable(t.host.io);
        t.end = null;
        m.unlock(t.host.io);
        t.last = t.host.now(t.host.io);
    }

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

    /// Waits `ns`, or until it is told to stop: for a job that looks at
    /// something now and then. No drain.
    pub fn pause(t: *Task, ns: u64) error{Canceled}!void {
        try t.check();
        const io = t.host.io;
        const end = t.last + ns;
        const m = t.mutex.?;
        m.lockUncancelable(io);
        while (!t.stop.load(.monotonic)) {
            const now = t.host.now(io);
            if (now >= end) break;
            t.stopped.?.waitTimeout(io, m, .{ .duration = .{ .clock = .awake, .raw = .fromNanoseconds(end - now) } }) catch break;
        }
        m.unlock(io);
        t.last = t.host.now(io);
        try t.check();
    }

    /// From here to `back` it waits on something outside the program (a
    /// server, another program's answer), which it cannot stop: that is no
    /// drain, but the end of the program waits for it, so it must be
    /// something that gives up by itself.
    pub fn outside(t: *Task, comptime waiting: [:0]const u8) error{Canceled}!void {
        try t.at(waiting);
    }

    pub fn back(t: *Task) error{Canceled}!void {
        t.last = t.host.now(t.host.io);
        try t.check();
    }

    /// What another program said, and how it ended.
    pub const Ran = struct { ok: bool, said: []const u8 };

    /// Runs another program to its end and gives what it said (its output,
    /// then its errors, each its last `said_max` bytes, in `a`). Told to
    /// stop, it ends the program and does not wait for it. No drain.
    pub fn program(t: *Task, a: Allocator, comptime waiting: [:0]const u8, argv: []const []const u8, cwd: ?[]const u8) !Ran {
        const gpa = t.host.gpa;
        const io = t.host.io;
        const said_max = 16 << 10;
        try t.at(waiting);
        var child = try std.process.spawn(io, .{ .argv = argv, .cwd = if (cwd) |c| .{ .path = c } else .inherit, .stdin = .ignore, .stdout = .pipe, .stderr = .pipe, .create_no_window = true });
        defer child.kill(io);
        var buffer: std.Io.File.MultiReader.Buffer(2) = undefined;
        var both: std.Io.File.MultiReader = undefined;
        both.init(gpa, io, buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
        defer both.deinit();
        while (true) {
            both.fill(64, .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(100) } }) catch |err| switch (err) {
                error.EndOfStream => break,
                error.Timeout => {},
                else => |e| return e,
            };
            try t.back();
        }
        const term = try child.wait(io);
        try t.back();
        const out = both.reader(0).buffered();
        const err = both.reader(1).buffered();
        return .{ .ok = term.success(), .said = try std.mem.concat(a, u8, &.{ out[out.len -| said_max..], err[err.len -| said_max..] }) };
    }

    /// `asked` for a library's own hook (zparades' `Stop`:
    /// `.{ .ctx = task, .asked = jobs.Task.hook }`).
    pub fn hook(ctx: *anyopaque) bool {
        const t: *Task = @ptrCast(@alignCast(ctx));
        return t.asked();
    }
};

/// A thread (or `Work.threads` of them) that does `Work`. It stays where it is once
/// posted to. Its functions are for one thread, the event thread's.
pub fn Lane(comptime Work: type) type {
    return struct {
        const Self = @This();
        const order: Order = if (@hasDecl(Work, "order")) Work.order else .newest;
        /// At most: a machine with fewer cores to spare gets fewer.
        const max_threads = if (@hasDecl(Work, "threads")) Work.threads else 1;
        comptime {
            // (Of several, which is the newest is not which ends last.)
            if (max_threads > 1 and order == .newest) @compileError("a lane of .newest jobs has one thread");
        }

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
        /// A job told to stop: ends its pause.
        stopped: std.Io.Condition = .init,
        threads: [max_threads]?std.Thread = @splat(null),
        waiting: std.ArrayList(Item) = .empty,
        done: std.ArrayList(Done) = .empty,
        /// Those running, each its thread's: read only with the lock held.
        running: [max_threads]?*Task = @splat(null),
        stopped_at: [max_threads]u64 = @splat(0),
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
            try l.done.ensureTotalCapacity(gpa, l.done.items.len + l.waiting.items.len + 1 + max_threads);
            try l.waiting.ensureUnusedCapacity(gpa, 1);
            if (order == .newest) {
                try old.appendSlice(gpa, l.waiting.items);
                l.waiting.clearRetainingCapacity();
            }
            if (l.threads[0] == null) try l.start();
            l.tickets += 1;
            l.waiting.appendAssumeCapacity(.{ .ticket = l.tickets, .work = w });
            l.cond.signal(io);
            return l.tickets;
        }

        fn start(l: *Self) error{NoThread}!void {
            const n = if (max_threads == 1) 1 else @min(max_threads, @max(1, (std.Thread.getCpuCount() catch 2) -| 1));
            for (l.threads[0..n], 0..) |*t, k| {
                t.* = std.Thread.spawn(.{}, loop, .{ l, k }) catch break;
            }
            // (Fewer than asked for do as well, slower.)
            if (l.threads[0] == null) return error.NoThread;
        }

        fn anyRunning(l: *Self) bool {
            for (l.running) |t| if (t != null) return true;
            return false;
        }

        /// A finished job's result, the oldest first, each once: the
        /// caller's. Of `.newest` jobs only the last to finish is kept.
        pub fn take(l: *Self) ?Done {
            l.mutex.lockUncancelable(l.host.io);
            defer l.mutex.unlock(l.host.io);
            for (l.running) |r| if (r) |t| if (t.end) |e| if (l.host.now(l.host.io) > e.by) e.f(e.ctx);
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
            while (l.done.items.len == 0 and (l.anyRunning() or l.waiting.items.len > 0)) {
                const at = l.host.now(io);
                if (at >= end) return null;
                l.made.waitTimeout(io, &l.mutex, .{ .duration = .{ .clock = .awake, .raw = .fromNanoseconds(end - at) } }) catch return null;
            }
            return if (l.done.items.len == 0) null else l.done.orderedRemove(0);
        }

        /// Nothing posted so far is wanted: what waits is let go, results
        /// not taken dropped, and what is running told to stop. It does
        /// not wait for that (`finishing`).
        pub fn cancel(l: *Self) void {
            const io = l.host.io;
            l.mutex.lockUncancelable(io);
            var old = l.waiting;
            l.waiting = .empty;
            var unwanted = l.done;
            l.done = .empty;
            for (l.running, &l.stopped_at) |r, *at| if (r) |t| if (!t.stop.swap(true, .acq_rel)) {
                at.* = l.host.now(io);
                if (t.end) |e| e.f(e.ctx);
            };
            l.stopped.broadcast(io);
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
            for (l.running) |r| if (r) |t| if (!t.stop.load(.monotonic)) return true;
            return false;
        }

        /// The stopped job that holds up what waits, if one does: to be
        /// said, when it has gone on for longer than a moment.
        pub fn finishing(l: *Self) ?Finishing {
            l.mutex.lockUncancelable(l.host.io);
            defer l.mutex.unlock(l.host.io);
            if (l.waiting.items.len == 0) return null;
            for (l.running, l.stopped_at) |r, at| if (r) |t| if (t.stop.load(.monotonic))
                return .{ .job = Work.name, .doing = std.mem.span(t.doing.load(.monotonic)), .ns = l.host.now(l.host.io) -| at };
            return null;
        }

        /// Ends the lane, at the end of the program (or a test): the one
        /// call that waits, for the job running to stop.
        pub fn deinit(l: *Self) void {
            l.cancel();
            l.mutex.lockUncancelable(l.host.io);
            l.closing = true;
            l.cond.broadcast(l.host.io);
            l.mutex.unlock(l.host.io);
            for (l.threads) |t| if (t) |x| x.join();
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

        fn loop(l: *Self, k: usize) void {
            const io = l.host.io;
            while (true) {
                l.mutex.lockUncancelable(io);
                while (l.waiting.items.len == 0 and !l.closing) l.cond.waitUncancelable(io, &l.mutex);
                if (l.closing) return l.mutex.unlock(io);
                var item = if (order == .newest_first) l.waiting.pop().? else l.waiting.orderedRemove(0);
                var task: Task = .{ .host = l.host, .job = Work.name, .last = l.host.now(io), .mutex = &l.mutex, .stopped = &l.stopped };
                l.running[k] = &task;
                l.mutex.unlock(io);

                var done: Done = .{ .ticket = item.ticket, .result = item.work.run(&task) };
                // What came after its last check counts as well.
                _ = task.asked();
                item.work.deinit();

                var old: ?Done = null;
                l.mutex.lockUncancelable(io);
                l.running[k] = null;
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
    _ = @import("files_test.zig");
}
