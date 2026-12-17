//! The logical core of Graven's data model (Mnemopyx, 2026-12-13: "Core
//! contains logical data models and their data-agnostic manipulation"):
//! IDs, the counted tree, sequences, tables, spaces, model facets
//! (values attached by ID) and text attached by ID, and text addressing as a layer over 0-based
//! indices. Nothing here has a size, a place in space or a style: those
//! are models attached by ID above it. It depends on nothing of Graven,
//! nor anything outside the standard library.
//!
//! Each model is a folder: `model.zig`, the struct with its reads and its
//! operations as plain functions (views read it directly); `action.zig`,
//! the layer through which Graven changes it: actions as plain data,
//! `apply` giving each change's inverse (undo), `program` the fewest
//! actions re-creating it (saving). Every model has a `generation` its
//! changes bump, which derived caches compare (Mnemopyx, 2026-12-13: no
//! manual redraw, ever).

/// IDs: 128 random bits, made once by an action, kept.
pub const id = @import("id.zig");
pub const Id = id.Id;
/// The counted B+ tree, generic over a summary.
pub const counted_tree = @import("counted_tree.zig");
pub const CountedTree = counted_tree.CountedTree;
/// Members in order, by ID and by index.
pub const sequence = @import("sequence/root.zig");
pub const Sequence = sequence.Sequence;
/// Tables: two sequences and what lies where they cross (content by ID,
/// spans, ranges, moves).
pub const table = @import("table/root.zig");
pub const Table = table.Table;
/// Spaces: objects by ID in layers, nested, admitted by kind.
pub const space = @import("space/root.zig");
pub const Spaces = space.Spaces;
/// Model facets: values attached by ID (spatial, styling …).
pub const facet = @import("facet/root.zig");
pub const Facet = facet.Facet;
/// Text attached by ID (names, captions), owned by the store.
pub const text = @import("text/root.zig");
pub const Texts = text.Texts;
/// Actions written and read by reflection.
pub const codec = @import("codec.zig");
/// Text addresses over indices.
pub const address = struct {
    pub const a1 = @import("address/a1.zig");
};

/// An object's ID in its document: unique, kept for its life, never
/// reused; `.none` for no object. 128 random bits, made as a core `Id`
/// is (Mnemopyx, 2026-12-17: one swap onto core IDs); its own type until
/// the objects' `id` and `uid` merge.
pub const ObjectId = enum(u128) {
    none = 0,
    _,

    /// A new ID (`Id.fresh`: recorded by the edit that makes it).
    pub fn fresh() ObjectId {
        return @enumFromInt(@intFromEnum(id.Id.fresh()));
    }
};

/// Where imported content came from: the source's URI (relative to the
/// document when it lies in the document's folder, else absolute; a
/// fragment may name a part of it), the SHA-256 of what was read (64 hex
/// digits), so a change since can be seen, and when (Unix seconds).
pub const Source = struct {
    uri: []const u8,
    sha256: []const u8 = "",
    imported: i64 = 0,
};

/// What every file format Graven reads or writes itself says of itself
/// (Mnemopyx, 2026-12-11: each implementation under lib/format gives
/// properties its users may query). `graven_format` lists them all.
pub const FormatInfo = struct {
    /// Short, stable, as the format's directory is named ("native").
    id: []const u8,
    /// Its name as people know it ("Graven native file").
    name: []const u8,
    /// A sentence on what it holds and what Graven uses it for.
    description: []const u8,
    /// Extensions, the default first, with the dot (".gnf").
    extensions: []const []const u8,
    /// Its media (MIME) type, "" when it has none.
    media_type: []const u8 = "",
    /// Whether Graven reads it, writes it.
    reads: bool,
    writes: bool,

    /// The default file extension.
    pub fn extension(f: FormatInfo) []const u8 {
        return f.extensions[0];
    }

    /// Whether `path` ends in one of its extensions (case ignored).
    pub fn matches(f: FormatInfo, path: []const u8) bool {
        for (f.extensions) |e| {
            if (path.len >= e.len and asciiEqlIgnoreCase(path[path.len - e.len ..], e)) return true;
        }
        return false;
    }
};

fn asciiEqlIgnoreCase(x: []const u8, y: []const u8) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (lower(p) != lower(q)) return false;
    return true;
}

fn lower(b: u8) u8 {
    return if (b >= 'A' and b <= 'Z') b + 32 else b;
}

test {
    _ = id;
    _ = counted_tree;
    _ = sequence;
    _ = table;
    _ = space;
    _ = facet;
    _ = text;
    _ = codec;
    _ = address.a1;
}
