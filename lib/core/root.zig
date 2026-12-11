//! What every Graven model shares (the documents' and the activities'
//! models, `lib/sheet` among them): object IDs and where imported
//! content came from. Depends on nothing.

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
