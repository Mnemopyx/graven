const std = @import("std");
const wasm_widgets = @import("../wasm_widgets.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const elements = @import("../elements.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const files = @import("../files.zig");
const canvas_view = @import("../canvas/view.zig");

/// The sheet to export: the one shown, else the one chosen.
pub fn sheetToExport() ?layout.model.ObjectId {
    if (app.activeKind() == .sheet) {
        const id: layout.model.ObjectId = @fromBackingInt(@intCast(app.vl.views[app.vl.active].target));
        if (doc.state.model.sheetIndex(id) != null) return id;
    }
    if (doc.state.context == .sheet) if (doc.state.model.sheetIndex(doc.state.context.sheet) != null) return doc.state.context.sheet;
    return null;
}

var sheet_export_name: [512]u8 = undefined;

/// The file a sheet is exported to at first: its name, `.csv`, beside the
/// document when it has a file.
pub fn sheetExportName() []const u8 {
    const id = sheetToExport() orelse return "";
    const name = doc.state.model.sheets.items[doc.state.model.sheetIndex(id).?].name;
    const dir = app.exportDir();
    return (if (dir.len > 0)
        std.fmt.bufPrint(&sheet_export_name, "{s}/{s}.csv", .{ dir, name })
    else
        std.fmt.bufPrint(&sheet_export_name, "{s}.csv", .{name})) catch "legends.csv";
}

/// Writes the sheet to export as CSV at `path`; to an .xlsx path, every
/// sheet of the part or workbook, as an Excel workbook.
pub fn exportSheet(path: []const u8) void {
    const xlsx = std.ascii.endsWithIgnoreCase(path, ".xlsx");
    const id = sheetToExport() orelse if (xlsx) .none else return;
    if (doc.state.model.sheets.items.len == 0) return app.tell("There are no sheets here to export. ");
    const from = files.Document.take() catch return app.tell("The sheet could not be written out. ");
    if (xlsx) files.write(Workbook, path, .{ .from = from }) else files.write(Table, path, .{ .from = from, .sheet = id });
}

/// One sheet written as CSV.
const Table = struct {
    from: files.Document,
    sheet: layout.model.ObjectId,
    rows: usize = 0,
    cols: usize = 0,

    pub fn make(w: *Table, j: *files.Job) ![]const u8 {
        try j.t.at("copying the sheet");
        const m = try w.from.open();
        try j.t.at("writing a sheet out as CSV");
        const sh = m.sheets.items[m.sheetIndex(w.sheet) orelse return error.NoSheet];
        w.rows = sh.gridRows();
        w.cols = sh.gridCols();
        return layout.import.sheetToCsv(j.a, m, w.sheet) catch return j.refuse("The sheet could not be written out. ");
    }

    pub fn done(w: *Table, j: *files.Job) void {
        app.tell(std.fmt.bufPrint(&app.import_status_buf, "Exported {d} row{s} and {d} column{s} to {s}. ", .{ w.rows, if (w.rows == 1) "" else "s", w.cols, if (w.cols == 1) "" else "s", j.base() }) catch "Exported. ");
    }

    pub fn deinit(w: *Table) void {
        w.from.deinit();
    }
};

/// Every sheet of the part or workbook written as an Excel workbook
/// (.xlsx): values, formulas in Excel's words, each formula's value kept
/// beside it; no styling yet.
const Workbook = struct {
    from: files.Document,
    sheets: usize = 0,
    values_only: usize = 0,

    pub fn make(w: *Workbook, j: *files.Job) ![]const u8 {
        try j.t.at("copying the sheets");
        const m = try w.from.open();
        try j.t.at("writing the sheets out as a workbook");
        const out = try layout.xlsx_sheets.write(j.a, m);
        w.sheets = out.sheets;
        w.values_only = out.values_only;
        return out.bytes;
    }

    pub fn done(w: *Workbook, j: *files.Job) void {
        app.tell(std.fmt.bufPrint(&app.import_status_buf, "Exported {d} sheet{s} to {s}.{s} ", .{ w.sheets, if (w.sheets == 1) "" else "s", j.base(), if (w.values_only > 0) " Formulas naming rows or columns by name went as their values." else "" }) catch "Exported. ");
    }

    pub fn deinit(w: *Workbook) void {
        w.from.deinit();
    }
};

/// Where a legend table goes: into the sheet shown or chosen; else a new
/// sheet over the grid, track or panel chosen, where a sheet can
/// be over it (not a track on the canvas itself); null: a worksheet of
/// its own.
pub fn sheetImportTarget() ?layout.import.SheetTarget {
    const m = &doc.state.model;
    if (app.activeKind() == .sheet) {
        const id: layout.model.ObjectId = @fromBackingInt(@intCast(app.vl.views[app.vl.active].target));
        if (m.sheetIndex(id) != null) return .{ .into = id };
    }
    const scope = switch (doc.state.context) {
        .sheet => |id| return if (m.sheetIndex(id) != null) .{ .into = id } else null,
        .grid => |g| m.gridsIn(g.parent)[g.index].id,
        .region => |r| m.regionsIn(r.parent)[r.region].id,
        .panel => |pi| m.panels.items[pi].id,
        else => return null,
    };
    return if (m.isScope(scope)) .{ .new = .{ .name = "Legends", .scope = scope } } else null;
}

var sheet_import_title: [160]u8 = undefined;

pub fn sheetImportTitle() []const u8 {
    const t = sheetImportTarget() orelse return "Import a table (CSV) or an Excel workbook (.xlsx) as new sheets";
    return switch (t) {
        .into => |id| std.fmt.bufPrint(&sheet_import_title, "Import a table (CSV) into {s}", .{doc.state.model.sheets.items[doc.state.model.sheetIndex(id).?].name}) catch "Import a table into the sheet",
        .new => "Import a table (CSV) as a new legend sheet",
    };
}

/// An import refused: said as an error, and shown in a dialog until
/// dismissed.
fn importFailed(why: []const u8) void {
    app.say(.@"error", why);
    dvui.dialog(@src(), .{}, .{ .title = "Import failed", .message = why });
}

/// Why the file at `path` cannot be imported as a sheet (null: its
/// extension names a format Graven reads: .csv, .tsv, .txt; .xlsx goes
/// its own way). The extension alone picks the reader.
fn unsupportedSheet(path: []const u8) ?[]const u8 {
    const ext = std.fs.path.extension(path);
    for ([_][]const u8{ ".csv", ".tsv", ".txt" }) |e| if (std.ascii.eqlIgnoreCase(ext, e)) return null;
    if (std.ascii.eqlIgnoreCase(ext, ".xls")) return "Old Excel workbooks (.xls) cannot be imported: save it as .xlsx and import that. Nothing was imported. ";
    return "Graven imports sheets from .csv, .tsv, .txt and .xlsx files only. Nothing was imported. ";
}

/// Whether `bytes` read as a text table: UTF-8 text with no NUL or other
/// control characters than tab and line ends.
fn textTable(bytes: []const u8) bool {
    if (!std.unicode.utf8ValidateSlice(bytes)) return false;
    for (bytes) |b| if (b < 0x20 and b != '\t' and b != '\n' and b != '\r') return false;
    return true;
}

/// Reads the table at `path` (CSV, or tab- or semicolon-separated) into a
/// legend sheet (see `sheetImportTarget`), recording where it came from,
/// as one undoable step; a new sheet opens beside the canvas.
pub fn importSheet(path: []const u8) void {
    if (std.ascii.endsWithIgnoreCase(path, ".xlsx")) return readWorkbook(path);
    // The extension picks the reader; any other is refused with why,
    // never read as a best effort (Mnemopyx, 2026-12-15).
    if (unsupportedSheet(path)) |why| return importFailed(why);
    files.read(Imported, path, .{ .target = sheetImportTarget() });
}

/// A text table read, into what was chosen when it was asked for.
const Imported = struct {
    target: ?layout.import.SheetTarget,

    pub const Got = struct { bytes: []const u8, sha256: [64]u8, table: ?layout.import.Table };

    pub fn read(w: *Imported, j: *files.Job) !Got {
        const bytes = try j.bytes(16 << 20);
        try j.t.at("reading a table");
        if (!textTable(bytes)) return j.refuse("That file is not a text table (CSV): it holds binary data or text that is not UTF-8. Nothing was imported. ");
        const sha = layout.import.sha256Hex(bytes);
        if (w.target == null) return .{ .bytes = bytes, .sha256 = sha, .table = null };
        const table = layout.import.parseTable(j.a, bytes) catch return j.refuse("The table could not be imported. ");
        if (table.rows.len < 2) return j.refuse("That table has no rows under its header. ");
        return .{ .bytes = bytes, .sha256 = sha, .table = table };
    }

    pub fn refused(_: *Imported, _: *files.Job, why: []const u8) void {
        importFailed(why);
    }

    pub fn give(w: *Imported, j: *files.Job, got: Got) void {
        const aa = j.a;
        const m = &doc.state.model;
        const source = files.sourceOf(aa, j.path, &got.sha256);
        const table = got.table orelse {
            // Nothing to go into: a worksheet of its own (the table as it is), which
            // tracks read by their tiles' numbers (2026-12-12).
            var sheet_name_buf: [100]u8 = undefined;
            const name = m.freshOrSame(&sheet_name_buf, .sheets, j.stem(), "Sheet");
            const id = app.act(.addSheetCsv, .{ name, got.bytes, if (source) |s| s.uri else "" }) catch return app.tell("The table could not be imported. ");
            doc.state.context = .{ .sheet = id };
            app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
            app.tell("Imported as a new worksheet. ");
            return;
        };
        var target = w.target.?;
        // A new sheet is named after the file, as an identifier
        // (keyboard-legends.csv: keyboardLegends), numbered if taken.
        var sheet_name_buf: [100]u8 = undefined;
        switch (target) {
            .new => |*n| n.name = m.freshOrSame(&sheet_name_buf, .sheets, j.stem(), "Legends"),
            .into => |id| if (m.sheetIndex(id) == null) return app.tell("The sheet to import into has been removed. "),
        }
        app.import_count += 1;
        const key = app.mergeKey(.{ "sheet import", app.import_count });
        const rep = layout.import.sheetFromTable(doc.state.gpa, &doc.hist, m, key, target, table) catch return app.tell("The table could not be imported. ");
        if (source) |s| _ = doc.hist.doMerged(m, key, .addSheetSource, .{ rep.sheet, s }) catch {};
        if (target == .new) app.openBeside(.{ .kind = .sheet, .target = @backingInt(rep.sheet) });
        var probs_rows: std.ArrayList(usize) = .empty;
        var probs_cols: std.ArrayList(usize) = .empty;
        m.sheetProblems(aa, rep.sheet, &probs_rows, &probs_cols) catch {};
        const msg = std.fmt.bufPrint(&app.import_status_buf, "Imported: {d} row{s} matched, {d} added, {d} column{s} added, {d} cell{s} set.{s}{s}{s} ", .{
            rep.rows_matched,                                                              if (rep.rows_matched == 1) "" else "s",
            rep.rows_added,                                                                rep.columns_added,
            if (rep.columns_added == 1) "" else "s",                                       rep.cells_set,
            if (rep.cells_set == 1) "" else "s",                                           if (rep.repeated > 0) " A name came twice: the later row stands." else "",
            if (probs_rows.items.len > 0) " Some rows name no key here (marked)." else "", if (probs_cols.items.len > 0) " Some columns match no slot (marked)." else "",
        }) catch "Imported. ";
        app.tell(msg);
    }
};

/// A new worksheet (`Model.addWorksheet`): five number columns, twenty
/// rows, named Sheet1, Sheet2 … (the first not taken), open beside.
/// File › New sheet. Sheets live in the project, alone or in workbooks
/// (Mnemopyx, 2026-12-13): in a workbook, a sheet added after its others;
/// anywhere else, a new workbook in the project holding it.
pub fn newWorksheet() void {
    // In the file open (one .gnf per running Graven, Mnemopyx 2026-12-15).
    addSheet();
}

/// A new workbook (a document of sheets alone), its first sheet chosen and
/// open.
pub fn newWorkbook() void {
    app.newPart(.mm);
    doc.state.model.workbook = true;
    app.namePartAs("Book");
    doc.hist.reset(&doc.state.model) catch {};
    addSheet();
}

fn addSheet() void {
    var nb: [32]u8 = undefined;
    var k: usize = 1;
    const name = while (true) : (k += 1) {
        const n = std.fmt.bufPrint(&nb, "Sheet{d}", .{k}) catch "Sheet";
        for (doc.state.model.sheets.items) |sh| {
            if (std.mem.eql(u8, sh.name, n)) break;
        } else break n;
    };
    const id = app.act(.addWorksheet, .{ name, @as(usize, 5), @as(usize, 20) }) catch return;
    doc.state.context = .{ .sheet = id };
    // The cursor starts in A1 (the owner, 2026-12-11).
    doc.sheet_sel = .{ .sheet = id, .row = 0, .col = 0 };
    showSheet(id);
}

/// Sheet `id` shown: beside the canvas, or, in a part with nothing else
/// in it, as its first viewport (its empty Start view closed).
fn showSheet(id: layout.model.ObjectId) void {
    if (doc.state.model.canvasIndex() == null) {
        const leaf = app.vl.leafOf(app.vl.active) orelse return;
        const nv = app.openInWindow(leaf, .{ .kind = .sheet, .target = @backingInt(id) }, 0, false) orelse return;
        // The empty part's Start view gives way to it.
        var j: usize = app.vl.nodes[leaf].tabList().len;
        while (j > 0) {
            j -= 1;
            const t = app.vl.nodes[leaf].tabList()[j];
            if (t != nv and app.vl.views[t].kind == .canvas) app.closeView(t);
        }
        return;
    }
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
}

pub fn addBuiltinSheet(builtin_id: []const u8) void {
    const id = app.act(.addBuiltinSheet, .{builtin_id}) catch return;
    doc.state.context = .{ .sheet = id };
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
}

/// Extension `ext_id` opened (its tab): its code adds its sheets.
pub fn openExtension(ext_id: []const u8) void {
    const k = wasm_widgets.indexOf(ext_id) orelse {
        app.tell("That extension is not installed. ");
        return;
    };
    app.showExtension(k);
}

/// An extension file a sheet came from: `ext:<id>@<version>/<path>`.
const ExtSource = struct { id: []const u8, version: []const u8, path: []const u8 };

pub fn extSource(sh: *const layout.model.LegendSheet) ?ExtSource {
    if (sh.sources.items.len == 0) return null;
    const uri = sh.sources.items[0].uri;
    if (!std.mem.startsWith(u8, uri, "ext:")) return null;
    const rest = uri[4..];
    const at = std.mem.indexOfScalar(u8, rest, '@') orelse return null;
    const slash = std.mem.indexOfScalarPos(u8, rest, at, '/') orelse return null;
    return .{ .id = rest[0..at], .version = rest[at + 1 .. slash], .path = rest[slash + 1 ..] };
}

/// Sheet `name` from extension `ext_id`'s file `path` (Graven reading
/// it, for samples, tests and GRAVEN_SHEET; an extension's own code
/// imports through `import_sheet`), chosen and opened beside; its ID.
pub fn importFromExtension(ext_id: []const u8, path: []const u8, name: []const u8) ?layout.model.ObjectId {
    const csv = wasm_widgets.extensionFile(ext_id, path) orelse return null;
    const k = wasm_widgets.indexOf(ext_id).?;
    var ub: [256]u8 = undefined;
    const source = std.fmt.bufPrint(&ub, "ext:{s}@{s}/{s}", .{ ext_id, wasm_widgets.exts[k].version, path }) catch return null;
    return app.act(.addSheetCsv, .{ name, csv, source }) catch null;
}

/// The chosen sheet made again from the extension file it came from.
pub fn reloadFromExtension() void {
    const id = switch (doc.state.context) {
        .sheet => |id| id,
        else => doc.sheet_sel.sheet,
    };
    const si = doc.state.model.sheetIndex(id) orelse return;
    const src = extSource(doc.state.model.sheets.items[si]) orelse return;
    const csv = wasm_widgets.extensionFile(src.id, src.path) orelse {
        app.tell("The extension it came from is not installed, or no longer has that file. ");
        return;
    };
    const k = wasm_widgets.indexOf(src.id).?;
    var ub: [256]u8 = undefined;
    const source = std.fmt.bufPrint(&ub, "ext:{s}@{s}/{s}", .{ src.id, wasm_widgets.exts[k].version, src.path }) catch return;
    app.act(.reloadSheetCsv, .{ id, csv, source }) catch {};
}

/// A text sheet of the interface's labels (named as `[interface]`'s
/// `sheet` says, `Interface` by default): a row for each button's, menu
/// item's and menu's label and each tooltip, by its id, its text the
/// default; a column for each language, empty. Filled in, it is what the
/// interface says (the language column the sheet shows, or the one set).
pub fn makeInterfaceSheet() void {
    const ar = dvui.currentWindow().arena();
    var rows: std.ArrayList([]const u8) = .empty;
    for (elements.groups) |g| if (std.mem.startsWith(u8, g.id, "menu.") and std.mem.indexOfScalar(u8, g.id["menu.".len..], '.') == null) {
        rows.appendSlice(ar, &.{ g.id, g.label }) catch return;
    };
    for (elements.all) |e| {
        if (e.kind != .button and e.kind != .item) continue;
        if (std.mem.indexOfScalar(u8, e.id, '*') != null) continue;
        rows.appendSlice(ar, &.{ e.id, e.label }) catch return;
        if (e.tip.len > 0) rows.appendSlice(ar, &.{ std.fmt.allocPrint(ar, "{s}:tip", .{e.id}) catch return, e.tip }) catch return;
        if (e.tip_alt.len > 0) rows.appendSlice(ar, &.{ std.fmt.allocPrint(ar, "{s}:tip-alt", .{e.id}) catch return, e.tip_alt }) catch return;
    }
    if (app.act(.makeRowsSheet, .{ doc.label_store.sheet, @as([]const []const u8, &.{ "de", "fr" }), @as([]const []const u8, rows.items) })) |id| {
        doc.state.context = .{ .sheet = id };
        app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
        doc.state.status = "Interface sheet made, open beside the canvas: a row a label, by its element's id; type a language's labels into its column and show that column. ";
    } else |_| doc.state.status = "The sheet was not made. ";
}

/// GRAVEN_SAMPLE=tessellation: a new sketch with three closed paths, each
/// filled by a tessellation: hexagons cut to a D of segments and an arc,
/// squares turned 15° in a square, whole tiles only, a 2 mm margin, and
/// triangles in a circle, cut, a 1.5 mm margin. The last is chosen, so
/// Properties shows it.
/// GRAVEN_SAMPLE=dial: a new sketch with two dials: a clock face (all the
/// way round clockwise from the top, 12 hours, 4 minute ticks between,
/// upright labels 12, 1 … 11 from a sheet's Hours column) and a gauge
/// (270° clockwise from bottom left, 10 intervals, 1 small tick between,
/// labels 0 … 100 along its tangent). The gauge is chosen, so Properties
/// shows it.
/// A build sheet making pieces of prototype `proto` (Make pieces from a
/// sheet…, and the deck sample): a region of rows on the shown canvas,
/// right of what it holds, three pieces across and `rows` deep, its flow
/// the sheet's; the sheet chosen and opened beside. Returns its ID.
pub fn startBuildSheet(proto: layout.model.PrototypeId, rows: usize) ?layout.model.ObjectId {
    const m = &doc.state.model;
    const pi = app.shownParent() orelse {
        app.tell("Pieces go on a canvas: open one first. ");
        return null;
    };
    const p = m.proto(proto).*;
    // Its rows one piece deep: a piece fills a segment, so the next row
    // starts below it.
    const unit = p.unit orelse 19.05;
    const pitch = unit * p.smallest(.row, .across);
    const w = p.smallest(.row, .along) * unit / pitch;
    const held = canvas_view.spaceExtents();
    const at: geom.Point = if (held.isEmpty()) .{ .x = 0, .y = 0 } else .{ .x = held.x1 + 20, .y = held.y1 };
    var nb: [64]u8 = undefined;
    var ib: [64]u8 = undefined;
    var pb: [72]u8 = undefined;
    const base = layout.names.identifier(&ib, doc.state.model.nameOf(p), "Piece");
    const rname = m.freshName(&nb, m.containerOf(pi), std.fmt.bufPrint(&pb, "{s}s", .{base}) catch "Pieces");
    const ri = app.act(.addTracks, .{ pi, layout.Model.Tracks{ .name = rname, .origin = at, .prototype = proto, .count = rows, .length = 3 * w, .pitch = pitch } }) catch return null;
    const flow = m.trackFlow(pi, ri) orelse return null;
    var sb: [96]u8 = undefined;
    const id = app.act(.addBuildSheet, .{ std.fmt.bufPrint(&sb, "{s} sheet", .{doc.state.model.nameOf(p)}) catch "Build sheet", proto, flow.id }) catch return null;
    doc.state.context = .{ .sheet = id };
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
    return id;
}

/// An Excel workbook's sheets (.xlsx: cells, values and formulas; no
/// styling yet, Mnemopyx 2026-12-14) as a new workbook in the project,
/// named after the file, its first sheet open (sheets live in projects:
/// Mnemopyx, 2026-12-13). In a workbook already, or with no project,
/// added to the part shown. One undoable step a sheet.
fn readWorkbook(path: []const u8) void {
    const m = &doc.state.model;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    const names = arena.allocator().alloc([]const u8, m.sheets.items.len) catch return arena.deinit();
    for (m.sheets.items, names) |sh, *n| n.* = arena.allocator().dupe(u8, sh.name) catch return arena.deinit();
    files.read(ImportedBook, path, .{ .arena = arena, .names = names });
}

const ImportedBook = struct {
    arena: std.heap.ArenaAllocator,
    /// The document's sheets when asked: the names not to give again.
    names: []const []const u8,

    pub const Got = layout.xlsx_sheets.Imported;

    pub fn read(w: *ImportedBook, j: *files.Job) !Got {
        const bytes = try j.bytes(256 << 20);
        try j.t.at("reading a workbook");
        const got = layout.xlsx_sheets.read(j.a, w.names, bytes) catch |e| return j.refuse(switch (e) {
            error.NotXlsx => "That is not an Excel workbook (.xlsx). ",
            error.Unsupported => "That workbook is packed in a way Graven cannot read. ",
            else => "That workbook could not be read: it is damaged. ",
        });
        if (got.grids.len == 0) return j.refuse("That workbook has no worksheets. ");
        return got;
    }

    pub fn refused(_: *ImportedBook, _: *files.Job, why: []const u8) void {
        importFailed(why);
    }

    pub fn give(_: *ImportedBook, j: *files.Job, in: Got) void {
        // A sheet made meanwhile may have a name its formulas would say:
        // read again, with that one known.
        for (in.grids) |g| for (doc.state.model.sheets.items) |sh| if (std.mem.eql(u8, sh.name, g.name)) return readWorkbook(j.path);
        var first: ?layout.model.ObjectId = null;
        for (in.grids) |g| {
            const id = app.act(.addWorksheetGrid, .{ g.name, g.cols, g.texts, g.merges, g.props, g.facets }) catch continue;
            if (first == null) first = id;
        }
        const id = first orelse return app.tell("The workbook could not be imported. ");
        doc.state.context = .{ .sheet = id };
        doc.sheet_sel = .{ .sheet = id, .row = 0, .col = 0 };
        showSheet(id);
        var notes: std.ArrayList(u8) = .empty;
        notes.print(j.a, "Imported {d} sheet{s}. ", .{ in.grids.len, if (in.grids.len == 1) "" else "s" }) catch {};
        if (in.renamed > 0) notes.print(j.a, "{d} renamed so formulas can name them. ", .{in.renamed}) catch {};
        if (in.hidden > 0) notes.print(j.a, "{d} hidden there, shown here. ", .{in.hidden}) catch {};
        if (in.array_formulas > 0) notes.print(j.a, "{d} array formula{s} kept as values. ", .{ in.array_formulas, if (in.array_formulas == 1) "" else "s" }) catch {};
        if (in.other_sheets > 0) notes.print(j.a, "{d} chart or macro sheet{s} left out. ", .{ in.other_sheets, if (in.other_sheets == 1) "" else "s" }) catch {};
        app.tell(std.fmt.bufPrint(&app.import_status_buf, "{s}", .{notes.items}) catch "Imported. ");
    }

    pub fn deinit(w: *ImportedBook) void {
        w.arena.deinit();
    }
};
