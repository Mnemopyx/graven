const std = @import("std");
const wasm_widgets = @import("wasm_widgets.zig");
const title_bar = @import("title_bar.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const ghost_pane = @import("ghost.zig");
const docviews = @import("views.zig");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const elements = @import("elements.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const app = @import("main.zig");
const style_props = @import("style_props.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const browser_pane = @import("browser_pane.zig");
const doc = @import("doc.zig");
const sketch_palette = @import("sketch_palette.zig");

fn lendSheets(stem: []const u8, m: *const layout.Model, h: *std.hash.Wyhash) void {
    for (m.sheets.items) |*sh| {
        if (sh.build == null) continue;
        app.linked_list.append(doc.state.gpa, .{ .part = stem, .sheet = sh }) catch return;
        h.update(stem);
        h.update(sh.name);
        for (sh.dataRows()) |r| {
            h.update(r.key());
            std.hash.autoHash(h, r.id);
            for (r.cells()) |c| h.update(c);
        }
    }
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
            for (doc.state.model.sheets.items, 0..) |sh, si| for (sh.dataRows(), 0..) |_, ri| for (sh.titles(), 0..) |_, ci| if (sh.measure(ci).kind == .reference and ri < 3) {
                std.debug.print("  {s} row {d} col {d}: {s} -> {any}\n", .{ sh.name, ri, ci, sh.dataRows()[ri].cell(ci), doc.state.model.cellRef(si, ri, ci) });
            };
        }
        // Seen as of now (a bump here made every frame a new revision:
        // the 3D views were rebuilt without end).
        doc.state.model.linked_rev = doc.state.model.revision;
    }
}

/// A box in parent `pi`'s frame, moved into its space (onto the
/// worksheet).
pub fn onSheet(pi: Parent, b: geom.Box) geom.Box {
    const o = app.parentOrigin(pi);
    return .{ .x0 = b.x0 + o.x, .y0 = b.y0 + o.y, .x1 = b.x1 + o.x, .y1 = b.y1 + o.y };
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

/// Writes the sheet to export as CSV at `path`.
pub fn exportSheet(path: []const u8) void {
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
    const t = sheetImportTarget() orelse return "Import a legend sheet (CSV)";
    return switch (t) {
        .into => |id| std.fmt.bufPrint(&sheet_import_title, "Import a table (CSV) into {s}", .{doc.state.model.sheets.items[doc.state.model.sheetIndex(id).?].name}) catch "Import a table into the sheet",
        .new => "Import a table (CSV) as a new legend sheet",
    };
}

/// Reads the table at `path` (CSV, or tab- or semicolon-separated) into a
/// legend sheet (see `sheetImportTarget`), recording where it came from,
/// as one undoable step; a new sheet opens beside the canvas.
pub fn importSheet(path: []const u8) void {
    var target = sheetImportTarget() orelse return;
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(16 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const aa = arena.allocator();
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
pub fn newWorksheet() void {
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
    doc.sheet_sel = .{ .sheet = id, .row = 0, .col = 0, .head = true };
    // A part with nothing else in it: the sheet is its first viewport.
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

/// A column added after the chosen one: a worksheet's a number column
/// named by the next free letters, another sheet's a text column.
fn addColumn() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = doc.state.model.sheets.items[si];
    const at = @min(doc.sheet_sel.col, sh.columnCount());
    const a = dvui.currentWindow().arena();
    var k: usize = sh.columnCount();
    const name = while (true) : (k += 1) {
        const n = layout.model.Model.columnLetters(a, k) catch return;
        for (sh.titles()) |c| {
            if (std.mem.eql(u8, c, n)) break;
        } else break n;
    };
    app.act(.addSheetColumn, .{ id, at, name }) catch return;
    if (sh.data) app.act(.setSheetColumnMeasure, .{ id, at, layout.model.ColumnMeasure{ .kind = .number } }) catch {};
    doc.sheet_sel.col = at + 1;
}

pub fn addBuiltinSheet(builtin_id: []const u8) void {
    const id = app.act(.addBuiltinSheet, .{builtin_id}) catch return;
    doc.state.context = .{ .sheet = id };
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
}

/// Extension `ext_id` opened (its tab): its code adds its sheets.
fn openExtension(ext_id: []const u8) void {
    const k = wasm_widgets.indexOf(ext_id) orelse {
        app.tell("That extension is not installed. ");
        return;
    };
    app.showExtension(k);
}

/// An extension file a sheet came from: `ext:<id>@<version>/<path>`.
const ExtSource = struct { id: []const u8, version: []const u8, path: []const u8 };

fn extSource(sh: *const layout.model.LegendSheet) ?ExtSource {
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
fn reloadFromExtension() void {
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

/// A sheet from an extension's file: whether it still holds what that
/// file makes, and the way back to it (Reload from extension).
fn sourceStatus(sh: *const layout.model.LegendSheet) void {
    const src = extSource(sh) orelse return;
    const saved_group = app.pushGroup("sheet");
    defer app.popGroup(saved_group);
    app.propText("From", "{s} {s}, {s}", .{ src.id, src.version, src.path }, 10);
    const csv = wasm_widgets.extensionFile(src.id, src.path);
    const matches = if (csv) |t| doc.state.model.sheetMatchesCsv(sh, t) else false;
    const now = if (wasm_widgets.indexOf(src.id)) |k| wasm_widgets.exts[k].version else "";
    const newer = !std.mem.eql(u8, now, src.version);
    if (csv == null) {
        app.propText("Source", "the extension or its file is not here", .{}, 11);
    } else if (matches) {
        app.propText("Source", "matches it{s}", .{if (newer) " (the extension is now newer)" else ""}, 11);
    } else {
        app.propText("Source", "edited since{s}", .{if (newer) "; the extension is now newer" else ""}, 11);
    }
    if (csv != null and !matches) app.keyButton(@src(), "reload-from-extension", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// What kind of sheet `id` is, for its properties' heading.
pub fn sheetKindName(id: layout.model.ObjectId) []const u8 {
    const si = doc.state.model.sheetIndex(id) orelse return "Sheet";
    const sh = doc.state.model.sheets.items[si];
    return if (sh.data) "Data sheet" else if (sh.texts) "Text sheet" else if (sh.build != null) "Build sheet" else "Legend sheet";
}

/// The sheets, in the Browser: always there, for the built-ins (on its
/// properties) even before the document has one.
pub fn sheetsTree() void {
    if (!browser_pane.treeNode(.sheets, "Sheets", 1, doc.state.model.sheets.items.len > 0, false)) return;
    for (doc.state.model.sheets.items) |sh| _ = browser_pane.treeNode(.{ .sheet = sh.id }, sh.name, 2, false, false);
}

/// Whether tile `t` is a key a row of sheet `id` names, or beside one.
pub fn sheetCovers(id: layout.model.ObjectId, t: layout.model.TileId) bool {
    const m = &doc.state.model;
    const si = m.sheetIndex(id) orelse return false;
    if (m.sheets.items[si].build != null) {
        const made = m.tileConst(t).made orelse return false;
        return made.sheet == id;
    }
    const a = dvui.currentWindow().arena();
    for (0..m.sheets.items[si].dataRows().len) |r| {
        const key = sheetRowKey(si, r) orelse continue;
        var near: std.ArrayList(layout.model.TileId) = .empty;
        m.companions(a, key, &near) catch return false;
        if (std.mem.indexOfScalar(layout.model.TileId, near.items, t) != null) return true;
    }
    return false;
}

/// A legend sheet, for now in brief (its pane comes next): its name, what
/// it covers, its columns, its rows, what is wrong, and its removal.
pub fn sheetProperties(id: layout.model.ObjectId) void {
    const saved_group = app.pushGroup("sheet");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const si = m.sheetIndex(id) orelse return;
    const sh = m.sheets.items[si];
    app.propText("Name", "{s}", .{sh.name}, 1);
    var cb: [200]u8 = undefined;
    var n: usize = 0;
    for (sh.titles(), 0..) |c, k| {
        const piece = std.fmt.bufPrint(cb[n..], "{s}{s}", .{ if (k > 0) ", " else "", c }) catch break;
        n += piece.len;
    }
    app.propText("Columns", "name, {s}", .{cb[0..n]}, 2);
    app.propText("Rows", "{d}", .{sh.dataRows().len}, 3);
    app.keyButton(@src(), "place-as-a-table", 0, .{ .id_extra = 40, .expand = .horizontal, .margin = .{ .y = 8 } });
    if (sh.data) {
        // A data sheet: its rows stand alone, named, for parameters to
        // read; a built-in's copy is read-only.
        if (layout.datasheets.builtin(sh.builtin)) |b| {
            app.propText("Standards", "{s}", .{b.standards}, 8);
            app.propText("Read-only", "a copy of Graven's built-in sheet (version {d})", .{sh.builtin_version}, 9);
        }
        sourceStatus(&sh);
        const a = dvui.currentWindow().arena();
        var rows: std.ArrayList(usize) = .empty;
        var cols: std.ArrayList(usize) = .empty;
        m.sheetProblems(a, id, &rows, &cols) catch {};
        if (cols.items.len > 0) app.propText("Not values", "{d} column{s} hold cells that are not measurements", .{ cols.items.len, if (cols.items.len == 1) "" else "s" }, 5);
        app.propText("", "Each row is named; a measurement column's unit is in its heading. Holes and other objects read a row by its name.", .{}, 6);
        app.keyButton(@src(), "open-it-beside-the-canvas", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        if (sh.readOnly()) app.keyButton(@src(), "make-an-editable-copy", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "remove-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        return;
    }
    if (sh.texts) {
        // A text sheet: which column its text holders show.
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7 });
            defer row.deinit();
            app.propName("Shown");
            var choice: usize = sh.shown;
            if (app.tdropdown(@src(), sh.titles(), .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7 })) app.actV(.setSheetShown, .{ id, choice });
        }
        app.propText("", "Each row names a text holder (a caption, or a track of that name). They show the column chosen; an empty cell shows the default. Editing the text edits its cell.", .{}, 6);
        app.keyButton(@src(), "open-it-beside-the-canvas", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "remove-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        return;
    }
    if (sh.build) |b| {
        buildSheetProperties(id, sh, b);
        return;
    }
    const a = dvui.currentWindow().arena();
    var rows: std.ArrayList(usize) = .empty;
    var cols: std.ArrayList(usize) = .empty;
    m.sheetProblems(a, id, &rows, &cols) catch {};
    if (rows.items.len > 0) app.propText("Not found", "{d} row{s} name no key", .{ rows.items.len, if (rows.items.len == 1) "" else "s" }, 4);
    if (cols.items.len > 0) app.propText("Unused", "{d} column{s} match no slot", .{ cols.items.len, if (cols.items.len == 1) "" else "s" }, 5);
    app.propText("", "Its keys' legends come from it; editing one on its key edits its cell.", .{}, 6);
    app.keyButton(@src(), "open-it-beside-the-canvas", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "remove-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A build sheet's properties: what it makes and where, the column its
/// quantities come from, and how many pieces it has made.
fn buildSheetProperties(id: layout.model.ObjectId, sh: layout.model.LegendSheet, b: layout.model.SheetBuild) void {
    const m = &doc.state.model;
    const a = dvui.currentWindow().arena();
    var made: usize = 0;
    for (m.tiles.items) |t| if (!t.removed) if (t.made) |md| if (md.sheet == id) {
        made += 1;
    };
    app.propText("Pieces", "{d} made from {d} row{s}", .{ made, sh.dataRows().len, if (sh.dataRows().len == 1) "" else "s" }, 3);
    // What it makes: a prototype (spacers left out).
    {
        var protos: std.ArrayList([]const u8) = .empty;
        var ids: std.ArrayList(layout.model.PrototypeId) = .empty;
        var choice: usize = 0;
        for (m.prototypes.items) |p| {
            if (p.spacer) continue;
            if (p.id == b.prototype) choice = protos.items.len;
            protos.append(a, p.name) catch return;
            ids.append(a, p.id) catch return;
        }
        const was = choice;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 10 });
        defer row.deinit();
        app.propName("Prototype");
        if (app.tdropdown(@src(), protos.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 10 })) if (choice != was) app.actV(.setSheetBuild, .{ id, ids.items[choice], b.flow });
    }
    // Where its pieces go: a flow.
    {
        const names = a.alloc([]const u8, m.flows.items.len) catch return;
        var choice: usize = 0;
        for (m.flows.items, names, 0..) |f, *n, k| {
            n.* = if (f.tracks.items.len == 0) (std.fmt.allocPrint(a, "{s} · unplaced", .{f.name}) catch f.name) else f.name;
            if (f.id == b.flow) choice = k;
        }
        const was = choice;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 11 });
        defer row.deinit();
        app.propName("Into");
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 11 })) if (choice != was) app.actV(.setSheetBuild, .{ id, b.prototype, m.flows.items[choice].id });
    }
    // How many of each: a column, or one each.
    {
        const names = a.alloc([]const u8, sh.columnCount() + 1) catch return;
        names[0] = "one each";
        var choice: usize = 0;
        for (sh.titles(), 0..) |c, k| {
            names[k + 1] = c;
            if (b.quantity.len > 0 and std.mem.eql(u8, c, b.quantity)) choice = k + 1;
        }
        const was = choice;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 12 });
        defer row.deinit();
        app.propName("Quantity from");
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 12 })) if (choice != was) app.actV(.setSheetQuantity, .{ id, if (choice == 0) "" else sh.title(choice - 1) });
    }
    var rows: std.ArrayList(usize) = .empty;
    var cols: std.ArrayList(usize) = .empty;
    m.sheetProblems(a, id, &rows, &cols) catch {};
    if (cols.items.len > 0) app.propText("Unused", "{d} column{s} match no slot", .{ cols.items.len, if (cols.items.len == 1) "" else "s" }, 5);
    app.propText("", "Each row makes a piece of the prototype, as many as its quantity, in the flow chosen, in the sheet's order; its cells fill the pieces' slots, and typing on a piece edits its cell. Deleting a piece lowers its row's quantity.", .{}, 6);
    app.keyButton(@src(), "open-it-beside-the-canvas", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "stop-making-pieces", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "remove-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// As `showSpaceViewport`, for sheet `id`.
pub fn showSheetView(id: layout.model.ObjectId) void {
    var buf: [docviews.max_views]u8 = undefined;
    const have = app.vl.viewsOf(doc.curPartId(), .sheet, @backingInt(id), &buf);
    if (have.len > 0) {
        app.activateView(have[0]);
        app.vl.toggleMaximize(have[0]);
        return;
    }
    const leaf = app.vl.leafOf(app.vl.active) orelse return;
    const nv = app.openInWindow(leaf, .{ .kind = .sheet, .target = @backingInt(id) }, 0, true) orelse return;
    app.vl.toggleMaximize(nv);
}

// The sheet view -----------------------------------------------------------
//
// A legend sheet as a table: the name column, then a column per slot, a
// row per key. The selected cell is edited where it is: each change goes
// to the sheet as it is typed (one undo step a cell), so a canvas view
// beside it shows the keys change; the name column renames its key when
// the edit is done (Enter or leaving it). Arrows up and down, Tab and
// Shift+Tab, and Enter move between cells (mode `sheet`). The selected
// row's key is the context, so canvas views show it; a key chosen on the
// canvas selects its row. Rows naming no key and columns no key has are
// marked.

/// The context last seen, so a key chosen elsewhere selects its row once.
var sheet_seen_ctx: u64 = 0;

/// The cell whose editor last took the keyboard (sheet, row, column), so
/// it takes it only once; cleared when the sheet stops being active.
var sheet_focus_for: u64 = 0;

/// The selected cell's editor, as last drawn: the sheet's keys act while
/// it has the keyboard.
var sheet_editor_id: ?dvui.Id = null;

/// Whether the selected cell is in edit mode (its markup in an editor)
/// rather than display mode (the glyphics it sets).
pub var sheet_editing: bool = false;

/// `sheet_focus_for`'s value once the sheet itself has the keyboard
/// (display mode).
const sheet_display_focus: u64 = std.math.maxInt(u64);

/// Every column's width, column A's too: all cells start the same size
/// (the owner, 2026-12-11).
const sheet_col_w: f32 = 150;
/// The row addresses' column (1, 2, 3 … down the left).
const sheet_addr_w: f32 = 40;

/// The key of row `row` of sheet `si`, in its scope.
fn sheetRowKey(si: usize, row: usize) ?TileId {
    const id = sheetRowLink(si, row) orelse return null;
    return if (doc.state.model.tileIndex(id) != null) id else null;
}

/// What row `row` of sheet `si` is linked to (a key, a caption or a
/// track), by its ID.
fn sheetRowLink(si: usize, row: usize) ?layout.model.ObjectId {
    const sh = &doc.state.model.sheets.items[si];
    if (row >= sh.dataRows().len) return null;
    return doc.state.model.sheetRowLink(dvui.currentWindow().arena(), sh, &sh.dataRows()[row]) catch null;
}

/// The tile and slot the selected cell drives (its key, or a legend
/// beside it with that slot), for the expression line.
pub fn sheetCellTarget() ?app.ExprTarget {
    if (app.activeKind() != .sheet) return null;
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return null;
    const sh = doc.state.model.sheets.items[si];
    if (doc.sheet_sel.col == 0 or doc.sheet_sel.col > sh.columnCount()) return null;
    const key = sheetRowKey(si, doc.sheet_sel.row) orelse return null;
    const slot = sh.title(doc.sheet_sel.col - 1);
    var near: std.ArrayList(TileId) = .empty;
    doc.state.model.companions(dvui.currentWindow().arena(), key, &near) catch return null;
    for (near.items) |t| if (doc.state.model.tileTrackNamed(t, slot)) |track| return .{ .tile_track = .{ .tile = t, .track = track } };
    return null;
}

/// Moves the selected cell: 0 up, 1 down, 2 right (on to the next row),
/// 3 left (back to the row before).
fn sheetMove(dir: i32) void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    const sh = doc.state.model.sheets.items[si];
    const rows = sh.dataRows().len;
    const cols = sh.columnCount() + 1;
    if (sheet_editing) sheetEdit(false);
    commitSheetName();
    doc.sheet_sel.anchor = null;
    // In the titles' row (row 1): along it, or down into the rows.
    if (doc.sheet_sel.head) {
        switch (dir) {
            1 => if (rows > 0) {
                doc.sheet_sel.head = false;
                doc.sheet_sel.row = 0;
            },
            2 => if (doc.sheet_sel.col + 1 < cols) {
                doc.sheet_sel.col += 1;
            },
            3 => if (doc.sheet_sel.col > 0) {
                doc.sheet_sel.col -= 1;
            },
            else => {},
        }
        return;
    }
    if (dir == 0 and doc.sheet_sel.row == 0) {
        doc.sheet_sel.head = true;
        return;
    }
    if (rows == 0) return;
    // From a merged cell, down or right leaves by its far side.
    if (doc.sheet_sel.col > 0) if (sh.mergeAt(doc.sheet_sel.row, doc.sheet_sel.col - 1)) |g| switch (dir) {
        1 => doc.sheet_sel.row = g.row + g.rows - 1,
        2 => doc.sheet_sel.col = g.col + g.cols,
        else => {},
    };
    switch (dir) {
        0 => if (doc.sheet_sel.row > 0) {
            doc.sheet_sel.row -= 1;
        },
        1 => if (doc.sheet_sel.row + 1 < rows) {
            doc.sheet_sel.row += 1;
        },
        2 => if (doc.sheet_sel.col + 1 < cols) {
            doc.sheet_sel.col += 1;
        } else if (doc.sheet_sel.row + 1 < rows) {
            doc.sheet_sel.row += 1;
            doc.sheet_sel.col = 0;
        },
        else => if (doc.sheet_sel.col > 0) {
            doc.sheet_sel.col -= 1;
        } else if (doc.sheet_sel.row > 0) {
            doc.sheet_sel.row -= 1;
            doc.sheet_sel.col = cols - 1;
        },
    }
    // Into a merged cell: its first cell.
    if (doc.sheet_sel.col > 0) if (sh.mergeAt(doc.sheet_sel.row, doc.sheet_sel.col - 1)) |g| {
        doc.sheet_sel.row = g.row;
        doc.sheet_sel.col = g.col + 1;
    };
    sheetSelectKey(si);
}

/// A row's or column's address (`1`, `B`): its own box, `w` by `h`, the
/// text centred in it, lit when the selection is in it.
fn addrCell(text: []const u8, w: f32, h: f32, lit: bool, font: dvui.Font) void {
    var b = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = w, .h = h }, .max_size_content = .{ .w = w, .h = h }, .background = true, .color_fill = .{ .color = if (lit) app.colors.titlebar.lerp(dvui.themeGet().focus, 0.25) else app.colors.titlebar }, .border = .{ .w = 1 }, .color_border = .{ .color = app.colors.edge.opacity(0.25) }, .id_extra = title_bar.nameId(text, 0) });
    defer b.deinit();
    dvui.labelNoFmt(@src(), text, .{}, .{ .font = font, .gravity_x = 0.5, .gravity_y = 0.5, .padding = .{}, .color_text = .{ .color = app.colors.ink.opacity(0.6) } });
}

/// The block selected, in the sheet's cells (columns from 0, after the
/// names; a merged cell its whole block): from the selected cell to the
/// anchor, merges it meets taken in whole.
pub fn sheetBlock(sh: *const layout.model.LegendSheet) ?layout.model.CellMerge {
    if (doc.sheet_sel.head) return null;
    if (sh.columnCount() == 0 or sh.dataRows().len == 0) return null;
    const a = doc.sheet_sel.anchor orelse .{ doc.sheet_sel.row, doc.sheet_sel.col };
    const c0 = @max(@min(a[1], doc.sheet_sel.col), 1) - 1;
    const c1 = @max(@max(a[1], doc.sheet_sel.col), 1) - 1;
    var g: layout.model.CellMerge = .{ .row = @intCast(@min(a[0], doc.sheet_sel.row)), .col = @intCast(c0), .rows = @intCast(@max(a[0], doc.sheet_sel.row) - @min(a[0], doc.sheet_sel.row) + 1), .cols = @intCast(c1 - c0 + 1) };
    var grew = true;
    while (grew) {
        grew = false;
        for (sh.merges.items) |o| if (o.meets(g) and !std.meta.eql(o.join(g), g)) {
            g = g.join(o);
            grew = true;
        };
    }
    return g;
}

/// Grows or shrinks the block selected a cell up (0), down (1), right
/// (2) or left (3), its anchor where the selection started.
fn sheetExtend(dir: i32) void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    const sh = doc.state.model.sheets.items[si];
    if (sh.dataRows().len == 0 or doc.sheet_sel.head) return;
    if (sheet_editing) sheetEdit(false);
    commitSheetName();
    if (doc.sheet_sel.anchor == null) doc.sheet_sel.anchor = .{ doc.sheet_sel.row, doc.sheet_sel.col };
    switch (dir) {
        0 => doc.sheet_sel.row -|= 1,
        1 => doc.sheet_sel.row = @min(doc.sheet_sel.row + 1, sh.dataRows().len - 1),
        2 => doc.sheet_sel.col = @min(doc.sheet_sel.col + 1, sh.columnCount()),
        else => doc.sheet_sel.col = @max(doc.sheet_sel.col, 2) - 1,
    }
}


// The sheets' model, view and controller (the owner, 2026-12-11): this
// view reads a sheet and its style; every edit it makes is a block of
// edits committed through the controller (`layout.sheet.controller`), one
// action and one undo step.

const SheetBlock = layout.sheet.block.Block;
const sheet_style = layout.sheet.style;

/// Commits block `b` to sheet `id`; `key` joins it to the step before
/// with the same key (typing into one cell).
fn commitBlock(id: layout.model.ObjectId, b: *const SheetBlock, key: ?u64) layout.history.Error!void {
    if (b.empty()) return;
    if (key) |k| {
        _ = try app.actM(k, .applySheetBlock, .{ id, b.edits.items });
    } else try app.act(.applySheetBlock, .{ id, b.edits.items });
}

/// One cell's text (`col` 0: the row's name), as a block of one edit.
fn setCellText(id: layout.model.ObjectId, row: usize, col: usize, text: []const u8, key: ?u64) layout.history.Error!void {
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    try b.setCell(row, col, text);
    try commitBlock(id, &b, key);
}

/// Every cell of the block chosen emptied: one block, one step.
pub fn sheetClear() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) {
        doc.state.status = "A built-in sheet is read-only: make an editable copy to clear its cells. ";
        return;
    }
    if (doc.sheet_sel.col == 0 and doc.sheet_sel.anchor == null) return;
    const g = sheetBlock(sh) orelse return;
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    for (g.row..g.row + g.rows) |r| for (g.col..g.col + g.cols) |c| {
        if (r >= sh.dataRows().len or sh.covered(r, c)) continue;
        if (sh.dataRows()[r].cell(c).len == 0) continue;
        b.setCell(r, c + 1, "") catch return;
    };
    commitBlock(id, &b, null) catch {};
}

/// A cell's look when its sheet's style says nothing: black glyphs on light
/// grey, every cell alike, column A and row 1 too (the owner, 2026-12-11).
const cell_fill: dvui.Color = .{ .r = 0xeb, .g = 0xeb, .b = 0xeb };
const cell_ink: dvui.Color = .{ .r = 0, .g = 0, .b = 0 };
const cell_rule: dvui.Color = .{ .r = 0xc8, .g = 0xc8, .b = 0xc8 };

/// How a cell looks, read from its sheet's style by contract.
const Look = struct {
    fill: ?dvui.Color = null,
    ink: ?dvui.Color = null,
    bold: bool = false,
    al: ?sheet_style.Alignment = null,
    decimals: ?u8 = null,
};

fn cellLook(sh: *const layout.model.LegendSheet, r: usize, c: usize) Look {
    const st = &sh.style;
    if (st.props.items.len == 0) return .{};
    return .{
        .fill = if (st.colour(r, c, "fill")) |v| style_props.screenColour(v) else null,
        .ink = if (st.colour(r, c, "ink")) |v| style_props.screenColour(v) else null,
        .bold = st.bold(r, c),
        .al = st.alignment(r, c),
        .decimals = st.decimals(r, c),
    };
}

/// A label's place across its cell: the style's, else `default`.
fn gx(al: ?sheet_style.Alignment, default: f32) f32 {
    const a = al orelse return default;
    return switch (a) {
        .left => 0,
        .centre => 0.5,
        .right => 1,
    };
}

/// `s` with `d` figures after the point, when it is a number and the
/// style gives a count.
fn withDecimals(buf: []u8, s: []const u8, d: ?u8) []const u8 {
    const n = d orelse return s;
    const x = std.fmt.parseFloat(f64, std.mem.trim(u8, s, " ")) catch return s;
    return std.fmt.bufPrint(buf, "{[x]d:.[n]}", .{ .x = x, .n = n }) catch s;
}

/// Formula results as shown, kept between frames: the controller's change
/// list (`Calc.changed`) says which to show afresh after a commit; another
/// calc (made again: sheets, rows or columns changed), or a commit
/// missed, and all are.
const ShownKey = struct { s: u32, r: u32, c: u32 };
const ShownText = struct { len: u8 = 0, none: bool = true, buf: [64]u8 = undefined };
var shown_cache: std.AutoHashMapUnmanaged(ShownKey, ShownText) = .empty;
var shown_serial: u64 = 0;
var shown_gen: u64 = 0;

fn formulaShown(si: usize, r: usize, c: usize, buf: []u8) ?[]const u8 {
    const m = &doc.state.model;
    const calc = m.sheet_calc orelse return m.sheetFormulaShown(si, r, c, buf);
    if (calc.serial != shown_serial or calc.generation < shown_gen or calc.generation > shown_gen + 1) {
        shown_cache.clearRetainingCapacity();
    } else if (calc.generation == shown_gen + 1) {
        for (calc.changed.items) |p| _ = shown_cache.remove(.{ .s = p.s, .r = p.r, .c = p.c });
    }
    shown_serial = calc.serial;
    shown_gen = calc.generation;
    const k: ShownKey = .{ .s = @intCast(si), .r = @intCast(r), .c = @intCast(c) };
    if (shown_cache.get(k)) |got| return if (got.none) null else buf[0..blk: {
        @memcpy(buf[0..got.len], got.buf[0..got.len]);
        break :blk got.len;
    }];
    const shown = m.sheetFormulaShown(si, r, c, buf);
    var e: ShownText = .{ .none = shown == null };
    if (shown) |t| {
        e.len = @intCast(@min(t.len, e.buf.len));
        @memcpy(e.buf[0..e.len], t[0..e.len]);
    }
    shown_cache.put(doc.state.gpa, k, e) catch {};
    return shown;
}

/// The chosen cell or block as a style target, in the grid's counting
/// (row 1 and column A included, as any other cell).
fn styleTarget(sh: *const layout.model.LegendSheet) ?sheet_style.Target {
    if (doc.sheet_sel.head) return .cell(0, doc.sheet_sel.col);
    if (doc.sheet_sel.col == 0 and doc.sheet_sel.anchor == null) return .cell(doc.sheet_sel.row + 1, 0);
    const g = sheetBlock(sh) orelse return null;
    return .{ .row = g.row + 1, .col = g.col + 1, .rows = g.rows, .cols = g.cols };
}

/// The chosen block's style: its known properties as fields, the others
/// listed, and any property added as `key: value`. Each change one block.
fn cellStyleProperties(sh: *const layout.model.LegendSheet) void {
    const t = styleTarget(sh) orelse return;
    const g: layout.model.CellMerge = .{ .row = t.row, .col = t.col, .rows = t.rows, .cols = t.cols };
    const st = &sh.style;
    app.propText("Cell style", "{s}", .{if (g.rows * g.cols > 1) "of the block chosen" else "of the cell chosen"}, 9720);
    if (app.textProp("Fill", st.get(g.row, g.col, "fill") orelse "", 9721)) |typed| setStyle(sh.id, t, "fill", typed);
    if (app.textProp("Ink", st.get(g.row, g.col, "ink") orelse "", 9722)) |typed| setStyle(sh.id, t, "ink", typed);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9723 });
        defer row.deinit();
        app.propName("Weight");
        const names = [_][]const u8{ "normal", "bold" };
        var choice: usize = if (st.bold(g.row, g.col)) 1 else 0;
        const was = choice;
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9723 })) if (choice != was) setStyle(sh.id, t, "weight", names[choice]);
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9724 });
        defer row.deinit();
        app.propName("Align");
        const names = [_][]const u8{ "as its column", "left", "centre", "right" };
        var choice: usize = if (st.alignment(g.row, g.col)) |a| @as(usize, @intFromEnum(a)) + 1 else 0;
        const was = choice;
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9724 })) if (choice != was) setStyle(sh.id, t, "align", if (choice == 0) "none" else names[choice]);
    }
    if (app.textProp("Decimals", st.get(g.row, g.col, "decimals") orelse "", 9725)) |typed| setStyle(sh.id, t, "decimals", typed);
    // Properties Graven does not read: kept, saved, listed.
    var other: std.ArrayList(u8) = .empty;
    const a = dvui.currentWindow().arena();
    for (st.props.items, 0..) |p, i| {
        if (sheet_style.knownKey(p.key) != null or !p.target.holds(g.row, g.col)) continue;
        const later = for (st.props.items[i + 1 ..]) |q| {
            if (std.mem.eql(u8, q.key, p.key) and q.target.holds(g.row, g.col)) break true;
        } else false;
        if (later) continue;
        if (other.items.len > 0) other.appendSlice(a, "; ") catch {};
        other.print(a, "{s}: {s}", .{ p.key, p.value }) catch {};
    }
    if (other.items.len > 0) app.propText("Other properties", "{s}", .{other.items}, 9726);
    if (app.textProp("Add a property", "", 9727)) |typed| {
        const colon = std.mem.indexOfScalar(u8, typed, ':') orelse {
            doc.state.status = "A property is written key: value (fill: lightyellow). ";
            return;
        };
        const key = std.mem.trim(u8, typed[0..colon], " ");
        if (key.len == 0) return;
        setStyle(sh.id, t, key, typed[colon + 1 ..]);
    }
}

/// `key: typed` on `t`, as a block of one edit; "none" (or nothing)
/// clears it. A value its key's contract does not read is refused.
fn setStyle(id: layout.model.ObjectId, t: sheet_style.Target, key: []const u8, typed: []const u8) void {
    const v0 = std.mem.trim(u8, typed, " ");
    const v = if (std.ascii.eqlIgnoreCase(v0, "none")) "" else v0;
    if (v.len > 0 and !sheet_style.accepts(key, v)) {
        doc.state.status = "That value does not read as the property takes it. ";
        return;
    }
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    b.setStyle(t, key, v) catch return;
    commitBlock(id, &b, null) catch {};
}

/// Merges the block selected (0: into one cell, 1: each row on its own);
/// a merged cell chosen alone (2, or 0 on one): unmerged. The selection
/// then the merged cell's first.
pub fn sheetMerge(how: i32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) {
        doc.state.status = "A built-in sheet is read-only: make an editable copy to merge its cells. ";
        return;
    }
    const g = sheetBlock(sh) orelse return;
    const lone = sh.mergeAt(g.row, g.col) != null and (std.meta.eql(sh.mergeAt(g.row, g.col).?, g));
    if (how == 2 or (how == 0 and lone)) {
        var b: SheetBlock = .init(dvui.currentWindow().arena());
        b.add(.{ .unmerge = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols } }) catch return;
        commitBlock(id, &b, null) catch {};
    } else {
        if (g.rows * g.cols < 2) {
            doc.state.status = "Choose more than one cell to merge (Shift+click or Shift+arrows). ";
            return;
        }
        var b: SheetBlock = .init(dvui.currentWindow().arena());
        b.add(.{ .merge = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols, .across = how == 1 } }) catch return;
        commitBlock(id, &b, null) catch {};
    }
    doc.sheet_sel = .{ .sheet = id, .row = g.row, .col = g.col + 1 };
}

/// The selected row's key as the context, so canvas views show it.
fn sheetSelectKey(si: usize) void {
    if (sheetRowKey(si, doc.sheet_sel.row)) |key| {
        doc.state.context = .{ .tile = key };
        sheet_seen_ctx = doc.state.context.key();
    }
}

/// A name typed into the name column, given to the row and its key.
fn commitSheetName() void {
    const ne = doc.sheet_name_edit orelse return;
    doc.sheet_name_edit = null;
    const si = doc.state.model.sheetIndex(ne.sheet) orelse return;
    const text = std.mem.trim(u8, ne.text[0..ne.len], " ");
    if (ne.row >= doc.state.model.sheets.items[si].dataRows().len or text.len == 0) return;
    if (std.mem.eql(u8, doc.state.model.sheets.items[si].dataRows()[ne.row].key(), text)) return;
    setCellText(ne.sheet, ne.row, 0, text, null) catch |err| {
        app.tell(if (err == error.DuplicateDesignator) "That name is another key's: the row keeps its own. " else "The row was not renamed. ");
    };
}

pub fn sheetView(v: u8) void {
    const id: layout.model.ObjectId = @fromBackingInt(@intCast(app.vl.views[v].target));
    const si = doc.state.model.sheetIndex(id) orelse return;
    const active = v == app.vl.active;
    if (!active) sheet_focus_for = 0;
    if (doc.sheet_sel.sheet != id) {
        doc.sheet_sel = .{ .sheet = id };
        sheet_editing = false;
    }
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .background = true, .color_fill = .{ .color = app.colors.paper }, .id_extra = v });
    defer box.deinit();
    // A press activates it (cells take their own clicks too).
    if (!active) for (dvui.events()) |*e| {
        if (!dvui.eventMatchSimple(e, box.data())) continue;
        if (e.evt == .mouse and e.evt.mouse.action == .press) app.view_to_activate = v;
    };
    const m = &doc.state.model;
    const sh = m.sheets.items[si];
    const a = dvui.currentWindow().arena();
    // A key chosen elsewhere (on the canvas): its row.
    if (doc.state.context.key() != sheet_seen_ctx) {
        sheet_seen_ctx = doc.state.context.key();
        if (doc.state.context == .tile) {
            const t = doc.state.context.tile;
            for (sh.dataRows(), 0..) |_, r| {
                const key = sheetRowKey(si, r) orelse continue;
                var near: std.ArrayList(TileId) = .empty;
                m.companions(a, key, &near) catch continue;
                if (std.mem.indexOfScalar(TileId, near.items, t) != null) {
                    commitSheetName();
                    doc.sheet_sel.row = r;
                    break;
                }
            }
        }
    }
    // Its keys, while it or its cell's editor has the keyboard (not a
    // dialog's field, a menu or a pane's). Showing (mode `sheet`): the
    // moves between cells; Enter or F2 edits the cell, and typing edits it
    // anew with what is typed. Editing (`sheet.edit`): the moves (which
    // end the edit) and Escape, which ends it where it is.
    const focused = dvui.focusedWidgetId();
    const in_editor = if (sheet_editor_id) |eid| focused == eid else false;
    const on_sheet = focused == box.data().id;
    if (active and !sheet_editing and sheet_focus_for != sheet_display_focus) {
        // The keyboard, once (not every frame, which would take it from
        // a menu or a field elsewhere).
        sheet_focus_for = sheet_display_focus;
        dvui.focusWidget(box.data().id, null, null);
    }
    if (active and on_sheet and !sheet_editing) {
        const rs = box.data().contentRectScale();
        dvui.wantTextInput(rs.r.toNatural());
    }
    if (active and (in_editor or on_sheet)) for (dvui.events()) |*e| {
        if (e.handled) continue;
        if (on_sheet and !sheet_editing and e.evt == .text and e.target_widgetId == box.data().id) {
            switch (e.evt.text.action) {
                .value => |tv| if (tv.txt.len > 0) {
                    e.handle(@src(), box.data());
                    sheetEditWith(tv.txt);
                    dvui.refresh(null, @src(), box.data().id);
                },
                else => {},
            }
            continue;
        }
        const inv = keymap.match1(e, if (sheet_editing) kmode("sheet.edit") else kmode("sheet")) orelse continue;
        if (inv.action == kact("sheet.move")) {
            e.handle(@src(), box.data());
            sheetMove(inv.arg);
        } else if (inv.action == kact("sheet.extend")) {
            e.handle(@src(), box.data());
            sheetExtend(inv.arg);
        } else if (inv.action == kact("sheet.merge")) {
            e.handle(@src(), box.data());
            sheetMerge(inv.arg);
        } else if (inv.action == kact("sheet.clear")) {
            e.handle(@src(), box.data());
            sheetClear();
        } else if (inv.action == kact("sheet.edit")) {
            e.handle(@src(), box.data());
            sheetEdit(true);
        } else if (inv.action == kact("sheet.edit.leave")) {
            e.handle(@src(), box.data());
            sheetEdit(false);
        } else continue;
        dvui.refresh(null, @src(), box.data().id);
    };
    var bad_rows: std.ArrayList(usize) = .empty;
    var bad_cols: std.ArrayList(usize) = .empty;
    m.sheetProblems(a, id, &bad_rows, &bad_cols) catch {};
    const cell_font = ghost_pane.fieldFont();
    // A row as tall as a cell's editor (its line, padding, border and
    // margin), so a cell takes the same room in either mode; row 1 too.
    const row_h: f32 = cell_font.lineHeight() + 14;
    // Column addresses along the top (A: the names, B … the columns), the
    // chosen cell's (or block's) lit; then the titles as row 1.
    const addr_font = cell_font.larger(-1);
    const sel_block = if (active) sheetBlock(&sh) else null;
    {
        var top = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = app.colors.titlebar }, .border = .{ .h = 1 }, .color_border = .{ .color = app.colors.edge.opacity(0.4) } });
        defer top.deinit();
        addrCell("", sheet_addr_w, addr_font.lineHeight() + 4, false, addr_font);
        for (0..sh.columnCount() + 1) |c| {
            // As wide as the cells below: their padding (6) and border
            // (1, the columns after the names) less this one's border.
            const w = sheet_col_w + 6;
            const letters = layout.model.Model.columnLetters(a, c) catch "";
            const lit = active and (if (sel_block) |b| c > 0 and c - 1 >= b.col and c - 1 < b.col + b.cols else false or doc.sheet_sel.col == c);
            addrCell(letters, w, addr_font.lineHeight() + 4, lit, addr_font);
        }
    }
    {
        var hdr = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = cell_fill }, .border = .{ .h = 1 }, .color_border = .{ .color = cell_rule } });
        defer hdr.deinit();
        addrCell("1", sheet_addr_w, row_h, active and doc.sheet_sel.head, addr_font);
        // Row 1: the titles, ordinary cells (A1 the names' title), chosen,
        // edited and drawn like the others: nothing special unless styled
        // (the owner, 2026-12-11).
        for (0..sh.columnCount() + 1) |c| {
            const w = sheet_col_w;
            const text = if (c == 0) (if (sh.grid.items.len > 0) sh.grid.items[0].key() else "") else sh.title(c - 1);
            const selected = active and doc.sheet_sel.head and c == doc.sheet_sel.col;
            if (selected and sheet_editing) {
                var te = dvui.textEntry(@src(), .{ .text_initial = text }, .{ .min_size_content = .{ .w = w - 8 }, .max_size_content = .width(w - 8), .font = cell_font, .id_extra = c, .margin = .all(1) });
                defer te.deinit();
                sheet_editor_id = te.data().id;
                const here = (@as(u64, 0xffff) << 16) | c | (@as(u64, @backingInt(id)) << 32);
                if (sheet_focus_for != here) {
                    sheet_focus_for = here;
                    dvui.focusWidget(te.data().id, null, null);
                    te.textLayout.selection.moveCursor(te.len, false);
                }
                const now = te.textGet();
                if (te.text_changed) {
                    if (!std.mem.eql(u8, now, text)) _ = app.actM(app.mergeKey(.{ "sheet title", @backingInt(id), c }), .setSheetTitle, .{ id, c, now }) catch {};
                } else if (!std.mem.eql(u8, now, text)) te.textSet(text, false);
                continue;
            }
            const ci = c -| 1;
            const unused = c > 0 and std.mem.indexOfScalar(usize, bad_cols.items, ci) != null;
            // A text sheet's column its text holders show: marked, on
            // the focus colour.
            const shown = c > 0 and sh.texts and ci == @min(sh.shown, sh.columnCount() -| 1);
            var hb: [80]u8 = undefined;
            const label = if (shown) std.fmt.bufPrint(&hb, "{s} \u{2022} shown", .{text}) catch text else text;
            const hlook = cellLook(&sh, 0, c);
            const hfont = if (hlook.bold) cell_font.withWeight(.bold) else cell_font;
            var cell = dvui.box(@src(), .{}, .{
                .min_size_content = .{ .w = w, .h = row_h },
                .max_size_content = .{ .w = w, .h = row_h },
                .padding = .{ .x = 6 },
                .background = true,
                .color_fill = .{ .color = if (shown) dvui.themeGet().focus else hlook.fill orelse cell_fill },
                .border = .{ .x = 1 },
                .color_border = .{ .color = cell_rule },
                .id_extra = c,
            });
            defer cell.deinit();
            if (selected) selectionRing(cell.data());
            dvui.labelNoFmt(@src(), label, .{}, .{ .font = hfont, .gravity_y = 0.5, .gravity_x = gx(hlook.al, 0), .padding = .{}, .color_text = .{ .color = if (unused) app.colors.overflow else if (shown) app.colors.paper else hlook.ink orelse cell_ink } });
            for (dvui.events()) |*e| {
                if (!dvui.eventMatchSimple(e, cell.data())) continue;
                if (e.evt != .mouse or e.evt.mouse.action != .press or !e.evt.mouse.button.pointer()) continue;
                e.handle(@src(), cell.data());
                if (selected) {
                    sheetEdit(true);
                } else {
                    commitSheetName();
                    sheet_editing = false;
                    doc.sheet_sel = .{ .sheet = id, .row = 0, .col = c, .head = true };
                    sheet_focus_for = 0;
                }
                app.view_to_activate = v;
                dvui.refresh(null, @src(), cell.data().id);
            }
        }
    }
    var scroll = dvui.scrollArea(@src(), .{ .horizontal = .auto }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    const ink_text = cell_ink;
    // Merged cells: drawn as one over their cells' boxes, once these are
    // placed (the first cell's rect and the last's, by merge).
    const ar = dvui.currentWindow().arena();
    const merged: [][2]?dvui.Rect.Physical = ar.alloc([2]?dvui.Rect.Physical, sh.merges.items.len) catch &.{};
    for (merged) |*mr| mr.* = .{ null, null };
    const block = if (active) sheetBlock(&sh) else null;
    // More than one cell chosen (not only a merged cell): shaded.
    const many = if (block) |b| b.rows * b.cols > 1 and !(if (sh.mergeAt(b.row, b.col)) |g| std.meta.eql(g, b) else false) else false;
    for (sh.dataRows(), 0..) |row, r| {
        const sel_row = r == doc.sheet_sel.row and !doc.sheet_sel.head;
        // Cells are filled opaque: a box's border is drawn under its fill.
        const row_fill = if (sel_row) cell_fill.lerp(dvui.themeGet().focus, if (active) 0.08 else 0.2) else cell_fill;
        // A row naming an interface element is a label, not a link.
        const missing = std.mem.indexOfScalar(usize, bad_rows.items, r) != null and !app.interfaceRow(row.key());
        var line = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = r, .background = true, .color_fill = .{ .color = row_fill }, .border = .{ .h = 1 }, .color_border = .{ .color = cell_rule } });
        defer line.deinit();
        // Its address down the left: row 2 the first after the titles.
        {
            var ab: [16]u8 = undefined;
            const lit = active and (if (sel_block) |b| r >= b.row and r < b.row + b.rows else sel_row);
            addrCell(std.fmt.bufPrint(&ab, "{d}", .{r + 2}) catch "", sheet_addr_w, row_h, lit, addr_font);
        }
        for (0..sh.columnCount() + 1) |c| {
            const w = sheet_col_w;
            const text = if (c == 0) row.key() else if (c - 1 < row.cells().len) row.cell(c - 1) else "";
            const selected = active and sel_row and c == doc.sheet_sel.col;
            if (selected and sheet_editing) {
                // Edit mode: its markup, edited where it is.
                var te = dvui.textEntry(@src(), .{ .text_initial = if (c == 0 and doc.sheet_name_edit != null) doc.sheet_name_edit.?.text[0..doc.sheet_name_edit.?.len] else text }, .{ .min_size_content = .{ .w = w - 8 }, .max_size_content = .width(w - 8), .font = cell_font, .id_extra = (r << 8) + c, .margin = .all(1) });
                defer te.deinit();
                sheet_editor_id = te.data().id;
                // The keyboard, once: when the edit starts (not every
                // frame, which would take it from a menu or a field
                // elsewhere), the caret at the end.
                const here = (@as(u64, r) << 16) | c | (@as(u64, @backingInt(id)) << 32);
                if (sheet_focus_for != here) {
                    sheet_focus_for = here;
                    dvui.focusWidget(te.data().id, null, null);
                    te.textLayout.selection.moveCursor(te.len, false);
                }
                const now = te.textGet();
                if (c == 0) {
                    if (!std.mem.eql(u8, now, row.key()) or doc.sheet_name_edit != null) {
                        var ne = doc.sheet_name_edit orelse @TypeOf(doc.sheet_name_edit.?){ .sheet = id, .row = r };
                        ne.len = @min(now.len, ne.text.len);
                        @memcpy(ne.text[0..ne.len], now[0..ne.len]);
                        doc.sheet_name_edit = ne;
                    }
                } else if (te.text_changed) {
                    // Typed here: the cell takes it.
                    if (!std.mem.eql(u8, now, text)) setCellText(id, r, c, now, app.mergeKey(.{ "sheet cell", @backingInt(id), r, c })) catch {};
                } else if (!std.mem.eql(u8, now, text)) {
                    // The cell changed elsewhere (an import, an undo, its
                    // key's legend typed on the canvas): the editor shows
                    // it, rather than writing its old text back over it.
                    te.textSet(text, false);
                }
                continue;
            }
            // Display mode: names as text, cells as the glyphics they set
            // (by the canvas's text path, in the style of what shows them).
            // Its look, from the sheet's style (`sheet/style.zig`).
            const look = cellLook(&sh, r + 1, c);
            const look_font = if (look.bold) cell_font.withWeight(.bold) else cell_font;
            const ink: dvui.Color = if (c == 0 and missing) app.colors.overflow else look.ink orelse ink_text;
            const in_merge: ?usize = if (c == 0) null else for (sh.merges.items, 0..) |g, gi| {
                if (g.holds(r, c - 1)) break gi;
            } else null;
            const in_block = many and c > 0 and block.?.holds(r, c - 1);
            var cell = dvui.box(@src(), .{}, .{
                .min_size_content = .{ .w = w, .h = row_h },
                .max_size_content = .{ .w = w, .h = row_h },
                .padding = .{ .x = 6 },
                // The row's highlight shows through; the name column a
                // shade apart; the selected cell ringed.
                .background = true,
                .color_fill = .{ .color = if (c == 0) row_fill else if (in_block) row_fill.lerp(dvui.themeGet().focus, 0.14) else if (sh.texts and c - 1 == @min(sh.shown, sh.columnCount() -| 1)) row_fill.lerp(dvui.themeGet().focus, 0.06) else look.fill orelse row_fill },
                .border = .{ .x = 1 },
                .color_border = .{ .color = cell_rule },
                .id_extra = (r << 8) + c,
            });
            defer cell.deinit();
            if (selected) selectionRing(cell.data());
            const rs = cell.data().contentRectScale();
            const value_cell = c > 0 and sh.measure(c - 1).kind != .markup;
            if (in_merge) |gi| {
                // Drawn with its merge, after the rows.
                const g = sh.merges.items[gi];
                const br = cell.data().borderRectScale().r;
                if (r == g.row and c - 1 == g.col) merged[gi][0] = br;
                if (r == g.row + g.rows - 1 and c - 1 == g.col + g.cols - 1) merged[gi][1] = br;
            } else if (value_cell) {
                // A measurement: as written, in the interface's figures,
                // flagged when it does not read as one.
                const ms = sh.measure(c - 1);
                const ok = if (ms.kind == .reference) !doc.state.model.cellBroken(si, r, c - 1) else ms.accepts(text);
                if (ms.kind == .reference) {
                    // A reference: the name it holds, flagged when it
                    // names nothing of its column's kind.
                    dvui.labelNoFmt(@src(), text, .{}, .{ .font = look_font, .gravity_y = 0.5, .gravity_x = gx(look.al, 0), .padding = .{}, .color_text = .{ .color = if (ok) ink else app.colors.overflow } });
                } else if (ms.kind == .colour) {
                    // A colour: its swatch (shown as the screen shows it,
                    // not lit by the canvas), then its text.
                    var hb = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both });
                    defer hb.deinit();
                    const sw = cell_font.lineHeight();
                    if (layout.colour.parseNamed(text)) |cv| {
                        _ = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = sw * 1.6, .h = sw * 0.8 }, .gravity_y = 0.5, .background = true, .color_fill = .{ .color = style_props.screenColour(cv) }, .border = .all(1), .color_border = .{ .color = app.colors.edge.opacity(0.5) }, .margin = .{ .w = 6 } }).deinit();
                    }
                    dvui.labelNoFmt(@src(), text, .{}, .{ .font = look_font, .gravity_y = 0.5, .gravity_x = gx(look.al, 0), .padding = .{}, .color_text = .{ .color = if (ok) ink else app.colors.overflow } });
                } else {
                    // A formula: its result (an error's label flagged).
                    var fb: [64]u8 = undefined;
                    const shown = formulaShown(si, r, c - 1, &fb);
                    const fault = if (shown) |f| f.len > 0 and f[0] == '#' else false;
                    var db: [64]u8 = undefined;
                    dvui.labelNoFmt(@src(), withDecimals(&db, shown orelse text, look.decimals), .{}, .{ .font = look_font, .gravity_y = 0.5, .gravity_x = gx(look.al, 1), .padding = .{ .w = 6 }, .color_text = .{ .color = if (ok and !fault) ink else app.colors.overflow } });
                }
            } else if (c == 0 or (sh.data and c > 0) or !drawCellMarkup(rs.r, 0, cell_font.lineHeight() * 0.55 * rs.s, sheetCellStyle(si, r, c), text, ink)) {
                dvui.labelNoFmt(@src(), text, .{}, .{ .font = look_font, .gravity_y = 0.5, .gravity_x = gx(look.al, 0), .padding = .{}, .color_text = .{ .color = ink } });
            }
            for (dvui.events()) |*e| {
                if (!dvui.eventMatchSimple(e, cell.data())) continue;
                if (e.evt != .mouse or e.evt.mouse.action != .press or !e.evt.mouse.button.pointer()) continue;
                e.handle(@src(), cell.data());
                // A click on the selected cell edits it; with Shift, the
                // block to it is chosen; elsewhere, selects (a merged
                // cell: its first).
                const shift = e.evt.mouse.mod.shift();
                if (selected and !shift) {
                    sheetEdit(true);
                } else if (shift and doc.sheet_sel.sheet == id) {
                    commitSheetName();
                    if (sheet_editing) sheetEdit(false);
                    if (doc.sheet_sel.anchor == null) doc.sheet_sel.anchor = .{ doc.sheet_sel.row, doc.sheet_sel.col };
                    doc.sheet_sel.row = r;
                    doc.sheet_sel.col = c;
                    sheet_focus_for = 0;
                } else if (in_merge) |gi| {
                    const g = sh.merges.items[gi];
                    if (doc.sheet_sel.row == g.row and doc.sheet_sel.col == g.col + 1 and doc.sheet_sel.sheet == id and doc.sheet_sel.anchor == null) {
                        sheetEdit(true);
                    } else {
                        commitSheetName();
                        sheet_editing = false;
                        doc.sheet_sel = .{ .sheet = id, .row = g.row, .col = g.col + 1 };
                        sheet_focus_for = 0;
                        sheetSelectKey(si);
                    }
                } else {
                    commitSheetName();
                    sheet_editing = false;
                    doc.sheet_sel = .{ .sheet = id, .row = r, .col = c };
                    sheet_focus_for = 0;
                    sheetSelectKey(si);
                }
                app.view_to_activate = v;
                dvui.refresh(null, @src(), cell.data().id);
            }
        }
    }
    // Each merge as one cell: its block filled over its cells' borders,
    // ringed, its first cell's content in it (not while that is edited).
    for (sh.merges.items, merged) |g, mr| {
        const tl = mr[0] orelse continue;
        const bl = mr[1] orelse continue;
        const editing_it = sheet_editing and active and doc.sheet_sel.row == g.row and doc.sheet_sel.col == g.col + 1;
        if (editing_it) continue;
        const rr = tl.unionWith(bl);
        const ns = dvui.windowNaturalScale();
        const chosen = active and doc.sheet_sel.row == g.row and doc.sheet_sel.col == g.col + 1;
        const row_chosen = active and doc.sheet_sel.row >= g.row and doc.sheet_sel.row < g.row + g.rows;
        const look = cellLook(&sh, g.row + 1, g.col + 1);
        const fill = if (many and block.?.meets(g)) cell_fill.lerp(dvui.themeGet().focus, 0.14) else if (row_chosen) cell_fill.lerp(dvui.themeGet().focus, 0.08) else look.fill orelse cell_fill;
        rr.fill(.{}, .{ .color = .{ .color = fill } });
        rr.stroke(.{}, .{ .thickness = if (chosen) ns else ns * 0.5, .color = .{ .color = if (chosen) dvui.themeGet().focus else app.colors.edge.opacity(0.3) } });
        const cells = if (g.row < sh.dataRows().len) sh.dataRows()[g.row].cells() else &.{};
        const text = if (g.col < cells.len) cells[g.col] else "";
        const ms = sh.measure(g.col);
        const pad = 6 * ns;
        const inner: dvui.Rect.Physical = .{ .x = rr.x + pad, .y = rr.y, .w = @max(0, rr.w - 2 * pad), .h = rr.h };
        const prev_clip = dvui.clip(rr);
        defer dvui.clipSet(prev_clip);
        if (ms.kind == .markup and !sh.data) {
            if (drawCellMarkup(inner, 0, cell_font.lineHeight() * 0.55 * ns, sheetCellStyle(si, g.row, g.col + 1), text, ink_text)) continue;
        }
        var fb: [64]u8 = undefined;
        const shown = formulaShown(si, g.row, g.col, &fb);
        const fault = if (shown) |f| f.len > 0 and f[0] == '#' else false;
        const ok = ms.kind == .markup or ms.kind == .reference or ms.accepts(text);
        var db: [64]u8 = undefined;
        const t = withDecimals(&db, shown orelse text, look.decimals);
        const mfont = if (look.bold) cell_font.withWeight(.bold) else cell_font;
        const size = mfont.textSize(t);
        const tw = size.w * ns;
        const th = size.h * ns;
        const right = ms.kind != .markup and ms.kind != .reference and ms.kind != .colour;
        const x = inner.x + (inner.w - tw) * gx(look.al, if (right) 1 else 0);
        dvui.renderText(.{ .font = mfont, .text = t, .rs = .{ .r = rr, .s = ns }, .p = .{ .x = x, .y = rr.y + (rr.h - th) / 2 }, .color = if (ok and !fault) look.ink orelse ink_text else app.colors.overflow }) catch {};
    }
}

/// The text style cell `col` of row `row` of sheet `si` is shown in: that
/// of the slot it fills on its key (a legend sheet), or of the caption or
/// track the row holds the text of (a text sheet); `.none` (the first
/// style) when nothing says.
fn sheetCellStyle(si: usize, row: usize, col: usize) layout.model.StyleId {
    const m = &doc.state.model;
    const sh = m.sheets.items[si];
    const link = sheetRowLink(si, row) orelse return .none;
    if (sh.texts) {
        for (m.sketches.items) |it| for (it.captions.items) |sc| if (sc.id == link) return sc.style;
        if (m.trackWithId(link)) |t| return m.regionsIn(t.parent)[t.region].style orelse .none;
        return .none;
    }
    if (col == 0 or col > sh.columnCount()) return .none;
    if (m.tileIndex(link) == null) return .none;
    const slot = sh.title(col - 1);
    var near: std.ArrayList(TileId) = .empty;
    m.companions(dvui.currentWindow().arena(), link, &near) catch return .none;
    for (near.items) |t| if (m.tileTrackNamed(t, slot)) |track| {
        for (m.prototypeOf(t).tracks) |tt| if (tt.id == track) return tt.style;
    };
    return .none;
}

/// Draws legend markup `markup` in style `style` as the canvas does (the
/// same renders, the same glyph atlas), on one line in `rect`: its cap
/// height `cap_px` (that of the interface's text beside it; less, if
/// its lines would not fit the height), `pad`
/// in from the left, centred up and down, clipped to it. False when it
/// cannot be set (no usable style, markup that does not parse), so the
/// caller shows the markup as text.
fn drawCellMarkup(rect: dvui.Rect.Physical, pad: f32, cap_px: f32, style: layout.model.StyleId, markup: []const u8, ink: dvui.Color) bool {
    if (markup.len == 0) return true;
    if (!(rect.h > 2 and rect.w > 0)) return true;
    const labels = if (doc.state.labels) |*l| l else return false;
    const st = labels.context(style) orelse return false;
    const r = (labels.line(style, markup) catch return false) orelse return false;
    if (!(st.cap_height > 0)) return false;
    var s: f64 = cap_px / st.cap_height;
    const d = r.design;
    const dh = d.y1 - d.y0;
    const room: f64 = rect.h - 2;
    if (dh > 0 and dh * s > room) s = room / dh;
    const fr: app.PxFrame = .{ .ox = rect.x + pad - d.x0 * s, .oy = rect.y + rect.h / 2 + (d.y0 + d.y1) / 2 * s, .s = s };
    const prev_clip = dvui.clip(rect);
    defer dvui.clipSet(prev_clip);
    const from_atlas = app.drawRenderGlyphs(rect, r, fr, ink);
    const pieces = doc.state.flat.getWith(r, app.faceTable(), from_atlas) catch return from_atlas;
    for (pieces) |piece| {
        const color: dvui.Color = switch (piece.kind) {
            .ink => ink,
            .faint => ink.opacity(0.35),
            .placeholder => app.colors.select.opacity(0.7),
        };
        app.fillRegionIn(piece.region, fr, .{ .flat = color });
    }
    return true;
}

/// Starts (`on`) or ends the selected cell's edit mode, where its markup
/// is typed; ending it keeps what was typed (each change went to the
/// sheet as it was typed) and gives the name column's name to its key.
fn sheetEdit(on: bool) void {
    if (on and sheetReadOnly()) {
        app.tell("A built-in sheet is read-only: Make an editable copy in its properties to change it. ");
        return;
    }
    if (!on) commitSheetName();
    sheet_editing = on;
    sheet_focus_for = 0;
}

/// Whether the selected cell's sheet is a built-in's read-only copy.
fn sheetReadOnly() bool {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return false;
    return doc.state.model.sheets.items[si].readOnly();
}

/// What the chosen cell's column holds (text, a measurement, a colour,
/// or references to one kind of object), and for a reference what the
/// cell names; a cell naming a file that is not in the document yet
/// offers to bring it in, linked.
fn cellColumnProperties(si: usize, ri: usize, ci: usize) void {
    const m = &doc.state.model;
    const sh = m.sheets.items[si];
    const id = sh.id;
    const cm = sh.measure(ci);
    const kinds = std.enums.values(layout.model.RefKind);
    const plain = [_][]const u8{ "text", "length, mm", "angle, °", "number", "colour" };
    const a = dvui.currentWindow().arena();
    const names = a.alloc([]const u8, plain.len + kinds.len) catch return;
    for (plain, 0..) |p, k| names[k] = p;
    for (kinds, 0..) |k, j| names[plain.len + j] = std.fmt.allocPrint(a, "references: {s}", .{k.symbol()}) catch k.symbol();
    var choice: usize = switch (cm.kind) {
        .markup => 0,
        .length => 1,
        .angle => 2,
        .number => 3,
        .colour => 4,
        .reference => plain.len + @backingInt(cm.of),
    };
    if (!sh.readOnly()) if (app.textProp("Column name", sh.title(ci), 9709)) |typed| {
        app.act(.renameSheetColumn, .{ id, ci, typed }) catch {};
    };
    if (!sh.readOnly()) {
        const was = choice;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9710 });
        defer row.deinit();
        app.propName("Column holds");
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9710 })) if (choice != was) {
            const next: layout.model.ColumnMeasure = switch (choice) {
                0 => .{},
                1 => .{ .kind = .length, .unit = .mm },
                2 => .{ .kind = .angle, .unit = .deg },
                3 => .{ .kind = .number },
                4 => .{ .kind = .colour },
                else => .{ .kind = .reference, .of = kinds[choice - plain.len] },
            };
            app.actV(.setSheetColumnMeasure, .{ id, ci, next });
        };
    }
    if (cm.kind != .reference or ri >= sh.dataRows().len) return;
    const text = std.mem.trim(u8, sh.dataRows()[ri].cell(ci), " ");
    if (m.cellRef(si, ri, ci)) |rid| {
        app.propText("Names", "{s} {s}", .{ cm.of.symbol(), m.refName(cm.of, rid) orelse text }, 9711);
    } else if (text.len > 0) {
        var amb = false;
        _ = m.refNamedFrom(cm.of, text, &amb, si);
        app.propText("Names", "{s}", .{if (amb) "more than one of that name" else "nothing of that name"}, 9711);
        if ((cm.of == .image or cm.of == .figure) and cellNamesFile(text)) app.keyButton(@src(), "bring-in-the-file", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    }
}

/// Whether `text` is the path of a file there is (from the working
/// folder or the document's).
fn cellNamesFile(text: []const u8) bool {
    std.Io.Dir.cwd().access(dvui.io, text, .{}) catch return false;
    return true;
}

/// Typing on a shown cell: it is edited anew, with what was typed.
fn sheetEditWith(typed: []const u8) void {
    if (sheetReadOnly()) return sheetEdit(true);
    const id = doc.sheet_sel.sheet;
    if (doc.sheet_sel.head) {
        _ = app.actM(app.mergeKey(.{ "sheet title", @backingInt(id), doc.sheet_sel.col }), .setSheetTitle, .{ id, doc.sheet_sel.col, typed }) catch {};
    } else if (doc.sheet_sel.col == 0) {
        var ne: @TypeOf(doc.sheet_name_edit.?) = .{ .sheet = id, .row = doc.sheet_sel.row };
        ne.len = @min(typed.len, ne.text.len);
        @memcpy(ne.text[0..ne.len], typed[0..ne.len]);
        doc.sheet_name_edit = ne;
    } else {
        setCellText(id, doc.sheet_sel.row, doc.sheet_sel.col, typed, app.mergeKey(.{ "sheet cell", @backingInt(id), doc.sheet_sel.row, doc.sheet_sel.col })) catch {};
    }
    sheetEdit(true);
}

/// The properties while a sheet view is active: the sheet, the selected
/// cell's row and key, and the naming helpers.
pub fn sheetViewProperties() void {
    const saved_group = app.pushGroup("sheet.cell");
    defer app.popGroup(saved_group);
    const id = doc.sheet_sel.sheet;
    const m = &doc.state.model;
    const si = m.sheetIndex(id) orelse return;
    const sh = m.sheets.items[si];
    app.headingAs("sheet.cell", "{s}", .{sh.name}, 9700);
    sourceStatus(&sh);
    if (doc.sheet_sel.head) app.propText("Row", "1, the titles", .{}, 9701);
    if (!doc.sheet_sel.head and doc.sheet_sel.row < sh.dataRows().len) {
        const row = sh.dataRows()[doc.sheet_sel.row];
        app.propText("Row", "{d} of {d}", .{ doc.sheet_sel.row + 1, sh.dataRows().len }, 9701);
        if (sh.data) {
            // A data sheet (fastener sizes, a colour catalogue): its rows
            // stand on their own, named, linked to nothing.
            app.propText("Name", "{s}", .{row.key()}, 9702);
            if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
                const ci = doc.sheet_sel.col - 1;
                const text = if (ci < row.cells().len) row.cell(ci) else "";
                app.propText(sh.title(ci), "{s}", .{text}, 9703);
            }
        } else if (sh.texts) {
            // A text holder: a caption or a track, held by its ID.
            const link = sheetRowLink(si, doc.sheet_sel.row);
            if (link) |l| {
                const what = if (m.trackWithId(l) != null) "track" else "caption";
                app.propText("Linked to", "{s} {s}", .{ what, m.linkedName(l) orelse row.key() }, 9702);
            } else app.propText("Linked to", "nothing named {s}", .{row.key()}, 9702);
            if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
                const shown = doc.sheet_sel.col - 1 == @min(sh.shown, sh.columnCount() -| 1);
                app.propText("Language", "{s}{s}", .{ sh.title(doc.sheet_sel.col - 1), if (shown) " (shown)" else "" }, 9703);
            }
        } else if (sheetRowKey(si, doc.sheet_sel.row)) |key| {
            const t = m.tileConst(key);
            app.propText("Tile", "{s} ({s})", .{ t.designator, m.prototypeOf(key).name }, 9702);
        } else app.propText("Tile", "none named {s} here", .{row.key()}, 9702);
        if (!sh.texts and !sh.data and doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
            const slot = sh.title(doc.sheet_sel.col - 1);
            app.propText("Slot", "{s}{s}", .{ slot, if (sheetCellTarget() == null) " (not on this key)" else "" }, 9703);
        }
    }
    if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount() and (doc.sheet_sel.head or doc.sheet_sel.row < sh.dataRows().len)) cellColumnProperties(si, if (doc.sheet_sel.head) std.math.maxInt(usize) else doc.sheet_sel.row, doc.sheet_sel.col - 1);
    if (!sh.texts and !sh.data and sh.build == null) {
        app.keyButton(@src(), "name-tiles-by-grid-position-r1c1", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "name-tiles-by-their-first-legend", 0, .{ .expand = .horizontal });
    }
    if (sh.readOnly()) return;
    app.keyButton(@src(), "add-a-row", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    if (sh.dataRows().len > 0) app.keyButton(@src(), "remove-this-row", 0, .{ .expand = .horizontal });
    app.keyButton(@src(), "add-a-column", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) app.keyButton(@src(), "remove-this-column", 0, .{ .expand = .horizontal });
    if (sh.columnCount() > 0 and sh.dataRows().len > 0) {
        app.keyButton(@src(), "merge-cells", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "merge-across", 0, .{ .expand = .horizontal });
        app.keyButton(@src(), "unmerge-cells", 0, .{ .expand = .horizontal });
        app.keyButton(@src(), "clear-cells", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        cellStyleProperties(&sh);
    }
}

/// Names every key of sheet `si`: by its grid place (R1C1, from row 1,
/// column 1), or by its first legend where that is an identifier (a
/// letter, then letters and digits); a name taken gets a number (Enter1).
/// One undo step.
pub fn nameSheetKeys(si: usize, how: enum { position, legend }) void {
    const m = &doc.state.model;
    const id = m.sheets.items[si].id;
    app.import_count += 1;
    const key = app.mergeKey(.{ "name keys", app.import_count });
    var named: usize = 0;
    for (0..m.sheets.items[si].dataRows().len) |r| {
        const tile = sheetRowKey(si, r) orelse continue;
        var nb: [64]u8 = undefined;
        var want: []const u8 = "";
        switch (how) {
            .position => {
                const at = m.gridInstanceOf(tile) orelse continue;
                const inst = m.gridsIn(at.parent)[at.grid].instances.items[at.index];
                want = std.fmt.bufPrint(&nb, "R{d}C{d}", .{ inst.row + 1, inst.col + 1 }) catch continue;
            },
            .legend => {
                const row = m.sheets.items[si].dataRows()[r];
                for (row.cells()) |cell| {
                    const t = std.mem.trim(u8, cell, " ");
                    if (t.len == 0) continue;
                    if (layout.names.isIdentifier(t)) want = t;
                    break;
                }
                if (want.len == 0) continue;
            },
        }
        // Taken by another key: numbered.
        var nb2: [72]u8 = undefined;
        const name = if (m.findTile(want)) |other| (if (other == tile) want else m.freshName(&nb2, .keys, want)) else want;
        if (std.mem.eql(u8, m.sheets.items[si].dataRows()[r].key(), name)) continue;
        _ = app.actM(key, .setSheetCell, .{ id, r, 0, name }) catch continue;
        named += 1;
    }
    var sb: [64]u8 = undefined;
    app.tell(std.fmt.bufPrint(&app.status_name_buf, "{d} key{s} named. ", .{ named, if (named == 1) "" else "s" }) catch "Keys named. ");
    _ = &sb;
}

/// The document's sheets: how many, and making the interface sheet.
pub fn sheetsProperties() void {
    const saved_group = app.pushGroup("sheets");
    defer app.popGroup(saved_group);
    app.propText("Sheets", "{d}", .{doc.state.model.sheets.items.len}, 1);
    app.keyButton(@src(), "new-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    // Graven's built-in sheet (the CSS colours: a read-only copy), then
    // the extensions that add sheets (opened: their code imports them).
    app.propText("Built-in", "color names", .{}, 2);
    app.keyButton(@src(), "add-css-colours", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    app.propText("From extensions", "fastener sizes; 3D printing filaments", .{}, 3);
    app.keyButton(@src(), "fastener-sheets", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    app.keyButton(@src(), "filaments", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    app.keyButton(@src(), "import-colours", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    if (app.labelSheetFind(undefined, doc.label_store.sheet) == null) app.keyButton(@src(), "make-interface-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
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

/// A legend sheet view's ribbon: its rows, its keys' names, and the canvas
/// beside it. (No single keys: letters type into the cells.)
pub fn sheetRibbon() void {
    var bar = ribbon_pane.keyRow(@src(), .{ .padding = .{ .x = 2, .w = 2, .y = 3, .h = 3 }, .gravity_y = 0.5 });
    defer bar.deinit();
    ribbon_pane.ribbonButton(@src(), "sheet.cell.add-a-row", dvui.entypo.add_to_list);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.remove-this-row", dvui.entypo.circle_with_minus);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.add-a-column", dvui.entypo.squared_plus);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.remove-this-column", dvui.entypo.squared_minus);
    ribbon_pane.ribbonGap(@src());
    ribbon_pane.ribbonButton(@src(), "sheet.cell.merge-cells", dvui.entypo.merge);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.merge-across", dvui.entypo.flow_parallel);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.unmerge-cells", dvui.entypo.flow_branch);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.clear-cells", dvui.entypo.eraser);
    ribbon_pane.ribbonGap(@src());
    ribbon_pane.ribbonButton(@src(), "sheet.cell.name-tiles-by-grid-position-r1c1", dvui.entypo.grid);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.name-tiles-by-their-first-legend", dvui.entypo.text);
    ribbon_pane.ribbonGap(@src());
    // The canvas beside it, to see its keys change.
    const prev = doc.state.context;
    defer doc.state.context = prev;
    doc.state.context = .{ .sheet = doc.sheet_sel.sheet };
    ribbon_pane.ribbonButton(@src(), "sheet.open-it-beside-the-canvas", dvui.entypo.browser);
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
    const held = app.spaceExtents();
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

/// Placed track `t`'s map as it acts on sheet points (its transform is
/// about the parent's own origin), or null for an unmapped track.
pub fn sheetMap(pi: Parent, t: layout.place.PlacedTrack) ?geom.Affine {
    const mx = t.map orelse return null;
    const po = app.parentOrigin(pi);
    return geom.Affine.translate(-po.x, -po.y).then(mx).then(geom.Affine.translate(po.x, po.y));
}

/// The sheets' buttons.
pub const handlers_sheet = [_]app.ButtonHandler{
    // A grid.
    app.handler("sheets.make-interface-sheet", struct {
        fn f(_: i32) void {
            makeInterfaceSheet();
        }
    }.f),
    app.handler("table.remove-table", struct {
        fn f(_: i32) void {
            const t = switch (doc.state.context) {
                .table => |t| t,
                else => return,
            };
            app.act(.removeCanvasTable, .{ t.parent, t.id }) catch return;
            doc.state.context = .{ .space = doc.shown_space };
        }
    }.f),
    app.handler("sheet.place-as-a-table", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .sheet => |id| id,
                else => return,
            };
            const si = doc.state.model.sheetIndex(id) orelse return;
            const parent: Parent = .{ .space = doc.shown_space };
            const style = if (doc.state.model.styles.items.len > 0) doc.state.model.styles.items[0].id else layout.model.StyleId.none;
            const width: f64 = 120;
            const at: geom.Point = .{ .x = doc.state.view.cx - width / 2, .y = doc.state.view.cy + 40 };
            const tid = app.act(.addCanvasTable, .{ parent, doc.state.model.sheets.items[si].name, at, width, id, style, browser_pane.tablePen() }) catch {
                app.tell("This sheet cannot be placed as a table here. ");
                return;
            };
            doc.state.context = .{ .table = .{ .parent = parent, .id = tid } };
            app.tell("A table mirroring the sheet: its rows grow and shrink with the sheet's. ");
        }
    }.f),
    // A legend sheet, and its view's cell.
    app.handler("sheet.open-it-beside-the-canvas", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .sheet => |id| id,
                else => return,
            };
            app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
        }
    }.f),
    app.handler("sheet.make-an-editable-copy", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .sheet => |id| id,
                else => return,
            };
            const si = doc.state.model.sheetIndex(id) orelse return;
            var nb: [160]u8 = undefined;
            const name = std.fmt.bufPrint(&nb, "{s} (mine)", .{doc.state.model.sheets.items[si].name}) catch "Sheet (mine)";
            if (app.act(.copySheet, .{ id, name })) |copy| {
                doc.state.context = .{ .sheet = copy };
                app.openBeside(.{ .kind = .sheet, .target = @backingInt(copy) });
            } else |_| {}
        }
    }.f),
    app.handler("sheets.fastener-sheets", struct {
        fn f(_: i32) void {
            openExtension("fasteners");
        }
    }.f),
    app.handler("sheets.filaments", struct {
        fn f(_: i32) void {
            openExtension("filaments");
        }
    }.f),
    app.handler("sheet.reload-from-extension", struct {
        fn f(_: i32) void {
            reloadFromExtension();
        }
    }.f),
    app.handler("sheets.import-colours", struct {
        fn f(_: i32) void {
            app.askForFile(.import_colours);
        }
    }.f),
    app.handler("sheets.add-css-colours", struct {
        fn f(_: i32) void {
            addBuiltinSheet("css-named-colours");
        }
    }.f),
    app.handler("sheet.stop-making-pieces", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .sheet => |id| id,
                else => return,
            };
            if (app.act(.stopBuildSheet, .{id})) {
                app.tell("The sheet no longer makes pieces: those it made stay, holding what they show. ");
            } else |_| {}
        }
    }.f),
    app.handler("sheet.cell.bring-in-the-file", struct {
        fn f(_: i32) void {
            const m = &doc.state.model;
            const si = m.sheetIndex(doc.sheet_sel.sheet) orelse return;
            const sh = m.sheets.items[si];
            if (doc.sheet_sel.col == 0 or doc.sheet_sel.col > sh.columnCount() or doc.sheet_sel.row >= sh.dataRows().len) return;
            const ci = doc.sheet_sel.col - 1;
            const cm = sh.measure(ci);
            const path = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, sh.dataRows()[doc.sheet_sel.row].cell(ci), " ")) catch return;
            const name: []const u8 = switch (cm.of) {
                .image => blk: {
                    const ii = app.importImageFile(path) orelse return;
                    break :blk m.image_files.items[ii].name;
                },
                .figure => blk: {
                    const before = m.figures.items.len;
                    sketch_palette.importFigure(path);
                    if (m.figures.items.len == before) return;
                    break :blk m.figures.items[m.figures.items.len - 1].name;
                },
                else => return,
            };
            setCellText(doc.sheet_sel.sheet, doc.sheet_sel.row, doc.sheet_sel.col, name, null) catch {};
        }
    }.f),
    app.handler("sheet.remove-sheet", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .sheet => |id| id,
                else => return,
            };
            if (app.act(.removeSheet, .{id})) {
                doc.state.context = .sheets;
                app.tell("Sheet removed: its keys keep their legends, now their own. ");
            } else |_| {}
        }
    }.f),
    app.handler("sheet.cell.name-tiles-by-grid-position-r1c1", struct {
        fn f(_: i32) void {
            const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
            nameSheetKeys(si, .position);
        }
    }.f),
    app.handler("sheet.cell.name-tiles-by-their-first-legend", struct {
        fn f(_: i32) void {
            const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
            nameSheetKeys(si, .legend);
        }
    }.f),
    app.handler("sheet.cell.add-a-row", struct {
        fn f(_: i32) void {
            var nb: [32]u8 = undefined;
            const name = doc.state.model.freshName(&nb, .keys, "Row");
            app.act(.addSheetRow, .{ doc.sheet_sel.sheet, doc.sheet_sel.row + 1, name }) catch {};
        }
    }.f),
    app.handler("sheets.new-sheet", struct {
        fn f(_: i32) void {
            newWorksheet();
        }
    }.f),
    app.handler("sheet.cell.add-a-column", struct {
        fn f(_: i32) void {
            addColumn();
        }
    }.f),
    app.handler("sheet.cell.remove-this-column", struct {
        fn f(_: i32) void {
            const id = doc.sheet_sel.sheet;
            if (doc.sheet_sel.col == 0) return;
            app.act(.removeSheetColumn, .{ id, doc.sheet_sel.col - 1 }) catch return;
            const si = doc.state.model.sheetIndex(id) orelse return;
            doc.sheet_sel.col = @max(1, @min(doc.sheet_sel.col, doc.state.model.sheets.items[si].columnCount()));
        }
    }.f),
    app.handler("sheet.cell.merge-cells", struct {
        fn f(_: i32) void {
            sheetMerge(0);
        }
    }.f),
    app.handler("sheet.cell.merge-across", struct {
        fn f(_: i32) void {
            sheetMerge(1);
        }
    }.f),
    app.handler("sheet.cell.unmerge-cells", struct {
        fn f(_: i32) void {
            sheetMerge(2);
        }
    }.f),
    app.handler("sheet.cell.clear-cells", struct {
        fn f(_: i32) void {
            sheetClear();
        }
    }.f),
    app.handler("sheet.cell.remove-this-row", struct {
        fn f(_: i32) void {
            const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
            app.act(.removeSheetRow, .{ doc.sheet_sel.sheet, doc.sheet_sel.row }) catch {};
            if (doc.sheet_sel.row > 0 and doc.sheet_sel.row >= doc.state.model.sheets.items[si].dataRows().len) doc.sheet_sel.row -= 1;
        }
    }.f),
};

/// The chosen cell's ring (the owner, 2026-12-11: moving it must not
/// nudge the cells): drawn inside the cell's own rectangle over its
/// background, never as a border, so every cell keeps its size.
fn selectionRing(wd: *dvui.WidgetData) void {
    const r = wd.borderRectScale().r;
    const ns = dvui.windowNaturalScale();
    const t = 2 * ns;
    const x0 = r.x + t / 2;
    const y0 = r.y + t / 2;
    const x1 = r.x + r.w - t / 2;
    const y1 = r.y + r.h - t / 2;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } } }, .{ .thickness = t, .color = .{ .color = dvui.themeGet().focus }, .closed = true });
}
