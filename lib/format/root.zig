//! The file formats Graven reads or writes itself (`graven_format`; the
//! owner, 2026-12-11): one directory each under lib/format, each its own
//! module (`graven_format_<id>`) giving its `info` (`core.FormatInfo`:
//! name, description, extensions, media type, whether read, written).
//! Formats read and written through zparades and OCCT (STEP, glTF, OBJ)
//! are not here. See docs/source-layout.md.

const std = @import("std");
const core = @import("graven_core");

pub const Info = core.FormatInfo;

pub const native = @import("graven_format_native");
pub const @"export" = @import("graven_format_export");
pub const csv = @import("graven_format_csv");
pub const rtf = @import("graven_format_rtf");
pub const toml = @import("graven_format_toml");
pub const svg = @import("graven_format_svg");
pub const stl = @import("graven_format_stl");
pub const threemf = @import("graven_format_threemf");
pub const gerber = @import("graven_format_gerber");
pub const xlsx = @import("graven_format_xlsx");
pub const image = @import("graven_format_image");
pub const gcode = @import("graven_format_gcode");

/// Every format, Graven's own first.
pub const all = [_]Info{ native.info, @"export".info, svg.info, threemf.info, stl.info, gerber.info, xlsx.info, csv.info, rtf.info, toml.info, image.info, gcode.info };

/// The format named `id`, or null.
pub fn byId(id: []const u8) ?Info {
    for (all) |f| if (std.mem.eql(u8, f.id, id)) return f;
    return null;
}

/// The first format whose extensions `path` ends in, or null.
pub fn ofPath(path: []const u8) ?Info {
    for (all) |f| if (f.matches(path)) return f;
    return null;
}

test "every format says what it is, and is found by its extension" {
    for (all) |f| {
        try std.testing.expect(f.name.len > 0 and f.description.len > 0 and f.extensions.len > 0);
        try std.testing.expectEqualStrings(f.id, byId(f.id).?.id);
    }
    try std.testing.expectEqualStrings("native", ofPath("Keypad.GNF").?.id);
    try std.testing.expect(ofPath("keypad.graven") == null);
    try std.testing.expectEqualStrings(".gxf", byId("export").?.extension());
}
