//! The perceptual contrast review (Mnemopyx, 2026-12-15): wherever a
//! glyph colour is set against a solid ground, the pair is assessed
//! (APCA, `colour.contrast`) and a pair that fails is logged. Two places
//! for now: the interface's own text colours on its surfaces (each
//! scheme, when the theme is applied), and tiles' text on the fill under
//! it (placement's `low_contrast` issues, which also show as problems).
//!
//! The log is written, whenever it changes, to `contrast-review.json` in
//! the state folder (or `$GRAVEN_CONTRAST_LOG`), where `graven mcp` serves
//! it (tool contrast_review, resource graven://contrast-review).

const std = @import("std");
const dvui = @import("dvui");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const chrome = @import("chrome.zig");

const contrast = layout.colour.contrast;
const Color = layout.colour.Color;

var review: ?contrast.Review = null;

fn log() *contrast.Review {
    if (review == null) review = .init(std.heap.smp_allocator);
    return &review.?;
}

fn rgb(c: anytype) Color {
    return .{ .r = c.r, .g = c.g, .b = c.b };
}

/// Assesses the interface's text colours on its surfaces in both schemes,
/// at body size `px` (its font's, logical pixels): ink and muted text on
/// every surface it is drawn on, and the accent as a mark on the bars.
pub fn checkInterface(px: f64, time: i64) void {
    const r = log();
    r.forget("interface ");
    inline for (.{ "light", "dark" }) |name| {
        const s: chrome.Scheme = @field(chrome, name);
        const Pair = struct { text: []const u8, ground: []const u8, use: contrast.Use };
        const pairs = [_]Pair{
            .{ .text = "ink", .ground = "window", .use = .spot },
            .{ .text = "ink", .ground = "bar", .use = .spot },
            .{ .text = "ink", .ground = "surface", .use = .body },
            .{ .text = "ink", .ground = "field", .use = .body },
            .{ .text = "ink", .ground = "control", .use = .spot },
            .{ .text = "ink", .ground = "hover", .use = .spot },
            .{ .text = "ink", .ground = "press", .use = .spot },
            .{ .text = "ink", .ground = "accent_tint", .use = .spot },
            .{ .text = "ink", .ground = "accent", .use = .spot },
            .{ .text = "muted", .ground = "window", .use = .spot },
            .{ .text = "muted", .ground = "bar", .use = .spot },
            .{ .text = "muted", .ground = "surface", .use = .spot },
            .{ .text = "muted", .ground = "field", .use = .spot },
            .{ .text = "accent", .ground = "bar", .use = .non_text },
            .{ .text = "accent", .ground = "surface", .use = .non_text },
        };
        inline for (pairs) |p| {
            const t = rgb(@field(s, p.text));
            const g = rgb(@field(s, p.ground));
            _ = r.assess("interface " ++ name ++ ": " ++ p.text ++ " on " ++ p.ground, t, g, px, false, p.use, time) catch {};
        }
    }
    write();
}

/// One tile text found too close to its ground (a `low_contrast` problem).
pub const Found = struct { where: []const u8, text: Color, ground: Color, px: f64 };

/// Replaces the document's entries with `found` (after placement).
pub fn setDocument(found: []const Found, time: i64) void {
    const r = log();
    // Kept while still found (their first time kept); gone otherwise.
    var k: usize = 0;
    while (k < r.entries.items.len) {
        const e = r.entries.items[k];
        const still = std.mem.startsWith(u8, e.where, "interface ") or for (found) |f| {
            if (std.mem.eql(u8, f.where, e.where) and std.meta.eql(f.text, e.check.text) and std.meta.eql(f.ground, e.check.background)) break true;
        } else false;
        if (still) {
            k += 1;
        } else {
            r.gpa.free(e.where);
            _ = r.entries.orderedRemove(k);
            r.dirty = true;
        }
    }
    for (found) |f| _ = r.assess(f.where, f.text, f.ground, f.px, false, .spot, time) catch {};
    write();
}

/// Writes the log when it has changed.
fn write() void {
    const r = log();
    if (!r.dirty) return;
    r.dirty = false;
    var arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = platform.env("GRAVEN_CONTRAST_LOG") orelse (platform.appFile(a, .state, "contrast-review.json") catch return);
    var out: std.Io.Writer.Allocating = .init(a);
    r.writeJson(&out.writer) catch return;
    const io = dvui.io;
    if (std.fs.path.dirname(path)) |d| _ = platform.makeFolder(io, d);
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.written() }) catch {};
}
