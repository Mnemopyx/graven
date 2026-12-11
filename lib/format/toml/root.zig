//! TOML (`graven_format_toml`; lib/format, docs/source-layout.md): the
//! reader and writer are `toml.zig`, which imports nothing but std, so
//! the build script reads extensions' manifests with it too.

const core = @import("graven_core");
const toml = @import("toml.zig");

pub const info: core.FormatInfo = .{
    .id = "toml",
    .name = "TOML",
    .description = "Settings as keys and tables: Graven's configuration, project files (graven-project.toml) and extension manifests.",
    .extensions = &.{".toml"},
    .media_type = "application/toml",
    .reads = true,
    .writes = true,
};

pub const Value = toml.Value;
pub const Entry = toml.Entry;
pub const Diagnostic = toml.Diagnostic;
pub const ParseError = toml.ParseError;
pub const Doc = toml.Doc;
pub const parse = toml.parse;

test {
    _ = toml;
}
