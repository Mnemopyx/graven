const std = @import("std");
const dvui = @import("dvui");
const fitted = @import("../fitted.zig");
const chrome = @import("../chrome.zig");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const tabs = @import("../tabs.zig");
const doc = @import("../doc.zig");
const edit = @import("edit.zig");
const entry = @import("entry.zig");
const select = @import("select.zig");
const view = @import("view.zig");

/// A block's address as the name box shows it: `B2`, or `A3:B4`.
pub fn blockName(a: std.mem.Allocator, g: layout.model.CellMerge) []const u8 {
    const c0 = layout.model.Model.columnLetters(a, g.col) catch "";
    if (g.rows == 1 and g.cols == 1) return std.fmt.allocPrint(a, "{s}{d}", .{ c0, g.row + 1 }) catch "";
    const c1 = layout.model.Model.columnLetters(a, @min(g.col + g.cols - 1, select.sheet_max_cols - 1)) catch "";
    return std.fmt.allocPrint(a, "{s}{d}:{s}{d}", .{ c0, g.row + 1, c1, @min(g.row + g.rows, select.sheet_max_rows) }) catch "";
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
    if (row < 1 or row > select.sheet_max_rows or col > select.sheet_max_cols) return null;
    return .{ row - 1, col - 1 };
}

/// The name box and the input line over the grid.
pub fn formulaBar(id: layout.model.ObjectId, sh: *const layout.model.LegendSheet, cell_font: dvui.Font, v: u8) void {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) }, .border = .{ .h = 1 }, .color_border = .{ .color = app.colors.edge.opacity(0.3) }, .padding = .all(2) });
    defer bar.deinit();
    const a = dvui.currentWindow().arena();
    const name = if (select.sheetBlock(sh)) |g| blockName(a, g) else "";
    {
        var te = fitted.entry(@src(), .{}, .{ .min_size_content = .{ .w = 110 }, .max_size_content = .width(110), .font = cell_font, .id_extra = v });
        defer te.deinit();
        if (dvui.focusedWidgetId() != te.data().id and !std.mem.eql(u8, te.textGet(), name)) te.textSet(name, false);
        if (te.enter_pressed) {
            if (parseAddress(te.textGet())) |p| {
                entry.accept();
                doc.sheet_sel = .{ .sheet = id, .row = p[0], .col = p[1] };
                select.sheet_reveal = true;
                view.sheet_focus_for = 0;
                tabs.choose(v);
            } else app.tell("Type a cell's address: a column's letters and a row's number (C7). ");
        }
    }
    dvui.labelNoFmt(@src(), "fx", .{}, .{ .font = cell_font.withWeight(.bold), .gravity_y = 0.5, .padding = .{ .x = 8, .w = 8 }, .color_text = .{ .color = app.colors.chrome_ink.opacity(chrome.quiet()) } });
    const shown = if (entry.now()) |e| e.text() else edit.selText(sh);
    var te = fitted.entry(@src(), .{}, .{ .expand = .horizontal, .font = cell_font, .id_extra = v });
    defer te.deinit();
    view.sheet_line_id = te.data().id;
    const mine = dvui.focusedWidgetId() == te.data().id;
    if (mine and te.text_changed) {
        if (entry.now() == null) {
            entry.start(null);
            view.sheet_focus_for = sheet_line_focus;
        }
        entry.set(te.textGet());
    } else if (!std.mem.eql(u8, te.textGet(), shown)) te.textSet(shown, false);
    // Enter: the cell takes what was typed, and the next one down is
    // chosen, the grid taking the keyboard back (as in a spreadsheet).
    if (mine and te.enter_pressed) {
        select.sheetMove(9);
        view.sheet_focus_for = 0;
        view.line_done = true;
    }
    if (mine and v != app.vl.active) tabs.choose(v);
}

/// `sheet_focus_for` while the input line has the keyboard.
pub const sheet_line_focus: u64 = std.math.maxInt(u64) - 1;
