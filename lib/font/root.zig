//! Graven font library: a thin Zig layer over HarfBuzz.
//!
//! HarfBuzz is the only font parser. Font bytes are owned here; glyph
//! outlines come in font units, as lines, native quadratics and cubics;
//! metrics such as cap height are measured from glyphs, not read from OS/2.
//! Libraries never touch the file system or the console: callers pass bytes in.

const face = @import("face.zig");
/// Containers: sfnt kinds and outlines, WOFF and WOFF2 unwrapped.
pub const container = @import("container.zig");
/// Grapheme clusters: what a reader takes for one character.
pub const graphemes = @import("graphemes.zig");
/// A legacy `kern` table from GPOS, for FreeType-kerned text (DVUI's).
pub const legacy_kern = @import("legacy_kern.zig");

/// The stroke font built into Graven: Hershey's Roman Simplex
/// (`scripts/hershey-font.py`).
pub const hershey_simplex = @embedFile("hershey-simplex.ttf");

pub const Face = face.Face;
pub const faceCount = face.faceCount;
const std = @import("std");
pub const Error = face.Error;

test {
    @import("std").testing.refAllDecls(@This());
    _ = face;
    _ = container;
    _ = graphemes;
    _ = legacy_kern;
}

test "the stroke font: hairlines, a pen of its own" {
    const f = try Face.init(std.testing.allocator, hershey_simplex, 0);
    defer f.deinit();
    try std.testing.expectEqual(840, f.pen.?.width);
    try std.testing.expectEqual(10500, (try f.capHeight()).?);
    try std.testing.expect(f.glyph(0x2300) != null);
    const testdata = @import("graven_testdata");
    const t = try Face.init(std.testing.allocator, testdata.truetype, 0);
    defer t.deinit();
    try std.testing.expect(t.pen == null);
}

test "x-height is measured from x's outline" {
    const testdata = @import("graven_testdata");
    const fallback = try Face.init(std.testing.allocator, testdata.fallback, 0);
    defer fallback.deinit();
    try std.testing.expectEqual(@as(?f64, 300), try fallback.xHeight());
    const main = try Face.init(std.testing.allocator, testdata.truetype, 0);
    defer main.deinit();
    try std.testing.expectEqual(@as(?f64, null), try main.xHeight());
}
