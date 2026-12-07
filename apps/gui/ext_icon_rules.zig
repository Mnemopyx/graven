//! An extension's icon (the owner, 2026-12-07): an SVG in Graven's icon
//! style (Style B), shipped inside the extension's .wasm as custom section
//! `graven.icon`. What it may hold, checked before it is drawn, since it
//! comes from a third party: a 24-unit view box; only paths, lines,
//! rectangles, circles, ellipses, polylines, polygons and groups; fills
//! and strokes only from Style B's ink and role slots (so it follows the
//! theme); no text, images, links, styles, scripts or entities.
//! Shared by the GUI (apps/gui/ext_icon.zig) and `graven icon-check`.

const std = @import("std");

pub const section = "graven.icon";
pub const max_bytes = 32 * 1024;

/// Style B's ink and slot colours (scripts/icons.py: INK, SLOT).
pub const palette = [_][]const u8{ "#2a2530", "#fbfaf7", "#d6d3cc", "#8fd1c3", "#f4c95d", "#f0907a", "#8fc1f0", "#ff5a1f", "#d4e4ef" };
/// The same on a dark scheme (scripts/icons.py: DARK_INK, DARK), in
/// `palette`'s order.
pub const dark_palette = [_][]const u8{ "#ece6f2", "#3e3150", "#5d5468", "#2f7e70", "#a77f12", "#b14a33", "#2a6fae", "#ff7a3d", "#34495a" };

/// `svg` with its colours for a dark scheme (Style B's dark slots).
pub fn darkened(a: std.mem.Allocator, svg: []const u8) ![]u8 {
    const out = try a.dupe(u8, svg);
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, out, i, '#')) |p| {
        i = p + 1;
        if (p + 7 > out.len) break;
        for (palette, dark_palette) |l, d| if (std.ascii.eqlIgnoreCase(out[p .. p + 7], l)) {
            @memcpy(out[p .. p + 7], d);
            break;
        };
    }
    return out;
}

/// The role slots a generated icon picks from, by its extension's id.
pub const slot_names = [_][]const u8{ "base", "subject", "mark", "focus" };
pub const slot_colours = [_][]const u8{ "#8fd1c3", "#f4c95d", "#f0907a", "#8fc1f0" };
pub const ink = "#2a2530";

const elements = [_][]const u8{ "svg", "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon" };
const banned = [_][]const u8{ "href", "style", "<!", "<script", "<text", "<image", "<foreignObject", "url(", "@import", " on" };

/// Custom section `name` of WebAssembly module `wasm`, if it has one.
pub fn customSection(wasm: []const u8, name: []const u8) ?[]const u8 {
    if (wasm.len < 8 or !std.mem.eql(u8, wasm[0..4], "\x00asm")) return null;
    var i: usize = 8;
    while (i < wasm.len) {
        const id = wasm[i];
        i += 1;
        const size = leb(wasm, &i) orelse return null;
        if (size > wasm.len - i) return null;
        const body = wasm[i .. i + size];
        i += size;
        if (id != 0) continue;
        var j: usize = 0;
        const n = leb(body, &j) orelse continue;
        if (n > body.len - j) continue;
        if (std.mem.eql(u8, body[j .. j + n], name)) return body[j + n ..];
    }
    return null;
}

fn leb(s: []const u8, i: *usize) ?usize {
    var v: usize = 0;
    var shift: u6 = 0;
    while (i.* < s.len) {
        const b = s[i.*];
        i.* += 1;
        v |= @as(usize, b & 0x7f) << shift;
        if (b & 0x80 == 0) return v;
        if (shift >= 28) return null;
        shift += 7;
    }
    return null;
}

/// Why `svg` is not an icon Graven draws; null: it is.
pub fn problem(svg: []const u8) ?[]const u8 {
    if (svg.len > max_bytes) return "it is over 32 KB";
    const t = std.mem.trim(u8, svg, " \t\r\n");
    if (!std.mem.startsWith(u8, t, "<svg")) return "it does not start with <svg>";
    if (std.mem.indexOf(u8, t, "viewBox=\"0 0 24 24\"") == null) return "its viewBox is not \"0 0 24 24\"";
    for (banned) |b| if (std.mem.indexOf(u8, t, b) != null) return if (b[0] == '<') "it holds an element other than shapes" else "it holds a link, style, script or event";
    // Every element one of the shapes.
    var k: usize = 0;
    while (std.mem.indexOfScalarPos(u8, t, k, '<')) |lt| {
        k = lt + 1;
        if (k < t.len and t[k] == '/') continue;
        var e = k;
        while (e < t.len and (std.ascii.isAlphanumeric(t[e]) or t[e] == ':' or t[e] == '-')) e += 1;
        const tag = t[k..e];
        var ok = false;
        for (elements) |x| ok = ok or std.mem.eql(u8, x, tag);
        if (!ok) return "it holds an element other than shapes";
    }
    // Colours only from the palette.
    for ([_][]const u8{ "fill=\"", "stroke=\"", "color=\"" }) |attr| {
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, t, at, attr)) |p| {
            const v0 = p + attr.len;
            const v1 = std.mem.indexOfScalarPos(u8, t, v0, '"') orelse return "an attribute is not closed";
            at = v1;
            // stroke-width="…" and the like are not colours.
            if (p > 0 and t[p - 1] == '-') continue;
            const v = t[v0..v1];
            if (std.mem.eql(u8, v, "none")) continue;
            var ok = false;
            for (palette) |c| ok = ok or std.ascii.eqlIgnoreCase(c, v);
            if (!ok) return "a colour is not Style B's ink or one of its slots";
        }
    }
    return null;
}

/// The letters a generated icon carries: the first of each of the name's
/// first two words, upper case.
pub fn initials(name: []const u8, buf: *[2]u8) []const u8 {
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, name, " -_.");
    while (it.next()) |w| {
        if (n == 2) break;
        if (std.ascii.isAlphanumeric(w[0])) {
            buf[n] = std.ascii.toUpper(w[0]);
            n += 1;
        }
    }
    if (n == 0) {
        buf[0] = '?';
        n = 1;
    }
    return buf[0..n];
}

/// The slot a generated icon is filled with: the same for an id always.
pub fn slotFor(id: []const u8) usize {
    return @intCast(std.hash.Wyhash.hash(0, id) % slot_colours.len);
}

test "an icon section is found, and shapes in Style B's colours pass" {
    const good = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><path d=\"M2 2 L20 2\" fill=\"none\" stroke=\"#2a2530\" stroke-width=\"1.35\"/></svg>";
    try std.testing.expectEqual(@as(?[]const u8, null), problem(good));
    try std.testing.expect(problem("<svg viewBox=\"0 0 24 24\"><text>x</text></svg>") != null);
    try std.testing.expect(problem("<svg viewBox=\"0 0 24 24\"><path fill=\"#ff0000\"/></svg>") != null);
    const wasm = "\x00asm\x01\x00\x00\x00" ++ "\x00\x0e\x0bgraven.iconAB";
    try std.testing.expectEqualStrings("AB", customSection(wasm, section).?);
    var b: [2]u8 = undefined;
    try std.testing.expectEqualStrings("GB", initials("Gridfinity bin", &b));
}
