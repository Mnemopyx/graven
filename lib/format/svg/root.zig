//! SVG (`graven_format_svg`; lib/format, docs/source-layout.md): drawings
//! read as figures (`read.zig`), and Graven's SVG output: panels, figures,
//! print and cut files (`write.zig`).

const core = @import("graven_core");
pub const read = @import("read.zig");
pub const write = @import("write.zig");

pub const info: core.FormatInfo = .{
    .id = "svg",
    .name = "SVG drawing",
    .description = "Scalable Vector Graphics: drawings imported as figures; panels, figures and manufacturing plans' print and cut files written, mm, exact curves.",
    .extensions = &.{".svg"},
    .media_type = "image/svg+xml",
    .reads = true,
    .writes = true,
};

test {
    _ = read;
    _ = write;
}
