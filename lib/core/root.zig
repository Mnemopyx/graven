//! What every Graven model shares (the documents' and the activities'
//! models, `lib/sheet` among them): object IDs, where imported content
//! came from, and the grid that sheets (and later tracks and grids of
//! tiles) stand on, with the references formulas hold into it (Mnemopyx,
//! 2026-12-12: everything new for grids and references goes here). It
//! depends on zliveval (it is zliveval's reference provider) and on
//! nothing of Graven outside itself.

/// One axis of tracks: a counted B+ tree of track IDs.
pub const axis = @import("axis.zig");
/// Cells, content placed at them, spans, ranges, structural edits, moves.
pub const grid = @import("grid.zig");
/// References into a project's grids: zliveval's provider.
pub const refs = @import("refs.zig");

pub const TrackId = axis.TrackId;
pub const Grid = grid.Grid;
pub const CellId = grid.CellId;
pub const Book = refs.Book;

/// An object's ID in its document: unique, kept for its life, never
/// reused; `.none` for no object.
pub const ObjectId = enum(u32) { none = 0, _ };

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
    _ = axis;
    _ = grid;
    _ = refs;
}
