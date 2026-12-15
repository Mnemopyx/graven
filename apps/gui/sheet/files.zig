const std = @import("std");
const wasm_widgets = @import("../wasm_widgets.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const elements = @import("../elements.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const canvas_view = @import("../canvas/view.zig");

fn lendSheets(stem: []const u8, m: *const layout.Model, h: *std.hash.Wyhash) void {
    for (m.sheets.items) |*sh| {
        if (sh.build == null) continue;
        app.linked_list.append(doc.state.gpa, .{ .part = stem, .sheet = sh }) catch return;
        h.update(stem);
        h.update(sh.name);
        for (sh.dataRows(), 0..) |r, ri| {
            h.update(sh.key(ri));
            std.hash.autoHash(h, r.id);
            for (0..sh.columnCount()) |ci| h.update(sh.dataCell(ri, ci));
        }
    }
}

/// The project's workbooks, open or not, whose cells this part's
/// parameters and expressions may name (`Model.workbooks`).
var workbook_list: std.ArrayList(layout.model.Workbook) = .empty;

/// A document's project number, by its file's stem (0: not listed).
fn numberOf(stem: []const u8) u32 {
    for (app.project.parts.items) |pt| if (std.mem.eql(u8, std.fs.path.stem(pt.file), stem)) return pt.number;
    return 0;
}

fn lendWorkbooks(h: *std.hash.Wyhash) void {
    workbook_list.clearRetainingCapacity();
    if (app.project_open) {
        for (doc.open_parts.items, 0..) |op, j| {
            if (j == doc.cur_part) continue;
            const m = &op.parked.state.model;
            if (!m.workbook) continue;
            workbook_list.append(doc.state.gpa, .{ .model = m, .number = numberOf(app.partStem(j) orelse ""), .name = app.partStem(j) orelse "" }) catch return;
        }
        // Read first, all of them, then taken: reading one may move the
        // others read before (`linkedFileModel`'s list grows).
        if (app.project_dir) |dir| for (0..2) |pass| for (app.project.parts.items) |pt| {
            if (pt.kind != .workbook) continue;
            const stem = std.fs.path.stem(pt.file);
            const open = for (doc.open_parts.items, 0..) |_, j| {
                if (app.partStem(j)) |s2| if (std.mem.eql(u8, s2, stem)) break true;
            } else false;
            if (open) continue;
            const path = std.fs.path.join(dvui.currentWindow().arena(), &.{ dir, pt.file }) catch continue;
            const m = app.linkedFileModel(path) orelse continue;
            if (pass == 1) workbook_list.append(doc.state.gpa, .{ .model = m, .number = pt.number, .name = stem }) catch return;
        };
    }
    for (workbook_list.items) |w| {
        std.hash.autoHash(h, @intFromPtr(w.model));
        std.hash.autoHash(h, w.model.revision);
        std.hash.autoHash(h, w.number);
    }
    doc.state.model.workbooks = workbook_list.items;
}

pub fn syncLinkedSheets() void {
    app.linked_list.clearRetainingCapacity();
    var h: std.hash.Wyhash = .init(0x11d);
    if (app.project_open and doc.open_parts.items.len > 0) {
        const me = app.partStem(doc.cur_part) orelse "";
        for (doc.open_parts.items, 0..) |op, j| {
            if (j == doc.cur_part) continue;
            const stem = app.partStem(j) orelse continue;
            if (std.mem.eql(u8, stem, me)) continue;
            lendSheets(stem, &op.parked.state.model, &h);
        }
        if (app.project_dir) |dir| for (app.project.parts.items) |pt| {
            const stem = std.fs.path.stem(pt.file);
            if (std.mem.eql(u8, stem, me)) continue;
            const open = for (doc.open_parts.items, 0..) |_, j| {
                if (app.partStem(j)) |s2| if (std.mem.eql(u8, s2, stem)) break true;
            } else false;
            if (open) continue;
            const path = std.fs.path.join(dvui.currentWindow().arena(), &.{ dir, pt.file }) catch continue;
            const m = app.linkedFileModel(path) orelse continue;
            lendSheets(stem, m, &h);
        };
    }
    doc.state.model.linked = app.linked_list.items;
    lendWorkbooks(&h);
    const got = h.final();
    // A change here, or in what is lent: references linked again (a cell
    // typed while the other part was not lent yet links once it is).
    const lent_changed = got != doc.state.model.linked_hash;
    if (lent_changed or doc.state.model.revision != doc.state.model.linked_rev) {
        doc.state.model.linked_hash = got;
        if (app.linked_list.items.len > 0 or lent_changed) doc.state.model.syncSheets() catch {};
        if (lent_changed) doc.state.model.revision += 1;
        if (platform.env("GRAVEN_LINK_LOG") != null) {
            var rows: usize = 0;
            var ided: usize = 0;
            for (app.linked_list.items) |ls| for (ls.sheet.dataRows()) |r| {
                rows += 1;
                if (r.id != .none) ided += 1;
            };
            std.debug.print("linked: {d} sheets, {d} rows ({d} with ids), part {s}\n", .{ app.linked_list.items.len, rows, ided, app.partStem(doc.cur_part) orelse "?" });
            for (doc.state.model.sheets.items, 0..) |sh, si| for (sh.dataRows(), 0..) |_, ri| for (0..sh.columnCount()) |ci| if (sh.measure(ci).kind == .reference and ri < 3) {
                std.debug.print("  {s} row {d} col {d}: {s} -> {any}\n", .{ sh.name, ri, ci, sh.dataCell(ri, ci), doc.state.model.cellRef(si, ri, ci) });
            };
        }
        // Seen as of now (a bump here made every frame a new revision:
        // the 3D views were rebuilt without end).
        doc.state.model.linked_rev = doc.state.model.revision;
    }
}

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
/// sheet of the part or workbook (`exportXlsx`).
pub fn exportSheet(path: []const u8) void {
    if (std.ascii.endsWithIgnoreCase(path, ".xlsx")) return exportXlsx(path);
    const id = sheetToExport() orelse return;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const csv = layout.import.sheetToCsv(arena.allocator(), &doc.state.model, id) catch {
        app.tell("The sheet could not be written out. ");
        return;
    };
    std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = path, .data = csv }) catch {
        app.tell("That file could not be written. ");
        return;
    };
    const sh = doc.state.model.sheets.items[doc.state.model.sheetIndex(id).?];
    app.tell(std.fmt.bufPrint(&app.import_status_buf, "Exported {d} row{s} and {d} column{s} to {s}. ", .{ sh.dataRows().len, if (sh.dataRows().len == 1) "" else "s", sh.columnCount() + 1, if (sh.columnCount() == 0) "" else "s", std.fs.path.basename(path) }) catch "Exported. ");
}

/// Where a legend table goes: into the sheet shown or chosen; else a new
/// sheet over the grid, track or panel chosen.
pub fn sheetImportTarget() ?layout.import.SheetTarget {
    const m = &doc.state.model;
    if (app.activeKind() == .sheet) {
        const id: layout.model.ObjectId = @fromBackingInt(@intCast(app.vl.views[app.vl.active].target));
        if (m.sheetIndex(id) != null) return .{ .into = id };
    }
    return switch (doc.state.context) {
        .sheet => |id| if (m.sheetIndex(id) != null) .{ .into = id } else null,
        .grid => |g| .{ .new = .{ .name = "Legends", .scope = m.gridsIn(g.parent)[g.index].id } },
        .region => |r| .{ .new = .{ .name = "Legends", .scope = m.regionsIn(r.parent)[r.region].id } },
        .panel => |pi| .{ .new = .{ .name = "Legends", .scope = m.panels.items[pi].id } },
        else => null,
    };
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
    if (std.ascii.endsWithIgnoreCase(path, ".xlsx")) return importXlsx(path);
    // The extension picks the reader; any other is refused with why,
    // never read as a best effort (Mnemopyx, 2026-12-15).
    if (unsupportedSheet(path)) |why| return importFailed(why);
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(16 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    if (!textTable(bytes)) {
        importFailed("That file is not a text table (CSV): it holds binary data or text that is not UTF-8. Nothing was imported. ");
        return;
    }
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const aa = arena.allocator();
    var target = sheetImportTarget() orelse {
        // Nothing to go into: a worksheet of its own (the table as it is,
        // its first row the titles, its first column the names), which
        // tracks read by their tiles' numbers (2026-12-12).
        const abs = std.fs.path.resolve(aa, &.{path}) catch path;
        const doc_dir: ?[]const u8 = if (doc.file_path) |fp| std.fs.path.dirname(std.fs.path.resolve(aa, &.{fp}) catch fp) else null;
        const uri = layout.import.sourceUri(aa, abs, doc_dir) catch "";
        var sheet_name_buf: [100]u8 = undefined;
        const name = doc.state.model.freshOrSame(&sheet_name_buf, .sheets, std.fs.path.stem(path), "Sheet");
        const id = app.act(.addSheetCsv, .{ name, bytes, uri }) catch {
            app.tell("The table could not be imported. ");
            return;
        };
        doc.state.context = .{ .sheet = id };
        app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
        app.tell("Imported as a new worksheet. ");
        return;
    };
    const table = layout.import.parseTable(aa, bytes) catch return;
    if (table.rows.len < 2) {
        app.tell("That table has no rows under its header. ");
        return;
    }
    // A new sheet is named after the file, as an identifier
    // (keyboard-legends.csv: keyboardLegends), numbered if taken.
    var sheet_name_buf: [100]u8 = undefined;
    if (target == .new) {
        const stem = std.fs.path.stem(path);
        target.new.name = doc.state.model.freshOrSame(&sheet_name_buf, .sheets, stem, "Legends");
    }
    app.import_count += 1;
    const key = app.mergeKey(.{ "sheet import", app.import_count });
    const rep = layout.import.sheetFromTable(doc.state.gpa, &doc.hist, &doc.state.model, key, target, table) catch {
        app.tell("The table could not be imported. ");
        return;
    };
    {
        const abs = std.fs.path.resolve(aa, &.{path}) catch path;
        const doc_dir: ?[]const u8 = if (doc.file_path) |fp| std.fs.path.dirname(std.fs.path.resolve(aa, &.{fp}) catch fp) else null;
        const uri = layout.import.sourceUri(aa, abs, doc_dir) catch "";
        const hash = layout.import.sha256Hex(bytes);
        if (uri.len > 0) _ = doc.hist.doMerged(&doc.state.model, key, .addSheetSource, .{ rep.sheet, .{ .uri = uri, .sha256 = &hash, .imported = app.nowSeconds() } }) catch {};
    }
    if (target == .new) app.openBeside(.{ .kind = .sheet, .target = @backingInt(rep.sheet) });
    var probs_rows: std.ArrayList(usize) = .empty;
    var probs_cols: std.ArrayList(usize) = .empty;
    doc.state.model.sheetProblems(aa, rep.sheet, &probs_rows, &probs_cols) catch {};
    const msg = std.fmt.bufPrint(&app.import_status_buf, "Imported: {d} row{s} matched, {d} added, {d} column{s} added, {d} cell{s} set.{s}{s}{s} ", .{
        rep.rows_matched,                                                              if (rep.rows_matched == 1) "" else "s",
        rep.rows_added,                                                                rep.columns_added,
        if (rep.columns_added == 1) "" else "s",                                       rep.cells_set,
        if (rep.cells_set == 1) "" else "s",                                           if (rep.repeated > 0) " A name came twice: the later row stands." else "",
        if (probs_rows.items.len > 0) " Some rows name no key here (marked)." else "", if (probs_cols.items.len > 0) " Some columns match no slot (marked)." else "",
    }) catch "Imported. ";
    app.tell(msg);
}

/// A new worksheet (`Model.addWorksheet`): five number columns, twenty
/// rows, named Sheet1, Sheet2 … (the first not taken), open beside.
/// File › New sheet. Sheets live in the project, alone or in workbooks
/// (Mnemopyx, 2026-12-13): in a workbook, a sheet added after its others;
/// anywhere else, a new workbook in the project holding it.
pub fn newWorksheet() void {
    if (!doc.state.model.workbook and doc.open_parts.items.len > 0 and !@import("builtin").is_test) {
        newWorkbook();
        return;
    }
    addSheet();
}

/// A new workbook in the project, its first sheet chosen and open, kept in
/// the project's folder as `book-n.gnf`.
pub fn newWorkbook() void {
    app.newPart(.mm);
    doc.state.model.workbook = true;
    app.namePartAs("Book");
    doc.hist.reset(&doc.state.model) catch {};
    addSheet();
    app.keepPartInProject(null);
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
            if (t != nv and app.vl.views[t].kind == .canvas and app.vl.views[t].part == doc.curPartId()) app.closeView(t);
        }
        return;
    }
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
}

/// A column added after the chosen one: a worksheet's a general column
/// named by the next free letters, another sheet's a text column.
pub fn addColumn() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    const at = @min(doc.sheet_sel.col, sh.columnCount());
    const a = dvui.currentWindow().arena();
    var k: usize = sh.columnCount();
    const name = while (true) : (k += 1) {
        const n = layout.model.Model.columnLetters(a, k) catch return;
        for (0..sh.columnCount()) |_ci| { const c = sh.titleCell(_ci);
            if (std.mem.eql(u8, c.text, n)) break;
        } else break n;
    };
    app.act(.addSheetColumn, .{ id, at, name }) catch return;
    if (sh.data) app.act(.setSheetColumnMeasure, .{ id, at, layout.model.ColumnMeasure{ .kind = .general } }) catch {};
    doc.sheet_sel.col = at + 1;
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
    const src = extSource(&doc.state.model.sheets.items[si]) orelse return;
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
    const base = layout.names.identifier(&ib, p.name, "Piece");
    const rname = m.freshName(&nb, m.containerOf(pi), std.fmt.bufPrint(&pb, "{s}s", .{base}) catch "Pieces");
    const ri = app.act(.addTracks, .{ pi, layout.Model.Tracks{ .name = rname, .origin = at, .prototype = proto, .count = rows, .length = 3 * w, .pitch = pitch } }) catch return null;
    const flow = m.trackFlow(pi, ri) orelse return null;
    var sb: [96]u8 = undefined;
    const id = app.act(.addBuildSheet, .{ std.fmt.bufPrint(&sb, "{s} sheet", .{p.name}) catch "Build sheet", proto, flow.id }) catch return null;
    doc.state.context = .{ .sheet = id };
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
    return id;
}

/// An Excel workbook's sheets (.xlsx: cells, values and formulas; no
/// styling yet, Mnemopyx 2026-12-14) as a new workbook in the project,
/// named after the file, its first sheet open (sheets live in projects:
/// Mnemopyx, 2026-12-13). In a workbook already, or with no project,
/// added to the part shown. One undoable step a sheet.
pub fn importXlsx(path: []const u8) void {
    const gpa = doc.state.gpa;
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, gpa, .limited(256 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    defer gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const aa = arena.allocator();
    // Checked before a workbook is made for it.
    _ = layout.xlsx_sheets.read(aa, &doc.state.model, bytes) catch |e| {
        importFailed(switch (e) {
            error.NotXlsx => "That is not an Excel workbook (.xlsx). ",
            error.Unsupported => "That workbook is packed in a way Graven cannot read. ",
            else => "That workbook could not be read: it is damaged. ",
        });
        return;
    };
    const new_book = !doc.state.model.workbook and app.project_dir != null and !@import("builtin").is_test;
    if (new_book) {
        app.newPart(.mm);
        doc.state.model.workbook = true;
        app.namePartAs("Book");
        doc.hist.reset(&doc.state.model) catch {};
    }
    const in = layout.xlsx_sheets.read(aa, &doc.state.model, bytes) catch return;
    var first: ?layout.model.ObjectId = null;
    for (in.grids) |g| {
        const id = app.act(.addWorksheetGrid, .{ g.name, g.cols, g.texts, g.merges, g.props, g.facets }) catch continue;
        if (first == null) first = id;
    }
    if (new_book) {
        doc.hist.reset(&doc.state.model) catch {};
        app.keepPartInProject(std.fs.path.stem(path));
    }
    const id = first orelse {
        app.tell("That workbook has no worksheets. ");
        return;
    };
    doc.state.context = .{ .sheet = id };
    doc.sheet_sel = .{ .sheet = id, .row = 0, .col = 0 };
    showSheet(id);
    var notes: std.ArrayList(u8) = .empty;
    notes.print(aa, "Imported {d} sheet{s}{s}. ", .{ in.grids.len, if (in.grids.len == 1) "" else "s", if (new_book) " as a new workbook" else "" }) catch {};
    if (in.renamed > 0) notes.print(aa, "{d} renamed so formulas can name them. ", .{in.renamed}) catch {};
    if (in.hidden > 0) notes.print(aa, "{d} hidden there, shown here. ", .{in.hidden}) catch {};
    if (in.array_formulas > 0) notes.print(aa, "{d} array formula{s} kept as values. ", .{ in.array_formulas, if (in.array_formulas == 1) "" else "s" }) catch {};
    if (in.other_sheets > 0) notes.print(aa, "{d} chart or macro sheet{s} left out. ", .{ in.other_sheets, if (in.other_sheets == 1) "" else "s" }) catch {};
    app.tell(std.fmt.bufPrint(&app.import_status_buf, "{s}", .{notes.items}) catch "Imported. ");
}

/// Every sheet of the part or workbook shown written to `path` as an
/// Excel workbook (.xlsx): values, formulas in Excel's words, each
/// formula's value kept beside it; no styling yet.
pub fn exportXlsx(path: []const u8) void {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    if (doc.state.model.sheets.items.len == 0) {
        app.tell("There are no sheets here to export. ");
        return;
    }
    const w = layout.xlsx_sheets.write(arena.allocator(), &doc.state.model) catch {
        app.tell("The sheets could not be written out. ");
        return;
    };
    std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = path, .data = w.bytes }) catch {
        app.tell("That file could not be written. ");
        return;
    };
    app.tell(std.fmt.bufPrint(&app.import_status_buf, "Exported {d} sheet{s} to {s}.{s} ", .{ w.sheets, if (w.sheets == 1) "" else "s", std.fs.path.basename(path), if (w.values_only > 0) " Formulas naming rows or columns by name went as their values." else "" }) catch "Exported. ");
}
