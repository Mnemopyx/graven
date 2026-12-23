//! Sheets' model (`graven_sheet`; the owner, 2026-12-11: sheets as model,
//! view and controller, the model a library of its own): a sheet's data,
//! its style, blocks of edits, formulas over a set of sheets, tables read
//! from CSV and the built-in sheets, and the edits a block makes to a
//! sheet (`edit.zig`). No document, no GUI: the document applies blocks
//! and syncs what sheets drive (`Model.applySheetBlock`, `syncSheets`);
//! the view is `apps/gui/sheet_view.zig` (docs/source-layout.md).

pub const model = @import("model.zig");
pub const style = @import("style.zig");
pub const block = @import("block.zig");
pub const edit = @import("edit.zig");
pub const calc = @import("calc.zig");
pub const formula = @import("formula.zig");
pub const compiled = @import("compiled.zig");
pub const values = @import("values.zig");
pub const book = @import("book.zig");
pub const cells = @import("cells/root.zig");
pub const numfmt = @import("numfmt.zig");
pub const formats = @import("formats.zig");
pub const csv = @import("graven_format_csv");
pub const builtins = @import("builtins.zig");

pub const Sheet = model.LegendSheet;
pub const Style = style.Style;
pub const Block = block.Block;

test {
    @import("std").testing.refAllDecls(@This());
}
