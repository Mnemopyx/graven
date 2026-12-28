//! 3MF (`graven_format_threemf`; lib/format, docs/source-layout.md):
//! written for multi-colour 3D printing (`write.zig`), read as 3D
//! references (`read.zig`).

const core = @import("graven_core");
pub const write = @import("write.zig");
pub const read = @import("read.zig");

pub const info: core.FormatInfo = .{
    .id = "threemf",
    .name = "3MF package",
    .description = "3D Manufacturing Format: Graven writes each part's colour regions as meshes for multi-colour printing, and reads meshes as 3D references.",
    .extensions = &.{".3mf"},
    .media_type = "model/3mf",
    .reads = true,
    .writes = true,
};

// The writer's names, as `layout.threemf` had them.
pub const Mesh = write.Mesh;
pub const default_tolerance = write.default_tolerance;
pub const prism = write.prism;
pub const Band = write.Band;
pub const solid = write.solid;
pub const weld = write.weld;
pub const closed = write.closed;
pub const volume = write.volume;
pub const Part = write.Part;
pub const Grouping = write.Grouping;
pub const parts = write.parts;
pub const pieces = write.pieces;
pub const Bed = write.Bed;
pub const orient = write.orient;
pub const package = write.package;
pub const packageNamed = write.packageNamed;
pub const Meta = write.Meta;
pub const packageMeta = write.packageMeta;
pub const packageNamedMeta = write.packageNamedMeta;
pub const packageFilaments = write.packageFilaments;
pub const Reads = write.Reads;
pub const finish = write.finish;

test {
    _ = write;
    _ = read;
}
