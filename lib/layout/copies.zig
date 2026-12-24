//! Copies of the document along the history's log, for undo to start from:
//! a rebuild replays from the nearest one before where it is going, not
//! from the checkpoint, so undo costs about the same however long the
//! session has been (Mnemopyx, 2026-12-24).
//!
//! One is taken whenever replaying from the last would take longer than
//! `every_ns`, or `every` entries. They are never needed: what cannot be
//! copied is replayed. Past `limit` bytes some go, those nearest together
//! for how far back they are, so the copies are dense near the log's end,
//! where undo goes, and thin out behind it.

const std = @import("std");
const model = @import("model.zig");
const native = @import("graven_format_native");
const nowNs = @import("graven_platform").monotonicNs;
const Allocator = std.mem.Allocator;

pub const Copies = struct {
    /// Bytes they may take together; 0: none are taken.
    limit: usize = 128 << 20,
    list: std.ArrayList(Kept) = .empty,
    bytes: usize = 0,
    /// How long applying the entries since the last one took.
    since_ns: i128 = 0,

    pub const every = 16;
    pub const every_ns = 4 * std.time.ns_per_ms;

    /// The document after the log's first `at` entries.
    const Kept = struct { at: usize, doc: native.Copy, bytes: usize };

    pub fn deinit(c: *Copies, gpa: Allocator) void {
        c.clear();
        c.list.deinit(gpa);
    }

    pub fn clear(c: *Copies) void {
        for (c.list.items) |*k| k.doc.deinit();
        c.list.clearRetainingCapacity();
        c.bytes = 0;
        c.since_ns = 0;
    }

    /// Only what is of the log's first `len` entries: the rest of it is
    /// gone.
    pub fn keepUpTo(c: *Copies, len: usize) void {
        while (c.list.items.len > 0 and c.list.items[c.list.items.len - 1].at > len) c.drop(c.list.items.len - 1);
        c.since_ns = 0;
    }

    /// The log's first `n` entries folded into the checkpoint.
    pub fn folded(c: *Copies, n: usize) void {
        while (c.list.items.len > 0 and c.list.items[0].at < n) c.drop(0);
        for (c.list.items) |*k| k.at -= n;
    }

    /// The last one of the log's first `len` entries or fewer.
    pub fn nearest(c: *const Copies, len: usize) ?*const Kept {
        var i = c.list.items.len;
        while (i > 0) {
            i -= 1;
            if (c.list.items[i].at <= len) return &c.list.items[i];
        }
        return null;
    }

    /// `m` is the document after `len` entries, the last applied since
    /// `started` (`nowNs`): copied, if it is time for one.
    pub fn after(c: *Copies, gpa: Allocator, m: *const model.Model, len: usize, started: i128) void {
        c.since_ns += nowNs() - started;
        const last = if (c.list.items.len > 0) c.list.items[c.list.items.len - 1].at else 0;
        if (len <= last or c.limit == 0) return;
        if (len - last < every and c.since_ns < every_ns) return;
        c.since_ns = 0;
        // (Not copied, it is replayed.)
        var doc = native.Copy.take(gpa, m) catch return;
        const size = doc.held.arena.queryCapacity();
        if (size > c.limit) return doc.deinit();
        c.list.append(gpa, .{ .at = len, .doc = doc, .bytes = size }) catch return doc.deinit();
        c.bytes += size;
        while (c.bytes > c.limit) c.thin(len);
    }

    fn drop(c: *Copies, i: usize) void {
        var k = c.list.orderedRemove(i);
        c.bytes -= k.bytes;
        k.doc.deinit();
    }

    /// Drops the one missed least: the gap it leaves, for how far back it
    /// is. Never the last.
    fn thin(c: *Copies, len: usize) void {
        const l = c.list.items;
        var best: usize = 0;
        var least = std.math.inf(f64);
        for (l[0 .. l.len - 1], 0..) |k, i| {
            const before = if (i > 0) l[i - 1].at else 0;
            const gap: f64 = @floatFromInt(l[i + 1].at - before);
            const back: f64 = @floatFromInt(len - k.at);
            if (gap / back < least) {
                least = gap / back;
                best = i;
            }
        }
        c.drop(best);
    }
};
