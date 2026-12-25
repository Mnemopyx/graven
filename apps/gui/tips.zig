//! When a tooltip shows (Mnemopyx, 2026-12-25: "No immediate tooltips for
//! the ribbon. If hovering over a button with sub-options, list the options,
//! then show the tooltip"): only once the pointer has come to rest on its
//! control for the dwell time, never while it moves across; on a control
//! whose options are about to open, not before they have, and then after as
//! long again, so it is placed once and never moved. Once shown it stays
//! until the pointer leaves the control; a press sends it away until then.
//! `app.richTip` asks here, for every rich tooltip. The clock is given, so
//! it can be tested without a window.

const std = @import("std");

/// The pointer moving less than this (natural pixels) is at rest.
const still = 3;

/// The one control the pointer is on, by its tooltip's id.
pub const Rest = struct {
    id: u64,
    /// Where and since when the pointer rests.
    at: [2]f32,
    since: i64,
    /// Its options were open then.
    open: bool,
    shown: bool = false,
    pressed: bool = false,
    /// The frame it was last asked about: a control gone and back starts
    /// again.
    frame: u64,
};

pub var rest: ?Rest = null;

/// Counted by `ribbon_pane.ribbonDrops`' caller, once a frame.
pub var frame: u64 = 0;

pub const Input = struct {
    now: i64,
    frame: u64,
    delay: i64,
    id: u64,
    /// The pointer is on the control, nothing over it.
    on: bool,
    at: [2]f32,
    pressed: bool,
    /// Its options are about to open, by the pointer resting on it.
    opening: bool,
    /// Its options are open.
    open: bool,
};

pub const Answer = union(enum) {
    hidden,
    /// Not yet: ask again in this many milliseconds.
    wait: i64,
    show,
};

pub fn step(s: *?Rest, in: Input) Answer {
    if (!in.on) {
        if (s.*) |r| if (r.id == in.id) {
            s.* = null;
        };
        return .hidden;
    }
    if (s.* == null or s.*.?.id != in.id or s.*.?.frame + 1 < in.frame)
        s.* = .{ .id = in.id, .at = in.at, .since = in.now, .open = in.open, .frame = in.frame };
    const r = &s.*.?;
    r.frame = in.frame;
    if (in.pressed) r.pressed = true;
    // Options opened or gone: where it stands changes, so it waits again.
    if (r.open != in.open) {
        r.open = in.open;
        r.shown = false;
        r.since = in.now;
    }
    if (r.pressed) return .hidden;
    if (r.shown) return .show;
    if (std.math.hypot(in.at[0] - r.at[0], in.at[1] - r.at[1]) > still) {
        r.at = in.at;
        r.since = in.now;
    }
    if (in.opening) {
        r.since = in.now;
        return .hidden;
    }
    const left = in.delay - (in.now - r.since);
    if (left > 0) return .{ .wait = left };
    r.shown = true;
    return .show;
}

const testing = std.testing;

const Over = struct { id: u64 = 1, on: bool = true, x: f32 = 0, pressed: bool = false, opening: bool = false, open: bool = false };

fn asked(s: *?Rest, now: i64, over: Over) std.meta.Tag(Answer) {
    return step(s, .{ .now = now, .frame = @intCast(@divTrunc(now, 10)), .delay = 500, .id = over.id, .on = over.on, .at = .{ over.x, 0 }, .pressed = over.pressed, .opening = over.opening, .open = over.open });
}

/// Each frame, 10 ms apart, from `a` to before `b`: none shows.
fn none(s: *?Rest, a: i64, b: i64, over: Over) !void {
    var t = a;
    while (t < b) : (t += 10) try testing.expect(asked(s, t, over) != .show);
}

test "a tooltip waits for the pointer to rest; crossing controls shows none" {
    var s: ?Rest = null;
    // Slowly along one control: never at rest.
    var t: i64 = 0;
    while (t < 2000) : (t += 10) try testing.expect(asked(&s, t, .{ .x = @floatFromInt(@divTrunc(t, 5)) }) != .show);
    // At rest on the next.
    try none(&s, 2000, 2500, .{ .id = 2 });
    try testing.expectEqual(.show, asked(&s, 2500, .{ .id = 2 }));
    // Shown, it stays while the pointer is on it, moving or not.
    try testing.expectEqual(.show, asked(&s, 2510, .{ .id = 2, .x = 15 }));
    // Off it and back: it waits again.
    try testing.expectEqual(.hidden, asked(&s, 2520, .{ .id = 2, .on = false }));
    try none(&s, 2530, 3030, .{ .id = 2 });
    try testing.expectEqual(.show, asked(&s, 3030, .{ .id = 2 }));
}

test "options first, then the tooltip; a press sends it away until the pointer leaves" {
    var s: ?Rest = null;
    try none(&s, 0, 500, .{ .opening = true });
    try none(&s, 500, 1000, .{ .open = true });
    try testing.expectEqual(.show, asked(&s, 1000, .{ .open = true }));
    try testing.expectEqual(.hidden, asked(&s, 1010, .{ .open = true, .pressed = true }));
    try none(&s, 1020, 3000, .{ .open = true });
    try none(&s, 3000, 5000, .{});
    // Its control gone for a while and back under the pointer: from the start.
    try none(&s, 6000, 6500, .{});
    try testing.expectEqual(.show, asked(&s, 6500, .{}));
}
