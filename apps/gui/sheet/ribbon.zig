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
const select = @import("select.zig");
const view = @import("view.zig");
const sheet_style = layout.sheet.style;
const Line = sheet_style.Line;

// A sheet view's ribbon is the layout's "sheet" view (ribbons/default.toml,
// ribbon_tiles.zig); its cell outline widget is the "@sheet-outline" tile.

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
            const path = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, sh.dataCell(doc.sheet_sel.row - 1, ci), " ")) catch return;
            const name: []const u8 = switch (cm.of) {
                .image => blk: {
                    const ii = canvas_images.importImageFile(path) orelse return;
                    break :blk m.image_files.items[ii].name;
                },
                .figure => blk: {
                    const before = m.figures.items.len;
                    figure_props.importFigure(path);
                    if (m.figures.items.len == before) return;
                    break :blk doc.state.model.nameOf(m.figures.items[m.figures.items.len - 1]);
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
    app.handler("sheet.cell.insert-rows", struct {
        fn f(_: i32) void {
            edit.sheetInsert(false);
        }
    }.f),
    app.handler("sheets.new-sheet", struct {
        fn f(_: i32) void {
            files.newWorksheet();
        }
    }.f),
    app.handler("sheet.cell.insert-columns", struct {
        fn f(_: i32) void {
            edit.sheetInsert(true);
        }
    }.f),
    app.handler("sheet.cell.delete-columns", struct {
        fn f(_: i32) void {
            edit.sheetDelete(true);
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
    app.handler("sheet.cell.delete-rows", struct {
        fn f(_: i32) void {
            edit.sheetDelete(false);
        }
    }.f),
};

/// The outline square (Mnemopyx, 2026-12-14, after Excel's borders
/// widget): it stands for the chosen block; its top, bottom, left and
/// right edges and its inner lines across and down each show the lines
/// the block has there (greyed where they differ) and, clicked, move to
/// the next style (none, thin, medium, thick, dashed, dotted, double);
/// Shift+click the one before. Each line between cells is one style
/// property (`outline.h` / `outline.v`), so the cells either side share it.
const Side = enum { top, bottom, left, right, inner_h, inner_v };

fn sideTarget(t: sheet_style.Target, side: Side) ?sheet_style.Target {
    const hz = side == .top or side == .bottom or side == .inner_h;
    // A whole column (rows 0): every line across it; a whole row alike.
    if (hz and t.rows == 0) return .{ .col = t.col, .cols = t.cols };
    if (!hz and t.cols == 0) return .{ .row = t.row, .rows = t.rows };
    return switch (side) {
        .top => .{ .row = t.row, .rows = 1, .col = t.col, .cols = t.cols },
        .bottom => .{ .row = t.row + t.rows, .rows = 1, .col = t.col, .cols = t.cols },
        .inner_h => if (t.rows > 1) .{ .row = t.row + 1, .rows = t.rows - 1, .col = t.col, .cols = t.cols } else null,
        .left => .{ .col = t.col, .cols = 1, .row = t.row, .rows = t.rows },
        .right => .{ .col = t.col + t.cols, .cols = 1, .row = t.row, .rows = t.rows },
        .inner_v => if (t.cols > 1) .{ .col = t.col + 1, .cols = t.cols - 1, .row = t.row, .rows = t.rows } else null,
    };
}

/// The line every line of `side` has, null where they differ.
fn sideLine(sh: *const layout.model.LegendSheet, t: sheet_style.Target, side: Side) ?Line {
    const st = sideTarget(t, side) orelse return .none;
    const hz = side == .top or side == .bottom or side == .inner_h;
    // Lines are counted on the axis across them; cells along it.
    const l0: usize = if (hz) st.row else st.col;
    const ln: usize = if (hz) st.rows else st.cols;
    const a0: usize = if (hz) st.col else st.row;
    const an: usize = if (hz) st.cols else st.rows;
    const l_end = l0 + @min(if (ln == 0) (if (hz) sh.gridRows() else sh.gridCols()) + 1 else ln, 64);
    const a_end = a0 + @min(if (an == 0) @max(if (hz) sh.gridCols() else sh.gridRows(), 1) else an, 64);
    var got: ?Line = null;
    for (l0..l_end) |l| for (a0..a_end) |x| {
        const v = sh.style.outline(hz, l, x);
        if (got) |g| {
            if (g != v) return null;
        } else got = v;
    };
    return got orelse .none;
}

pub fn outlineWidget() void {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return;
    const sh = &doc.state.model.sheets.items[si];
    const t = select.styleTarget(sh);
    const size: f32 = ribbon_pane.ribbonPitch() - 6;
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .min_size_content = .{ .w = size, .h = size }, .margin = .{ .x = 3, .w = 3, .y = 3, .h = 3 }, .gravity_y = 0.5 });
    defer box.deinit();
    const rs = box.data().contentRectScale();
    const s = rs.s;
    const r = rs.r;
    const pad = 4 * s;
    const x0 = r.x + pad;
    const y0 = r.y + pad;
    const x1 = r.x + r.w - pad;
    const y1 = r.y + r.h - pad;
    const xm = (x0 + x1) / 2;
    const ym = (y0 + y1) / 2;
    r.fill(.{}, .{ .color = .{ .color = .{ .r = 0xff, .g = 0xff, .b = 0xff } } });
    const Seg = struct { side: Side, a: dvui.Point.Physical, b: dvui.Point.Physical };
    const segs = [_]Seg{
        .{ .side = .top, .a = .{ .x = x0, .y = y0 }, .b = .{ .x = x1, .y = y0 } },
        .{ .side = .bottom, .a = .{ .x = x0, .y = y1 }, .b = .{ .x = x1, .y = y1 } },
        .{ .side = .left, .a = .{ .x = x0, .y = y0 }, .b = .{ .x = x0, .y = y1 } },
        .{ .side = .right, .a = .{ .x = x1, .y = y0 }, .b = .{ .x = x1, .y = y1 } },
        .{ .side = .inner_h, .a = .{ .x = x0, .y = ym }, .b = .{ .x = x1, .y = ym } },
        .{ .side = .inner_v, .a = .{ .x = xm, .y = y0 }, .b = .{ .x = xm, .y = y1 } },
    };
    const faint: dvui.Color = .{ .r = 0xc0, .g = 0xc0, .b = 0xc0 };
    for (segs) |sg| {
        const tt = t orelse {
            dvui.Path.stroke(.{ .points = &.{ sg.a, sg.b } }, .{ .thickness = s, .color = .{ .color = faint } });
            continue;
        };
        if (sideTarget(tt, sg.side) == null) continue;
        if (sideLine(sh, tt, sg.side)) |l| {
            if (l == .none) {
                view.outlineLine(sg.a.x, sg.a.y, sg.b.x, sg.b.y, s, .dotted);
                // Unset: a faint guide over the dots.
                dvui.Path.stroke(.{ .points = &.{ sg.a, sg.b } }, .{ .thickness = s, .color = .{ .color = faint.opacity(0.7) } });
            } else view.outlineLine(sg.a.x, sg.a.y, sg.b.x, sg.b.y, s, l);
        } else dvui.Path.stroke(.{ .points = &.{ sg.a, sg.b } }, .{ .thickness = 3 * s, .color = .{ .color = faint } });
    }
    dvui.tooltip(@src(), .{ .active_rect = r }, "Outline: click an edge (or the middle lines) for its next line style, Shift+click for the one before", .{}, .{});
    const tt = t orelse return;
    if (sh.readOnly()) return;
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .mouse) continue;
        const me = e.evt.mouse;
        if (me.action != .press or !me.button.pointer()) continue;
        if (!r.contains(me.p)) continue;
        e.handle(@src(), box.data());
        // The nearest segment that applies.
        var best: ?Side = null;
        var best_d: f32 = 6 * s;
        for (segs) |sg| {
            if (sideTarget(tt, sg.side) == null) continue;
            const d = if (sg.a.y == sg.b.y) @abs(me.p.y - sg.a.y) + @max(0, @max(sg.a.x - me.p.x, me.p.x - sg.b.x)) else @abs(me.p.x - sg.a.x) + @max(0, @max(sg.a.y - me.p.y, me.p.y - sg.b.y));
            if (d < best_d) {
                best_d = d;
                best = sg.side;
            }
        }
        const side = best orelse continue;
        const n = std.enums.values(Line).len;
        const cur = sideLine(sh, tt, side);
        const back = me.mod.shift();
        const next: Line = if (cur) |c| @enumFromInt(if (back) (@intFromEnum(c) + n - 1) % n else (@intFromEnum(c) + 1) % n) else if (back) .none else .thin;
        const key = if (side == .top or side == .bottom or side == .inner_h) "outline.h" else "outline.v";
        edit.setStyleExact(sh.id, sideTarget(tt, side).?, key, @tagName(next));
    }
}

/// The sheet ribbon's tiles' states: faint where they cannot act on the
/// sheet shown (a built-in sheet is read-only; Unmerge needs a merged
/// cell, Merge a block), lit while on (frozen panes); the keys-naming
/// tiles shown only on a sheet that names keys (a worksheet holds data).
pub const states = std.StaticStringMap(ribbon_tiles.StateFn).initComptime(.{
    .{ "sheet.cell.insert-rows", editable },
    .{ "sheet.cell.delete-rows", editable },
    .{ "sheet.cell.insert-columns", editable },
    .{ "sheet.cell.delete-columns", editable },
    .{ "sheet.cell.clear-cells", editable },
    .{ "sheet.cell.merge-cells", struct {
        fn f(_: *const ui.Tile) State {
            const sh = shown() orelse return .{ .applies = false };
            if (sh.readOnly()) return .{ .applies = false };
            const g = select.sheetBlock(sh) orelse return .{ .applies = false };
            return .{ .applies = g.rows * g.cols > 1 or sh.mergeAt(g.row, g.col) != null };
        }
    }.f },
    .{ "sheet.cell.merge-across", struct {
        fn f(_: *const ui.Tile) State {
            const sh = shown() orelse return .{ .applies = false };
            if (sh.readOnly()) return .{ .applies = false };
            const g = select.sheetBlock(sh) orelse return .{ .applies = false };
            return .{ .applies = g.cols > 1 };
        }
    }.f },
    .{ "sheet.cell.unmerge-cells", struct {
        fn f(_: *const ui.Tile) State {
            const sh = shown() orelse return .{ .applies = false };
            if (sh.readOnly()) return .{ .applies = false };
            const g = select.sheetBlock(sh) orelse return .{ .applies = false };
            for (g.row..g.row + g.rows) |r| for (g.col..g.col + g.cols) |c| {
                if (sh.mergeAt(r, c) != null) return .{};
            };
            return .{ .applies = false };
        }
    }.f },
    .{ "sheet.cell.freeze-rows-and-columns", struct {
        fn f(_: *const ui.Tile) State {
            const sh = shown() orelse return .{ .applies = false };
            const fz = sh.style.freeze() orelse return .{};
            return .{ .on = fz[0] != 0 and fz[1] != 0 };
        }
    }.f },
    .{ "sheet.cell.freeze-first-row", struct {
        fn f(_: *const ui.Tile) State {
            const sh = shown() orelse return .{ .applies = false };
            const fz = sh.style.freeze() orelse return .{};
            return .{ .on = fz[0] == 1 and fz[1] == 0 };
        }
    }.f },
    .{ "sheet.cell.freeze-first-column", struct {
        fn f(_: *const ui.Tile) State {
            const sh = shown() orelse return .{ .applies = false };
            const fz = sh.style.freeze() orelse return .{};
            return .{ .on = fz[0] == 0 and fz[1] == 1 };
        }
    }.f },
    .{ "sheet.cell.name-tiles-by-grid-position-r1c1", namesKeys },
    .{ "sheet.cell.name-tiles-by-their-first-legend", namesKeys },
    .{ "sheet.open-it-beside-the-canvas", namesKeys },
});

const ui = @import("graven_ui");
const ribbon_tiles = @import("../ribbon_tiles.zig");
const State = ribbon_tiles.State;

fn shown() ?*const layout.model.LegendSheet {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return null;
    return &doc.state.model.sheets.items[si];
}

fn editable(_: *const ui.Tile) State {
    const sh = shown() orelse return .{ .applies = false };
    return .{ .applies = !sh.readOnly() };
}

fn namesKeys(_: *const ui.Tile) State {
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return .{ .shown = false };
    const sh = &doc.state.model.sheets.items[si];
    if (!sh.data) return .{};
    // A worksheet whose rows name keys on a canvas (the HP-15C's legends).
    for (0..sh.dataRows().len) |r| if (links.sheetRowKey(si, r) != null) return .{};
    return .{ .shown = false };
}
