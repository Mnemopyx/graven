const std = @import("std");
const wasm_widgets = @import("../wasm_widgets.zig");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const browser_pane = @import("../browser_pane.zig");
const doc = @import("../doc.zig");
const sheet_style = layout.sheet.style;
const edit = @import("edit.zig");
const files = @import("files.zig");
const links = @import("links.zig");
const select = @import("select.zig");
const accepted = @import("../fields.zig");
const schema_form = @import("../schema_form.zig");
const formats = layout.sheet.formats;
const style_props = @import("../style_props.zig");
const view = @import("view.zig");
const title_bar = @import("../title_bar.zig");

/// A sheet from an extension's file: whether it still holds what that
/// file makes, and the way back to it (Reload from extension).
fn sourceStatus(sh: *const layout.model.LegendSheet) void {
    const src = files.extSource(sh) orelse return;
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
    return if (sh.data) "Worksheet" else if (sh.texts) "Text sheet" else if (sh.build != null) "Build sheet" else "Legend sheet";
}

/// The sheets, in the Browser: always there, for the built-ins (on its
/// properties) even before the document has one.
pub fn sheetsTree() void {
    if (!browser_pane.treeNode(.sheets, "Sheets", 1, doc.state.model.sheets.items.len > 0, false)) return;
    for (doc.state.model.sheets.items) |sh| _ = browser_pane.treeNode(.{ .sheet = sh.id }, sh.name, 2, false, false);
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
    for (0..sh.columnCount()) |k| { const c = sh.titleCell(k);
        const piece = std.fmt.bufPrint(cb[n..], "{s}{s}", .{ if (k > 0) ", " else "", c.text }) catch break;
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
            const names = dvui.currentWindow().arena().alloc([]const u8, sh.columnCount()) catch return;
            for (names, 0..) |*nm, k| nm.* = sh.title(k);
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7 })) app.actV(.setSheetShown, .{ id, choice });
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
            protos.append(a, doc.state.model.nameOf(p)) catch return;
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
            n.* = if (f.trackCount() == 0) (std.fmt.allocPrint(a, "{s} · unplaced", .{f.name}) catch f.name) else f.name;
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
        for (0..sh.columnCount()) |k| { const c = sh.titleCell(k);
            names[k + 1] = c.text;
            if (b.quantity.len > 0 and std.mem.eql(u8, c.text, b.quantity)) choice = k + 1;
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

/// The chosen block's style: its known properties as fields, the others
/// listed, and any property added as `key: value`. Each change one block.
fn cellStyleProperties(sh: *const layout.model.LegendSheet) void {
    const t = select.styleTarget(sh) orelse return;
    const g: layout.model.CellMerge = .{ .row = t.row, .col = t.col, .rows = t.rows, .cols = t.cols };
    const st = &sh.style;
    app.heading("Cell style", .{}, 9720);
    applyToRow();
    if (colourProp("Fill", st.get(g.row, g.col, "fill") orelse "", 9721)) |typed| writeFormat(sh, t, "fill", typed);
    if (colourProp("Ink", st.get(g.row, g.col, "ink") orelse "", 9722)) |typed| writeFormat(sh, t, "ink", typed);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9723 });
        defer row.deinit();
        app.propName("Weight");
        const names = [_][]const u8{ "normal", "bold" };
        var choice: usize = if (st.bold(g.row, g.col)) 1 else 0;
        const was = choice;
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9723 })) if (choice != was) writeFormat(sh, t, "weight", names[choice]);
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9724 });
        defer row.deinit();
        app.propName("Align");
        const names = [_][]const u8{ "as its column", "left", "centre", "right" };
        var choice: usize = if (st.alignment(g.row, g.col)) |a| @as(usize, @backingInt(a)) + 1 else 0;
        const was = choice;
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9724 })) if (choice != was) writeFormat(sh, t, "align", if (choice == 0) "" else names[choice]);
    }
    formatProperties(sh, t, g);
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
        writeFormat(sh, t, key, typed[colon + 1 ..]);
    }
}

/// Where the cell style's fields write: the cells chosen, their rows or
/// columns, the sheet, or the workbook. Before the values it governs.
fn applyToRow() void {
    const in_book = doc.state.model.workbook;
    if (apply_to == .workbook and !in_book) apply_to = .sheet;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9729 });
    defer row.deinit();
    app.propName("Apply to");
    const all = [_][]const u8{ "cells", "rows", "columns", "sheet", "workbook" };
    const names = if (in_book) all[0..] else all[0..4];
    var choice: usize = @intFromEnum(apply_to);
    if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9729 })) apply_to = @enumFromInt(choice);
}

/// A colour typed as the style keeps it (a CSS name, #rrggbb, rgb()),
/// its swatch beside it; empty clears it. The text once a colour (or
/// nothing) is accepted.
fn colourProp(name: []const u8, value: []const u8, n: usize) ?[]const u8 {
    const id_extra = title_bar.nameId(name, @intCast(n));
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = id_extra });
    defer row.deinit();
    app.prop_plain = true;
    app.propName(name);
    const c = layout.colour.parseNamed(std.mem.trim(u8, value, " "));
    var swatch = dvui.box(@src(), .{}, .{
        .min_size_content = .{ .w = 16, .h = 16 },
        .gravity_y = 0.5,
        .margin = .{ .w = 6 },
        .border = .all(1),
        .background = c != null,
        .color_fill = if (c) |v| .{ .color = style_props.screenColour(v) } else null,
    });
    swatch.deinit();
    return accepted.textField(@src(), value, .{ .expand = .horizontal, .id_extra = id_extra }, .{}, isColour);
}

fn isColour(t: []const u8) bool {
    const v = std.mem.trim(u8, t, " ");
    return v.len == 0 or std.ascii.eqlIgnoreCase(v, "none") or layout.colour.parseNamed(v) != null;
}

/// The chosen cells' column width and row height, in points (the grid's
/// edges dragged set the same; empty: the default).
fn sizeRows(sh: *const layout.model.LegendSheet) void {
    const t = select.styleTarget(sh) orelse return;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        app.propName("Column width, pt");
        const w = sh.style.width(t.col) orelse view.default_col_pt;
        if (accepted.numberField(@src(), f64, w, 4, 2000, .{ .expand = .horizontal })) |v|
            edit.setStyleKeyed(sh.id, .{ .col = t.col, .cols = @max(t.cols, 1) }, "width", @floatCast(v), .{ "sheet width", @backingInt(sh.id), t.col });
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        app.propName("Row height, pt");
        const h = sh.style.height(t.row) orelse view.default_row_pt;
        if (accepted.numberField(@src(), f64, h, 4, 2000, .{ .expand = .horizontal })) |v|
            edit.setStyleKeyed(sh.id, .{ .row = t.row, .rows = @max(t.rows, 1) }, "height", @floatCast(v), .{ "sheet height", @backingInt(sh.id), t.row });
    }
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
    const text = std.mem.trim(u8, sh.dataCell(ri, ci), " ");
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
    app.heading("Cell", .{}, 9740);
    // The selection's data row (after row 1), for what rows link to.
    const dr = doc.sheet_sel.row -| 1;
    if (doc.sheet_sel.row == 0 or doc.sheet_sel.row > sh.dataRows().len) app.propText("Row", "{d}", .{doc.sheet_sel.row + 1}, 9701);
    if (doc.sheet_sel.row > 0 and dr < sh.dataRows().len) {
        const row_name = sh.key(dr);
        app.propText("Row", "{d}", .{doc.sheet_sel.row + 1}, 9701);
        if (sh.data) {
            // A data sheet (fastener sizes, a colour catalogue): its rows
            // stand on their own, named, linked to nothing.
            if (row_name.len > 0) app.propText("Name", "{s}", .{row_name}, 9702);
        } else if (sh.texts) {
            // A text holder: a caption or a track, held by its ID.
            const link = links.sheetRowLink(si, dr);
            if (link) |l| {
                const what = if (m.trackWithId(l) != null) "track" else "caption";
                app.propText("Linked to", "{s} {s}", .{ what, m.linkedName(l) orelse row_name }, 9702);
            } else app.propText("Linked to", "nothing named {s}", .{row_name}, 9702);
            if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
                const shown = doc.sheet_sel.col - 1 == @min(sh.shown, sh.columnCount() -| 1);
                app.propText("Language", "{s}{s}", .{ sh.title(doc.sheet_sel.col - 1), if (shown) " (shown)" else "" }, 9703);
            }
        } else if (links.sheetRowKey(si, dr)) |key| {
            const t = m.tileConst(key);
            app.propText("Tile", "{s} ({s})", .{ t.designator, doc.state.model.nameOf(m.prototypeOf(key)) }, 9702);
        } else app.propText("Tile", "none named {s} here", .{row_name}, 9702);
        if (!sh.texts and !sh.data and doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount()) {
            const slot = sh.title(doc.sheet_sel.col - 1);
            app.propText("Slot", "{s}{s}", .{ slot, if (links.sheetCellTarget() == null) " (not on this key)" else "" }, 9703);
        }
    }
    if (doc.sheet_sel.col > 0 and doc.sheet_sel.col <= sh.columnCount() and doc.sheet_sel.row <= sh.dataRows().len) cellColumnProperties(si, if (doc.sheet_sel.row == 0) std.math.maxInt(usize) else dr, doc.sheet_sel.col - 1);
    // Verbs on the sheet (rows and columns added or removed, cells
    // cleared, tiles named) are on its ribbon and the cell's pop-up
    // (Mnemopyx, 2026-12-15: Properties describes).
    if (sh.readOnly()) return;
    app.heading("Size", .{}, 9719);
    spanRows(&sh);
    sizeRows(&sh);
    cellStyleProperties(&sh);
}

/// The chosen cell's span, across and down, as numbers typed.
fn spanRows(sh: *const layout.model.LegendSheet) void {
    const g = sh.mergeAt(doc.sheet_sel.row, doc.sheet_sel.col);
    const cols: u32 = if (g) |m| m.cols else 1;
    const rows: u32 = if (g) |m| m.rows else 1;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        app.propName("Span across");
        if (accepted.numberField(@src(), f64, @floatFromInt(cols), 1, 1000, .{ .expand = .horizontal })) |v| edit.setSpan(@intFromFloat(@round(v)), rows);
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        app.propName("Span down");
        if (accepted.numberField(@src(), f64, @floatFromInt(rows), 1, 100000, .{ .expand = .horizontal })) |v| edit.setSpan(cols, @intFromFloat(@round(v)));
    }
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

/// Where Properties › Format writes: the cells chosen, their rows, their
/// columns, the sheet, or (in a workbook) the workbook.
const Level = enum { cells, rows, columns, sheet, workbook };
var apply_to: Level = .cells;

/// The formats' settings as the extensions' form reads them (parsed once).
var format_ops: ?[]schema_form.Operation = null;

const FormCtx = struct { sh: *const layout.model.LegendSheet, t: sheet_style.Target, row: usize, col: usize };
var form_ctx: FormCtx = undefined;

fn levelTarget(t: sheet_style.Target, l: Level) sheet_style.Target {
    return switch (l) {
        .cells => t,
        .rows => .{ .row = t.row, .rows = t.rows },
        .columns => .{ .col = t.col, .cols = t.cols },
        .sheet, .workbook => .{},
    };
}

/// `key: value` written where Properties › Format applies (empty: cleared).
fn writeFormat(sh: *const layout.model.LegendSheet, t: sheet_style.Target, key: []const u8, value: []const u8) void {
    if (apply_to == .workbook) {
        _ = app.act(.setWorkbookStyle, .{ key, value }) catch {};
        return;
    }
    edit.setStyle(sh.id, levelTarget(t, apply_to), key, value);
}

/// The cell's output format and its settings (Mnemopyx, 2026-12-14):
/// each a facet inherited workbook › sheet › column › row › cell, set at
/// the level chosen; the settings shown by the extensions' own form
/// (`schema_form`), each saying where its value comes from.
fn formatProperties(sh: *const layout.model.LegendSheet, t: sheet_style.Target, g: layout.model.CellMerge) void {
    const st = &sh.style;
    const r = st.resolved(g.row, g.col);
    const defs = formats.defs();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9728 });
        defer row.deinit();
        app.propName("Format");
        const a = dvui.currentWindow().arena();
        const names = a.alloc([]const u8, defs.len) catch return;
        var choice: usize = 0;
        for (defs, names, 0..) |d, *n, k| {
            n.* = d.title;
            if (d.format == r.format) choice = k;
        }
        const was = choice;
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9728 })) if (choice != was) writeFormat(sh, t, "format", defs[choice].name);
    }
    if (st.source(g.row, g.col, "format")) |src| app.propText("", "{s}", .{originText(src)}, 9730);
    // The format's settings, as an extension's operation's parameters.
    if (format_ops == null) format_ops = schema_form.parseOps(std.heap.page_allocator, formats.schema_json) catch &.{};
    const op = for (format_ops.?) |*o| {
        if (std.mem.eql(u8, o.name, @tagName(r.format))) break o;
    } else return;
    if (op.params.len == 0) return;
    for (op.params) |*p| {
        var b: [16]u8 = undefined;
        const v = formats.settingText(r, p.key, &b);
        switch (p.kind) {
            .choice => for (p.choices, 0..) |ch, k| {
                if (std.mem.eql(u8, ch, v)) p.value = @floatFromInt(k);
            },
            .boolean => p.value = if (std.mem.eql(u8, v, "yes")) 1 else 0,
            else => p.value = std.fmt.parseFloat(f64, v) catch p.default,
        }
    }
    form_ctx = .{ .sh = sh, .t = t, .row = g.row, .col = g.col };
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .id_extra = 9731, .margin = .{ .x = 8 } });
    defer box.deinit();
    const ch = schema_form.rows(op, .{ .ctx = &form_ctx, .origin = Hooks.origin, .clear = Hooks.clear }) orelse return;
    if (!ch.committed) return;
    const p = &op.params[ch.index];
    var vb: [32]u8 = undefined;
    const value: []const u8 = switch (p.kind) {
        .choice => p.choices[@intFromFloat(p.value)],
        .boolean => formats.writeFlag(p.value != 0),
        else => std.fmt.bufPrint(&vb, "{d}", .{@as(i64, @intFromFloat(@round(p.value)))}) catch return,
    };
    var kb: [64]u8 = undefined;
    // A setting set alone, without the format named at that level: the
    // format comes as it is inherited (a cell can change its decimals).
    writeFormat(sh, t, std.fmt.bufPrint(&kb, "format.{s}", .{p.key}) catch return, dvui.currentWindow().arena().dupe(u8, value) catch return);
}

fn originText(src: sheet_style.Source) []const u8 {
    const a = dvui.currentWindow().arena();
    return switch (src) {
        .workbook => "from the workbook",
        .sheet => |tg| switch (tg.level()) {
            4 => "set on the cell",
            3 => std.fmt.allocPrint(a, "from row {d}", .{tg.row + 1}) catch "from its row",
            2 => blk: {
                var cb: [8]u8 = undefined;
                var n: usize = cb.len;
                var x: usize = tg.col + 1;
                while (x > 0 and n > 0) {
                    n -= 1;
                    cb[n] = @intCast('A' + (x - 1) % 26);
                    x = (x - 1) / 26;
                }
                break :blk std.fmt.allocPrint(a, "from column {s}", .{cb[n..]}) catch "from its column";
            },
            else => "from the sheet",
        },
    };
}

fn levelOf(src: sheet_style.Source) Level {
    return switch (src) {
        .workbook => .workbook,
        .sheet => |tg| switch (tg.level()) {
            4 => .cells,
            3 => .rows,
            2 => .columns,
            else => .sheet,
        },
    };
}

const Hooks = struct {
    fn origin(ctx: *anyopaque, p: *const schema_form.Param) ?schema_form.Origin {
        const c: *FormCtx = @ptrCast(@alignCast(ctx));
        var kb: [64]u8 = undefined;
        const key = std.fmt.bufPrint(&kb, "format.{s}", .{p.key}) catch return null;
        const src = c.sh.style.source(c.row, c.col, key) orelse return .{ .text = "default" };
        return .{ .text = originText(src), .clearable = levelOf(src) == apply_to };
    }
    fn clear(ctx: *anyopaque, p: *const schema_form.Param) void {
        const c: *FormCtx = @ptrCast(@alignCast(ctx));
        var kb: [64]u8 = undefined;
        const key = std.fmt.bufPrint(&kb, "format.{s}", .{p.key}) catch return;
        writeFormat(c.sh, c.t, dvui.currentWindow().arena().dupe(u8, key) catch return, "");
    }
};
