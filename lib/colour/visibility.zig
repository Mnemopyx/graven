//! How well a thing drawn can be seen, measured from its pixels
//! (Mnemopyx, 2026-12-30: "There must be a way to audit all visual elements
//! for sufficient human-perceived visual contrast").
//!
//! `contrast.zig` judges a pair of colours someone wrote down. This judges
//! what was drawn: the pixels just before a thing was drawn and just after
//! it. Whatever changed is the thing, whatever was there is its ground, so
//! opacity, gradients, thin strokes and icons of several colours all count
//! as they came out. Each changed pixel has an APCA Lc against the pixel it
//! replaced.

const std = @import("std");
const contrast = @import("contrast.zig");
const Color = @import("root.zig").Color;

/// A thing drawn, by what it has to do.
pub const Kind = enum {
    /// Words to be read.
    text,
    /// A picture to be told from other pictures.
    icon,
    /// A small solid mark: a status dot, an underline, a check.
    mark,
    /// A hairline or a border: only where one thing ends.
    line,
};

/// The |Lc| a thing needs, from APCA's published levels: 60 the least for
/// text to be read, 45 for pictograms with fine detail, 30 for solid marks
/// and the least for any text at all (APCA names disabled and placeholder
/// text), 15 where a line stops being seen by many people. `faint`: drawn
/// faint on purpose, as what cannot be used now is.
pub fn needed(kind: Kind, faint: bool) f64 {
    return switch (kind) {
        .text => if (faint) 30 else 60,
        .icon => if (faint) 30 else 45,
        .mark => if (faint) 15 else 30,
        .line => 15,
    };
}

pub const Seen = struct {
    /// |Lc| of its clearest part (the clearest tenth of it, so neither one
    /// stray pixel nor the soft edges of a letter decide).
    lc: f64 = 0,
    /// The share of it that is as good as invisible, 0..1: pieces under
    /// Lc 15 lying against the ground, with no clear outline round them. A
    /// dark fill inside a light outline is not lost; a dark arrow on a dark
    /// bar is.
    lost: f64 = 0,
    /// A pixel of the clearest part, and the ground it is on.
    ink: Color = .{ .r = 0, .g = 0, .b = 0 },
    ground: Color = .{ .r = 0, .g = 0, .b = 0 },
    /// Pixels it changed.
    pixels: usize = 0,
};

/// Under this a pixel is not seen as different from its ground.
const unseen = 15;

/// `before` and `after`, `w` x `h` opaque pixels each (row by row).
/// `strong`, if given (`w * h`), is set where the thing is clear.
pub fn measure(gpa: std.mem.Allocator, before: []const Color, after: []const Color, w: usize, h: usize, strong: ?[]bool) std.mem.Allocator.Error!Seen {
    const n = w * h;
    std.debug.assert(before.len == n and after.len == n);
    if (strong) |s| @memset(s, false);
    // -1 where nothing was drawn.
    const lcs = try gpa.alloc(f32, n);
    defer gpa.free(lcs);
    var list: std.ArrayList(f32) = .empty;
    defer list.deinit(gpa);
    // Neighbouring pixels mostly repeat a pair.
    var last_b: Color = .{ .r = 0, .g = 0, .b = 0 };
    var last_a = last_b;
    var last: f32 = 0;
    for (before, after, lcs) |b, a, *l| {
        if (b.r == a.r and b.g == a.g and b.b == a.b) {
            l.* = -1;
            continue;
        }
        if (!std.meta.eql(b, last_b) or !std.meta.eql(a, last_a)) {
            last_b = b;
            last_a = a;
            last = @floatCast(@abs(contrast.lc(a, b)));
        }
        l.* = last;
        try list.append(gpa, last);
    }
    if (list.items.len == 0) return .{};
    std.mem.sort(f32, list.items, {}, std.sort.desc(f32));
    const at = list.items[@min(list.items.len / 10, list.items.len - 1)];
    var out: Seen = .{ .lc = at, .pixels = list.items.len };
    var found = false;
    for (lcs, 0..) |l, i| {
        if (l >= at and !found) {
            found = true;
            out.ink = after[i];
            out.ground = before[i];
        }
        if (strong) |s| s[i] = l >= unseen and l >= at * 0.6;
    }
    out.lost = try lostShare(gpa, lcs, w, h, list.items.len);
    return out;
}

/// How far a clear pixel vouches for the faint ones beside it: the soft
/// edge of a stroke.
const edge = 2;

fn lostShare(gpa: std.mem.Allocator, lcs: []const f32, w: usize, h: usize, total: usize) !f64 {
    const State = enum(u8) { other, faint, done };
    const state = try gpa.alloc(State, w * h);
    defer gpa.free(state);
    for (0..h) |y| for (0..w) |x| {
        const l = lcs[y * w + x];
        state[y * w + x] = if (l < 0 or l >= unseen or near(lcs, w, h, x, y, .clear)) .other else .faint;
    };
    var stack: std.ArrayList(usize) = .empty;
    defer stack.deinit(gpa);
    var lost: usize = 0;
    for (0..w * h) |start| {
        if (state[start] != .faint) continue;
        // One piece: all of it, and whether it lies against the ground.
        var size: usize = 0;
        var open = false;
        state[start] = .done;
        try stack.append(gpa, start);
        while (stack.pop()) |i| {
            size += 1;
            const x = i % w;
            const y = i / w;
            if (near(lcs, w, h, x, y, .ground)) open = true;
            if (x > 0 and state[i - 1] == .faint) try push(gpa, &stack, state, i - 1);
            if (x + 1 < w and state[i + 1] == .faint) try push(gpa, &stack, state, i + 1);
            if (y > 0 and state[i - w] == .faint) try push(gpa, &stack, state, i - w);
            if (y + 1 < h and state[i + w] == .faint) try push(gpa, &stack, state, i + w);
        }
        if (open) lost += size;
    }
    return @as(f64, @floatFromInt(lost)) / @as(f64, @floatFromInt(total));
}

fn push(gpa: std.mem.Allocator, stack: *std.ArrayList(usize), state: anytype, i: usize) !void {
    state[i] = .done;
    try stack.append(gpa, i);
}

fn near(lcs: []const f32, w: usize, h: usize, x: usize, y: usize, what: enum { clear, ground }) bool {
    const r: usize = if (what == .clear) edge else 1;
    for (y -| r..@min(h, y + r + 1)) |yy| for (x -| r..@min(w, x + r + 1)) |xx| {
        const l = lcs[yy * w + xx];
        if (if (what == .clear) l >= unseen else l < 0) return true;
    };
    return false;
}

const t = std.testing;

/// A 20 x 20 field of `ground` with squares painted over it.
fn painted(ground: Color, squares: []const struct { at: usize, size: usize, c: Color }) [400]Color {
    var out: [400]Color = @splat(ground);
    for (squares) |s| for (s.at..s.at + s.size) |y| for (s.at..s.at + s.size) |x| {
        out[y * 20 + x] = s.c;
    };
    return out;
}

test "visibility: dark ink on a dark bar is lost, light ink is seen" {
    const bar: Color = .hex("#23272d");
    const before = painted(bar, &.{});
    const dark = painted(bar, &.{.{ .at = 5, .size = 10, .c = .hex("#2a2530") }});
    const bad = try measure(t.allocator, &before, &dark, 20, 20, null);
    try t.expect(bad.lc < needed(.icon, true));
    try t.expectApproxEqAbs(@as(f64, 1), bad.lost, 1e-9);
    const light = painted(bar, &.{.{ .at = 5, .size = 10, .c = .hex("#ece6f2") }});
    const good = try measure(t.allocator, &before, &light, 20, 20, null);
    try t.expect(good.lc >= needed(.icon, false));
    try t.expectEqual(@as(f64, 0), good.lost);
}

test "visibility: a dark fill inside a light outline is not lost" {
    const bar: Color = .hex("#23272d");
    const before = painted(bar, &.{});
    const after = painted(bar, &.{ .{ .at = 2, .size = 16, .c = .hex("#ece6f2") }, .{ .at = 4, .size = 12, .c = .hex("#2a2530") } });
    const s = try measure(t.allocator, &before, &after, 20, 20, null);
    try t.expectEqual(@as(f64, 0), s.lost);
}
