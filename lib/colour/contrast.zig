//! Perceptual contrast of text on a solid background (Mnemopyx,
//! 2026-12-15: "When setting colors for glyphs against a solid background,
//! apply a perceptual assessment of contrast and flag combinations that
//! don't pass to a log that is readable through MCP").
//!
//! The measure is APCA (Accessible Perceptual Contrast Algorithm, SAPC
//! 0.0.98G-4g constants, the one WCAG 3 drafts use): a lightness contrast
//! `Lc` from about -108 to 106, positive for dark text on a light ground,
//! negative for light on dark. Unlike WCAG 2's ratio it is not symmetric
//! (light on dark needs a little more), and it judges mid-tones properly,
//! where the ratio passes pairs people cannot read.
//!
//! What `Lc` a pair needs depends on the text: smaller and lighter text
//! needs more. `needed` follows APCA's simple ("Bronze") levels, read by
//! size in CSS pixels (1 px = 1/96 in, as on a screen at arm's length; a
//! printed piece read at the same distance takes the same), bold counted
//! as half as large again: Lc 90 for body text under 18 px, 75 up to it,
//! 60 for 24 px, 45 for 36 px. Short spot text (a key's legend, a tab's
//! name) may go 15 lower; a non-text mark needs Lc 15.
//!
//! A `Review` keeps the pairs that failed, once each per place, newest
//! last; it writes itself as JSON for a reader (Graven's MCP server).

const std = @import("std");
const Color = @import("root.zig").Color;

/// Screen luminance Y of an sRGB colour (APCA's simple 2.4 exponent, its
/// coefficients), soft-clamped near black as APCA does.
pub fn luminance(c: Color) f64 {
    const lin = struct {
        fn f(v: u8) f64 {
            return std.math.pow(f64, @as(f64, @floatFromInt(v)) / 255.0, 2.4);
        }
    }.f;
    const y = 0.2126729 * lin(c.r) + 0.7151522 * lin(c.g) + 0.0721750 * lin(c.b);
    const thresh = 0.022;
    return if (y < thresh) y + std.math.pow(f64, thresh - y, 1.414) else y;
}

/// APCA lightness contrast Lc of `text` on `background`: positive for dark
/// on light, negative for light on dark; 0 below APCA's noise floor.
pub fn lc(text: Color, background: Color) f64 {
    const yt = luminance(text);
    const yb = luminance(background);
    if (@abs(yb - yt) < 0.0005) return 0;
    const scale = 1.14;
    const offset = 0.027;
    if (yb > yt) {
        const s = (std.math.pow(f64, yb, 0.56) - std.math.pow(f64, yt, 0.57)) * scale;
        return if (s < 0.1) 0 else (s - offset) * 100;
    }
    const s = (std.math.pow(f64, yb, 0.65) - std.math.pow(f64, yt, 0.62)) * scale;
    return if (s > -0.1) 0 else (s + offset) * 100;
}

/// What the glyphs are for: what level of reading they must bear.
pub const Use = enum {
    /// Running text, read line after line.
    body,
    /// A few words read at a glance: a legend, a label, a tab's name.
    spot,
    /// A mark that is not read as text (an icon's outline, a divider).
    non_text,
};

/// The CSS pixels of text whose em is `em_mm` millimetres.
pub fn pxOfEm(em_mm: f64) f64 {
    return em_mm / (25.4 / 96.0);
}

/// The |Lc| text `px` CSS pixels tall (its em), `bold` or not, used as
/// `use`, needs (APCA's simple levels).
pub fn needed(px: f64, bold: bool, use: Use) f64 {
    if (use == .non_text) return 15;
    const eff = if (bold) px * 1.5 else px;
    const body: f64 = if (eff >= 36) 45 else if (eff >= 24) 60 else if (eff >= 18) 75 else if (eff >= 14) 90 else 100;
    return if (use == .spot) @max(30, body - 15) else body;
}

/// One assessment: the pair, its Lc and what it needed.
pub const Check = struct {
    text: Color,
    background: Color,
    lc: f64,
    needed: f64,

    pub fn passes(c: Check) bool {
        return @abs(c.lc) >= c.needed;
    }
};

pub fn check(text: Color, background: Color, px: f64, bold: bool, use: Use) Check {
    return .{ .text = text, .background = background, .lc = lc(text, background), .needed = needed(px, bold, use) };
}

/// The pairs that failed, each once per place (`where`), newest last; at
/// most `capacity` kept, the oldest dropped.
pub const Review = struct {
    pub const capacity = 256;

    pub const Entry = struct {
        check: Check,
        px: f64,
        bold: bool,
        use: Use,
        /// Where: what set the colours ("ui light: muted on bar", "tile K12
        /// track 0 on panel Front").
        where: []const u8,
        /// Seconds since 1970 when first seen.
        seen: i64,
    };

    gpa: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    /// Changed since last written out.
    dirty: bool = false,

    pub fn init(gpa: std.mem.Allocator) Review {
        return .{ .gpa = gpa };
    }

    pub fn deinit(r: *Review) void {
        for (r.entries.items) |e| r.gpa.free(e.where);
        r.entries.deinit(r.gpa);
    }

    /// Forgets every entry whose place starts with `prefix` (before the
    /// places it covers are assessed again).
    pub fn forget(r: *Review, prefix: []const u8) void {
        var k: usize = 0;
        while (k < r.entries.items.len) {
            if (std.mem.startsWith(u8, r.entries.items[k].where, prefix)) {
                r.gpa.free(r.entries.items[k].where);
                _ = r.entries.orderedRemove(k);
                r.dirty = true;
            } else k += 1;
        }
    }

    /// Assesses a pair at `where`; logs it if it fails (once per place and
    /// pair: a pair already logged there keeps its first time). Returns
    /// the check.
    pub fn assess(r: *Review, where: []const u8, text: Color, background: Color, px: f64, bold: bool, use: Use, now: i64) std.mem.Allocator.Error!Check {
        const c = check(text, background, px, bold, use);
        if (c.passes()) return c;
        for (r.entries.items) |e| if (std.mem.eql(u8, e.where, where) and std.meta.eql(e.check.text, text) and std.meta.eql(e.check.background, background)) return c;
        if (r.entries.items.len >= capacity) {
            r.gpa.free(r.entries.items[0].where);
            _ = r.entries.orderedRemove(0);
        }
        try r.entries.append(r.gpa, .{ .check = c, .px = px, .bold = bold, .use = use, .where = try r.gpa.dupe(u8, where), .seen = now });
        r.dirty = true;
        return c;
    }

    /// The entries as JSON: {"measure": ..., "failures": [...]}.
    pub fn writeJson(r: *const Review, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.writeAll("{\"measure\":\"APCA 0.0.98G-4g Lc; needed by APCA simple levels\",\"failures\":[");
        for (r.entries.items, 0..) |e, k| {
            if (k > 0) try w.writeByte(',');
            try writeEntryJson(w, e);
        }
        try w.writeAll("]}\n");
    }
};

pub fn writeEntryJson(w: *std.Io.Writer, e: Review.Entry) std.Io.Writer.Error!void {
    var b0: [7]u8 = undefined;
    var b1: [7]u8 = undefined;
    try w.print("{{\"where\":{f},\"text\":\"{s}\",\"background\":\"{s}\",\"lc\":{d:.1},\"needed\":{d:.0},\"px\":{d:.1},\"bold\":{},\"use\":\"{s}\",\"seen\":{d}}}", .{
        std.json.fmt(e.where, .{}), e.check.text.format(&b0), e.check.background.format(&b1), e.check.lc, e.check.needed, e.px, e.bold, @tagName(e.use), e.seen,
    });
}

test "contrast: APCA's reference values" {
    const t = std.testing;
    try t.expectApproxEqAbs(@as(f64, 63.06), lc(.hex("#888888"), .hex("#ffffff")), 0.05);
    try t.expectApproxEqAbs(@as(f64, -68.54), lc(.hex("#ffffff"), .hex("#888888")), 0.05);
    try t.expectApproxEqAbs(@as(f64, 58.15), lc(.hex("#000000"), .hex("#aaaaaa")), 0.05);
    try t.expectApproxEqAbs(@as(f64, -56.24), lc(.hex("#aaaaaa"), .hex("#000000")), 0.05);
    try t.expectApproxEqAbs(@as(f64, 106.04), lc(.hex("#000000"), .hex("#ffffff")), 0.05);
}

test "contrast: the review logs a failing pair once per place" {
    const t = std.testing;
    var r: Review = .init(t.allocator);
    defer r.deinit();
    _ = try r.assess("a", .hex("#999999"), .hex("#aaaaaa"), 16, false, .spot, 1);
    _ = try r.assess("a", .hex("#999999"), .hex("#aaaaaa"), 16, false, .spot, 2);
    _ = try r.assess("a", .hex("#000000"), .hex("#ffffff"), 16, false, .spot, 3);
    try t.expectEqual(@as(usize, 1), r.entries.items.len);
    r.forget("a");
    try t.expectEqual(@as(usize, 0), r.entries.items.len);
}
