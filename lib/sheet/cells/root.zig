//! The grid sheets stand on today (Mnemopyx, 2026-12-12, stage 2 of the
//! references work): tracks numbered per sheet (`axis.zig`), cells by
//! (row track, column track) with a table of the cells references name
//! (`grid.zig`), and zliveval's reference provider over them (`refs.zig`).
//! Moved here from `lib/core` on 2026-12-13, when `lib/core` became the
//! logical models only (the counted tree, sequences, the logical grid with
//! random IDs, actions). Sheets move onto those in a later stage, and this
//! folder then goes.

pub const axis = @import("axis.zig");
pub const grid = @import("grid.zig");
pub const refs = @import("refs.zig");

pub const TrackId = axis.TrackId;
pub const Grid = grid.Grid;
pub const CellId = grid.CellId;
pub const Book = refs.Book;

test {
    _ = axis;
    _ = grid;
    _ = refs;
}
