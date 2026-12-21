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
const gom = @import("gom4z");
const gu = @import("gom4z").units;
pub const Style = @import("style.zig").Style;

const Allocator = std.mem.Allocator;
const ObjectId = core.ObjectId;
const Id = core.Id;
const refs_ = @import("cells/root.zig").refs;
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


/// What a file from before 20 Dec held of a sheet as a legend sheet or a
/// text sheet (`LegendSheet.legacy`).
pub const LegacyKind = struct { scope: ObjectId = .none, texts: bool = false, shown: usize = 0 };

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
    /// The built-in sheet it is a copy of (`datasheets.builtins`, its id),
    /// and that built-in's version. A copy of a built-in is read-only
    /// (its cells are a standard's); `copySheet` makes an editable one.
    builtin: []const u8 = "",
    builtin_version: u32 = 0,
    /// What a file from before 20 Dec held as the sheet's own build (see
    /// `SheetBuild`): a sheet is a sheet, and what makes pieces from its
    /// rows is a builder of the part's reading it (Mnemopyx, 2026-12-20),
    /// made from this on reading. Never saved.
    legacy_build: ?SheetBuild = null,
    /// Likewise what such a file held of the sheet as a legend sheet (the
    /// keys it covered, `scope`) or a text sheet (`texts`, the column
    /// `shown`): bindings of the part's on reading (the sheet itself
    /// drives nothing). Never saved.
    legacy: LegacyKind = .{},
    /// Blocks of cells shown as one (`CellMerge`; the owner, 2026-12-11).
    /// Its one style: properties by contract (`style.zig`), not typed
    /// fields; what the view shows its cells in.
    style: Style = .{},
    /// Its cells (Mnemopyx, 2026-12-13): a core table whose rows are the
    /// grid's rows, in order, then rows past the grid that formulas name
    /// (`B30` in a sheet of 10 rows: a spreadsheet's cells are
    /// everywhere), and whose columns are likewise; each row and column
    /// an ID made once by the edit that adds it (`core.Id.fresh`). A cell
    /// is a row and a column, with no ID of its own; what it holds has
    /// one. References name cells by their row and column, never by place.
    cells: Cells = .{},
    /// How many columns its grid has (column A, the names', first).
    width: u32 = 0,
    /// Structured facets (`core.facet.node`): what a file it came from
    /// holds that Graven does not yet handle (an .xlsx sheet's
    /// conditional formats, validations, links, comments …), kept for
    /// export (Mnemopyx, 2026-12-14). Cells they name are held by row and
    /// column IDs, kept in step with every row and column edit.
    facets: std.ArrayList(FacetNode) = .empty,
    /// Bumped by every move of content (`moveCells`): the cells' places
    /// changed with no row or column added or removed. Never saved.
    moves: u32 = 0,

    pub const _fields = .{ .moves = .unsaved, .legacy_build = .unsaved, .legacy = .unsaved };

    /// A sheet as files before 20 Dec held it: its `build` kept aside
    /// (`legacy_build`) for the part to make a builder of.
    pub fn _upgrade(sh: *LegendSheet, old: *const gom.serial.Old) !void {
        sh.legacy.scope = legacyId(old.get("scope"));
        if (old.get("texts")) |t| sh.legacy.texts = t == .bool and t.bool;
        if (old.get("shown")) |t| if (t == .integer) {
            sh.legacy.shown = @intCast(@max(0, t.integer));
        };
        const v = old.get("build") orelse return;
        if (v != .object) return;
        const o = &v.object;
        const q = if (o.get("quantity")) |x| (if (x == .string) try old.data.dupe(u8, x.string) else "") else "";
        sh.legacy_build = .{ .prototype = legacyId(o.get("prototype")), .flow = legacyId(o.get("flow")), .quantity = q };
    }

    /// An ID as an older file's JSON held it.
    pub fn legacyId(x: ?std.json.Value) ObjectId {
        const j = x orelse return .none;
        const n: u128 = switch (j) {
            .integer => |i| @intCast(@max(0, i)),
            .number_string, .string => |t| std.fmt.parseInt(u128, t, 10) catch return .none,
            else => return .none,
        };
        return @enumFromInt(n);
    }


    /// Every grid row and column given its track in the table (rows
    /// added by a caller straight into `grid`). IDs come from
    /// `core.Id.fresh`: recorded with the edit that made them, and given
    /// back when it is replayed.
    pub fn ensureTracks(sh: *LegendSheet, al: Allocator) Allocator.Error!void {
        const t = &sh.cells.table;
        if (t.rows.len() < sh.grid.items.len) try sh.newTracks(al, .rows, t.rows.len(), @intCast(sh.grid.items.len - t.rows.len()));
        if (t.cols.len() < sh.gridCols()) try sh.newTracks(al, .cols, t.cols.len(), @intCast(sh.gridCols() - t.cols.len()));
    }

    /// `n` new rows or columns in the table before position `at`.
    fn newTracks(sh: *LegendSheet, al: Allocator, ax: Axis, at: u32, n: u32) Allocator.Error!void {
        const ids = try al.alloc(Id, n);
        defer al.free(ids);
        for (ids) |*x| x.* = Id.fresh();
        sh.cells.table.insertTracks(al, ax, at, ids) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
    }

    /// The key formulas' references name it by in memory (`refs.keyOf`).
    pub fn refKey(sh: *const LegendSheet) u32 {
        return refs_.keyOf(@intFromEnum(sh.id));
    }

    /// The grid grown to hold grid row `row`, column `col` (A1 = 0, 0):
    /// rows and columns added, empty (general columns).
    pub fn growTo(sh: *LegendSheet, al: Allocator, row: usize, col: usize) Allocator.Error!void {
        try sh.ensureTitles(al);
        // A sheet's names' column keeps a format of its own.
        if (sh.formats.items.len == 0) try sh.formats.append(al, .{});
        while (sh.columnCount() < col) try sh.addColumn(al, "", .{ .kind = .general });
        while (sh.grid.items.len <= row) try sh.appendRow(al, .{}, &.{});
    }

    pub const Axis = core.table.Axis;

    /// The ID of the row or column at grid position `at` (`.none`: past
    /// what the table holds).
    pub fn trackAt(sh: *const LegendSheet, ax: Axis, at: usize) Id {
        const seq = sh.cells.table.axis(ax);
        return if (at < seq.len()) seq.at(@intCast(at)) else .none;
    }

    fn rankOf(sh: *const LegendSheet, ax: Axis, t: Id) ?usize {
        return sh.cells.table.axis(ax).indexOf(t) orelse null;
    }

    /// The ranges formulas name (`A1:C9`, `B:D`), each kept by an ID of
    /// its own in the cells' table (`core.table` ranges: they shrink as
    /// Excel's do when rows or columns at their ends are removed, and move
    /// whole with a block), as `KeptRange`s, in order of ID.
    pub fn keptRanges(sh: *const LegendSheet, al: Allocator) Allocator.Error![]KeptRange {
        const out = try al.alloc(KeptRange, sh.cells.table.ranges.count());
        var it = sh.cells.table.ranges.iterator();
        var k: usize = 0;
        while (it.next()) |e| : (k += 1) out[k] = KeptRange.of(e.key_ptr.*, e.value_ptr.*);
        std.mem.sortUnstable(KeptRange, out, {}, struct {
            fn lt(_: void, x: KeptRange, y: KeptRange) bool {
                return @intFromEnum(x.id) < @intFromEnum(y.id);
            }
        }.lt);
        return out;
    }

    /// Keeps range `kr` in the cells' table (one naming a row or column
    /// the table lacks is left out).
    pub fn keepRange(sh: *LegendSheet, al: Allocator, kr: KeptRange) Allocator.Error!void {
        sh.cells.table.setRange(al, kr.id, kr.range()) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }

    /// The table's range shrinking (`core.table.shrunk`) for the areas facets name: an end on the row or
    /// column at `at`, being removed, moved to the next one inside; an
    /// area of that row or column alone keeps naming it (gone: whoever
    /// reads the facet leaves it out, an element of no cells too). Nodes
    /// changed are copied (an edit's inverse holds the old ones).
    fn shrinkFacets(sh: *LegendSheet, al: Allocator, ax: Axis, at: usize) Allocator.Error!void {
        const t = sh.trackAt(ax, at);
        if (t == .none) return;
        const before = if (at > 0) sh.trackAt(ax, at - 1) else .none;
        const after = sh.trackAt(ax, at + 1);
        const i: usize = @intFromEnum(ax);
        for (sh.facets.items) |*n| {
            const touched = for (n.attrs) |at_| {
                if (at_.value == .area and (at_.value.area.a[i] == t or at_.value.area.b[i] == t)) break true;
            } else false;
            if (!touched) continue;
            var attrs: std.ArrayList(core.facet.node.Attr) = .empty;
            for (n.attrs) |at_| {
                if (at_.value != .area) {
                    try attrs.append(al, at_);
                    continue;
                }
                var ar = at_.value.area;
                const ra = sh.rankOf(ax, ar.a[i]);
                const rb = sh.rankOf(ax, ar.b[i]);
                // Of that row or column alone: left naming it, gone with it
                // (as a formula's `#REF!`).
                if (ra != null and rb != null and ra.? != rb.?) {
                    for ([_]*[2]Id{ &ar.a, &ar.b }, [_]usize{ ra.?, rb.? }, [_]usize{ rb.?, ra.? }) |e, mine, other| {
                        if (e[i] != t) continue;
                        const to = if (mine < other) after else before;
                        if (to != .none) e[i] = to;
                    }
                }
                try attrs.append(al, .{ .name = at_.name, .value = .{ .area = ar } });
            }
            n.attrs = attrs.items;
        }
    }

    /// Cells by position as cells by row and column IDs (`Area`); null
    /// if an end lies past the table (kept by position then).
    pub fn areaOf(sh: *const LegendSheet, p: core.facet.node.Place) ?core.facet.node.Area {
        var ar: core.facet.node.Area = .{};
        const ends = [2][2]u32{ .{ p.row, p.rows }, .{ p.col, p.cols } };
        for (ends, 0..) |e, i| {
            if (e[1] == 0) {
                if (e[0] != 0) return null;
                continue;
            }
            const ax: Axis = @enumFromInt(i);
            ar.a[i] = sh.trackAt(ax, e[0]);
            ar.b[i] = sh.trackAt(ax, e[0] + e[1] - 1);
            if (ar.a[i] == .none or ar.b[i] == .none) return null;
        }
        return ar;
    }

    /// Area `ar` by position now; null once a row or column it names is
    /// gone.
    pub fn placeOf(sh: *const LegendSheet, ar: core.facet.node.Area) ?core.facet.node.Place {
        var p: core.facet.node.Place = .{};
        for (0..2) |i| {
            if (ar.a[i] == .none) continue;
            const ax: Axis = @enumFromInt(i);
            const x = sh.rankOf(ax, ar.a[i]) orelse return null;
            const y = sh.rankOf(ax, ar.b[i]) orelse return null;
            const lo = @min(x, y);
            const n: u32 = @intCast(@max(x, y) - lo + 1);
            if (i == 0) {
                p.row = @intCast(lo);
                p.rows = n;
            } else {
                p.col = @intCast(lo);
                p.cols = n;
            }
        }
        return p;
    }

    /// The block from grid `row`, `col`, `rows` by `cols` moved so its
    /// first cell is at `to_row`, `to_col` (cut and paste, an edge
    /// dragged; Excel's rules, Mnemopyx 2026-12-12): its cells' content
    /// moves whole (text, program, links), the cells it leaves are
    /// emptied and those it lands on overwritten. References follow the
    /// content: a reference to a moved cell names its new place, one to
    /// a cell overwritten is `#REF!`, a range moved whole moves, a range
    /// moved in part stays where it was. Only this sheet's formulas are
    /// looked at: `book.moveAcross` moves cells with every sheet's.
    pub fn moveCells(sh: *LegendSheet, al: Allocator, row: usize, col: usize, rows: usize, cols: usize, to_row: usize, to_col: usize) Allocator.Error!void {
        var moved: std.ArrayList(Moved) = .empty;
        var landed: std.ArrayList(RefTarget) = .empty;
        try sh.moveBlock(al, row, col, rows, cols, to_row, to_col, &moved, &landed);
        try followMoves(&[_]*LegendSheet{sh}, al, moved.items, landed.items);
    }

    /// `moveCells`' content and ranges, with which cell went where and
    /// which were landed on (for `followMoves`).
    pub fn moveBlock(sh: *LegendSheet, al: Allocator, row: usize, col: usize, rows: usize, cols: usize, to_row: usize, to_col: usize, moved: *std.ArrayList(Moved), landed: *std.ArrayList(RefTarget)) Allocator.Error!void {
        if (rows == 0 or cols == 0 or (row == to_row and col == to_col)) return;
        try sh.growTo(al, @max(row + rows, to_row + rows) - 1, @max(col + cols, to_col + cols) - 1);
        try sh.ensureTracks(al);
        const t = &sh.cells.table;
        // What the block lands on (and does not itself hold) is gone.
        const src: core.table.Box = .{ .row = @intCast(row), .col = @intCast(col), .rows = @intCast(rows), .cols = @intCast(cols) };
        for (0..rows) |r| for (0..cols) |c| {
            const p: core.table.Pos = .{ .row = @intCast(to_row + r), .col = @intCast(to_col + c) };
            if (src.has(p)) continue;
            if (t.contentAt(t.cellAt(p))) |id| _ = sh.cells.content.remove(id);
        };
        // A merge the block cuts through, or one it lands on that does not
        // move with it, is split first (the table moves only whole spans).
        const dst: core.table.Box = .{ .row = @intCast(to_row), .col = @intCast(to_col), .rows = @intCast(rows), .cols = @intCast(cols) };
        for (try sh.mergeList(al)) |g| {
            const b: core.table.Box = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols };
            const whole = src.has(.{ .row = b.row, .col = b.col }) and src.has(.{ .row = b.row + b.rows - 1, .col = b.col + b.cols - 1 });
            if ((b.overlaps(src) and !whole) or (b.overlaps(dst) and !whole)) try sh.dropMerge(al, g);
        }
        t.moveBlock(al, src, .{ .row = @intCast(to_row), .col = @intCast(to_col) }) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        const k = sh.id;
        for (0..rows) |r| for (0..cols) |c| {
            try moved.append(al, .{
                .from = .cellAt(k, sh.trackAt(.rows, row + r), sh.trackAt(.cols, col + c)),
                .to = .cellAt(k, sh.trackAt(.rows, to_row + r), sh.trackAt(.cols, to_col + c)),
            });
            try landed.append(al, .cellAt(k, sh.trackAt(.rows, to_row + r), sh.trackAt(.cols, to_col + c)));
        };
        // Ranges wholly inside the block moved with it (Excel), in the
        // table; a range moved in part keeps its corners where they were.
        sh.moves +%= 1;
    }

    /// Its rows' IDs, in order: the grid's, then those past it.
    pub fn rowTracks(sh: *const LegendSheet, al: Allocator) Allocator.Error![]Id {
        return sh.trackIds(al, .rows);
    }

    /// Its rows' or columns' IDs, in order.
    pub fn trackIds(sh: *const LegendSheet, al: Allocator, ax: Axis) Allocator.Error![]Id {
        const seq = sh.cells.table.axis(ax);
        const out = try al.alloc(Id, seq.len());
        seq.slice(0, out);
        return out;
    }

    /// Rows and columns made to reach grid row `row`, column `col` (A1 =
    /// 0, 0) past the grid, for a formula naming it; the grid stays as it
    /// is.
    pub fn reach(sh: *LegendSheet, al: Allocator, row: usize, col: usize) Allocator.Error!void {
        try sh.ensureTracks(al);
        const t = &sh.cells.table;
        if (t.rows.len() <= row) try sh.newTracks(al, .rows, t.rows.len(), @intCast(row + 1 - t.rows.len()));
        if (t.cols.len() <= col) try sh.newTracks(al, .cols, t.cols.len(), @intCast(col + 1 - t.cols.len()));
    }

    /// The grid row whose ID is `t`, if one is (past the grid too).
    pub fn rowOfTrack(sh: *const LegendSheet, t: Id) ?usize {
        if (t == .none) return null;
        return sh.cells.table.rows.indexOf(t) orelse null;
    }

    /// The grid column whose ID is `t`, if one is.
    pub fn colOfTrack(sh: *const LegendSheet, t: Id) ?usize {
        if (t == .none) return null;
        return sh.cells.table.cols.indexOf(t) orelse null;
    }

    // ------------------------------------------------------------ cells

    /// The cell at grid row `row`, column `col` (A1 = 0, 0), if it holds
    /// anything. The pointer lasts until the next cell is made.
    pub fn cellAt(sh: *const LegendSheet, row: usize, col: usize) ?*Cell {
        const t = &sh.cells.table;
        if (row >= t.rows.len() or col >= t.cols.len()) return null;
        const id = t.contentAt(t.cellAt(.{ .row = @intCast(row), .col = @intCast(col) })) orelse return null;
        return sh.cells.content.getPtr(id);
    }

    /// The cell at grid row `row`, column `col`, made (empty, its
    /// content given an ID) if it holds nothing. Row 1's cells name the
    /// columns: one past the last makes the grid that wide.
    pub fn cellMut(sh: *LegendSheet, al: Allocator, row: usize, col: usize) Allocator.Error!*Cell {
        if (row == 0 and col >= sh.width) sh.width = @intCast(col + 1);
        try sh.reach(al, row, col);
        if (sh.cellAt(row, col)) |c| return c;
        const t = &sh.cells.table;
        const id = Id.fresh();
        try sh.cells.content.put(al, id, .{});
        t.place(al, t.cellAt(.{ .row = @intCast(row), .col = @intCast(col) }), id) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        return sh.cells.content.getPtr(id).?;
    }

    /// Grid cell `row`, `col`'s text set to `text` (kept as given).
    pub fn setGridCell(sh: *LegendSheet, al: Allocator, row: usize, col: usize, text: []const u8) Allocator.Error!void {
        if (text.len == 0 and sh.cellAt(row, col) == null and !(row == 0 and col >= sh.width)) return;
        const c = try sh.cellMut(al, row, col);
        try c.setText(al, text);
        sh.dropIfEmpty(row, col);
    }

    /// Grid cell `row`, `col` emptied of everything it holds.
    pub fn clearCell(sh: *LegendSheet, row: usize, col: usize) void {
        const t = &sh.cells.table;
        if (row >= t.rows.len() or col >= t.cols.len()) return;
        const cell = t.cellAt(.{ .row = @intCast(row), .col = @intCast(col) });
        const id = t.contentAt(cell) orelse return;
        t.take(cell) catch unreachable;
        _ = sh.cells.content.remove(id);
    }

    /// What grid cell `row`, `col` holds, taken out (to be put down
    /// elsewhere with `putContent`, keeping its ID).
    pub fn takeContent(sh: *LegendSheet, row: usize, col: usize) ?struct { id: Id, cell: Cell } {
        const t = &sh.cells.table;
        if (row >= t.rows.len() or col >= t.cols.len()) return null;
        const cell = t.cellAt(.{ .row = @intCast(row), .col = @intCast(col) });
        const id = t.contentAt(cell) orelse return null;
        t.take(cell) catch unreachable;
        const kv = sh.cells.content.fetchRemove(id).?;
        return .{ .id = id, .cell = kv.value };
    }

    /// Content `id`, holding `cell`, put in grid cell `row`, `col`
    /// (empty).
    pub fn putContent(sh: *LegendSheet, al: Allocator, row: usize, col: usize, id: Id, cell: Cell) Allocator.Error!void {
        try sh.reach(al, row, col);
        const t = &sh.cells.table;
        try sh.cells.content.put(al, id, cell);
        t.place(al, t.cellAt(.{ .row = @intCast(row), .col = @intCast(col) }), id) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
    }

    /// A cell holding nothing taken out (a spreadsheet's empty cells hold
    /// nothing).
    pub fn dropIfEmpty(sh: *LegendSheet, row: usize, col: usize) void {
        const c = sh.cellAt(row, col) orelse return;
        if (c.isEmpty()) sh.clearCell(row, col);
    }

    /// Row `row`'s name (from 0, after the titles): its cell in column A.
    pub fn key(sh: *const LegendSheet, row: usize) []const u8 {
        return sh.gridCell(row + 1, 0);
    }

    /// Row `row`'s cell in column `col` (both from 0, after the titles
    /// and the names), or "".
    pub fn dataCell(sh: *const LegendSheet, row: usize, col: usize) []const u8 {
        return sh.gridCell(row + 1, col + 1);
    }

    /// Row `row`'s name set to `text` (kept as given).
    pub fn setKey(sh: *LegendSheet, al: Allocator, row: usize, text: []const u8) Allocator.Error!void {
        try sh.setGridCell(al, row + 1, 0, text);
    }

    /// Row `row`'s cell in column `col` set to `text` (kept as given).
    pub fn setDataCell(sh: *LegendSheet, al: Allocator, row: usize, col: usize, text: []const u8) Allocator.Error!void {
        try sh.setGridCell(al, row + 1, col + 1, text);
    }

    /// Row `row`'s link in column `col`, made if missing. The pointer
    /// lasts until the next cell is made.
    pub fn linkAt(sh: *LegendSheet, al: Allocator, row: usize, col: usize) Allocator.Error!*CellLink {
        const c = try sh.cellMut(al, row + 1, col + 1);
        if (c.link == null) c.link = .{};
        return &c.link.?;
    }

    /// Every cell holding something, with where it is: `next()` gives
    /// grid row, column and the cell, in no order.
    pub fn eachCell(sh: *const LegendSheet) CellIterator {
        return .{ .sh = sh, .it = sh.cells.content.iterator() };
    }

    pub const CellIterator = struct {
        sh: *const LegendSheet,
        it: std.AutoHashMapUnmanaged(Id, Cell).Iterator,

        pub const Item = struct { row: usize, col: usize, cell: *Cell };

        pub fn next(i: *CellIterator) ?Item {
            const e = i.it.next() orelse return null;
            const t = &i.sh.cells.table;
            const p = t.posOf(t.cellOf(e.key_ptr.*).?).?;
            return .{ .row = p.row, .col = p.col, .cell = e.value_ptr };
        }
    };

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
        return sh.width -| 1;
    }

    /// Column `col`'s title (from 0, after the names'): its cell in the
    /// first row.
    pub fn title(sh: *const LegendSheet, col: usize) []const u8 {
        return sh.gridCell(0, col + 1);
    }

    /// Column `col`'s title cell (from 0, after the names'), as it is
    /// (empty: holds nothing).
    pub fn titleCell(sh: *const LegendSheet, col: usize) Cell {
        return if (sh.cellAt(0, col + 1)) |c| c.* else .{};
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
        try sh.pushRow(al, 0, .{}, &.{"name"});
    }

    /// Column `col`'s title set to `text` (kept as given: the caller's).
    pub fn setTitle(sh: *LegendSheet, al: Allocator, col: usize, text: []const u8) Allocator.Error!void {
        try sh.ensureTitles(al);
        try sh.setGridCell(al, 0, col + 1, text);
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
        try sh.ensureTracks(al);
        const k = @min(at, sh.columnCount());
        const last = k + 1 >= sh.gridCols();
        // At the end, a column formulas named past the grid is the one
        // added; elsewhere a new one goes in.
        if (!(last and sh.cells.table.cols.len() > k + 1)) try sh.newTracks(al, .cols, @intCast(k + 1), 1);
        if (sh.width == 0) sh.width = 1;
        sh.width += 1;
        try sh.setGridCell(al, 0, k + 1, text);
        while (sh.formats.items.len < k + 1) try sh.formats.append(al, .{});
        try sh.formats.insert(al, k + 1, f);
        if (!last) try sh.shiftAll(al, true, k + 1, 1);
    }

    /// A column titled `text`, of format `f`, added after the last.
    pub fn addColumn(sh: *LegendSheet, al: Allocator, text: []const u8, f: ColumnMeasure) Allocator.Error!void {
        try sh.insertColumn(al, sh.columnCount(), text, f);
    }

    /// Column `col` (from 0, after the names) removed.
    pub fn removeColumn(sh: *LegendSheet, al: Allocator, col: usize) Allocator.Error!void {
        try sh.ensureTracks(al);
        try sh.shrinkFacets(al, .cols, col + 1);
        try sh.removeTrack(al, .cols, col + 1);
        if (col + 1 < sh.width) sh.width -= 1;
        if (col + 1 < sh.formats.items.len) _ = sh.formats.orderedRemove(col + 1);
        try sh.shiftAll(al, true, col + 1, -1);
    }

    /// Row `row` (from 0, after the titles) added at `at` (past the last:
    /// last).
    /// A row (`row`: its own data, from 0 after the titles) added at
    /// `at` (past the last: last), its cells from column A `texts` (kept
    /// as given; the first its name).
    pub fn insertRow(sh: *LegendSheet, al: Allocator, at: usize, row: SheetRow, texts: []const []const u8) Allocator.Error!void {
        try sh.ensureTitles(al);
        try sh.pushRow(al, 1 + @min(at, sh.dataRows().len), row, texts);
    }

    fn pushRow(sh: *LegendSheet, al: Allocator, k: usize, row: SheetRow, texts: []const []const u8) Allocator.Error!void {
        try sh.ensureTracks(al);
        const last = k >= sh.grid.items.len;
        // At the end, a row formulas named past the grid is the one added
        // (what named it names the row); elsewhere a new one goes in.
        if (!(last and sh.cells.table.rows.len() > k)) try sh.newTracks(al, .rows, @intCast(k), 1);
        try sh.grid.insert(al, k, row);
        for (texts, 0..) |t, c| try sh.setGridCell(al, k, c, t);
        if (!last) try sh.shiftAll(al, false, k, 1);
    }

    /// A row added after the last (see `insertRow`).
    pub fn appendRow(sh: *LegendSheet, al: Allocator, row: SheetRow, texts: []const []const u8) Allocator.Error!void {
        try sh.insertRow(al, std.math.maxInt(usize), row, texts);
    }

    pub fn removeRow(sh: *LegendSheet, al: Allocator, row: usize) Allocator.Error!void {
        try sh.ensureTracks(al);
        try sh.shrinkFacets(al, .rows, row + 1);
        try sh.removeTrack(al, .rows, row + 1);
        _ = sh.grid.orderedRemove(row + 1);
        try sh.shiftAll(al, false, row + 1, -1);
    }

    /// The row or column at grid position `at` taken out of the table,
    /// with what its cells held.
    fn removeTrack(sh: *LegendSheet, al: Allocator, ax: Axis, at: usize) Allocator.Error!void {
        const t = &sh.cells.table;
        if (at >= t.axis(ax).len()) return;
        const other = t.axis(if (ax == .rows) .cols else .rows);
        for (0..other.len()) |o| {
            const p: core.table.Pos = if (ax == .rows) .{ .row = @intCast(at), .col = @intCast(o) } else .{ .row = @intCast(o), .col = @intCast(at) };
            if (t.contentAt(t.cellAt(p))) |id| _ = sh.cells.content.remove(id);
        }
        // A merge starting on the track goes on from the next one (Excel;
        // the table drops a span whose top-left goes).
        var kept: std.ArrayList(CellMerge) = .empty;
        defer kept.deinit(al);
        var mi = sh.eachMerge();
        while (mi.next()) |g| {
            const start = if (ax == .rows) g.row else g.col;
            const len = if (ax == .rows) g.rows else g.cols;
            if (start != at or len < 2) continue;
            var h = g;
            if (ax == .rows) h.rows -= 1 else h.cols -= 1;
            try kept.append(al, h);
        }
        for (kept.items) |g| try sh.dropMerge(al, if (ax == .rows) .{ .row = g.row, .col = g.col, .rows = g.rows + 1, .cols = g.cols } else .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols + 1 });
        t.removeTracks(al, ax, @intCast(at), 1) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        for (kept.items) |g| try sh.addMerge(al, g);
    }

    /// What lies over the cells kept in step with a row (`col` false) or
    /// column inserted at grid row or column `at` (`by` 1) or removed
    /// there (`by` -1): the style's targets, merges, and the addresses in
    /// formulas. The cells themselves move whole, as wrappers (`Cell`).
    /// Every row and column inserted or removed comes through here, so
    /// nothing is left behind (Mnemopyx, 2026-12-12).
    fn shiftAll(sh: *LegendSheet, al: Allocator, col: bool, at: usize, by: i2) Allocator.Error!void {
        sh.style.shift(col, at, by);
        // Merges are the table's spans: they follow its tracks.
        // A formula kept as its program names cells by ID: its text is
        // printed again at the next sync. Only formula text not yet
        // parsed has its addresses moved here.
        var it = sh.cells.content.valueIterator();
        while (it.next()) |c| {
            const f = c.formula() orelse continue;
            if (f.kept()) continue;
            f.source = try sheet_calc_.adjustRefs(al, f.source, col, at, by);
        }
    }

    /// What it holds that edits change, copied whole into `al` (an
    /// edit's inverse puts it back: `restore`).
    pub fn snapshot(sh: *const LegendSheet, al: Allocator) Allocator.Error!Snapshot {
        return .{
            .grid = try al.dupe(SheetRow, sh.grid.items),
            .formats = try al.dupe(ColumnMeasure, sh.formats.items),
            .style = try al.dupe(@import("style.zig").Prop, sh.style.props.items),
            .facets = try al.dupe(FacetNode, sh.facets.items),
            .cells = try sh.cells.toFileCloned(al),
            .width = sh.width,
        };
    }

    /// The sheet as `snapshot` copied it (its lists made again in `al`).
    pub fn restore(sh: *LegendSheet, al: Allocator, x: Snapshot) Allocator.Error!void {
        sh.grid = .empty;
        try sh.grid.appendSlice(al, x.grid);
        sh.formats = .empty;
        try sh.formats.appendSlice(al, x.formats);
        sh.style.props = .empty;
        try sh.style.props.appendSlice(al, x.style);
        sh.facets = .empty;
        try sh.facets.appendSlice(al, x.facets);
        // Its formulas copies of their own: the snapshot stays as taken
        // whatever edits come after (undo, redo, undo).
        var cells = x.cells;
        const placed = try al.dupe(Placed, cells.placed);
        for (placed) |*p| p.cell = try p.cell.cloned(al);
        cells.placed = placed;
        sh.cells = Cells.fromFile(cells, al) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        sh.width = x.width;
        sh.moves +%= 1;
    }

    /// Whether it holds what `x` holds (IDs, cells, styles, merges).
    pub fn matches(sh: *const LegendSheet, al: Allocator, x: Snapshot) Allocator.Error!bool {
        const y = try sh.snapshot(al);
        return deepEql(x, y);
    }

    /// The data column titled `name` (see `titleIs`), or null.
    pub fn columnTitled(sh: *const LegendSheet, name: []const u8) ?usize {
        for (0..sh.columnCount()) |i| if (titleIs(sh.title(i), name)) return i;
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
        const c = sh.cellAt(row, col) orelse return "";
        return c.text();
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
        const t = &sh.cells.table;
        if (row >= t.rows.len() or col >= t.cols.len()) return null;
        const tl = t.coveredBy(.{ .row = @intCast(row), .col = @intCast(col) }) orelse return null;
        return mergeOf(t.spanOf(tl) orelse return null);
    }

    /// Its merged blocks (the cells' table's spans), by grid position, in
    /// reading order.
    pub fn mergeList(sh: *const LegendSheet, al: Allocator) Allocator.Error![]CellMerge {
        return sh.cells.merges(al);
    }

    /// Its merges, one by one, in no order (no allocation: for drawing).
    pub fn eachMerge(sh: *const LegendSheet) MergeIterator {
        return .{ .t = &sh.cells.table, .it = sh.cells.table.spans.keyIterator() };
    }

    pub const MergeIterator = struct {
        t: *const Cells.Table,
        it: @FieldType(Cells.Table, "spans").KeyIterator,

        pub fn next(m: *MergeIterator) ?CellMerge {
            const tl = m.it.next() orelse return null;
            return mergeOf(m.t.spanOf(tl.*).?);
        }
    };

    /// Merges block `g` (by grid position), its rows and columns made in
    /// the table as needed; it must meet no other merge.
    pub fn addMerge(sh: *LegendSheet, al: Allocator, g: CellMerge) Allocator.Error!void {
        if (g.rows * g.cols < 2) return;
        try sh.ensureTracks(al);
        const t = &sh.cells.table;
        while (t.rows.len() < g.row + g.rows) try sh.newTracks(al, .rows, t.rows.len(), 1);
        while (t.cols.len() < g.col + g.cols) try sh.newTracks(al, .cols, t.cols.len(), 1);
        const tl = t.cellAt(.{ .row = g.row, .col = g.col });
        const end = t.cellAt(.{ .row = g.row + g.rows - 1, .col = g.col + g.cols - 1 });
        t.setSpan(al, tl, end) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }

    /// Splits merge `g` (as `mergeList` gives it).
    pub fn dropMerge(sh: *LegendSheet, al: Allocator, g: CellMerge) Allocator.Error!void {
        const t = &sh.cells.table;
        t.setSpan(al, t.cellAt(.{ .row = g.row, .col = g.col }), null) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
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
/// cells it covers are emptied when it is made, as Excel's merge deletes
/// them (Mnemopyx, 2026-12-12); undo brings them back. Rows and columns by
/// place, kept in step as rows and columns are added and removed.
/// A table span as a merge by grid position.
fn mergeOf(b: core.table.Box) CellMerge {
    return .{ .row = b.row, .col = b.col, .rows = b.rows, .cols = b.cols };
}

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
pub const CellLink = struct {
    id: ObjectId = .none,
    name: []const u8 = "",
};

/// The unit written `sym` after a number in a formula (`2in`, `30°`):
/// any length or angle unit gom4z knows, in working units (mm, degrees).
pub fn litUnit(sym: []const u8) ?@import("zparades").zliveval.LitUnit {
    const u = gu.bySymbol(sym) catch return null;
    if (u.implements(.length)) return .{ .symbol = u.symbol(), .base = gu.Quantity.of(1, u).in(gu.mm) catch return null };
    if (u.implements(.angle)) return .{ .symbol = u.symbol(), .base = gu.Quantity.of(1, u).in(gu.deg) catch return null, .angle = true };
    return null;
}

pub const ColumnMeasure = struct {
    kind: ColumnKind = .markup,
    unit: gu.Unit = gu.mm,
    /// A reference column's: what its cells name.
    of: RefKind = .image,

    /// Saved with its unit's symbol (gom4z's units; older files' unit
    /// names, zparades' enum, read as symbols).
    pub const File = struct { kind: ColumnKind = .markup, unit: []const u8 = "mm", of: RefKind = .image };
    pub fn toFile(cm: ColumnMeasure, _: std.mem.Allocator) std.mem.Allocator.Error!File {
        return .{ .kind = cm.kind, .unit = cm.unit.symbol(), .of = cm.of };
    }
    pub fn fromFile(f: File, _: std.mem.Allocator) error{}!ColumnMeasure {
        return .{ .kind = f.kind, .unit = gu.bySymbol(f.unit) catch gu.mm, .of = f.of };
    }

    /// One of its unit in working units (mm, degrees).
    pub fn base(cm: ColumnMeasure) f64 {
        return gu.Quantity.of(1, cm.unit).in(if (cm.kind == .angle) gu.deg else gu.mm) catch 1;
    }

    /// How the column's unit is written in a header: "mm", "in", "deg";
    /// "#" for a plain number; "" for markup.
    pub fn symbol(cm: ColumnMeasure) []const u8 {
        return switch (cm.kind) {
            .markup, .general => "",
            .number => "#",
            .colour => "colour",
            .reference => cm.of.symbol(),
            .length, .angle => if (cm.unit == gu.deg) "deg" else cm.unit.symbol(),
        };
    }

    /// The measure a header's bracketed unit names ("mm", "in", "deg",
    /// "#"), or null.
    pub fn ofSymbol(sym: []const u8) ?ColumnMeasure {
        if (std.mem.eql(u8, sym, "#")) return .{ .kind = .number };
        if (std.mem.eql(u8, sym, "colour") or std.mem.eql(u8, sym, "color")) return .{ .kind = .colour };
        if (RefKind.ofSymbol(sym)) |k| return .{ .kind = .reference, .of = k };
        const u = gu.bySymbol(sym) catch return null;
        if (u.implements(.angle)) return .{ .kind = .angle, .unit = u };
        if (u.implements(.length)) return .{ .kind = .length, .unit = u };
        return null;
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
                const q = gu.Quantity.parse(t, cm.unit) catch return null;
                return q.in(if (cm.kind == .angle) gu.deg else gu.mm) catch null;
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
///
/// A struct of the Graven Object Model with a content union (Mnemopyx,
/// 2026-12-19: "Cells are structs with a sub-union that should exist
/// within the GOM. Formula cell is the advanced case."): nothing, what
/// was typed (markup, a value), or a formula, an object of its own
/// (`Formula`).
pub const Cell = struct {
    content: Content = .empty,
    /// A reference cell's link (what it names, found by name once, then
    /// held by ID); none in other cells.
    link: ?CellLink = null,

    pub const Content = union(enum) {
        empty,
        /// What was typed: markup or a value.
        text: []const u8,
        /// A formula: its source, and what is made of it (`Formula`).
        formula: FormulaRef,
    };

    /// What it shows when edited: what was typed, or a formula's source.
    pub fn text(c: Cell) []const u8 {
        return switch (c.content) {
            .empty => "",
            .text => |t| t,
            .formula => |f| (f.get(registry()) orelse return "").source,
        };
    }

    /// Its formula, if it holds one.
    pub fn formula(c: Cell) ?*Formula {
        return switch (c.content) {
            .formula => |f| f.get(registry()),
            else => null,
        };
    }

    /// Holding `t` (kept as given): a formula (`=…`) made an object of
    /// its own, unless it is the one it holds already (the same text).
    pub fn setText(c: *Cell, al: Allocator, t: []const u8) Allocator.Error!void {
        if (t.len == 0) {
            c.content = .empty;
        } else if (sheet_calc_.isFormula(t)) {
            if (c.formula()) |f| if (f.source.ptr == t.ptr and f.source.len == t.len) return;
            c.content = .{ .formula = try Formula.make(al, t) };
        } else c.content = .{ .text = t };
    }

    /// A cell as files before its content union held it (19 Dec: what
    /// was typed in `text`): brought over on reading.
    pub fn _upgrade(c: *Cell, old: *const gom.serial.Old) !void {
        if (c.content != .empty) return;
        if (try old.string("text")) |t| try c.setText(old.data, t);
    }

    /// As JSON (an extension's or an MCP client's op arguments): what was
    /// typed, and its link; a formula made an object of its own.
    pub fn jsonParse(a: Allocator, source: anytype, options: std.json.ParseOptions) !Cell {
        const J = struct { text: []const u8 = "", link: ?CellLink = null };
        const j = try std.json.innerParse(J, a, source, options);
        var c: Cell = .{ .link = j.link };
        try c.setText(a, j.text);
        return c;
    }

    pub fn jsonStringify(c: Cell, w: anytype) !void {
        try w.write(.{ .text = c.text(), .link = c.link });
    }

    /// Holding nothing (no text, formula or link).
    pub fn isEmpty(c: Cell) bool {
        return c.content == .empty and c.link == null;
    }

    /// The same, a formula a new object (its source and what was made of
    /// it copied): a copy that the original's edits leave alone.
    pub fn cloned(c: Cell, al: Allocator) Allocator.Error!Cell {
        var out = c;
        if (c.formula()) |f| {
            const ref = try Formula.make(al, f.source);
            ref.get(registry()).?.* = f.*;
            out.content = .{ .formula = ref };
        }
        return out;
    }
};

/// A formula's array result: `rows` × `cols` values, by rows.
pub const Spill = struct {
    rows: u32 = 0,
    cols: u32 = 0,
    vals: []const @import("zparades").zliveval.Value = &.{},

    pub fn at(s: Spill, r: usize, c: usize) ?@import("zparades").zliveval.Value {
        if (r >= s.rows or c >= s.cols) return null;
        return s.vals[r * s.cols + c];
    }
};

/// A reference to a formula object.
pub const FormulaRef = gom.Ref(Formula);

/// A formula: an object of the Graven Object Model (Mnemopyx,
/// 2026-12-19/20: its source is what is written; zliveval bytecode is
/// made of it and run to give its cell's value, tied into the reactive
/// model; toward source, AST, Wasm). Its program and what its references
/// name are derived, never saved; saved after a sync, its references
/// printed with the addresses they have then, so parsing it again on
/// reading names the same cells.
pub const Formula = struct {
    pub const _class = .{};
    pub const _fields = .{ .code = .unsaved, .targets = .unsaved, .spans = .unsaved, .printed = .unsaved, .value = .unsaved, .unit = .unsaved, .fault = .unsaved, .spill = .unsaved, .inputs = .unsaved, .result = .unsaved, .reads = .unsaved };
    /// On the reactive model (the document's `sheet_react`): `inputs`
    /// changes when what it reads outside formulas may have (its code, the
    /// cells of the sheets it names); `result` when its value does. Its
    /// step reads its `inputs` and the `result` of the formulas it reads
    /// (`reads`), runs its bytecode on its own (`calc.Snippet`) and sets
    /// `value`.
    pub const _react = .{ .state = .{ "inputs", "result" } };

    /// What was typed. Its references (`spans`) are printed again with
    /// the addresses and names their cells have now (Excel keeps a
    /// formula's spacing too).
    source: []const u8 = "",
    /// The formula as zliveval bytecode (Mnemopyx, 2026-12-12: "stored as
    /// execution bytecode with references by ID"). Made from the source
    /// when it is typed (`calc.zig`). Each of its references is an index
    /// into `targets`.
    code: []const u8 = "",
    /// What its references name: a cell by its sheet, row and column, or
    /// a kept range (Mnemopyx, 2026-12-13: cells have no ID). Moving
    /// cells rewrites these, not the code.
    targets: []const RefTarget = &.{},
    /// Its references, where they stand in `source` (byte offset and
    /// length) and which target each is.
    spans: []const RefSpan = &.{},
    /// The source last printed from `code` (by identity): a source that
    /// is another was typed since, and is parsed again.
    printed: []const u8 = "",
    /// Its result as last run (null: none yet, or it cannot run): what a
    /// formula reading its cell reads (a snippet of its own, `calc.Snippet`).
    value: ?@import("zparades").zliveval.Value = null,
    /// The unit its result is shown in, where it keeps one (a length or
    /// an angle typed with a unit: "=2in+3mm" shows in inches; Mnemopyx,
    /// 2026-12-21), the unit's symbol; null: mm or degrees.
    unit: ?[]const u8 = null,
    /// Why it has no value, where it cannot run ("#CYCLE!": on a loop).
    fault: ?[]const u8 = null,
    /// An array standing alone (Excel's dynamic arrays): spread over the
    /// cells below and right of its own (`calc.Calc.spillNodes`).
    spill: ?Spill = null,
    inputs: u64 = 0,
    result: u64 = 0,
    /// The formulas whose cells it reads (directly or in a range).
    reads: []FormulaRef = &.{},

    /// A new formula object, made by `al` (the sheets' allocator), its
    /// source `t`.
    pub fn make(al: Allocator, t: []const u8) Allocator.Error!FormulaRef {
        const h = Types.create(registry(), al, Formula) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        const ref: FormulaRef = .of(h);
        ref.get(registry()).?.source = t;
        return ref;
    }

    /// No longer kept as code.
    pub fn forget(f: *Formula) void {
        f.code = "";
        f.targets = &.{};
        f.spans = &.{};
    }

    /// Whether it is kept as its program, its source as printed from it
    /// (nothing typed since).
    pub fn kept(f: Formula) bool {
        return f.code.len > 0 and f.printed.ptr == f.source.ptr and f.printed.len == f.source.len;
    }
};

/// The sheet model's classes (formulas): first in any registry they are
/// made in, so a formula's type is the same in the document's
/// (`gom_registry`) and in the sheet model's own.
pub const Types = gom.Static(.{Formula});

/// The registry formulas are made in: the document's (set by it before
/// it makes any, the sheet model's classes first in it), else the sheet
/// model's own (its tests).
pub var gom_registry: ?*gom.Registry = null;
var own_registry: gom.Registry = .{ .track = false };
var own_ready: bool = false;
var own_lock: std.Io.Mutex = .init;

pub fn registry() *gom.Registry {
    if (gom_registry) |r| return r;
    if (@atomicLoad(bool, &own_ready, .acquire)) return &own_registry;
    const io = std.Io.Threaded.global_single_threaded.io();
    own_lock.lockUncancelable(io);
    defer own_lock.unlock(io);
    if (!own_ready) {
        Types.register(&own_registry, std.heap.page_allocator) catch @panic("out of memory making the sheet model's types");
        @atomicStore(bool, &own_ready, true, .release);
    }
    return &own_registry;
}

/// A formula's reference in its text (`Cell.spans`): byte offset, length,
/// its index in `Cell.targets`, how it was written (zliveval's
/// `RefFlags`).
pub const RefSpan = struct { at: u32, len: u32, target: u32, flags: u8 };

/// What a formula's reference names (`Cell.targets`): a cell, by its
/// sheet's ID and its row's and column's IDs; a kept range (`a`: its ID);
/// or nothing any more (`#REF!`: a cell landed on by a move).
pub const RefTarget = struct {
    kind: enum(u8) { cell, range, dead } = .dead,
    sheet_id: Id = .none,
    a: Id = .none,
    b: Id = .none,
    pub fn cellAt(sheet: Id, row: Id, col: Id) RefTarget {
        return .{ .kind = .cell, .sheet_id = sheet, .a = row, .b = col };
    }

    pub fn eql(x: RefTarget, y: RefTarget) bool {
        return x.kind == y.kind and x.sheet_id == y.sheet_id and x.a == y.a and x.b == y.b;
    }
};

pub const FacetNode = core.facet.Node;

/// A range formulas name, kept by its ID (`LegendSheet.kept_ranges`):
/// two corner cells (row ID, column ID), or for whole rows the two rows
/// (`a[0]`, `b[0]`), for whole columns the two columns (`a[1]`, `b[1]`).
pub const KeptRange = struct {
    id: Id,
    kind: enum(u8) { cells = 0, rows = 1, cols = 2 },
    a: [2]Id = .{ .none, .none },
    b: [2]Id = .{ .none, .none },

    /// The table's range `r`, kept as `id`.
    pub fn of(id: Id, r: core.table.Range) KeptRange {
        return switch (r) {
            .cells => |c| .{ .id = id, .kind = .cells, .a = .{ c.a.row, c.a.col }, .b = .{ c.b.row, c.b.col } },
            .rows => |t| .{ .id = id, .kind = .rows, .a = .{ t.a, .none }, .b = .{ t.b, .none } },
            .cols => |t| .{ .id = id, .kind = .cols, .a = .{ .none, t.a }, .b = .{ .none, t.b } },
        };
    }

    /// As the table keeps it.
    pub fn range(kr: KeptRange) core.table.Range {
        return switch (kr.kind) {
            .cells => .{ .cells = .{ .a = .{ .row = kr.a[0], .col = kr.a[1] }, .b = .{ .row = kr.b[0], .col = kr.b[1] } } },
            .rows => .{ .rows = .{ .a = kr.a[0], .b = kr.b[0] } },
            .cols => .{ .cols = .{ .a = kr.a[1], .b = kr.b[1] } },
        };
    }
};

/// A cell moved: from where to where (both `kind` cell).
pub const Moved = struct { from: RefTarget, to: RefTarget };

/// Every formula in `sheets` following cells moved (cut and paste, Excel):
/// a target naming a cell in `moved` names where it went; one naming a
/// cell in `landed` (and not itself moved) is gone (`#REF!`).
pub fn followMoves(sheets: []const *LegendSheet, al: Allocator, moved: []const Moved, landed: []const RefTarget) Allocator.Error!void {
    if (moved.len == 0) return;
    for (sheets) |sh| {
        var it = sh.cells.content.valueIterator();
        while (it.next()) |c| if (c.formula()) |f| try followIn(f, al, moved, landed);
    }
}

fn followIn(c: *Formula, al: Allocator, moved: []const Moved, landed: []const RefTarget) Allocator.Error!void {
    {
        if (c.targets.len == 0) return;
        var copy: ?[]RefTarget = null;
        for (c.targets, 0..) |t, i| {
            if (t.kind != .cell) continue;
            const to: ?RefTarget = for (moved) |m| {
                if (m.from.eql(t)) break m.to;
            } else for (landed) |l| {
                if (l.eql(t)) break RefTarget{};
            } else null;
            const nt = to orelse continue;
            if (copy == null) copy = try al.dupe(RefTarget, c.targets);
            copy.?[i] = nt;
        }
        if (copy) |x| c.targets = x;
    }
}

/// A row's own data, beside its cells (which are the sheet's,
/// `LegendSheet.cells`: its name the cell in column A).
pub const SheetRow = struct {
    /// Its own ID (a build sheet's rows: the pieces it makes hold it);
    /// `.none` until it needs one.
    id: ObjectId = .none,
    /// What a file from before 20 Dec held as the row's link (a key; a
    /// caption or a track for a text sheet): made a binding on reading.
    /// Never saved.
    legacy_target: ObjectId = .none,

    pub const _fields = .{ .legacy_target = .unsaved };

    pub fn _upgrade(r: *SheetRow, old: *const gom.serial.Old) !void {
        r.legacy_target = LegendSheet.legacyId(old.get("target"));
    }
};

/// A sheet as edits find it (`LegendSheet.snapshot`): plain data, so an
/// edit's inverse can carry it.
pub const Snapshot = struct {
    grid: []const SheetRow = &.{},
    formats: []const ColumnMeasure = &.{},
    style: []const @import("style.zig").Prop = &.{},
    facets: []const FacetNode = &.{},
    cells: CellsFile = .{},
    width: u32 = 0,
};

/// Equal by value, through slices, optionals and unions (for checks).
pub fn deepEql(x: anytype, y: @TypeOf(x)) bool {
    const T = @TypeOf(x);
    switch (@typeInfo(T)) {
        .pointer => |p| {
            if (p.size != .slice) return x == y;
            if (x.len != y.len) return false;
            for (x, y) |a, b| if (!deepEql(a, b)) return false;
            return true;
        },
        .optional => {
            if (x == null or y == null) return x == null and y == null;
            return deepEql(x.?, y.?);
        },
        .@"struct" => |st| {
            if (T == FormulaRef) {
                const fx = x.get(registry()) orelse return y.obj() == null;
                const fy = y.get(registry()) orelse return false;
                return std.mem.eql(u8, fx.source, fy.source);
            }
            if (@hasField(T, "items") and @hasField(T, "capacity")) return deepEql(x.items, y.items);
            inline for (st.field_names) |f| if (!deepEql(@field(x, f), @field(y, f))) return false;
            return true;
        },
        .@"union" => {
            if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
            return switch (x) {
                inline else => |v, tag| deepEql(v, @field(y, @tagName(tag))),
            };
        },
        .array => {
            for (x, y) |a, b| if (!deepEql(a, b)) return false;
            return true;
        },
        else => return std.meta.eql(x, y),
    }
}

/// A sheet's cells (`LegendSheet.cells`): the core table and what each
/// cell holds, by its content's ID. Written as `CellsFile`.
pub const Cells = struct {
    table: Table = .empty,
    content: std.AutoHashMapUnmanaged(Id, Cell) = .empty,

    pub const Table = core.table.Table(void);
    pub const File = CellsFile;

    pub fn toFile(c: Cells, a: Allocator) Allocator.Error!CellsFile {
        const rows = try a.alloc(Id, c.table.rows.len());
        c.table.rows.slice(0, rows);
        const cols = try a.alloc(Id, c.table.cols.len());
        c.table.cols.slice(0, cols);
        const placed = try a.alloc(Placed, c.content.count());
        var it = c.content.iterator();
        var k: usize = 0;
        while (it.next()) |e| : (k += 1) {
            const p = c.table.posOf(c.table.cellOf(e.key_ptr.*).?).?;
            placed[k] = .{ .row = p.row, .col = p.col, .id = e.key_ptr.*, .cell = e.value_ptr.* };
        }
        // In reading order, so a file does not depend on a map's order.
        std.mem.sortUnstable(Placed, placed, {}, struct {
            fn lt(_: void, x: Placed, y: Placed) bool {
                return x.row < y.row or (x.row == y.row and x.col < y.col);
            }
        }.lt);
        const ranges = try a.alloc(KeptRange, c.table.ranges.count());
        var ri = c.table.ranges.iterator();
        var j: usize = 0;
        while (ri.next()) |e| : (j += 1) ranges[j] = KeptRange.of(e.key_ptr.*, e.value_ptr.*);
        std.mem.sortUnstable(KeptRange, ranges, {}, struct {
            fn lt(_: void, x: KeptRange, y: KeptRange) bool {
                return @intFromEnum(x.id) < @intFromEnum(y.id);
            }
        }.lt);
        return .{ .rows = rows, .cols = cols, .placed = placed, .ranges = ranges, .merges = try c.merges(a) };
    }

    /// Its spans as merges by position, in reading order.
    pub fn merges(c: Cells, a: Allocator) Allocator.Error![]CellMerge {
        const out = try a.alloc(CellMerge, c.table.spans.count());
        var it = c.table.spans.keyIterator();
        var k: usize = 0;
        while (it.next()) |tl| : (k += 1) out[k] = mergeOf(c.table.spanOf(tl.*).?);
        std.mem.sortUnstable(CellMerge, out, {}, struct {
            fn lt(_: void, x: CellMerge, y: CellMerge) bool {
                return x.row < y.row or (x.row == y.row and x.col < y.col);
            }
        }.lt);
        return out;
    }

    pub fn fromFile(f: CellsFile, a: Allocator) !Cells {
        var c: Cells = .{};
        try c.table.insertTracks(a, .rows, 0, f.rows);
        try c.table.insertTracks(a, .cols, 0, f.cols);
        for (f.placed) |p| {
            if (p.row >= f.rows.len or p.col >= f.cols.len) return error.BadFile;
            try c.table.place(a, c.table.cellAt(.{ .row = p.row, .col = p.col }), p.id);
            try c.content.put(a, p.id, p.cell);
        }
        for (f.ranges) |kr| try c.table.setRange(a, kr.id, kr.range());
        for (f.merges) |g| {
            if (g.row + g.rows > f.rows.len or g.col + g.cols > f.cols.len) return error.BadFile;
            try c.table.setSpan(a, c.table.cellAt(.{ .row = g.row, .col = g.col }), c.table.cellAt(.{ .row = g.row + g.rows - 1, .col = g.col + g.cols - 1 }));
        }
        return c;
    }

    /// As `toFile`, each formula a copy of its own (a snapshot that the
    /// cells' later edits leave alone).
    pub fn toFileCloned(c: Cells, a: Allocator) Allocator.Error!CellsFile {
        const f = try c.toFile(a);
        for (@constCast(f.placed)) |*p| p.cell = try p.cell.cloned(a);
        return f;
    }

    /// A copy with IDs of its own (rows, columns, contents), in `a`.
    pub fn copy(c: Cells, a: Allocator) !Cells {
        const f = try c.toFileCloned(a);
        const rows = try a.dupe(Id, f.rows);
        for (rows) |*x| x.* = Id.fresh();
        const cols = try a.dupe(Id, f.cols);
        for (cols) |*x| x.* = Id.fresh();
        const placed = try a.dupe(Placed, f.placed);
        for (placed) |*p| p.id = Id.fresh();
        // Ranges keep their IDs (formulas name them), on the new tracks.
        const ranges = try a.dupe(KeptRange, f.ranges);
        for (ranges) |*kr| for ([_]*[2]Id{ &kr.a, &kr.b }) |end| {
            for (end, [_][]const Id{ f.rows, f.cols }, [_][]const Id{ rows, cols }) |*t, old, new| {
                if (t.* == .none) continue;
                t.* = new[std.mem.indexOfScalar(Id, old, t.*) orelse continue];
            }
        };
        return fromFile(.{ .rows = rows, .cols = cols, .placed = placed, .ranges = ranges, .merges = f.merges }, a);
    }
};

/// How a sheet's cells are written: its rows' and columns' IDs in order,
/// and each content with where it is (row and column by index).
pub const CellsFile = struct {
    rows: []const Id = &.{},
    cols: []const Id = &.{},
    placed: []const Placed = &.{},
    /// The ranges formulas name, by their IDs (`LegendSheet.keptRanges`).
    ranges: []const KeptRange = &.{},
    /// Merged blocks (the table's spans), by position.
    merges: []const CellMerge = &.{},
};

pub const Placed = struct { row: u32, col: u32, id: Id, cell: Cell };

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
pub fn cellNamed(sheets: []const *const LegendSheet, name: []const u8) ?CellName {
    var it = std.mem.splitScalar(u8, name, '.');
    const sp = it.next() orelse return null;
    const rp = it.next() orelse return null;
    const cp = it.next() orelse return null;
    if (it.next() != null) return null;
    for (sheets, 0..) |sh, si| {
        if (!namePartIs(sh.name, sp)) continue;
        const row = for (0..sh.dataRows().len) |i| {
            if (namePartIs(sh.key(i), rp)) break i;
        } else continue;
        const col = for (0..sh.columnCount()) |i| {
            if (titlePartIs(sh.title(i), cp)) break i;
        } else continue;
        return .{ .sheet = sh.id, .index = si, .row = row, .col = col };
    }
    return null;
}
