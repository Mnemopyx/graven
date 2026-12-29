//! Graven layout library: worksheets, panels, slots and reflow, union per
//! colour, DRC and output. Legends are set by glyphic (legend.zig) into
//! render.zig's geometry.
//!
//! Modules depend one way only. Each stage's result is a plain data
//! structure that can be dumped, diffed and tested.

pub const model = @import("model.zig");
pub const space_list = @import("space_list.zig");
/// Sheets as model, view and controller: the model is `graven_sheet`
/// (lib/sheet), its edits `edit.zig` there; the document applies blocks
/// (`Model.applySheetBlock`) and syncs what sheets drive.
pub const sheet = struct {
    const lib = @import("graven_sheet");
    pub const data = lib.model;
    pub const style = lib.style;
    pub const block = lib.block;
    pub const calc = lib.calc;
    pub const numfmt = lib.numfmt;
    pub const formats = lib.formats;
    pub const edit = lib.edit;
};
pub const tags = @import("tags.zig");
pub const keys = @import("graven_keys");
pub const units = @import("typed_units.zig");
/// gom4z's units (unit types, interfaces), replacing `units` field by field.
pub const gom_units = @import("gom4z").units;
pub const names = @import("names.zig");
pub const place = @import("place.zig");
pub const art = @import("art.zig");
pub const figure = @import("figure.zig");
pub const sketch_marks = @import("sketch_marks.zig");
pub const svg = @import("graven_format_svg").read;
pub const layout = @import("layout.zig");
pub const geometry = @import("geometry.zig");
pub const drc = @import("drc.zig");
pub const output = @import("graven_format_svg").write;
pub const native = @import("graven_format_native");
pub const format_image = @import("graven_format_image");
pub const linked = @import("linked.zig");
pub const history = @import("history.zig");
pub const extapi = @import("extapi.zig");
pub const circles = @import("circles.zig");
pub const fonts = @import("fonts.zig");
pub const import = @import("import.zig");
pub const xlsx_sheets = @import("xlsx_sheets.zig");
pub const datasheets = @import("graven_sheet").builtins;
pub const colour = @import("graven_colour");
pub const palette = @import("palette.zig");
pub const constrain = @import("constrain.zig");
pub const edit = @import("edit.zig");
pub const caret = @import("caret.zig");
pub const fab = @import("fab.zig");
pub const workarea = @import("workarea.zig");
pub const check = @import("check.zig");
pub const overhang = @import("overhang.zig");
pub const print_finish = @import("print_finish.zig");
pub const print_compare = @import("print_compare.zig");
pub const sheet_cut = @import("sheet_cut.zig");
pub const threemf = @import("graven_format_threemf");
pub const gcode = @import("graven_format_gcode");
pub const meshfile = @import("meshfile.zig");
pub const produce = @import("produce.zig");
pub const gerber = @import("graven_format_gerber");
pub const impose = @import("impose.zig");
pub const bed = @import("bed.zig");
pub const ground = @import("ground.zig");
pub const laid = @import("laid.zig");
pub const articles = @import("articles.zig");
pub const reactive = @import("reactive.zig");
pub const legend = @import("legend.zig");
pub const render = @import("render.zig");
pub const Render = render.Render;
pub const font = @import("graven_font");
pub const geom = @import("graven_geom");
pub const Face = font.Face;

/// Graven's version, recorded with the files it writes.
pub const version = "0.3.0";

pub const Model = model.Model;
pub const TileId = model.TileId;
pub const Labels = place.Labels;
pub const solve = place.solve;

/// Formulas and their known values, and the cells they read.
pub const formulas_test = @import("formulas_test.zig");

test {
    _ = formulas_test;
    _ = @import("sketch_exprs.zig");
    _ = @import("glyph_fill_test.zig");
    _ = @import("reactive_test.zig");
    @import("std").testing.refAllDecls(@This());
}
