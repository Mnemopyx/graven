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
    const t = sheetImportTarget() orelse return "Import a table (CSV) as a new worksheet";
    return switch (t) {
        .into => |id| std.fmt.bufPrint(&sheet_import_title, "Import a table (CSV) into {s}", .{doc.state.model.sheets.items[doc.state.model.sheetIndex(id).?].name}) catch "Import a table into the sheet",
        .new => "Import a table (CSV) as a new legend sheet",
    };
}

/// Reads the table at `path` (CSV, or tab- or semicolon-separated) into a
/// legend sheet (see `sheetImportTarget`), recording where it came from,
/// as one undoable step; a new sheet opens beside the canvas.
pub fn importSheet(path: []const u8) void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(16 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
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
    doc.sheet_sel = .{ .sheet = id, .row = 0, .col = 0 };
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

/// A column added after the chosen one: a worksheet's a general column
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
    if (sh.data) app.act(.setSheetColumnMeasure, .{ id, at, layout.model.ColumnMeasure{ .kind = .general } }) catch {};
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


/// `sheet_focus_for`'s value once the sheet itself has the keyboard
/// (display mode).
const sheet_display_focus: u64 = std.math.maxInt(u64);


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
    if (doc.sheet_sel.col == 0 or doc.sheet_sel.col > sh.columnCount() or doc.sheet_sel.row == 0) return null;
    const key = sheetRowKey(si, doc.sheet_sel.row - 1) orelse return null;
    const slot = sh.title(doc.sheet_sel.col - 1);
    var near: std.ArrayList(TileId) = .empty;
    doc.state.model.companions(dvui.currentWindow().arena(), key, &near) catch return null;
    for (near.items) |t| if (doc.state.model.tileTrackNamed(t, slot)) |track| return .{ .tile_track = .{ .tile = t, .track = track } };
    return null;
}

/// The block selected, in grid cells (A1 = 0, 0; a merged cell its whole
/// block): from the selected cell to the anchor, merges it meets taken
/// in whole.
pub fn sheetBlock(sh: *const layout.model.LegendSheet) ?layout.model.CellMerge {
    const sel = doc.sheet_sel;
    const a = sel.anchor orelse .{ sel.row, sel.col };
    const r0 = @min(a[0], sel.row);
    const c0 = @min(a[1], sel.col);
    var g: layout.model.CellMerge = .{ .row = @intCast(r0), .col = @intCast(c0), .rows = @intCast(@max(a[0], sel.row) - r0 + 1), .cols = @intCast(@max(a[1], sel.col) - c0 + 1) };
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


// The sheets' model, view and controller (the owner, 2026-12-11): this
// view reads a sheet and its style; every edit it makes is a block of
// edits committed through the controller (`layout.sheet.controller`), one
// action and one undo step.

const SheetBlock = layout.sheet.block.Block;
const sheet_style = layout.sheet.style;
const calc_ = layout.sheet.calc;

/// Commits block `b` to sheet `id`; `key` joins it to the step before
/// with the same key (typing into one cell).
fn commitBlock(id: layout.model.ObjectId, b: *const SheetBlock, key: ?u64) layout.history.Error!void {
    if (b.empty()) return;
    if (key) |k| {
        _ = try app.actM(k, .applySheetBlock, .{ id, b.edits.items });
    } else try app.act(.applySheetBlock, .{ id, b.edits.items });
}

/// One grid cell's text (A1 = 0, 0; past the grid, it grows), as a block
/// of one edit.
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
    const g = sheetBlock(sh) orelse return;
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    for (g.row..@min(g.row + g.rows, sh.gridRows())) |r| for (g.col..@min(g.col + g.cols, sh.gridCols())) |c| {
        if (sh.covered(r, c) or sh.gridCell(r, c).len == 0) continue;
        // A row's name naming a key or a text holder stays: emptied, it
        // would unname what it drives.
        if (c == 0 and r > 0 and sheetRowLink(si, r - 1) != null) continue;
        b.setCell(r, c, "") catch return;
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
    const g = sheetBlock(sh) orelse return null;
    // A whole column or row chosen: the style's whole column or row.
    const all_rows = g.row == 0 and g.rows >= sheet_max_rows;
    const all_cols = g.col == 0 and g.cols >= sheet_max_cols;
    return .{ .row = g.row, .col = g.col, .rows = if (all_rows) 0 else g.rows, .cols = if (all_cols) 0 else g.cols };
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
    const g = usedBlock(sh) orelse return;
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
    doc.sheet_sel = .{ .sheet = id, .row = g.row, .col = g.col };
}

/// The selected row's key as the context, so canvas views show it.
fn sheetSelectKey(si: usize) void {
    if (doc.sheet_sel.row == 0) return;
    if (sheetRowKey(si, doc.sheet_sel.row - 1)) |key| {
        doc.state.context = .{ .tile = key };
        sheet_seen_ctx = doc.state.context.key();
    }
}

/// Whether a value cell's shown text `t` stands right, as a number does:
/// a number's, a length's or an angle's column always; a general one's
/// when it reads as a number.
fn numeric(ms: layout.model.ColumnMeasure, t: []const u8) bool {
    return switch (ms.kind) {
        .number, .length, .angle => true,
        .general => blk: {
            _ = std.fmt.parseFloat(f64, std.mem.trim(u8, t, " ")) catch break :blk false;
            break :blk true;
        },
        else => false,
    };
}

// The sheet grid (the owner, 2026-12-11: "make a sheet behave more like
// an Excel sheet", compared with LibreOffice Calc side by side): drawn as
// one widget, not a box per cell, so its column letters and row numbers
// stay put while the cells scroll under them, cells take any width and
// height, and text runs on over empty cells beside it. Above it, the
// name box (the selection's address; an address typed there goes to it)
// and the input line (the chosen cell's text as written, a formula's
// formula; editable). Keys as a spreadsheet's: Enter and Tab end an edit
// and move on (Enter back to the column a run of Tabs began in), Escape
// drops it, F2 edits in place (arrows then move the caret), typing over a
// cell starts afresh (arrows then end it and move), Ctrl+arrows go to the
// edge of the data, Home, Ctrl+Home, Ctrl+End, Page Up and Page Down.

/// How far a selection may go: a spreadsheet's cells go on past the
/// grid (typing there grows it).
const sheet_max_rows: usize = 100_000;
const sheet_max_cols: usize = 702;

/// A column's width and a row's height when the sheet's style gives none
/// (points, as `width` and `height` are written: Calc's defaults, 0.8 in
/// by 0.18 in, about).
const default_col_pt: f32 = 64;
/// Interface pixels to a point.
const px_per_pt: f32 = 4.0 / 3.0;

/// The cell being edited: its text as typed so far (committed when the
/// edit ends, dropped by Escape), and whether it began by typing over the
/// cell (Left and Right then end it and move: a spreadsheet's enter mode)
/// or by F2, a click or the input line (they move the caret: edit mode).
const Draft = struct {
    sheet: layout.model.ObjectId,
    row: usize,
    col: usize,
    typed: bool,
    len: usize = 0,
    buf: [1024]u8 = undefined,

    fn text(d: *const Draft) []const u8 {
        return d.buf[0..d.len];
    }

    fn set(d: *Draft, t: []const u8) void {
        d.len = @min(t.len, d.buf.len);
        @memcpy(d.buf[0..d.len], t[0..d.len]);
    }
};
var draft: ?Draft = null;

/// Whether a cell is being edited (the keymap's `sheet.edit` mode).
pub var sheet_editing: bool = false;

/// The cell editor and the input line, as last drawn: the sheet's keys
/// act while one of them has the keyboard.
var sheet_editor_id: ?dvui.Id = null;
var sheet_line_id: ?dvui.Id = null;

/// The column a run of Tabs began in: Enter goes back to it.
var tab_col: ?usize = null;

/// The selection moved by keys: the view scrolls to show it.
var sheet_reveal: bool = false;

/// What a press on the grid started, held until its release.
const Press = union(enum) {
    none,
    /// Choosing cells by dragging: the cell pressed is the anchor.
    select,
    /// The fill handle dragged: to this cell.
    fill: [2]usize,
    /// A column's right edge dragged: its width when pressed, and where.
    col_size: struct { col: usize, w: f32, x: f32 },
    row_size: struct { row: usize, h: f32, y: f32 },
    /// A scroll bar's thumb dragged (0 across, 1 down): the scroll and
    /// the pointer when pressed.
    bar: struct { axis: u1, at: f32, from: f32 },
};
var press: Press = .none;

/// Cells copied (Ctrl+C): where from, and their text as written, so a
/// paste here moves formulas' addresses (the clipboard gets the values
/// shown, tab-separated, for other programs).
var clip: struct { sheet: layout.model.ObjectId = .none, row: usize = 0, col: usize = 0, rows: usize = 0, cols: usize = 0, cells: std.ArrayList([]const u8) = .empty, tsv: std.ArrayList(u8) = .empty } = .{};

/// The selected cell's text as written (a merged cell's first).
fn selText(sh: *const layout.model.LegendSheet) []const u8 {
    return sh.gridCell(doc.sheet_sel.row, doc.sheet_sel.col);
}

/// Starts editing the selected cell: with its text (F2, a click, the
/// input line), or afresh with `typed` (typing over it).
fn startEdit(typed: ?[]const u8) void {
    if (sheetReadOnly()) {
        app.tell("A built-in sheet is read-only: Make an editable copy in its properties to change it. ");
        return;
    }
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    var d: Draft = .{ .sheet = doc.sheet_sel.sheet, .row = doc.sheet_sel.row, .col = doc.sheet_sel.col, .typed = typed != null };
    d.set(typed orelse selText(&doc.state.model.sheets.items[si]));
    draft = d;
    sheet_editing = true;
    sheet_focus_for = 0;
    sheet_reveal = true;
}

/// Ends the edit, its text given to the cell (one step); a row's name
/// renames what the row names.
fn commitDraft() void {
    const d = draft orelse return;
    draft = null;
    sheet_editing = false;
    sheet_focus_for = 0;
    const si = doc.state.model.sheetIndex(d.sheet) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    const t = d.text();
    if (std.mem.eql(u8, sh.gridCell(d.row, d.col), t)) return;
    // A row's name may be emptied only where it names nothing.
    if (d.col == 0 and d.row > 0 and std.mem.trim(u8, t, " ").len == 0 and sheetRowLink(si, d.row - 1) != null) return;
    const a = dvui.currentWindow().arena();
    setCellText(d.sheet, d.row, d.col, a.dupe(u8, t) catch return, null) catch |err| {
        app.tell(if (err == error.DuplicateDesignator) "That name is another key's: the row keeps its own. " else "The cell was not changed. ");
    };
}

/// Drops the edit: the cell keeps what it held (Escape).
fn cancelDraft() void {
    draft = null;
    sheet_editing = false;
    sheet_focus_for = 0;
}

/// Typing on a shown cell: it is edited afresh, with what was typed.
fn sheetEditWith(typed: []const u8) void {
    startEdit(typed);
}

/// The last cell holding anything (Ctrl+End), or A1.
fn lastUsed(sh: *const layout.model.LegendSheet) [2]usize {
    var r: usize = 0;
    var c: usize = 0;
    for (sh.grid.items, 0..) |row, ri| for (row.values.items, 0..) |v, ci| if (v.len > 0) {
        r = @max(r, ri);
        c = @max(c, ci);
    };
    return .{ r, c };
}

/// Where Ctrl+arrow goes from `r`, `c` (0 up, 1 down, 2 right, 3 left):
/// along a run of filled cells, its far end; from an end or an empty
/// cell, the next filled one; none, the grid's edge.
fn jumpFrom(sh: *const layout.model.LegendSheet, r: usize, c: usize, dir: i32) [2]usize {
    const dr: i64 = switch (dir) {
        0 => -1,
        1 => 1,
        else => 0,
    };
    const dc: i64 = switch (dir) {
        2 => 1,
        3 => -1,
        else => 0,
    };
    const rows: i64 = @intCast(@max(sh.gridRows(), r + 1));
    const cols: i64 = @intCast(@max(sh.gridCols(), c + 1));
    const filled = struct {
        fn f(s: *const layout.model.LegendSheet, y: i64, x: i64) bool {
            return s.gridCell(@intCast(y), @intCast(x)).len > 0;
        }
    }.f;
    var y: i64 = @intCast(r);
    var x: i64 = @intCast(c);
    const inside = struct {
        fn f(yy: i64, xx: i64, ry: i64, rx: i64) bool {
            return yy >= 0 and xx >= 0 and yy < ry and xx < rx;
        }
    }.f;
    if (!inside(y + dr, x + dc, rows, cols)) return .{ r, c };
    if (filled(sh, y, x) and filled(sh, y + dr, x + dc)) {
        while (inside(y + dr, x + dc, rows, cols) and filled(sh, y + dr, x + dc)) {
            y += dr;
            x += dc;
        }
    } else {
        y += dr;
        x += dc;
        while (inside(y + dr, x + dc, rows, cols) and !filled(sh, y, x)) {
            y += dr;
            x += dc;
        }
    }
    return .{ @intCast(y), @intCast(x) };
}

/// Rows a page holds (Page Up, Page Down), as last drawn.
var page_rows: usize = 20;

/// Moves the selected cell (grid row and column, A1 = 0, 0), ending an
/// edit: 0 up, 1 down, 2 right, 3 left, 4 column A, 5 A1, 6 the last
/// cell used, 7 a page up, 8 a page down, 9 Enter (down; after Tabs,
/// back to their first column), 10 Shift+Enter (up), 11 Tab (right),
/// 12 Shift+Tab (left); 20 to 23: Ctrl+arrows (`jumpFrom`). Into a
/// merged cell, its first; out of one, by its far side.
fn sheetMove(dir: i32) void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    commitDraft();
    const sh = &doc.state.model.sheets.items[si];
    doc.sheet_sel.anchor = null;
    const sel = &doc.sheet_sel;
    if (dir != 11 and dir != 12 and dir != 9) tab_col = null;
    const d: i32 = switch (dir) {
        9 => 1,
        10 => 0,
        11 => 2,
        12 => 3,
        else => dir,
    };
    if (d < 4) if (sh.mergeAt(sel.row, sel.col)) |g| switch (d) {
        1 => sel.row = g.row + g.rows - 1,
        2 => sel.col = g.col + g.cols - 1,
        else => {},
    };
    switch (d) {
        0 => sel.row -|= 1,
        1 => sel.row = @min(sel.row + 1, sheet_max_rows - 1),
        2 => {
            if (dir == 11 and tab_col == null) tab_col = sel.col;
            sel.col = @min(sel.col + 1, sheet_max_cols - 1);
        },
        3 => sel.col -|= 1,
        4 => sel.col = 0,
        5 => sel.* = .{ .sheet = sel.sheet },
        6 => {
            const l = lastUsed(sh);
            sel.row = l[0];
            sel.col = l[1];
        },
        7 => sel.row -|= page_rows,
        8 => sel.row = @min(sel.row + page_rows, sheet_max_rows - 1),
        20...23 => {
            const to = jumpFrom(sh, sel.row, sel.col, d - 20);
            sel.row = to[0];
            sel.col = to[1];
        },
        else => {},
    }
    if (dir == 9) if (tab_col) |tc| {
        sel.col = tc;
        tab_col = null;
    };
    if (sh.mergeAt(sel.row, sel.col)) |g| {
        sel.row = g.row;
        sel.col = g.col;
    }
    sheet_reveal = true;
    sheetSelectKey(si);
}

/// Grows or shrinks the block selected, the chosen cell staying put and
/// the block's far corner (`anchor`) moving, as in a spreadsheet: a cell
/// up (0), down (1), right (2) or left (3); 4 to 7 as Ctrl+arrows go; 8
/// to column A.
fn sheetExtend(dir: i32) void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    commitDraft();
    tab_col = null;
    const sel = &doc.sheet_sel;
    var end = sel.anchor orelse .{ sel.row, sel.col };
    switch (dir) {
        0 => end[0] -|= 1,
        1 => end[0] = @min(end[0] + 1, sheet_max_rows - 1),
        2 => end[1] = @min(end[1] + 1, sheet_max_cols - 1),
        3 => end[1] -|= 1,
        4...7 => end = jumpFrom(&doc.state.model.sheets.items[si], end[0], end[1], dir - 4),
        8 => end[1] = 0,
        else => {},
    }
    sel.anchor = if (end[0] == sel.row and end[1] == sel.col) null else end;
    reveal_end = true;
}

/// The block's far corner moved by keys: the view scrolls to show it.
var reveal_end: bool = false;

/// Every cell chosen (Ctrl+A).
fn sheetSelectAll() void {
    commitDraft();
    doc.sheet_sel.row = 0;
    doc.sheet_sel.col = 0;
    doc.sheet_sel.anchor = .{ sheet_max_rows - 1, sheet_max_cols - 1 };
}

/// The block chosen, cut to the cells the sheet has (a whole column or
/// row chosen reaches far past them).
fn usedBlock(sh: *const layout.model.LegendSheet) ?layout.model.CellMerge {
    const g = sheetBlock(sh) orelse return null;
    if (g.row >= sh.gridRows() or g.col >= sh.gridCols()) return if (g.rows == 1 and g.cols == 1) g else null;
    var n = g;
    n.rows = @intCast(@min(g.rows, sh.gridRows() - g.row));
    n.cols = @intCast(@min(g.cols, sh.gridCols() - g.col));
    return n;
}

/// Copies the block chosen (Ctrl+C): its cells as written kept here, the
/// values shown on the clipboard, a row a line, cells split by tabs.
fn sheetCopy() void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    const g = usedBlock(sh) orelse return;
    const al = doc.state.gpa;
    for (clip.cells.items) |t| al.free(t);
    clip.cells.clearRetainingCapacity();
    clip.tsv.clearRetainingCapacity();
    clip.sheet = sh.id;
    clip.row = g.row;
    clip.col = g.col;
    clip.rows = g.rows;
    clip.cols = g.cols;
    for (g.row..g.row + g.rows) |r| {
        for (g.col..g.col + g.cols) |c| {
            const t = sh.gridCell(r, c);
            clip.cells.append(al, al.dupe(u8, t) catch "") catch return;
            var fb: [64]u8 = undefined;
            const shown = if (calc_.isFormula(t)) doc.state.model.sheetFormulaShown(si, r, c, &fb) orelse t else t;
            if (c > g.col) clip.tsv.append(al, '\t') catch {};
            for (shown) |ch| clip.tsv.append(al, if (ch == '\t' or ch == '\n') ' ' else ch) catch {};
        }
        clip.tsv.append(al, '\n') catch {};
    }
    dvui.clipboardTextSet(clip.tsv.items);
    doc.state.status = "Copied. ";
}

/// Copies the block chosen and empties it (Ctrl+X).
fn sheetCut() void {
    sheetCopy();
    sheetClear();
}

/// Pastes at the selected cell (Ctrl+V): what was copied here as written,
/// formulas' addresses moved by as far as it moved; else the clipboard's
/// text, a row a line, cells split by tabs. One step.
fn sheetPaste() void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    if (doc.state.model.sheets.items[si].readOnly()) return startEdit(null);
    commitDraft();
    const a = dvui.currentWindow().arena();
    const r0 = doc.sheet_sel.row;
    const c0 = doc.sheet_sel.col;
    var b: SheetBlock = .init(a);
    const text = dvui.clipboardText();
    if (clip.cells.items.len > 0 and std.mem.eql(u8, std.mem.trimEnd(u8, text, "\r\n"), std.mem.trimEnd(u8, clip.tsv.items, "\n"))) {
        const dr = @as(i64, @intCast(r0)) - @as(i64, @intCast(clip.row));
        const dc = @as(i64, @intCast(c0)) - @as(i64, @intCast(clip.col));
        for (0..clip.rows) |r| for (0..clip.cols) |c| {
            const t = calc_.shiftRefs(a, clip.cells.items[r * clip.cols + c], dr, dc) catch return;
            b.setCell(r0 + r, c0 + c, t) catch return;
        };
        doc.sheet_sel.anchor = .{ r0 + clip.rows - 1, c0 + clip.cols - 1 };
    } else {
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\r\n"), '\n');
        var r: usize = 0;
        var wide: usize = 1;
        while (lines.next()) |ln| : (r += 1) {
            var cells = std.mem.splitScalar(u8, std.mem.trimEnd(u8, ln, "\r"), '\t');
            var c: usize = 0;
            while (cells.next()) |t| : (c += 1) b.setCell(r0 + r, c0 + c, a.dupe(u8, t) catch return) catch return;
            wide = @max(wide, c);
        }
        if (r > 1 or wide > 1) doc.sheet_sel.anchor = .{ r0 + r - 1, c0 + wide - 1 };
    }
    commitBlock(id, &b, null) catch {};
}

/// Fills the block chosen from its first row down (0, Ctrl+D) or its
/// first column right (1, Ctrl+R): formulas' addresses moved. A single
/// cell takes the cell above it, or left of it.
pub fn sheetFill(how: i32) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    commitDraft();
    var g = sheetBlock(sh) orelse return;
    if (g.rows >= sheet_max_rows) g.rows = @intCast(sh.gridRows() -| g.row);
    if (g.cols >= sheet_max_cols) g.cols = @intCast(sh.gridCols() -| g.col);
    const a = dvui.currentWindow().arena();
    var b: SheetBlock = .init(a);
    if (how == 0) {
        const single = g.rows == 1;
        if (single and g.row == 0) return;
        const from = if (single) g.row - 1 else g.row;
        for (g.col..g.col + g.cols) |c| for (from + 1..g.row + g.rows) |r| {
            b.setCell(r, c, calc_.shiftRefs(a, sh.gridCell(from, c), @intCast(r - from), 0) catch return) catch return;
        };
    } else {
        const single = g.cols == 1;
        if (single and g.col == 0) return;
        const from = if (single) g.col - 1 else g.col;
        for (g.row..g.row + g.rows) |r| for (from + 1..g.col + g.cols) |c| {
            b.setCell(r, c, calc_.shiftRefs(a, sh.gridCell(r, from), 0, @intCast(c - from)) catch return) catch return;
        };
    }
    commitBlock(id, &b, null) catch {};
}

/// The fill handle dragged from the block chosen to cell `to` (down or
/// right of it): each line of the block carried on: numbers (two or more,
/// no formulas) as a series of the same step, anything else copied over
/// and over, formulas' addresses moved.
fn fillTo(to: [2]usize) void {
    const id = doc.sheet_sel.sheet;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    if (sh.readOnly()) return;
    const g = sheetBlock(sh) orelse return;
    const down = to[0] >= g.row + g.rows;
    const right = !down and to[1] >= g.col + g.cols;
    if (!down and !right) return;
    const a = dvui.currentWindow().arena();
    var b: SheetBlock = .init(a);
    const n = if (down) g.rows else g.cols;
    const lines = if (down) g.cols else g.rows;
    const end = if (down) to[0] + 1 - g.row else to[1] + 1 - g.col;
    for (0..lines) |li| {
        const at = struct {
            fn f(gg: layout.model.CellMerge, dn: bool, l: usize, k: usize) [2]usize {
                return if (dn) .{ gg.row + k, gg.col + l } else .{ gg.row + l, gg.col + k };
            }
        }.f;
        // A series: two or more numbers, nothing else.
        var xs: [64]f64 = undefined;
        var series = n >= 2 and n <= xs.len;
        if (series) for (0..n) |k| {
            const p = at(g, down, li, k);
            xs[k] = std.fmt.parseFloat(f64, std.mem.trim(u8, sh.gridCell(p[0], p[1]), " ")) catch {
                series = false;
                break;
            };
        };
        const step = if (series) (xs[n - 1] - xs[0]) / @as(f64, @floatFromInt(n - 1)) else 0;
        for (n..end) |k| {
            const p = at(g, down, li, k);
            if (series) {
                const v = xs[n - 1] + step * @as(f64, @floatFromInt(k - n + 1));
                b.setCell(p[0], p[1], std.fmt.allocPrint(a, "{d}", .{@round(v * 1e9) / 1e9}) catch return) catch return;
            } else {
                const src = at(g, down, li, k % n);
                const t = calc_.shiftRefs(a, sh.gridCell(src[0], src[1]), @as(i64, @intCast(p[0])) - @as(i64, @intCast(src[0])), @as(i64, @intCast(p[1])) - @as(i64, @intCast(src[1]))) catch return;
                b.setCell(p[0], p[1], t) catch return;
            }
        }
    }
    commitBlock(id, &b, null) catch {};
    doc.sheet_sel.anchor = if (down) .{ to[0], g.col + g.cols - 1 } else .{ g.row + g.rows - 1, to[1] };
    doc.sheet_sel.row = g.row;
    doc.sheet_sel.col = g.col;
}

/// The sheet's columns and rows as drawn: their widths and heights (the
/// style's `width` and `height`, else the defaults), in interface units.
const Geo = struct {
    sh: *const layout.model.LegendSheet,
    def_w: f32,
    def_h: f32,
    /// Rows with a height of their own, by row, in order.
    tall: []const Tall,

    const Tall = struct { row: usize, h: f32 };

    fn make(a: std.mem.Allocator, sh: *const layout.model.LegendSheet, def_h: f32) Geo {
        var g: Geo = .{ .sh = sh, .def_w = default_col_pt * px_per_pt, .def_h = def_h, .tall = &.{} };
        var list: std.ArrayList(Tall) = .empty;
        for (sh.style.props.items) |p| {
            if (!std.mem.eql(u8, p.key, "height")) continue;
            if (p.target.rows == 0 or p.target.rows > 10_000) {
                if (sh.style.height(p.target.row)) |h| g.def_h = @round(h * px_per_pt);
                continue;
            }
            for (p.target.row..p.target.row + p.target.rows) |r| {
                const h = @round((sh.style.height(r) orelse continue) * px_per_pt);
                for (list.items) |*t| if (t.row == r) {
                    t.h = h;
                    break;
                } else list.append(a, .{ .row = r, .h = h }) catch {};
            }
        }
        std.mem.sort(Tall, list.items, {}, struct {
            fn lt(_: void, x: Tall, y: Tall) bool {
                return x.row < y.row;
            }
        }.lt);
        g.tall = list.items;
        return g;
    }

    fn colW(g: *const Geo, c: usize) f32 {
        // Whole units, so rules fall on pixels alike.
        return @round(if (g.sh.style.width(c)) |w| w * px_per_pt else g.def_w);
    }

    fn rowH(g: *const Geo, r: usize) f32 {
        for (g.tall) |t| if (t.row == r) return t.h;
        return g.def_h;
    }

    /// Where column `c` starts, from column A's left.
    fn colX(g: *const Geo, c: usize) f32 {
        if (g.sh.style.props.items.len == 0) return @as(f32, @floatFromInt(c)) * @round(g.def_w);
        var x: f32 = 0;
        for (0..c) |k| x += g.colW(k);
        return x;
    }

    /// Where row `r` starts, from row 1's top.
    fn rowY(g: *const Geo, r: usize) f32 {
        var y = @as(f32, @floatFromInt(r)) * g.def_h;
        for (g.tall) |t| {
            if (t.row >= r) break;
            y += t.h - g.def_h;
        }
        return y;
    }

    fn colAt(g: *const Geo, x: f32) usize {
        var at: f32 = 0;
        var c: usize = 0;
        while (c + 1 < sheet_max_cols) : (c += 1) {
            at += g.colW(c);
            if (x < at) return c;
        }
        return c;
    }

    fn rowAt(g: *const Geo, y: f32) usize {
        var r: usize = @intFromFloat(@max(0, y / g.def_h));
        r = @min(r, sheet_max_rows - 1);
        while (r > 0 and g.rowY(r) > y) r -= 1;
        while (r + 1 < sheet_max_rows and g.rowY(r + 1) <= y) r += 1;
        return r;
    }
};

/// A text drawn in physical rect `r` (scale `s`), `gxv` across it (0
/// left, 1 right), centred up and down, clipped to `clip`.
fn drawText(font: dvui.Font, t: []const u8, r: dvui.Rect.Physical, s: f32, gxv: f32, clip_r: dvui.Rect.Physical, color: dvui.Color) void {
    if (t.len == 0) return;
    const size = font.textSize(t);
    const pad = 4 * s;
    const x = r.x + pad + (r.w - 2 * pad - size.w * s) * gxv;
    const prev = dvui.clip(clip_r);
    defer dvui.clipSet(prev);
    dvui.renderText(.{ .font = font, .text = t, .rs = .{ .r = r, .s = s }, .p = .{ .x = x, .y = r.y + (r.h - size.h * s) / 2 }, .color = color }) catch {};
}

fn line(x0: f32, y0: f32, x1: f32, y1: f32, w: f32, color: dvui.Color) void {
    dvui.Path.stroke(.{ .points = &.{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y1 } } }, .{ .thickness = w, .color = .{ .color = color } });
}

fn ring(r: dvui.Rect.Physical, w: f32, color: dvui.Color) void {
    const x0 = r.x + w / 2;
    const y0 = r.y + w / 2;
    const x1 = r.x + r.w - w / 2;
    const y1 = r.y + r.h - w / 2;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } } }, .{ .thickness = w, .color = .{ .color = color }, .closed = true });
}

/// A block's address as the name box shows it: `B2`, or `A3:B4`.
fn blockName(a: std.mem.Allocator, g: layout.model.CellMerge) []const u8 {
    const c0 = layout.model.Model.columnLetters(a, g.col) catch "";
    if (g.rows == 1 and g.cols == 1) return std.fmt.allocPrint(a, "{s}{d}", .{ c0, g.row + 1 }) catch "";
    const c1 = layout.model.Model.columnLetters(a, @min(g.col + g.cols - 1, sheet_max_cols - 1)) catch "";
    return std.fmt.allocPrint(a, "{s}{d}:{s}{d}", .{ c0, g.row + 1, c1, @min(g.row + g.rows, sheet_max_rows) }) catch "";
}

/// An address typed in the name box (`C7`, `a1`), as grid row and column.
fn parseAddress(text: []const u8) ?[2]usize {
    var buf: [16]u8 = undefined;
    const t = std.mem.trim(u8, text, " ");
    if (t.len == 0 or t.len > buf.len) return null;
    for (t, 0..) |ch, i| buf[i] = std.ascii.toUpper(ch);
    const u = buf[0..t.len];
    var i: usize = 0;
    var col: usize = 0;
    while (i < u.len and std.ascii.isUpper(u[i])) : (i += 1) col = col * 26 + (u[i] - 'A' + 1);
    if (i == 0 or i > 3 or i == u.len) return null;
    const row = std.fmt.parseInt(usize, u[i..], 10) catch return null;
    if (row < 1 or row > sheet_max_rows or col > sheet_max_cols) return null;
    return .{ row - 1, col - 1 };
}

/// The name box and the input line over the grid.
fn formulaBar(id: layout.model.ObjectId, sh: *const layout.model.LegendSheet, cell_font: dvui.Font, v: u8) void {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = app.colors.paper }, .border = .{ .h = 1 }, .color_border = .{ .color = app.colors.edge.opacity(0.3) }, .padding = .all(2) });
    defer bar.deinit();
    const a = dvui.currentWindow().arena();
    const name = if (sheetBlock(sh)) |g| blockName(a, g) else "";
    {
        var te = dvui.textEntry(@src(), .{}, .{ .min_size_content = .{ .w = 110 }, .max_size_content = .width(110), .font = cell_font, .id_extra = v });
        defer te.deinit();
        if (dvui.focusedWidgetId() != te.data().id and !std.mem.eql(u8, te.textGet(), name)) te.textSet(name, false);
        if (te.enter_pressed) {
            if (parseAddress(te.textGet())) |p| {
                commitDraft();
                doc.sheet_sel = .{ .sheet = id, .row = p[0], .col = p[1] };
                sheet_reveal = true;
                sheet_focus_for = 0;
                app.view_to_activate = v;
            } else app.tell("Type a cell's address: a column's letters and a row's number (C7). ");
        }
    }
    dvui.labelNoFmt(@src(), "fx", .{}, .{ .font = cell_font.withWeight(.bold), .gravity_y = 0.5, .padding = .{ .x = 8, .w = 8 }, .color_text = .{ .color = app.colors.ink.opacity(0.5) } });
    const shown = if (draft) |*d| d.text() else selText(sh);
    var te = dvui.textEntry(@src(), .{}, .{ .expand = .horizontal, .font = cell_font, .id_extra = v });
    defer te.deinit();
    sheet_line_id = te.data().id;
    const mine = dvui.focusedWidgetId() == te.data().id;
    if (mine and te.text_changed) {
        if (draft == null) {
            startEdit(null);
            sheet_focus_for = sheet_line_focus;
        }
        if (draft) |*d| d.set(te.textGet());
    } else if (!std.mem.eql(u8, te.textGet(), shown)) te.textSet(shown, false);
    if (mine) app.view_to_activate = v;
}

/// `sheet_focus_for` while the input line has the keyboard.
const sheet_line_focus: u64 = std.math.maxInt(u64) - 1;

pub fn sheetView(v: u8) void {
    const id: layout.model.ObjectId = @fromBackingInt(@intCast(app.vl.views[v].target));
    const si = doc.state.model.sheetIndex(id) orelse return;
    const active = v == app.vl.active;
    if (!active) sheet_focus_for = 0;
    if (doc.sheet_sel.sheet != id) {
        doc.sheet_sel = .{ .sheet = id };
        cancelDraft();
    }
    if (draft) |d| if (d.sheet != id) cancelDraft();
    var outer = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .background = true, .color_fill = .{ .color = app.colors.paper }, .id_extra = v });
    defer outer.deinit();
    // A press activates it.
    if (!active) for (dvui.events()) |*e| {
        if (!dvui.eventMatchSimple(e, outer.data())) continue;
        if (e.evt == .mouse and e.evt.mouse.action == .press) app.view_to_activate = v;
    };
    const m = &doc.state.model;
    const a = dvui.currentWindow().arena();
    // A key chosen elsewhere (on the canvas): its row.
    if (doc.state.context.key() != sheet_seen_ctx) {
        sheet_seen_ctx = doc.state.context.key();
        if (doc.state.context == .tile) {
            const t = doc.state.context.tile;
            const sh0 = m.sheets.items[si];
            for (sh0.dataRows(), 0..) |_, r| {
                const key = sheetRowKey(si, r) orelse continue;
                var near: std.ArrayList(TileId) = .empty;
                m.companions(a, key, &near) catch continue;
                if (std.mem.indexOfScalar(TileId, near.items, t) != null) {
                    commitDraft();
                    doc.sheet_sel.row = r + 1;
                    doc.sheet_sel.anchor = null;
                    sheet_reveal = true;
                    break;
                }
            }
        }
    }
    const cell_font = ghost_pane.fieldFont();
    formulaBar(id, &m.sheets.items[si], cell_font, v);
    var grid = dvui.box(@src(), .{}, .{ .expand = .both, .background = true, .color_fill = .{ .color = cell_fill }, .id_extra = v });
    defer grid.deinit();
    // Its keys, while it, its cell's editor or the input line has the
    // keyboard (not a dialog's field, a menu or a pane's): mode `sheet`
    // showing, `sheet.edit` editing.
    const focused = dvui.focusedWidgetId();
    const in_editor = (if (sheet_editor_id) |eid| focused == eid else false) or (if (sheet_line_id) |lid| focused == lid else false);
    const on_sheet = focused == grid.data().id;
    if (active and draft == null and sheet_focus_for != sheet_display_focus and !(if (sheet_line_id) |lid| focused == lid else false)) {
        // The keyboard, once (not every frame, which would take it from
        // a menu or a field elsewhere).
        sheet_focus_for = sheet_display_focus;
        dvui.focusWidget(grid.data().id, null, null);
    }
    if (active and on_sheet and draft == null) dvui.wantTextInput(grid.data().contentRectScale().r.toNatural());
    if (active and (in_editor or on_sheet)) for (dvui.events()) |*e| {
        if (e.handled) continue;
        if (on_sheet and draft == null and e.evt == .text and e.target_widgetId == grid.data().id) {
            switch (e.evt.text.action) {
                .value => |tv| if (tv.txt.len > 0) {
                    e.handle(@src(), grid.data());
                    sheetEditWith(tv.txt);
                    dvui.refresh(null, @src(), grid.data().id);
                },
                else => {},
            }
            continue;
        }
        const inv = keymap.match1(e, if (draft != null) kmode("sheet.edit") else kmode("sheet")) orelse continue;
        const act = inv.action;
        if (act == kact("sheet.move")) {
            sheetMove(inv.arg);
        } else if (act == kact("sheet.jump")) {
            sheetMove(20 + inv.arg);
        } else if (act == kact("sheet.extend")) {
            sheetExtend(inv.arg);
        } else if (act == kact("sheet.edit.arrow")) {
            // Left and Right: the caret's, unless the edit began by
            // typing over the cell.
            if (draft == null or !draft.?.typed) continue;
            sheetMove(inv.arg);
        } else if (act == kact("sheet.merge")) {
            sheetMerge(inv.arg);
        } else if (act == kact("sheet.clear")) {
            sheetClear();
            if (inv.arg == 1) startEdit("");
        } else if (act == kact("sheet.edit")) {
            startEdit(null);
        } else if (act == kact("sheet.edit.leave")) {
            cancelDraft();
        } else if (act == kact("sheet.copy")) {
            sheetCopy();
        } else if (act == kact("sheet.cut")) {
            sheetCut();
        } else if (act == kact("sheet.paste")) {
            sheetPaste();
        } else if (act == kact("sheet.fill")) {
            sheetFill(inv.arg);
        } else if (act == kact("sheet.select-all")) {
            sheetSelectAll();
        } else continue;
        e.handle(@src(), grid.data());
        dvui.refresh(null, @src(), grid.data().id);
    };
    // The sheet as it is after the keys' edits.
    const sh = &m.sheets.items[si];
    var bad_rows: std.ArrayList(usize) = .empty;
    var bad_cols: std.ArrayList(usize) = .empty;
    m.sheetProblems(a, id, &bad_rows, &bad_cols) catch {};
    const addr_font = cell_font.larger(-1);
    const geo = Geo.make(a, sh, @round(cell_font.lineHeight() + 6));
    const head_h = addr_font.lineHeight() + 6;
    const addr_w = @max(40, addr_font.textSize("100000").w + 10);
    // The part overlays (the expression bar, pinned panes) leave clear.
    var rs = grid.data().contentRectScale();
    const s = rs.s;
    {
        const ins = app.overlayInsets();
        rs.r.x += ins.left * s;
        rs.r.w = @max(0, rs.r.w - (ins.left + ins.right) * s);
        rs.r.h = @max(0, rs.r.h - ins.bottom * s);
    }
    // Scroll bars along the right and the bottom.
    const bar_w: f32 = 12;
    const area_w = rs.r.w / s - addr_w - bar_w;
    const area_h = rs.r.h / s - head_h - bar_w;
    // Scrolled by the wheel and to the selection; kept per view.
    const scroll = dvui.dataGetPtrDefault(null, grid.data().id, "scroll", [2]f32, .{ 0, 0 });
    if ((sheet_reveal or reveal_end) and active) {
        const at: [2]usize = if (reveal_end and !sheet_reveal) doc.sheet_sel.anchor orelse .{ doc.sheet_sel.row, doc.sheet_sel.col } else .{ doc.sheet_sel.row, doc.sheet_sel.col };
        sheet_reveal = false;
        reveal_end = false;
        const x0 = geo.colX(@min(at[1], sheet_max_cols - 1));
        const x1 = x0 + geo.colW(at[1]);
        const y0 = geo.rowY(@min(at[0], sheet_max_rows - 1));
        const y1 = y0 + geo.rowH(at[0]);
        if (x0 < scroll[0]) scroll[0] = x0 else if (x1 > scroll[0] + area_w) scroll[0] = @min(x0, x1 - area_w);
        if (y0 < scroll[1]) scroll[1] = y0 else if (y1 > scroll[1] + area_h) scroll[1] = @min(y0, y1 - area_h);
    }
    page_rows = @max(1, @as(usize, @intFromFloat(area_h / geo.def_h)) -| 1);
    // Physical places: the cells' area starts right of the row numbers
    // and under the column letters.
    const ox = rs.r.x + addr_w * s;
    const oy = rs.r.y + head_h * s;
    const cells_clip: dvui.Rect.Physical = .{ .x = ox, .y = oy, .w = @max(0, area_w * s), .h = @max(0, area_h * s) };
    // How far the bars reach: the cells used, the selection, and a view
    // beyond (the cells go on past them).
    const used = lastUsed(sh);
    const ext = [2]f32{
        @max(geo.colX(@min(@max(used[1], doc.sheet_sel.col) + 1, sheet_max_cols)), scroll[0] + area_w) + area_w,
        @max(geo.rowY(@min(@max(used[0], doc.sheet_sel.row) + 1, sheet_max_rows)), scroll[1] + area_h) + area_h,
    };
    const bars = [2]struct { track: dvui.Rect.Physical, thumb: dvui.Rect.Physical }{
        blk: {
            const tr: dvui.Rect.Physical = .{ .x = ox, .y = oy + area_h * s, .w = area_w * s, .h = bar_w * s };
            const tw = @max(20 * s, tr.w * area_w / ext[0]);
            break :blk .{ .track = tr, .thumb = .{ .x = tr.x + (tr.w - tw) * @min(1, scroll[0] / @max(1, ext[0] - area_w)), .y = tr.y + 2 * s, .w = tw, .h = tr.h - 4 * s } };
        },
        blk: {
            const tr: dvui.Rect.Physical = .{ .x = ox + area_w * s, .y = oy, .w = bar_w * s, .h = area_h * s };
            const th = @max(20 * s, tr.h * area_h / ext[1]);
            break :blk .{ .track = tr, .thumb = .{ .x = tr.x + 2 * s, .y = tr.y + (tr.h - th) * @min(1, scroll[1] / @max(1, ext[1] - area_h)), .w = tr.w - 4 * s, .h = th } };
        },
    };
    const c_first = geo.colAt(scroll[0]);
    const r_first = geo.rowAt(scroll[1]);
    var c_last = c_first;
    while (c_last + 1 < sheet_max_cols and geo.colX(c_last + 1) < scroll[0] + area_w) c_last += 1;
    var r_last = r_first;
    while (r_last + 1 < sheet_max_rows and geo.rowY(r_last + 1) < scroll[1] + area_h) r_last += 1;
    const cellRect = struct {
        fn f(gg: *const Geo, sc: [2]f32, x: f32, y: f32, sl: f32, r: usize, c: usize, rows: usize, cols: usize) dvui.Rect.Physical {
            const x0 = gg.colX(c);
            const y0 = gg.rowY(r);
            return .{ .x = x + (x0 - sc[0]) * sl, .y = y + (y0 - sc[1]) * sl, .w = (gg.colX(c + cols) - x0) * sl, .h = (gg.rowY(r + rows) - y0) * sl };
        }
    }.f;
    const block = sheetBlock(sh);
    const many = if (block) |b| b.rows * b.cols > 1 and !(if (sh.mergeAt(b.row, b.col)) |g| std.meta.eql(g, b) else false) else false;
    const shown_col: ?usize = if (sh.texts and sh.columnCount() > 0) @min(sh.shown, sh.columnCount() - 1) + 1 else null;
    const focus = dvui.themeGet().focus;

    // The pointer: choosing, dragging the fill handle, sizing columns and
    // rows, the wheel.
    const handle_r: ?dvui.Rect.Physical = if (block) |b| blk: {
        const br = cellRect(&geo, scroll.*, ox, oy, s, b.row, b.col, @min(b.rows, sheet_max_rows - b.row), @min(b.cols, sheet_max_cols - b.col));
        break :blk .{ .x = br.x + br.w - 3.5 * s, .y = br.y + br.h - 3.5 * s, .w = 7 * s, .h = 7 * s };
    } else null;
    const editor_r: ?dvui.Rect.Physical = if (draft) |d| if (d.sheet == id and sheet_focus_for != sheet_line_focus) cellRect(&geo, scroll.*, ox, oy, s, d.row, d.col, 1, 1) else null else null;
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .mouse) continue;
        const me = e.evt.mouse;
        const captured = dvui.captured(grid.data().id);
        if (!captured and !dvui.eventMatchSimple(e, grid.data())) continue;
        if (editor_r) |er| if (er.contains(me.p) and !captured) continue;
        const px = (me.p.x - ox) / s + scroll[0];
        const py = (me.p.y - oy) / s + scroll[1];
        const in_top = me.p.y < oy;
        const in_left = me.p.x < ox;
        // A column's or row's edge within 4 units.
        const col_edge: ?usize = if (in_top and !in_left) blk: {
            const c = geo.colAt(px);
            if (geo.colX(c + 1) - px < 4) break :blk c;
            if (c > 0 and px - geo.colX(c) < 4) break :blk c - 1;
            break :blk null;
        } else null;
        const row_edge: ?usize = if (in_left and !in_top) blk: {
            const r = geo.rowAt(py);
            if (geo.rowY(r + 1) - py < 3) break :blk r;
            if (r > 0 and py - geo.rowY(r) < 3) break :blk r - 1;
            break :blk null;
        } else null;
        const on_handle = if (handle_r) |h| h.contains(me.p) else false;
        const on_bar: ?u1 = if (bars[0].track.contains(me.p)) 0 else if (bars[1].track.contains(me.p)) 1 else null;
        switch (me.action) {
            .position => {
                if (col_edge != null or press == .col_size) dvui.cursorSet(.arrow_w_e) else if (row_edge != null or press == .row_size) dvui.cursorSet(.arrow_n_s) else if (on_handle or press == .fill) dvui.cursorSet(.crosshair);
            },
            .wheel_y => |dy| {
                e.handle(@src(), grid.data());
                if (me.mod.shift()) scroll[0] = @max(0, scroll[0] - dy) else scroll[1] = @max(0, scroll[1] - dy);
                dvui.refresh(null, @src(), grid.data().id);
            },
            .wheel_x => |dx| {
                e.handle(@src(), grid.data());
                scroll[0] = @max(0, scroll[0] - dx);
                dvui.refresh(null, @src(), grid.data().id);
            },
            .press => if (me.button.pointer()) {
                e.handle(@src(), grid.data());
                app.view_to_activate = v;
                dvui.focusWidget(grid.data().id, null, e.num);
                // The keyboard taken again next frame too (a press may
                // leave it elsewhere).
                sheet_focus_for = 0;
                const shift = me.mod.shift();
                const r = @min(geo.rowAt(py), sheet_max_rows - 1);
                const c = @min(geo.colAt(px), sheet_max_cols - 1);
                if (on_bar) |ax| {
                    // A thumb dragged; the track pressed: a page that way.
                    const b = bars[ax];
                    const p = if (ax == 0) me.p.x else me.p.y;
                    const t0 = if (ax == 0) b.thumb.x else b.thumb.y;
                    const t1 = t0 + (if (ax == 0) b.thumb.w else b.thumb.h);
                    const page = if (ax == 0) area_w else area_h;
                    if (p < t0) scroll[ax] = @max(0, scroll[ax] - page) else if (p > t1) scroll[ax] += page else press = .{ .bar = .{ .axis = ax, .at = scroll[ax], .from = p } };
                } else if (col_edge) |ce| {
                    press = .{ .col_size = .{ .col = ce, .w = geo.colW(ce), .x = me.p.x } };
                } else if (row_edge) |re| {
                    press = .{ .row_size = .{ .row = re, .h = geo.rowH(re), .y = me.p.y } };
                } else if (on_handle and !sh.readOnly()) {
                    commitDraft();
                    press = .{ .fill = .{ r, c } };
                } else if (in_top and in_left) {
                    sheetSelectAll();
                } else if (in_top) {
                    // A column's letter: the whole column.
                    commitDraft();
                    if (shift and doc.sheet_sel.sheet == id and doc.sheet_sel.anchor != null) {
                        doc.sheet_sel.anchor = .{ sheet_max_rows - 1, c };
                    } else {
                        doc.sheet_sel = .{ .sheet = id, .row = 0, .col = c, .anchor = .{ sheet_max_rows - 1, c } };
                    }
                } else if (in_left) {
                    commitDraft();
                    if (shift and doc.sheet_sel.sheet == id and doc.sheet_sel.anchor != null) {
                        doc.sheet_sel.anchor = .{ r, sheet_max_cols - 1 };
                    } else {
                        doc.sheet_sel = .{ .sheet = id, .row = r, .col = 0, .anchor = .{ r, sheet_max_cols - 1 } };
                    }
                } else if (shift and doc.sheet_sel.sheet == id) {
                    commitDraft();
                    doc.sheet_sel.anchor = .{ r, c };
                } else {
                    const g = sh.mergeAt(r, c);
                    const rr = if (g) |gg| gg.row else r;
                    const cc = if (g) |gg| gg.col else c;
                    if (doc.sheet_sel.row == rr and doc.sheet_sel.col == cc and doc.sheet_sel.anchor == null and draft == null) {
                        // A click on the chosen cell edits it.
                        startEdit(null);
                    } else {
                        commitDraft();
                        doc.sheet_sel = .{ .sheet = id, .row = rr, .col = cc };
                        tab_col = null;
                        sheetSelectKey(si);
                        press = .select;
                    }
                }
                if (press != .none) dvui.captureMouse(grid.data(), e.num);
                dvui.refresh(null, @src(), grid.data().id);
            },
            .motion => if (captured) {
                e.handle(@src(), grid.data());
                const r = @min(geo.rowAt(@max(0, py)), sheet_max_rows - 1);
                const c = @min(geo.colAt(@max(0, px)), sheet_max_cols - 1);
                switch (press) {
                    .select => doc.sheet_sel.anchor = if (r == doc.sheet_sel.row and c == doc.sheet_sel.col) null else .{ r, c },
                    .fill => press = .{ .fill = .{ r, c } },
                    .col_size => |cs| {
                        const w = @max(8, cs.w + (me.p.x - cs.x) / s);
                        setStyleKeyed(id, .{ .col = @intCast(cs.col), .cols = 1 }, "width", w / px_per_pt, .{ "sheet width", @backingInt(id), cs.col });
                    },
                    .row_size => |rz| {
                        const h = @max(8, rz.h + (me.p.y - rz.y) / s);
                        setStyleKeyed(id, .{ .row = @intCast(rz.row), .rows = 1 }, "height", h / px_per_pt, .{ "sheet height", @backingInt(id), rz.row });
                    },
                    .bar => |b| {
                        const p = if (b.axis == 0) me.p.x else me.p.y;
                        const tr = bars[b.axis].track;
                        const len = if (b.axis == 0) tr.w - bars[0].thumb.w else tr.h - bars[1].thumb.h;
                        const page = if (b.axis == 0) area_w else area_h;
                        scroll[b.axis] = @max(0, b.at + (p - b.from) / @max(1, len) * (ext[b.axis] - page));
                    },
                    .none => {},
                }
                dvui.refresh(null, @src(), grid.data().id);
            },
            .release => if (captured) {
                e.handle(@src(), grid.data());
                switch (press) {
                    .fill => |to| fillTo(to),
                    else => {},
                }
                press = .none;
                dvui.captureMouse(null, e.num);
                dvui.refresh(null, @src(), grid.data().id);
            },
            else => {},
        }
    }
    const blk = sheetBlock(sh);

    // Cells: fills and rules first, then their content over them (text
    // runs on over empty cells right of it), merges, the selection, and
    // the column letters and row numbers last, over all.
    {
        const prev = dvui.clip(cells_clip);
        defer dvui.clipSet(prev);
        for (r_first..r_last + 1) |r| for (c_first..c_last + 1) |c| {
            const cr = cellRect(&geo, scroll.*, ox, oy, s, r, c, 1, 1);
            const look = cellLook(sh, r, c);
            const is_shown = if (shown_col) |sc| c == sc else false;
            const fill = if (is_shown) cell_fill.lerp(focus, if (r == 0) 0.3 else 0.06) else look.fill orelse cell_fill;
            cr.fill(.{}, .{ .color = .{ .color = fill } });
            line(cr.x + cr.w, cr.y, cr.x + cr.w, cr.y + cr.h, s, cell_rule);
            line(cr.x, cr.y + cr.h, cr.x + cr.w, cr.y + cr.h, s, cell_rule);
        };
        // Content.
        for (r_first..r_last + 1) |r| {
            const dr = r -| 1;
            const missing = r > 0 and r < sh.gridRows() and std.mem.indexOfScalar(usize, bad_rows.items, dr) != null and !app.interfaceRow(sh.gridCell(r, 0));
            for (c_first..c_last + 1) |c| {
                if (sh.mergeAt(r, c) != null) continue;
                if (draft) |d| if (d.row == r and d.col == c and editor_r != null) continue;
                const text = sh.gridCell(r, c);
                if (text.len == 0) continue;
                const cr = cellRect(&geo, scroll.*, ox, oy, s, r, c, 1, 1);
                const look = cellLook(sh, r, c);
                const font = if (look.bold) cell_font.withWeight(.bold) else cell_font;
                const unused = r == 0 and c > 0 and std.mem.indexOfScalar(usize, bad_cols.items, c - 1) != null;
                const ink: dvui.Color = if ((c == 0 and missing) or unused) app.colors.overflow else look.ink orelse cell_ink;
                cellContent(si, sh, r, c, text, cr, s, font, look, ink, &geo, scroll.*, ox, oy, c_last, cell_font);
            }
        }
        // Merges: their block filled over the cells' rules, their first
        // cell's content in it.
        for (sh.merges.items) |g| {
            if (g.row > r_last or g.row + g.rows <= r_first or g.col > c_last or g.col + g.cols <= c_first) continue;
            const rr = cellRect(&geo, scroll.*, ox, oy, s, g.row, g.col, g.rows, g.cols);
            const look = cellLook(sh, g.row, g.col);
            rr.fill(.{}, .{ .color = .{ .color = look.fill orelse cell_fill } });
            line(rr.x + rr.w, rr.y, rr.x + rr.w, rr.y + rr.h, s, cell_rule);
            line(rr.x, rr.y + rr.h, rr.x + rr.w, rr.y + rr.h, s, cell_rule);
            if (draft) |d| if (d.row == g.row and d.col == g.col and editor_r != null) continue;
            const font = if (look.bold) cell_font.withWeight(.bold) else cell_font;
            cellContent(si, sh, g.row, g.col, sh.gridCell(g.row, g.col), rr, s, font, look, look.ink orelse cell_ink, null, scroll.*, ox, oy, c_last, cell_font);
        }
        // The selection: a block shaded, the chosen cell ringed, the fill
        // handle at the block's corner.
        if (blk) |b| {
            const br = cellRect(&geo, scroll.*, ox, oy, s, b.row, b.col, @min(b.rows, sheet_max_rows - b.row), @min(b.cols, sheet_max_cols - b.col));
            if (many) {
                br.fill(.{}, .{ .color = .{ .color = focus.opacity(if (active) 0.16 else 0.08) } });
                ring(br, s, focus.opacity(0.8));
            }
            const sel_g = sh.mergeAt(doc.sheet_sel.row, doc.sheet_sel.col);
            const cr = if (sel_g) |g| cellRect(&geo, scroll.*, ox, oy, s, g.row, g.col, g.rows, g.cols) else cellRect(&geo, scroll.*, ox, oy, s, doc.sheet_sel.row, doc.sheet_sel.col, 1, 1);
            ring(cr, 2 * s, if (active) focus else focus.opacity(0.5));
            if (!sh.readOnly()) {
                const hr: dvui.Rect.Physical = .{ .x = br.x + br.w - 3 * s, .y = br.y + br.h - 3 * s, .w = 6 * s, .h = 6 * s };
                hr.fill(.{}, .{ .color = .{ .color = focus } });
            }
        }
        // The fill handle being dragged: the cells it will fill outlined.
        if (press == .fill) if (blk) |b| {
            const to = press.fill;
            const down = to[0] >= b.row + b.rows;
            const rows = if (down) to[0] + 1 - b.row else b.rows;
            const cols = if (!down and to[1] >= b.col + b.cols) to[1] + 1 - b.col else b.cols;
            ring(cellRect(&geo, scroll.*, ox, oy, s, b.row, b.col, rows, cols), s, focus);
        };
    }
    // The column letters and row numbers, fixed while the cells scroll;
    // those of the selection lit.
    {
        const head_fill = app.colors.titlebar;
        const lit_fill = head_fill.lerp(focus, 0.3);
        const ink = app.colors.ink.opacity(0.7);
        const top: dvui.Rect.Physical = .{ .x = rs.r.x, .y = rs.r.y, .w = rs.r.w, .h = head_h * s };
        top.fill(.{}, .{ .color = .{ .color = head_fill } });
        {
            const prev = dvui.clip(.{ .x = ox, .y = rs.r.y, .w = cells_clip.w, .h = head_h * s });
            defer dvui.clipSet(prev);
            for (c_first..c_last + 1) |c| {
                const x0 = ox + (geo.colX(c) - scroll[0]) * s;
                const w = geo.colW(c) * s;
                const r: dvui.Rect.Physical = .{ .x = x0, .y = rs.r.y, .w = w, .h = head_h * s };
                const lit = if (blk) |b| c >= b.col and c < b.col + b.cols else false;
                if (lit) r.fill(.{}, .{ .color = .{ .color = lit_fill } });
                line(x0 + w, rs.r.y, x0 + w, rs.r.y + head_h * s, s, app.colors.edge.opacity(0.3));
                drawText(addr_font, layout.model.Model.columnLetters(a, c) catch "", r, s, 0.5, r, ink);
            }
        }
        const left: dvui.Rect.Physical = .{ .x = rs.r.x, .y = oy, .w = addr_w * s, .h = cells_clip.h };
        left.fill(.{}, .{ .color = .{ .color = head_fill } });
        {
            const prev = dvui.clip(left);
            defer dvui.clipSet(prev);
            for (r_first..r_last + 1) |r| {
                const y0 = oy + (geo.rowY(r) - scroll[1]) * s;
                const h = geo.rowH(r) * s;
                const rr: dvui.Rect.Physical = .{ .x = rs.r.x, .y = y0, .w = addr_w * s, .h = h };
                const lit = if (blk) |b| r >= b.row and r < b.row + b.rows else false;
                if (lit) rr.fill(.{}, .{ .color = .{ .color = lit_fill } });
                line(rs.r.x, y0 + h, rs.r.x + addr_w * s, y0 + h, s, app.colors.edge.opacity(0.3));
                var nb: [16]u8 = undefined;
                drawText(addr_font, std.fmt.bufPrint(&nb, "{d}", .{r + 1}) catch "", rr, s, 0.5, rr, ink);
            }
        }
        line(ox, rs.r.y, ox, rs.r.y + rs.r.h, s, app.colors.edge.opacity(0.4));
        line(rs.r.x, oy, rs.r.x + rs.r.w, oy, s, app.colors.edge.opacity(0.4));
    }
    // The scroll bars.
    for (bars) |b| {
        b.track.fill(.{}, .{ .color = .{ .color = app.colors.titlebar } });
        b.thumb.fill(.{}, .{ .color = .{ .color = app.colors.ink.opacity(if (press == .bar) 0.45 else 0.28) } });
    }
    // The editor, in the cell being edited.
    sheet_editor_id = null;
    if (editor_r) |er| {
        const d = &draft.?;
        const nat: dvui.Rect = .{ .x = (er.x - rs.r.x) / s, .y = (er.y - rs.r.y) / s, .w = @max(er.w / s, 40), .h = er.h / s };
        var te = dvui.textEntry(@src(), .{}, .{ .rect = nat, .font = cell_font, .id_extra = v, .margin = .{}, .padding = .{ .x = 3, .w = 3 }, .border = .all(2), .color_border = .{ .color = focus }, .background = true, .color_fill = .{ .color = dvui.Color.white } });
        defer te.deinit();
        sheet_editor_id = te.data().id;
        const here = (@as(u64, d.row) << 16) | d.col | (@as(u64, @backingInt(id)) << 32);
        if (sheet_focus_for != here) {
            sheet_focus_for = here;
            te.textSet(d.text(), false);
            dvui.focusWidget(te.data().id, null, null);
            te.textLayout.selection.moveCursor(te.len, false);
        } else if (te.text_changed) {
            d.set(te.textGet());
        } else if (!std.mem.eql(u8, te.textGet(), d.text())) te.textSet(d.text(), false);
    }
}

/// A cell's content drawn in its rect `cr`: a value (a number right, text
/// left; a formula's result; flagged when its column does not read it), a
/// colour's swatch, a legend's glyphics as the canvas sets them, or text,
/// which runs on over the empty cells right of it (`geo`; null for a
/// merged cell, kept within).
fn cellContent(si: usize, sh: *const layout.model.LegendSheet, r: usize, c: usize, text: []const u8, cr: dvui.Rect.Physical, s: f32, font: dvui.Font, look: Look, ink: dvui.Color, geo: ?*const Geo, scroll: [2]f32, ox: f32, oy: f32, c_last: usize, cell_font: dvui.Font) void {
    if (text.len == 0) return;
    if (sh.valueCell(r, c)) {
        const ms = sh.gridFormat(c);
        const ok = if (ms.kind == .reference) (c == 0 or r == 0 or !doc.state.model.cellBroken(si, r - 1, c - 1)) else ms.accepts(text);
        if (ms.kind == .colour) {
            if (layout.colour.parseNamed(text)) |cv| {
                const sw = cell_font.lineHeight() * s;
                const swr: dvui.Rect.Physical = .{ .x = cr.x + 4 * s, .y = cr.y + (cr.h - sw * 0.8) / 2, .w = sw * 1.6, .h = sw * 0.8 };
                swr.fill(.{}, .{ .color = .{ .color = style_props.screenColour(cv) } });
                const after: dvui.Rect.Physical = .{ .x = swr.x + swr.w + 2 * s, .y = cr.y, .w = @max(0, cr.x + cr.w - swr.x - swr.w - 2 * s), .h = cr.h };
                drawText(font, text, after, s, gx(look.al, 0), after, if (ok) ink else app.colors.overflow);
                return;
            }
        }
        var fb: [64]u8 = undefined;
        const shown = if (ms.kind == .reference or ms.kind == .colour) null else formulaShown(si, r, c, &fb);
        const fault = if (shown) |f| f.len > 0 and f[0] == '#' else false;
        var db: [64]u8 = undefined;
        const t = withDecimals(&db, shown orelse text, look.decimals);
        const right = numeric(ms, t);
        if (!right and geo != null) return spill(font, t, cr, s, look, if (ok and !fault) ink else app.colors.overflow, sh, r, c, geo.?, scroll, ox, oy, c_last);
        drawText(font, t, cr, s, gx(look.al, if (right) 1 else 0), cr, if (ok and !fault) ink else app.colors.overflow);
        return;
    }
    // A legend's markup, set as the canvas sets it (not a title, a name or
    // a data sheet's text).
    if (r > 0 and c > 0 and !sh.data) {
        const inner: dvui.Rect.Physical = .{ .x = cr.x + 4 * s, .y = cr.y, .w = @max(0, cr.w - 8 * s), .h = cr.h };
        const prev = dvui.clip(cr);
        defer dvui.clipSet(prev);
        if (drawCellMarkup(inner, 0, cell_font.lineHeight() * 0.55 * s, sheetCellStyle(si, r - 1, c), text, ink)) return;
    }
    var hb: [96]u8 = undefined;
    const is_shown = r == 0 and sh.texts and sh.columnCount() > 0 and c == @min(sh.shown, sh.columnCount() - 1) + 1;
    const label = if (is_shown) std.fmt.bufPrint(&hb, "{s} \u{2022} shown", .{text}) catch text else text;
    if (geo) |g| return spill(font, label, cr, s, look, ink, sh, r, c, g, scroll, ox, oy, c_last);
    drawText(font, label, cr, s, gx(look.al, 0), cr, ink);
}

/// Left-aligned text too wide for its cell runs on over the empty cells
/// right of it, as in a spreadsheet; it stops at one holding anything.
fn spill(font: dvui.Font, t: []const u8, cr: dvui.Rect.Physical, s: f32, look: Look, ink: dvui.Color, sh: *const layout.model.LegendSheet, r: usize, c: usize, geo: *const Geo, scroll: [2]f32, ox: f32, oy: f32, c_last: usize) void {
    _ = oy;
    var clip_r = cr;
    const al = look.al orelse .left;
    if (al == .left and font.textSize(t).w * s + 8 * s > cr.w) {
        var k = c + 1;
        while (k <= c_last + 1 and sh.gridCell(r, k).len == 0 and sh.mergeAt(r, k) == null) : (k += 1) {
            clip_r.w = ox + (geo.colX(k + 1) - scroll[0]) * s - cr.x;
            if (font.textSize(t).w * s + 8 * s <= clip_r.w) break;
        }
    }
    drawText(font, t, cr, s, gx(look.al, 0), clip_r, ink);
}

/// `key: value` (a size in points) on `t`, joined with the step before
/// under the same `key_parts` (one undo step for a drag).
fn setStyleKeyed(id: layout.model.ObjectId, t: sheet_style.Target, key: []const u8, pt: f32, key_parts: anytype) void {
    var b: SheetBlock = .init(dvui.currentWindow().arena());
    const v = std.fmt.allocPrint(dvui.currentWindow().arena(), "{d}", .{@round(pt * 10) / 10}) catch return;
    b.setStyle(t, key, v) catch return;
    commitBlock(id, &b, app.mergeKey(key_parts)) catch {};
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
    const plain = [_][]const u8{ "text", "length, mm", "angle, °", "number", "colour", "general" };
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
        .general => 5,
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
                5 => .{ .kind = .general },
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
    // The selection's data row (after row 1), for what rows link to.
    const dr = doc.sheet_sel.row -| 1;
    if (doc.sheet_sel.row == 0 or doc.sheet_sel.row > sh.dataRows().len) app.propText("Row", "{d}", .{doc.sheet_sel.row + 1}, 9701);
    if (doc.sheet_sel.row > 0 and dr < sh.dataRows().len) {
        const row = sh.dataRows()[dr];
        app.propText("Row", "{d}", .{doc.sheet_sel.row + 1}, 9701);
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
            const link = sheetRowLink(si, dr);
            if (link) |l| {
                const what = if (m.trackWithId(l) != null) "track" else "caption";
                app.propText("Linked to", "{s} {s}", .{ what, m.linkedName(l) orelse row.key() }, 9702);
            } else app.propText("Linked to", "nothing named {s}", .{row.key()}, 9702);
            if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
                const shown = doc.sheet_sel.col - 1 == @min(sh.shown, sh.columnCount() -| 1);
                app.propText("Language", "{s}{s}", .{ sh.title(doc.sheet_sel.col - 1), if (shown) " (shown)" else "" }, 9703);
            }
        } else if (sheetRowKey(si, dr)) |key| {
            const t = m.tileConst(key);
            app.propText("Tile", "{s} ({s})", .{ t.designator, m.prototypeOf(key).name }, 9702);
        } else app.propText("Tile", "none named {s} here", .{row.key()}, 9702);
        if (!sh.texts and !sh.data and doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
            const slot = sh.title(doc.sheet_sel.col - 1);
            app.propText("Slot", "{s}{s}", .{ slot, if (sheetCellTarget() == null) " (not on this key)" else "" }, 9703);
        }
    }
    if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount() and doc.sheet_sel.row <= sh.dataRows().len) cellColumnProperties(si, if (doc.sheet_sel.row == 0) std.math.maxInt(usize) else dr, doc.sheet_sel.col - 1);
    if (!sh.texts and !sh.data and sh.build == null) {
        app.keyButton(@src(), "name-tiles-by-grid-position-r1c1", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "name-tiles-by-their-first-legend", 0, .{ .expand = .horizontal });
    }
    if (sh.readOnly()) return;
    app.keyButton(@src(), "add-a-row", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    if (doc.sheet_sel.row > 0 and dr < sh.dataRows().len) app.keyButton(@src(), "remove-this-row", 0, .{ .expand = .horizontal });
    app.keyButton(@src(), "add-a-column", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) app.keyButton(@src(), "remove-this-column", 0, .{ .expand = .horizontal });
    {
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
            if (doc.sheet_sel.col == 0 or doc.sheet_sel.col > sh.columnCount() or doc.sheet_sel.row == 0 or doc.sheet_sel.row > sh.dataRows().len) return;
            const ci = doc.sheet_sel.col - 1;
            const cm = sh.measure(ci);
            const path = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, sh.dataRows()[doc.sheet_sel.row - 1].cell(ci), " ")) catch return;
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
            app.act(.addSheetRow, .{ doc.sheet_sel.sheet, doc.sheet_sel.row, name }) catch {};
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
            if (doc.sheet_sel.row == 0) return;
            app.act(.removeSheetRow, .{ doc.sheet_sel.sheet, doc.sheet_sel.row - 1 }) catch {};
            if (doc.sheet_sel.row > 1 and doc.sheet_sel.row > doc.state.model.sheets.items[si].dataRows().len) doc.sheet_sel.row -= 1;
        }
    }.f),
};

