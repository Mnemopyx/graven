const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const browser_pane = @import("../browser_pane.zig");
const doc = @import("../doc.zig");
const edit = @import("edit.zig");
const files = @import("files.zig");
const links = @import("links.zig");
const figure_props = @import("../figure_props.zig");
const canvas_images = @import("../canvas/images.zig");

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
    ribbon_pane.ribbonButton(@src(), "sheet.cell.freeze-rows-and-columns", dvui.entypo.lock);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.freeze-first-row", dvui.entypo.align_top);
    ribbon_pane.ribbonButton(@src(), "sheet.cell.freeze-first-column", dvui.entypo.align_left);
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

/// The sheets' buttons.
pub const handlers_sheet = [_]app.ButtonHandler{
    // A grid.
    app.handler("sheets.make-interface-sheet", struct {
        fn f(_: i32) void {
            files.makeInterfaceSheet();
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
            files.openExtension("fasteners");
        }
    }.f),
    app.handler("sheets.filaments", struct {
        fn f(_: i32) void {
            files.openExtension("filaments");
        }
    }.f),
    app.handler("sheet.reload-from-extension", struct {
        fn f(_: i32) void {
            files.reloadFromExtension();
        }
    }.f),
    app.handler("sheets.import-colours", struct {
        fn f(_: i32) void {
            app.askForFile(.import_colours);
        }
    }.f),
    app.handler("sheets.add-css-colours", struct {
        fn f(_: i32) void {
            files.addBuiltinSheet("css-named-colours");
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
                    const ii = canvas_images.importImageFile(path) orelse return;
                    break :blk m.image_files.items[ii].name;
                },
                .figure => blk: {
                    const before = m.figures.items.len;
                    figure_props.importFigure(path);
                    if (m.figures.items.len == before) return;
                    break :blk m.figures.items[m.figures.items.len - 1].name;
                },
                else => return,
            };
            edit.setCellText(doc.sheet_sel.sheet, doc.sheet_sel.row, doc.sheet_sel.col, name, null) catch {};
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
            links.nameSheetKeys(si, .position);
        }
    }.f),
    app.handler("sheet.cell.name-tiles-by-their-first-legend", struct {
        fn f(_: i32) void {
            const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
            links.nameSheetKeys(si, .legend);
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
            files.newWorksheet();
        }
    }.f),
    app.handler("sheet.cell.add-a-column", struct {
        fn f(_: i32) void {
            files.addColumn();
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
            edit.sheetMerge(0);
        }
    }.f),
    app.handler("sheet.cell.merge-across", struct {
        fn f(_: i32) void {
            edit.sheetMerge(1);
        }
    }.f),
    app.handler("sheet.cell.unmerge-cells", struct {
        fn f(_: i32) void {
            edit.sheetMerge(2);
        }
    }.f),
    app.handler("sheet.cell.freeze-rows-and-columns", struct {
        fn f(_: i32) void {
            edit.sheetFreeze(0);
        }
    }.f),
    app.handler("sheet.cell.freeze-first-row", struct {
        fn f(_: i32) void {
            edit.sheetFreeze(1);
        }
    }.f),
    app.handler("sheet.cell.freeze-first-column", struct {
        fn f(_: i32) void {
            edit.sheetFreeze(2);
        }
    }.f),
    app.handler("sheet.cell.clear-cells", struct {
        fn f(_: i32) void {
            edit.sheetClear();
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
