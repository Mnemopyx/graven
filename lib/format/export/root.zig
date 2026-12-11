//! Graven's export file, `.gxf` (`graven_format_export`; lib/format,
//! docs/source-layout.md; the owner, 2026-12-11): a file's records with
//! full 3D geometry in it, so a reader needs neither Graven nor zparades
//! to get the 3D model (the native `.graven` holds none: zparades makes
//! it again). Load and store are not built yet: see README.md.

const core = @import("graven_core");

pub const info: core.FormatInfo = .{
    .id = "export",
    .name = "Graven export file",
    .description = "A file's records with full 3D geometry inside, readable without Graven or zparades. Not built yet.",
    .extensions = &.{".gxf"},
    .media_type = "application/x-graven-export",
    .reads = false,
    .writes = false,
};
