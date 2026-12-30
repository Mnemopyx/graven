//! Finds text with less height than its font needs: a container holding it
//! was given a size, and cuts it (Mnemopyx, 2026-12-30: some containers are
//! "required to not clip content"). On in the GUI tests, where one found is
//! an error, which fails the test, and with `GRAVEN_CLIP_LOG=1`.
//!
//! What is scrolled out of sight is not clipped: it has its height. What is
//! made for its content by hand belongs in `fitted.zig`.

const std = @import("std");
const builtin = @import("builtin");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const words = @import("words.zig");

pub var on = builtin.is_test;

/// Clipped in so many frames together (not one still being laid out, nor a
/// pane sliding in).
const frames = 4;

const Seen = struct { id: dvui.Id, n: u8 };
var last: [64]Seen = undefined;
var last_n: usize = 0;
/// Said already, by where it is made.
var said: [64]u64 = undefined;
var said_n: usize = 0;

/// Each frame, before it is drawn: what the last one cut is told of.
pub fn look() void {
    if (!on) return;
    defer dvui.debug.captureFrame();
    // (This frame's is under way already.)
    dvui.debug.capture_max = 2;
    if (dvui.debug.frames.items.len < 2) return;
    const f = &dvui.debug.frames.items[dvui.debug.frames.items.len - 2];
    const s = dvui.windowNaturalScale();
    var now: [64]Seen = undefined;
    var n: usize = 0;
    for (f.widgets.items) |w| {
        const name = w.name orelse continue;
        // (A text entry scrolls what it holds, which so has its height: the
        // entry itself is what must have room for a line.)
        for ([_][]const u8{ "Label", "TextLayout", "TextEntry" }) |k| {
            if (std.mem.eql(u8, name, k)) break;
        } else continue;
        // (Nothing drawn of it at all: in a view of no size, or new.)
        if (!(w.rect_border.w > 0)) continue;
        // (A layout's text may be smaller than its own font, down to the
        // finest used; an entry's is not.)
        const mixed = std.mem.eql(u8, name, "TextLayout") and !std.mem.endsWith(u8, w.src_file, "TextEntryWidget.zig");
        const font = if (mixed) words.font(.fine) else w.font;
        const need = @min(font.textHeight(), font.lineHeight()) * s;
        if (w.rect_content.h >= need - 1.5) continue;
        if (n == now.len) break;
        const before: u8 = for (last[0..last_n]) |x| {
            if (x.id == w.id) break x.n;
        } else 0;
        now[n] = .{ .id = w.id, .n = before +| 1 };
        n += 1;
        // (Looked at again, though nothing else moves.)
        if (before + 1 < frames) redraw.ask();
        if (before + 1 != frames) continue;
        const at = std.hash.Wyhash.hash(w.src_line, w.src_file);
        if (std.mem.indexOfScalar(u64, said[0..said_n], at) != null) continue;
        if (said_n < said.len) {
            said[said_n] = at;
            said_n += 1;
        }
        // Whose it is: the nearest thing around it made elsewhere, in Graven.
        var up = w;
        while (std.mem.eql(u8, up.src_file, w.src_file) or std.mem.startsWith(u8, up.src_file, "widgets/")) up = for (f.widgets.items) |x| {
            if (x.id == up.parent_id) break x;
        } else break;
        std.log.err("text is clipped: {s}:{d} ({s}) has {d:.1} px of the {d:.1} its line needs, in {s}:{d}; its container is to be sized by its content (fitted.zig)", .{ w.src_file, w.src_line, w.src_fn, w.rect_content.h, need, up.src_file, up.src_line });
    }
    last = now;
    last_n = n;
}
