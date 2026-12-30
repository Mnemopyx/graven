//! Values typed or stepped for the answer being placed, in place of what the
//! pointer says: where (x, y), how far, which way, how wide and how high.
//! One for every tool that places something, in a sketch or on the canvas
//! (Mnemopyx, 2026-12-29: tools share what they can). It knows no tool, no
//! unit and no window: `apps/gui/values_box.zig` is the window's side.
//!
//! There are at most four: 0 and 1 are x and y; 2 a distance, 3 the angle it
//! lies at (or 2 a width, 3 a height). Millimetres and degrees.

const std = @import("std");
const geom = @import("graven_layout").geom;
const Point = geom.Point;

pub const Values = [4]?f64;
pub const none: Values = .{ null, null, null, null };

/// Which of them is being typed, and what is typed so far. While a size is
/// being placed a digit types it at once (Mnemopyx, 2026-12-30). Tab chooses
/// the values as a whole, so a tool's keys still act; Tab again, or a digit,
/// types the first, Tab moves on (Shift+Tab back), Enter gives them,
/// Shift+Enter gives them to be kept as dimensions, Escape steps back out.
pub const Entry = struct {
    chosen: bool = false,
    at: ?u2 = null,
    buf: [24]u8 = undefined,
    len: usize = 0,

    pub const Key = enum { tab, back, erase, enter, keep, escape, digit, other };
    pub const Did = enum {
        /// The key is not theirs.
        nothing,
        taken,
        /// What is typed changed: it is to be read again.
        changed,
        /// They are to be used.
        given,
        /// They are to be used, and what was typed held after.
        kept,
        /// Typing was left, not given.
        left,
    };

    pub fn text(e: *const Entry) []const u8 {
        return e.buf[0..e.len];
    }

    /// Nothing is being typed, nor are the values chosen.
    pub fn leave(e: *Entry) void {
        e.chosen = false;
        e.at = null;
    }

    /// Whether a digit begins typing, with `order` to be typed: a size comes
    /// first in it (what a step sizes), or they are chosen.
    pub fn ready(e: *const Entry, order: []const u2) bool {
        return order.len > 0 and (e.at != null or e.chosen or order[0] >= 2);
    }

    /// `t` typed: whether a value took it (it is then to be read again). The
    /// first of `order`, when none is being typed and a number begins.
    pub fn write(e: *Entry, t: []const u8, order: []const u2) bool {
        if (t.len == 0 or t[0] < ' ') return false;
        if (e.at == null) {
            if (!e.ready(order) or !(std.ascii.isDigit(t[0]) or t[0] == '.' or t[0] == ',')) return false;
            e.go(order[0]);
        }
        if (e.len + t.len <= e.buf.len) {
            @memcpy(e.buf[e.len..][0..t.len], t);
            e.len += t.len;
        }
        return true;
    }

    /// Key `k`, those of `order` taking typing; `tabs`: Tab is theirs.
    pub fn key(e: *Entry, k: Key, order: []const u2, tabs: bool) Did {
        const f = e.at orelse {
            // (What it types comes as text.)
            if (k == .digit) return if (e.ready(order)) .taken else .nothing;
            if (k == .tab or k == .back) {
                if (!tabs) return .nothing;
                if (!e.chosen) {
                    e.chosen = true;
                } else if (order.len > 0) e.go(if (k == .back) order[order.len - 1] else order[0]);
                return .taken;
            }
            if (!e.chosen) return .nothing;
            switch (k) {
                .escape => e.chosen = false,
                .enter => return .given,
                .keep => return .kept,
                else => return .nothing,
            }
            return .taken;
        };
        switch (k) {
            .erase => {
                // A whole character.
                while (e.len > 0) {
                    e.len -= 1;
                    if (e.buf[e.len] & 0xc0 != 0x80) break;
                }
                return .changed;
            },
            .tab, .back => {
                const i = std.mem.indexOfScalar(u2, order, f) orelse 0;
                e.go(order[if (k == .back) (i + order.len - 1) % order.len else (i + 1) % order.len]);
                return .taken;
            },
            .enter => {
                e.at = null;
                return .given;
            },
            .keep => {
                e.at = null;
                return .kept;
            },
            .escape => {
                e.at = null;
                return .left;
            },
            // (What it types comes as text.)
            .digit, .other => return .taken,
        }
    }

    fn go(e: *Entry, f: u2) void {
        e.at = f;
        e.len = 0;
    }
};

/// What a place is measured from.
pub const How = union(enum) {
    /// Nothing: only x and y count.
    free,
    /// The opposite corner of a box, whose size is `times` as far as its
    /// corner is; `square`: as high as it is wide.
    box: struct { from: Point, times: f64 = 1, square: bool = false },
    /// The place before; `radius`: always this far from it.
    from: struct { at: Point, radius: ?f64 = null },
};

/// Point `p` as `t` has it: a size or a way wins over x and y, and what has
/// no value follows `p`.
pub fn place(t: *const Values, how: How, p: Point) Point {
    if (t[2] != null or t[3] != null) switch (how) {
        .free => {},
        // On `p`'s side of the first corner.
        .box => |b| {
            const w = t[2] orelse if (b.square) t[3] else null;
            const h = t[3] orelse if (b.square) t[2] else null;
            return .{
                .x = if (w) |v| b.from.x + std.math.copysign(v / b.times, p.x - b.from.x) else t[0] orelse p.x,
                .y = if (h) |v| b.from.y + std.math.copysign(v / b.times, p.y - b.from.y) else t[1] orelse p.y,
            };
        },
        .from => |f| {
            const r = f.radius orelse t[2] orelse std.math.hypot(p.x - f.at.x, p.y - f.at.y);
            const a = if (t[3]) |deg| std.math.degreesToRadians(deg) else std.math.atan2(p.y - f.at.y, p.x - f.at.x);
            return .{ .x = f.at.x + r * @cos(a), .y = f.at.y + r * @sin(a) };
        },
    };
    return .{ .x = t[0] orelse p.x, .y = t[1] orelse p.y };
}

/// Value `v` one step on or back: to the next whole step from where it is.
pub fn stepped(v: f64, step: f64, up: bool) f64 {
    const k = v / step;
    return step * if (up) @floor(k + 1e-6) + 1 else @ceil(k - 1e-6) - 1;
}

/// The size, `now` (a second one for a height), one `step` larger or
/// smaller, never to nothing.
pub fn resize(t: *Values, now: [2]?f64, step: f64, up: bool) void {
    for (now, t[2..4]) |v, *x| if (v) |y| {
        const to = stepped(y, step, up);
        x.* = if (to > step * 0.5) to else y;
    };
}

/// The way, `now` in degrees, one `step` round, kept within half a turn.
pub fn turn(t: *Values, now: f64, step: f64, up: bool) void {
    const to = stepped(now, step, up);
    t[3] = to - 360 * @ceil((to - 180) / 360);
}

const testing = std.testing;

test "values: Tab goes in and round, Enter gives, Escape steps out" {
    var e: Entry = .{};
    const order = [_]u2{ 2, 3, 0, 1 };
    try testing.expectEqual(.nothing, e.key(.enter, &order, true));
    try testing.expectEqual(.nothing, e.key(.tab, &order, false));
    try testing.expectEqual(.taken, e.key(.tab, &order, true));
    try testing.expect(e.chosen and e.at == null and !e.write("x", &order));
    _ = e.key(.tab, &order, true);
    try testing.expect(e.write("4", &order) and e.write("½", &order));
    try testing.expectEqualStrings("4½", e.text());
    try testing.expectEqual(.changed, e.key(.erase, &order, true));
    try testing.expectEqualStrings("4", e.text());
    _ = e.key(.back, &order, true);
    try testing.expectEqual(1, e.at.?);
    try testing.expectEqual(.left, e.key(.escape, &order, true));
    try testing.expectEqual(.given, e.key(.enter, &order, true));
    try testing.expectEqual(.taken, e.key(.escape, &order, true));
    try testing.expect(!e.chosen);
}

test "values: a digit types the size being placed at once" {
    var e: Entry = .{};
    const sizes = [_]u2{ 2, 3, 0, 1 };
    const places = [_]u2{ 0, 1 };
    try testing.expectEqual(.nothing, e.key(.digit, &places, true));
    try testing.expect(!e.write("4", &places) and !e.write("c", &sizes));
    try testing.expectEqual(.taken, e.key(.digit, &sizes, true));
    try testing.expect(e.write("4", &sizes) and e.write("0", &sizes));
    try testing.expectEqual(2, e.at.?);
    try testing.expectEqualStrings("40", e.text());
    // Tab goes on to the next; Shift+Enter gives them to be kept.
    try testing.expectEqual(.taken, e.key(.tab, &sizes, true));
    try testing.expectEqual(3, e.at.?);
    try testing.expectEqual(.kept, e.key(.keep, &sizes, true));
    try testing.expectEqual(.nothing, e.key(.keep, &sizes, true));
    // Chosen, the first is typed whatever it is.
    _ = e.key(.tab, &places, true);
    try testing.expect(e.write("7", &places) and e.at.? == 0);
}

test "values: a place is as they have it, on the pointer's side" {
    const p: Point = .{ .x = -3, .y = 4 };
    const o: Point = .{ .x = 0, .y = 0 };
    try testing.expectEqual(Point{ .x = 7, .y = 4 }, place(&.{ 7, null, null, null }, .free, p));
    try testing.expectEqual(Point{ .x = -20, .y = 4 }, place(&.{ null, null, 20, null }, .{ .box = .{ .from = o } }, p));
    try testing.expectEqual(Point{ .x = -10, .y = 10 }, place(&.{ null, null, null, 20 }, .{ .box = .{ .from = o, .times = 2, .square = true } }, p));
    const q = place(&.{ null, null, 10, null }, .{ .from = .{ .at = o } }, p);
    try testing.expectApproxEqAbs(-6, q.x, 1e-9);
    try testing.expectApproxEqAbs(8, q.y, 1e-9);
    const r = place(&.{ null, null, 10, 90 }, .{ .from = .{ .at = o, .radius = 2 } }, p);
    try testing.expectApproxEqAbs(2, r.y, 1e-9);
    var t = none;
    turn(&t, 172, 15, true);
    try testing.expectEqual(180, t[3].?);
    turn(&t, 180, 15, true);
    try testing.expectEqual(-165, t[3].?);
    resize(&t, .{ 1, null }, 1, false);
    try testing.expectEqual(1, t[2].?);
}
