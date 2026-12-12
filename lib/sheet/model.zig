//! A sheet's data (the model of sheets' model, view and controller; the
//! owner, 2026-12-11): its grid of cells, its columns' formats, its
//! merges and its one style. Reads only; every change is an edit of a
//! block (`block.zig`), applied by `edit.zig` (the document applies
//! blocks, `Model.applySheetBlock`). The `graven_sheet` library
//! depends on no document and no GUI.

const std = @import("std");
const core = @import("graven_core");
const datasheets_ = @import("builtins.zig");
const colour_ = @import("graven_colour");
const sheet_calc_ = @import("calc.zig");
const units_ = @import("zparades_constraint").units;
pub const Style = @import("style.zig").Style;

const Allocator = std.mem.Allocator;
const ObjectId = core.ObjectId;
const PrototypeId = core.ObjectId;
const FlowSource = core.Source;

/// What a build sheet makes (the owner, 2026-12-05: the board-game
/// tutorial's decks, notes and deeds): a tile of `prototype` for each row,
/// or as many as its cell in column `quantity` says (empty: 1), in the
/// sheet's order, placed in flow `flow`. The sheet drives their slots by
/// column name, as a legend sheet drives its keys'. The tiles follow the
/// rows: made, dropped and renamed after every action.
pub const SheetBuild = struct {
    prototype: PrototypeId,
    flow: ObjectId,
    /// The column giving each row's quantity, by name; "" for none (one
    /// each).
    quantity: []const u8 = "",
};


/// A legend sheet: the content of a keypad's keys' slots, as a table, as
/// in a spreadsheet. Each row is a key, found by its name (its tile's
/// designator) among the keys in the sheet's scope; each column a slot,
/// by its name (a prototype track's), on the key or on a tile at the same
/// grid place in a grid linked with the key's (a legend printed on the
/// plate beside it). The sheet drives those slots: their content is the
/// cells', and editing a slot on its key edits the cell (`syncSheets`).
pub const LegendSheet = struct {
    id: ObjectId = .none,
    name: []const u8,
    /// The keys it covers: those of a grid, of a track's flow, or of a
    /// panel (its grids' and tracks'), by the ID of that object.
    scope: ObjectId,
    /// The sheet: a plain grid of cells (the owner, 2026-12-11). Its first
    /// row holds the columns' titles (A1 the names' title), its first
    /// column the rows' names; both are ordinary cells. What the model
    /// reads from them: a legend sheet's titles name its slots and its
    /// names its keys; a text sheet's titles its languages; a data
    /// sheet's names and titles name its cells (`sheet.row.column`).
    /// Rows and columns "of the sheet" below (`rows()`, `columnCount`,
    /// `measure`, cell indices in actions) count from the first after
    /// these: row 0 is the grid's second row, column 0 its second column.
    grid: std.ArrayList(SheetRow) = .empty,
    /// Each grid column's format (beside the grid's columns; the names'
    /// first): text, or a measurement in a unit (`ColumnMeasure`).
    formats: std.ArrayList(ColumnMeasure) = .empty,
    /// Where it was imported from, if it was.
    sources: std.ArrayList(FlowSource) = .empty,
    /// A text sheet (the owner, 2026-11-25): each row a named text holder
    /// (a caption, or any track, by name), its first column the default
    /// text, each other column a language. Its scope is `.none`.
    texts: bool = false,
    /// A text sheet's column shown in its text holders (0: the default);
    /// an empty cell shows the default.
    shown: usize = 0,
    /// A data sheet (the owner, 2026-11-28: fastener sizes): its rows
    /// stand on their own, named, for parameters to read by name and then
    /// hold by ID (`sheetValue`); its scope is `.none` and it drives no
    /// slot.
    data: bool = false,
    /// The built-in sheet it is a copy of (`datasheets.builtins`, its id),
    /// and that built-in's version. A copy of a built-in is read-only
    /// (its cells are a standard's); `copySheet` makes an editable one.
    builtin: []const u8 = "",
    builtin_version: u32 = 0,
    /// A build sheet: it makes pieces from its rows (see `SheetBuild`).
    /// Its scope is `.none`; its rows name the pieces they make.
    build: ?SheetBuild = null,
    /// Blocks of cells shown as one (`CellMerge`; the owner, 2026-12-11).
    merges: std.ArrayList(CellMerge) = .empty,
    /// Its one style: properties by contract (`style.zig`), not typed
    /// fields; what the view shows its cells in.
    style: Style = .{},

    /// What column `col` (from 0, after the name column) holds.
    pub fn measure(sh: *const LegendSheet, col: usize) ColumnMeasure {
        return if (col + 1 < sh.formats.items.len) sh.formats.items[col + 1] else .{};
    }

    /// Its rows after the titles' (the sheet's rows, from 0).
    pub fn dataRows(sh: *const LegendSheet) []SheetRow {
        return if (sh.grid.items.len > 1) sh.grid.items[1..] else &.{};
    }

    /// How many columns it has after the names'.
    pub fn columnCount(sh: *const LegendSheet) usize {
        return if (sh.grid.items.len > 0) sh.grid.items[0].cells.items.len -| 1 else 0;
    }

    /// Column `col`'s title (from 0, after the names'): its cell in the
    /// first row.
    pub fn title(sh: *const LegendSheet, col: usize) []const u8 {
        return if (sh.grid.items.len > 0) sh.grid.items[0].cell(col) else "";
    }

    /// The titles after the names' (cells of the first row).
    pub fn titles(sh: *const LegendSheet) []const Cell {
        if (sh.grid.items.len == 0 or sh.grid.items[0].cells.items.len == 0) return &.{};
        return sh.grid.items[0].cells.items[1..];
    }

    /// Whether `title_text` names `name`: the same, or the same before a
    /// unit in brackets ("Clearance normal (mm)" names "Clearance normal").
    pub fn titleIs(title_text: []const u8, name: []const u8) bool {
        return std.mem.eql(u8, stripUnit(title_text), stripUnit(name));
    }

    /// A title without a trailing unit in brackets ("Pitch (mm)": "Pitch").
    pub fn stripUnit(t: []const u8) []const u8 {
        const s = std.mem.trimEnd(u8, t, " ");
        if (s.len > 2 and (s[s.len - 1] == ')' or s[s.len - 1] == ']')) {
            const open: u8 = if (s[s.len - 1] == ')') '(' else '[';
            if (std.mem.lastIndexOfScalar(u8, s, open)) |k| if (k > 0 and s[k - 1] == ' ') return std.mem.trimEnd(u8, s[0..k], " ");
        }
        return s;
    }

    /// Makes sure it has its titles' row (A1 the names' title).
    pub fn ensureTitles(sh: *LegendSheet, al: Allocator) Allocator.Error!void {
        if (sh.grid.items.len > 0) return;
        var r: SheetRow = .{};
        try r.cells.append(al, .{ .text = "name" });
        try sh.grid.append(al, r);
    }

    /// Column `col`'s title set to `text` (kept as given: the caller's).
    pub fn setTitle(sh: *LegendSheet, al: Allocator, col: usize, text: []const u8) Allocator.Error!void {
        try sh.ensureTitles(al);
        try sh.grid.items[0].setCell(al, col, text);
    }

    /// Column `col`'s format.
    pub fn setFormat(sh: *LegendSheet, al: Allocator, col: usize, f: ColumnMeasure) Allocator.Error!void {
        while (sh.formats.items.len < col + 2) try sh.formats.append(al, .{});
        sh.formats.items[col + 1] = f;
    }

    /// A column titled `text`, of format `f`, added at `at` (from 0, after
    /// the names; past the last: last), its cells empty.
    pub fn insertColumn(sh: *LegendSheet, al: Allocator, at: usize, text: []const u8, f: ColumnMeasure) Allocator.Error!void {
        try sh.ensureTitles(al);
        const k = @min(at, sh.columnCount());
        for (sh.grid.items, 0..) |*r, ri| {
            try r.pad(al, k);
            try r.cells.insert(al, k + 1, .{ .text = if (ri == 0) text else "" });
        }
        while (sh.formats.items.len < k + 1) try sh.formats.append(al, .{});
        try sh.formats.insert(al, k + 1, f);
        try sh.shiftAll(al, true, k + 1, 1);
    }

    /// A column titled `text`, of format `f`, added after the last.
    pub fn addColumn(sh: *LegendSheet, al: Allocator, text: []const u8, f: ColumnMeasure) Allocator.Error!void {
        try sh.insertColumn(al, sh.columnCount(), text, f);
    }

    /// Column `col` (from 0, after the names) removed.
    pub fn removeColumn(sh: *LegendSheet, al: Allocator, col: usize) Allocator.Error!void {
        for (sh.grid.items) |*r| {
            if (col + 1 < r.cells.items.len) _ = r.cells.orderedRemove(col + 1);
        }
        if (col + 1 < sh.formats.items.len) _ = sh.formats.orderedRemove(col + 1);
        try sh.shiftAll(al, true, col + 1, -1);
    }

    /// Row `row` (from 0, after the titles) added at `at` (past the last:
    /// last).
    pub fn insertRow(sh: *LegendSheet, al: Allocator, at: usize, row: SheetRow) Allocator.Error!void {
        try sh.ensureTitles(al);
        const k = 1 + @min(at, sh.dataRows().len);
        try sh.grid.insert(al, k, row);
        try sh.shiftAll(al, false, k, 1);
    }

    pub fn appendRow(sh: *LegendSheet, al: Allocator, row: SheetRow) Allocator.Error!void {
        try sh.ensureTitles(al);
        try sh.grid.append(al, row);
    }

    pub fn removeRow(sh: *LegendSheet, al: Allocator, row: usize) Allocator.Error!void {
        _ = sh.grid.orderedRemove(row + 1);
        try sh.shiftAll(al, false, row + 1, -1);
    }

    /// What lies over the cells kept in step with a row (`col` false) or
    /// column inserted at grid row or column `at` (`by` 1) or removed
    /// there (`by` -1): the style's targets, merges, and the addresses in
    /// formulas. The cells themselves move whole, as wrappers (`Cell`).
    /// Every row and column inserted or removed comes through here, so
    /// nothing is left behind (Mnemopyx, 2026-12-12).
    fn shiftAll(sh: *LegendSheet, al: Allocator, col: bool, at: usize, by: i2) Allocator.Error!void {
        sh.style.shift(col, at, by);
        var i: usize = 0;
        while (i < sh.merges.items.len) {
            if (sh.merges.items[i].shifted(col, at, by)) |g| {
                sh.merges.items[i] = g;
                i += 1;
            } else _ = sh.merges.orderedRemove(i);
        }
        for (sh.grid.items) |*r| for (r.cells.items) |*c| {
            c.text = try sheet_calc_.adjustRefs(al, c.text, col, at, by);
        };
    }

    /// The data column titled `name` (see `titleIs`), or null.
    pub fn columnTitled(sh: *const LegendSheet, name: []const u8) ?usize {
        for (sh.titles(), 0..) |t, i| if (titleIs(t.text, name)) return i;
        return null;
    }

    /// A copy of a built-in (the CSS colours: a standard's) is read-only.
    pub fn readOnly(sh: *const LegendSheet) bool {
        return sh.builtin.len > 0 and datasheets_.builtin(sh.builtin) != null;
    }

    /// How many rows its grid has (row 1, the titles', first).
    pub fn gridRows(sh: *const LegendSheet) usize {
        return sh.grid.items.len;
    }

    /// How many columns its grid has (column A, the names', first).
    pub fn gridCols(sh: *const LegendSheet) usize {
        return sh.columnCount() + 1;
    }

    /// The grid cell at row `row`, column `col` (A1 = 0, 0), or "" past
    /// the grid.
    pub fn gridCell(sh: *const LegendSheet, row: usize, col: usize) []const u8 {
        if (row >= sh.grid.items.len) return "";
        const v = sh.grid.items[row].cells.items;
        return if (col < v.len) v[col].text else "";
    }

    /// Grid column `col`'s format (A = 0, the names'); a column past the
    /// grid's is general.
    pub fn gridFormat(sh: *const LegendSheet, col: usize) ColumnMeasure {
        if (col >= sh.gridCols() and sh.grid.items.len > 0) return .{ .kind = .general };
        return if (col < sh.formats.items.len) sh.formats.items[col] else .{};
    }

    /// Whether grid cell `row`, `col` holds a value (a number, a formula's
    /// result) rather than markup: every cell of a general column; a
    /// typed column's (a number's, a length's …) after its title in row 1.
    pub fn valueCell(sh: *const LegendSheet, row: usize, col: usize) bool {
        const f = sh.gridFormat(col);
        return switch (f.kind) {
            .general => true,
            .markup => false,
            else => row > 0,
        };
    }

    /// The merge the grid cell at `row`, `col` (A1 = 0, 0) is in, if any.
    pub fn mergeAt(sh: *const LegendSheet, row: usize, col: usize) ?CellMerge {
        for (sh.merges.items) |g| if (g.holds(row, col)) return g;
        return null;
    }

    /// Whether the cell is covered by a merge: in one, not its first.
    pub fn covered(sh: *const LegendSheet, row: usize, col: usize) bool {
        const g = sh.mergeAt(row, col) orelse return false;
        return row != g.row or col != g.col;
    }
};

/// Cells merged into one (the owner, 2026-12-11): the block from grid row
/// `row`, column `col` (A1 = 0, 0, as any cell), `rows` by `cols`,
/// shown as one cell holding its first (top left) cell's content. The
/// cells it covers keep their text, unshown (so unmerging gives it back;
/// Excel drops it) and read as empty in formulas. Rows and columns by
/// place, kept in step as rows and columns are added and removed.
pub const CellMerge = struct {
    row: u32,
    col: u32,
    rows: u32 = 1,
    cols: u32 = 1,

    pub fn holds(g: CellMerge, row: usize, col: usize) bool {
        return row >= g.row and row < g.row + g.rows and col >= g.col and col < g.col + g.cols;
    }

    pub fn meets(g: CellMerge, o: CellMerge) bool {
        return g.row < o.row + o.rows and o.row < g.row + g.rows and g.col < o.col + o.cols and o.col < g.col + g.cols;
    }

    /// The block covering both.
    pub fn join(g: CellMerge, o: CellMerge) CellMerge {
        const r0 = @min(g.row, o.row);
        const c0 = @min(g.col, o.col);
        return .{ .row = r0, .col = c0, .rows = @max(g.row + g.rows, o.row + o.rows) - r0, .cols = @max(g.col + g.cols, o.col + o.cols) - c0 };
    }

    /// `g` after a row (`col` false) or column inserted at `at` (`by` 1)
    /// or removed there (`by` -1); null once it is a single cell.
    pub fn shifted(g: CellMerge, col: bool, at: usize, by: i2) ?CellMerge {
        var n = g;
        const start = if (col) &n.col else &n.row;
        const len = if (col) &n.cols else &n.rows;
        if (by > 0) {
            if (at <= start.*) start.* += 1 else if (at < start.* + len.*) len.* += 1;
        } else {
            if (at < start.*) start.* -= 1 else if (at < start.* + len.*) len.* -= 1;
        }
        return if (n.rows * n.cols < 2) null else n;
    }
};

/// What a sheet column's cells hold: markup (a legend's, a text's), or a
/// measurement: a length or an angle in `unit` (a bare number in a cell is
/// in it; a cell may name another unit of its kind), or a plain number (a
/// count, threads per inch).
pub const ColumnKind = enum {
    markup,
    length,
    angle,
    number,
    /// A colour in CSS Color 4 notation (`colour.zig`): a colour
    /// catalogue's values (the owner, 2026-11-29).
    colour,
    /// A reference: each cell names an object of one kind
    /// (`ColumnMeasure.of`), found by its name once and then held by its
    /// ID (the owner, 2026-12-05: sheet cells reference objects and
    /// assets; one kind a column).
    reference,
    /// Anything, as a spreadsheet's cell holds it (the owner, 2026-12-11:
    /// sheets behave as Excel's): a number shown right, text left,
    /// nothing flagged; a formula calculated.
    general,
};

/// What a reference column's cells name.
pub const RefKind = enum {
    image,
    figure,
    sketch,
    prototype,
    text_style,
    fill_style,
    stroke_style,
    reference3d,
    flow,
    /// A row of a build sheet (plan 7: a board lot naming its deed),
    /// whose cells the row reads where its own are empty.
    row,

    /// As written in a column's header: `art [image]`.
    pub fn symbol(k: RefKind) []const u8 {
        return switch (k) {
            .image => "image",
            .figure => "figure",
            .sketch => "sketch",
            .prototype => "prototype",
            .text_style => "text style",
            .fill_style => "fill style",
            .stroke_style => "stroke style",
            .reference3d => "3D reference",
            .flow => "flow",
            .row => "row",
        };
    }

    pub fn ofSymbol(sym: []const u8) ?RefKind {
        for (std.enums.values(RefKind)) |k| {
            if (std.ascii.eqlIgnoreCase(sym, k.symbol())) return k;
        }
        return null;
    }
};

/// A reference cell's link: the object it names, held by ID, and its
/// name when the link was made or last followed, so a rename of the
/// object (the cell follows it) is told from an edit of the cell (it is
/// looked up again).
/// A build sheet of another part of the project (Travis, 7 Dec 2026: a
/// game's board and its deeds in parts of their own), lent to this part
/// so its row references may name that sheet's rows: never saved, set
/// again by the app from the other part (open, or read from its file).
pub const LinkedSheet = struct {
    /// The other part's file stem: its rows' IDs here are tagged with it.
    part: []const u8,
    sheet: *const LegendSheet,
};

/// The ID here of row `row` of a sheet lent by part `part`: the top bit
/// set (this part's own IDs never reach it), the part's name hashed into
/// the next 11 bits, the row's own ID in the low 20. The same in every
/// session, so a cell's link to it is saved like any other.
pub fn linkedRowId(part: []const u8, row: ObjectId) ObjectId {
    const h: u32 = @truncate(std.hash.Wyhash.hash(0x5eed, part));
    return @fromBackingInt(0x8000_0000 | ((h & 0x7ff) << 20) | (@backingInt(row) & 0xf_ffff));
}

pub fn isLinkedId(id: ObjectId) bool {
    return @backingInt(id) & 0x8000_0000 != 0;
}

pub const CellLink = struct {
    id: ObjectId = .none,
    name: []const u8 = "",
};

pub const ColumnMeasure = struct {
    kind: ColumnKind = .markup,
    unit: units_.Unit = .mm,
    /// A reference column's: what its cells name.
    of: RefKind = .image,

    /// How the column's unit is written in a header: "mm", "in", "deg";
    /// "#" for a plain number; "" for markup.
    pub fn symbol(cm: ColumnMeasure) []const u8 {
        return switch (cm.kind) {
            .markup, .general => "",
            .number => "#",
            .colour => "colour",
            .reference => cm.of.symbol(),
            .length, .angle => cm.unit.symbol(),
        };
    }

    /// The measure a header's bracketed unit names ("mm", "in", "deg",
    /// "#"), or null.
    pub fn ofSymbol(sym: []const u8) ?ColumnMeasure {
        if (std.mem.eql(u8, sym, "#")) return .{ .kind = .number };
        if (std.mem.eql(u8, sym, "colour") or std.mem.eql(u8, sym, "color")) return .{ .kind = .colour };
        if (RefKind.ofSymbol(sym)) |k| return .{ .kind = .reference, .of = k };
        const u = units_.bySymbol(sym) orelse return null;
        const d = u.def().dimension orelse return null;
        return .{ .kind = if (d == .angle) .angle else .length, .unit = u };
    }

    /// A cell's value in base units (mm, degrees; a number as it is), or
    /// null for an empty cell, markup, or text that is not one.
    pub fn value(cm: ColumnMeasure, text: []const u8) ?f64 {
        const t = std.mem.trim(u8, text, " ");
        if (t.len == 0) return null;
        switch (cm.kind) {
            .markup, .colour, .reference => return null,
            .number, .general => return std.fmt.parseFloat(f64, t) catch null,
            .length, .angle => {
                const q = units_.Quantity.parse(t, cm.unit) orelse return null;
                if (q.needsReference()) return null;
                return q.resolve(null);
            },
        }
    }

    /// Whether a cell's text reads as the column holds it: anything in
    /// markup; empty, or a value (a colour for a colour column).
    pub fn accepts(cm: ColumnMeasure, text: []const u8) bool {
        const t = std.mem.trim(u8, text, " ");
        return switch (cm.kind) {
            .markup, .reference, .general => true,
            .colour => t.len == 0 or colour_.parseNamed(t) != null,
            else => t.len == 0 or cm.value(t) != null or sheet_calc_.isFormula(t),
        };
    }
};

/// `name` with a length's or an angle's unit after it in brackets
/// ("Diameter (mm)"); others as they are.
pub fn titleWithUnit(al: Allocator, name: []const u8, f: ColumnMeasure) Allocator.Error![]const u8 {
    return switch (f.kind) {
        .length, .angle => std.fmt.allocPrint(al, "{s} ({s})", .{ name, f.unit.symbol() }),
        else => al.dupe(u8, name),
    };
}

/// The title before its unit if `t` ends with format `f`'s unit in
/// brackets ("Pitch (mm)" for mm: "Pitch"), else null.
pub fn unitTitled(t: []const u8, f: ColumnMeasure) ?[]const u8 {
    if (f.kind != .length and f.kind != .angle) return null;
    const base = LegendSheet.stripUnit(t);
    if (base.len == t.len) return null;
    const rest = std.mem.trim(u8, t[base.len..], " ()[]");
    return if (std.mem.eql(u8, rest, f.unit.symbol())) base else null;
}

/// One cell of a sheet's grid: all it holds, in one wrapper, so that a
/// row or column inserted, removed or moved takes all of it, whatever it
/// holds (the owner, 2026-12-12: "it moves the wrapper"). What a cell
/// comes to hold later goes here, never in a list beside the cells.
pub const Cell = struct {
    /// What was typed: markup, a value, a formula.
    text: []const u8 = "",
    /// A reference cell's link (what it names, found by name once, then
    /// held by ID); none in other cells.
    link: ?CellLink = null,
};

/// A key's row: its name, and a cell for each column (missing ones are
/// empty).
pub const SheetRow = struct {
    /// Its own ID (a build sheet's rows: the pieces it makes hold it);
    /// `.none` until it needs one.
    id: ObjectId = .none,
    /// Its cells, from column A: the first its name (of what it is linked
    /// to, as last seen: kept equal to the object's own name,
    /// `linkSheetRows`, so a rename in either place is seen in both).
    cells: std.ArrayList(Cell) = .empty,
    /// What it is linked to (a key; a caption or a track for a text
    /// sheet): found by its name once, when the link is made, then held
    /// by its ID (the owner, 2026-11-26). `.none` until it names one.
    target: ObjectId = .none,

    /// Its name: its cell in column A.
    pub fn key(r: SheetRow) []const u8 {
        return if (r.cells.items.len > 0) r.cells.items[0].text else "";
    }

    /// Its cell in column `col` (from 0, after the name), or "".
    pub fn cell(r: SheetRow, col: usize) []const u8 {
        return if (col + 1 < r.cells.items.len) r.cells.items[col + 1].text else "";
    }

    /// How many cells it has after the name.
    pub fn dataCount(r: SheetRow) usize {
        return r.cells.items.len -| 1;
    }

    /// Its cells after the name.
    pub fn dataCells(r: SheetRow) []Cell {
        return if (r.cells.items.len > 1) r.cells.items[1..] else &.{};
    }

    /// Column `col`'s (from 0, after the name) link, made if missing.
    pub fn linkAt(r: *SheetRow, al: Allocator, col: usize) Allocator.Error!*CellLink {
        try r.pad(al, col + 1);
        const c = &r.cells.items[col + 1];
        if (c.link == null) c.link = .{};
        return &c.link.?;
    }

    /// A row named `name`, its cells `cells_` (both kept as given).
    pub fn of(al: Allocator, name: []const u8, cells_: []const []const u8) Allocator.Error!SheetRow {
        var r: SheetRow = .{};
        try r.cells.append(al, .{ .text = name });
        for (cells_) |t| try r.cells.append(al, .{ .text = t });
        return r;
    }

    /// Cells up to column `col` (from 0, after the name) made, empty.
    pub fn pad(r: *SheetRow, al: Allocator, col: usize) Allocator.Error!void {
        if (r.cells.items.len == 0) try r.cells.append(al, .{});
        while (r.cells.items.len < col + 1) try r.cells.append(al, .{});
    }

    /// Column `col`'s cell set to `text` (kept as given).
    pub fn setCell(r: *SheetRow, al: Allocator, col: usize, text: []const u8) Allocator.Error!void {
        try r.pad(al, col + 1);
        r.cells.items[col + 1].text = text;
    }

    /// Its name set to `text` (kept as given).
    pub fn setKey(r: *SheetRow, al: Allocator, text: []const u8) Allocator.Error!void {
        try r.pad(al, 0);
        r.cells.items[0].text = text;
    }
};


/// Whether `part` names `display` in a dotted name: the same, each
/// character that cannot be in a name (a space, a bracket, a '.')
/// written as '_' ("Clearance normal" is `Clearance_normal`).
pub fn namePartIs(display: []const u8, part: []const u8) bool {
    if (display.len != part.len) return false;
    for (display, part) |d, p| {
        const n = if (std.ascii.isAlphanumeric(d) or d == '_') d else '_';
        if (n != p) return false;
    }
    return true;
}

/// Whether column title `t` is named by `part` (`namePartIs`), with or
/// without its unit ("Clearance normal (mm)": `Clearance_normal`).
pub fn titlePartIs(t: []const u8, part: []const u8) bool {
    return namePartIs(t, part) or namePartIs(LegendSheet.stripUnit(t), part);
}

/// A cell a dotted name names: its sheet (ID and index), row and column.
pub const CellName = struct { sheet: ObjectId, index: usize, row: usize, col: usize };

/// The cell among `sheets` a dotted name `sheet.row.column` names (row
/// by its name, column by its heading, see `namePartIs`), or null.
pub fn cellNamed(sheets: []const LegendSheet, name: []const u8) ?CellName {
    var it = std.mem.splitScalar(u8, name, '.');
    const sp = it.next() orelse return null;
    const rp = it.next() orelse return null;
    const cp = it.next() orelse return null;
    if (it.next() != null) return null;
    for (sheets, 0..) |sh, si| {
        if (!namePartIs(sh.name, sp)) continue;
        const row = for (sh.dataRows(), 0..) |r, i| {
            if (namePartIs(r.key(), rp)) break i;
        } else continue;
        const col = for (sh.titles(), 0..) |c, i| {
            if (titlePartIs(c.text, cp)) break i;
        } else continue;
        return .{ .sheet = sh.id, .index = si, .row = row, .col = col };
    }
    return null;
}
