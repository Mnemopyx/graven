const std = @import("std");
const wasm_widgets = @import("../wasm_widgets.zig");
const title_bar = @import("../title_bar.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const ghost_pane = @import("../ghost.zig");
const docviews = @import("../views.zig");
const keymap = @import("../keymap.zig");
const menus = @import("../menus.zig");
const ui_labels = @import("../labels.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const elements = @import("../elements.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const style_props = @import("../style_props.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const browser_pane = @import("../browser_pane.zig");
const doc = @import("../doc.zig");
const edit = @import("edit.zig");
const formula_bar = @import("formula_bar.zig");
const properties = @import("properties.zig");
const links = @import("links.zig");
const select = @import("select.zig");
const canvas_paint = @import("../canvas/paint.zig");

/// As `showSpaceViewport`, for sheet `id`.
pub fn showSheetView(id: layout.model.ObjectId) void {
    var buf: [docviews.max_views]u8 = undefined;
    const have = app.vl.viewsOf(.sheet, @backingInt(id), &buf);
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
pub var sheet_seen_ctx: u64 = 0;

/// The cell whose editor last took the keyboard (sheet, row, column), so
/// it takes it only once; cleared when the sheet stops being active.
pub var sheet_focus_for: u64 = 0;

/// Enter pressed in the input line: the grid takes the keyboard back.
pub var line_done: bool = false;

/// `sheet_focus_for`'s value once the sheet itself has the keyboard
/// (display mode).
const sheet_display_focus: u64 = std.math.maxInt(u64);

const SheetBlock = layout.sheet.block.Block;
const sheet_style = layout.sheet.style;
const calc_ = layout.sheet.calc;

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
    /// Its number format, settings resolved; null when none applies.
    format: ?layout.sheet.formats.Resolved = null,
};

fn cellLook(si: usize, sh: *const layout.model.LegendSheet, r: usize, c: usize) Look {
    const st = &sh.style;
    if (st.props.items.len == 0 and st.inherited.len == 0) return .{};
    var look: Look = .{
        .fill = if (st.colour(r, c, "fill")) |v| style_props.screenColour(v) else null,
        .ink = if (st.colour(r, c, "ink")) |v| style_props.screenColour(v) else null,
        .bold = st.bold(r, c),
        .al = st.alignment(r, c),
        .format = if (st.formatted(r, c)) st.resolved(r, c) else null,
    };
    // The Colour format (Mnemopyx, 2026-12-20): the colour the value
    // names (a CSS name or a code, a formula's result too) is the cell's
    // background, its ink black or white, whichever reads.
    if (look.format) |f| if (f.format == .colour) {
        var fb: [64]u8 = undefined;
        const v = formulaShown(si, r, c, &fb) orelse sh.gridCell(r, c);
        if (layout.colour.parseNamed(v)) |cv| {
            look.fill = style_props.screenColour(cv);
            const rgb = cv.toSrgb();
            const lum = 0.2126 * @as(f64, @floatFromInt(rgb.r)) + 0.7152 * @as(f64, @floatFromInt(rgb.g)) + 0.0722 * @as(f64, @floatFromInt(rgb.b));
            look.ink = if (lum > 140) .{ .r = 0, .g = 0, .b = 0 } else .{ .r = 0xff, .g = 0xff, .b = 0xff };
        }
    };
    return look;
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
    const calc = m.sheetCalc() orelse return m.sheetFormulaShown(si, r, c, buf);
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

/// A column's width and a row's height when the sheet's style gives none
/// (points, as `width` and `height` are written: Calc's defaults, 0.8 in
/// by 0.18 in, about).
pub const default_col_pt: f32 = 64;
/// Calc's default row height (0.45 cm).
pub const default_row_pt: f32 = 12.8;
/// Interface pixels to a point.
const px_per_pt: f32 = 4.0 / 3.0;

/// The cell editor and the input line, as last drawn: the sheet's keys
/// act while one of them has the keyboard.
var sheet_editor_id: ?dvui.Id = null;
pub var sheet_line_id: ?dvui.Id = null;

/// What a press on the grid started, held until its release.
const Press = union(enum) {
    none,
    /// Choosing cells by dragging: the cell pressed is the anchor.
    select,
    /// The fill handle dragged: to this cell.
    fill: [2]usize,
    /// Cells pointed at while a formula is typed: from this cell.
    point: [2]usize,
    /// The block chosen dragged by its edge: the cell pressed, and the
    /// cell the pointer is over now.
    move: struct { from: [2]usize, to: [2]usize },
    /// A column's right edge dragged: its width when pressed, and where.
    col_size: struct { col: usize, w: f32, x: f32 },
    row_size: struct { row: usize, h: f32, y: f32 },
    /// A scroll bar's thumb dragged (0 across, 1 down): the scroll and
    /// the pointer when pressed.
    bar: struct { axis: u1, at: f32, from: f32 },
};
var press: Press = .none;

/// The context menu, open in view `v` at `p` (a right click).
var menu_at: ?struct { v: u8, p: dvui.Point.Natural } = null;

/// The context menu's items: their element, action and argument.
const menu_items = [_]struct { id: []const u8, action: []const u8, arg: i32 = 0, sep: bool = false }{
    .{ .id = "sheet.menu.cut", .action = "sheet.cut" },
    .{ .id = "sheet.menu.copy", .action = "sheet.copy" },
    .{ .id = "sheet.menu.paste", .action = "sheet.paste" },
    .{ .id = "sheet.menu.insert-rows-above", .action = "sheet.insert", .sep = true },
    .{ .id = "sheet.menu.insert-columns-before", .action = "sheet.insert", .arg = 1 },
    .{ .id = "sheet.menu.delete-rows", .action = "sheet.delete" },
    .{ .id = "sheet.menu.delete-columns", .action = "sheet.delete", .arg = 1 },
    .{ .id = "sheet.menu.clear-contents", .action = "sheet.clear", .sep = true },
    .{ .id = "sheet.menu.merge-cells", .action = "sheet.merge" },
    .{ .id = "sheet.menu.merge-across", .action = "sheet.merge", .arg = 1 },
    .{ .id = "sheet.menu.unmerge-cells", .action = "sheet.merge", .arg = 2 },
};

/// The context menu, while open: each item runs its sheet action, its
/// key shown beside it.
fn contextMenu(v: u8) void {
    const at = menu_at orelse return;
    if (at.v != v) return;
    // Closed (an item, Escape, a click elsewhere): no longer open.
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = &menu_at, .close = struct {
        fn f(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
            menu_at = null;
        }
    }.f });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = .{ .x = at.p.x, .y = at.p.y, .w = 0, .h = 0 } }, .{ .id_extra = v });
    defer fm.deinit();
    const saved = app.pushGroup("sheet.menu");
    defer app.popGroup(saved);
    const ink = dvui.themeGet().color(.window, .text);
    inline for (menu_items, 0..) |it, i| {
        if (it.sep and i > 0) _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = i });
        const tag = app.uniqueTag(it.id);
        var mi = dvui.menuItem(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag });
        defer mi.deinit();
        const chosen = mi.activeRect() != null or app.pressedByScript(tag);
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        const base = mi.style().strip().override(.{ .label = .{ .for_id = mi.data().id } });
        dvui.labelNoFmt(@src(), ui_labels.get(it.id), .{}, base.override(.{ .expand = .horizontal }));
        const a = kact(it.action);
        var kb: [48]u8 = undefined;
        if (keymap.shortcut(&kb, kmode("sheet"), a, it.arg)) |sc| {
            dvui.labelNoFmt(@src(), sc, .{}, mi.style().strip().override(.{ .padding = .{ .x = 28, .y = 0, .w = 0, .h = 0 }, .color_text = .{ .color = ink.opacity(0.55) } }));
        }
        if (chosen) {
            _ = runSheet(.{ .action = a, .arg = it.arg });
            fm.close();
        }
    }
}

/// The last press on the grid, for double clicks: when (frame time), on
/// what (0 a cell, 1 a column's edge, 2 a row's edge) and where.
var last_press: struct { t: i128 = 0, what: u2 = 0, r: usize = std.math.maxInt(usize), c: usize = std.math.maxInt(usize) } = .{};

/// Whether a press on `what` at `r`, `c` is the second of a double click
/// (as the system's double-click time, about: half a second); remembered.
fn doubleClick(what: u2, r: usize, c: usize) bool {
    const now = dvui.frameTimeNS();
    const dbl = last_press.what == what and last_press.r == r and last_press.c == c and now - last_press.t < 500 * std.time.ns_per_ms;
    last_press = if (dbl) .{} else .{ .t = now, .what = what, .r = r, .c = c };
    return dbl;
}

/// Column `c` as wide as its widest content (a double click on its
/// right edge, as in a spreadsheet).
fn fitColumn(si: usize, id: layout.model.ObjectId, c: usize, font: dvui.Font) void {
    const sh = doc.state.model.sheets.items[si];
    var w: f32 = 0;
    for (0..sh.gridRows()) |r| {
        const t = sh.gridCell(r, c);
        if (t.len == 0 or sh.mergeAt(r, c) != null) continue;
        var fb: [64]u8 = undefined;
        const shown = if (t[0] == '=') formulaShown(si, r, c, &fb) orelse t else t;
        // Markup as set (one line), else the text as shown.
        var mw: f32 = 0;
        if (r > 0 and t[0] != '=' and (hasMath(t) or hasCommand(t)) and
            drawCellMixed(font, .{ .w = 10_000, .h = font.lineHeight() }, 1, font.lineHeight() * 0.55, layout.Labels.plain_style, t, .black, &mw))
        {
            w = @max(w, mw);
            continue;
        }
        var ub: [256]u8 = undefined;
        w = @max(w, font.textSize(if (r > 0 and t[0] != '=') unescaped(&ub, shown) else shown).w);
    }
    if (w == 0) return;
    edit.setStyleKeyed(id, .{ .col = @intCast(c), .cols = 1 }, "width", @max(16, (w + 10) / px_per_pt), .{ "sheet width", @backingInt(id), c });
}

/// Row `r` back to the default height (a double click on its lower edge).
fn fitRow(id: layout.model.ObjectId, r: usize) void {
    var b: edit.SheetBlock = .init(dvui.currentWindow().arena());
    b.setStyle(.{ .row = @intCast(r), .rows = 1 }, "height", "") catch return;
    edit.commitBlock(id, &b, app.mergeKey(.{ "sheet height", @backingInt(id), r })) catch {};
}

/// A row's height when the sheet's style gives none: Calc's default
/// (0.45 cm, 12.8 pt), or the cell font's line and a little, if taller.
fn rowHeight(cell_font: dvui.Font) f32 {
    return @max(@round(12.8 * px_per_pt), @round(cell_font.lineHeight() + 2));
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
                // (A for's else, not the if's: the row added when no entry
                // has it.)
                for (list.items) |*t| {
                    if (t.row == r) {
                        t.h = h;
                        break;
                    }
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
        while (c + 1 < select.sheet_max_cols) : (c += 1) {
            at += g.colW(c);
            if (x < at) return c;
        }
        return c;
    }

    fn rowAt(g: *const Geo, y: f32) usize {
        var r: usize = @intFromFloat(@max(0, y / g.def_h));
        r = @min(r, select.sheet_max_rows - 1);
        while (r > 0 and g.rowY(r) > y) r -= 1;
        while (r + 1 < select.sheet_max_rows and g.rowY(r + 1) <= y) r += 1;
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

/// Whether cells (r0, c0) and (r1, c1) are in one merged block (so no
/// line between them shows); `edge` the sheet's own edge (never).
fn sameMerge(sh: *const layout.model.LegendSheet, r0: usize, c0: usize, r1: usize, c1: usize, edge: bool) bool {
    if (edge) return false;
    const a = sh.mergeAt(r0, c0) orelse return false;
    const b = sh.mergeAt(r1, c1) orelse return false;
    return a.row == b.row and a.col == b.col;
}

const outline_ink: dvui.Color = .{ .r = 0x20, .g = 0x20, .b = 0x20 };

/// An outline's line from (x0, y0) to (x1, y1) (level or upright), drawn
/// in its style; `s` the scale.
pub fn outlineLine(x0: f32, y0: f32, x1: f32, y1: f32, s: f32, l: sheet_style.Line) void {
    const level = y0 == y1;
    switch (l) {
        .none => {},
        .thin => line(x0, y0, x1, y1, s, outline_ink),
        .medium => line(x0, y0, x1, y1, 2 * s, outline_ink),
        .thick => line(x0, y0, x1, y1, 3 * s, outline_ink),
        .double => {
            const dx: f32 = if (level) 0 else 1.5 * s;
            const dy: f32 = if (level) 1.5 * s else 0;
            line(x0 - dx, y0 - dy, x1 - dx, y1 - dy, s, outline_ink);
            line(x0 + dx, y0 + dy, x1 + dx, y1 + dy, s, outline_ink);
        },
        .dashed, .dotted => {
            const on: f32 = @as(f32, if (l == .dashed) 4 else 1) * s;
            const off: f32 = @as(f32, if (l == .dashed) 3 else 2) * s;
            const len = @abs(x1 - x0) + @abs(y1 - y0);
            var t: f32 = 0;
            while (t < len) : (t += on + off) {
                const e = @min(t + on, len);
                if (level) line(x0 + t, y0, x0 + e, y0, s, outline_ink) else line(x0, y0 + t, x0, y0 + e, s, outline_ink);
            }
        },
    }
}

fn line(x0: f32, y0: f32, x1: f32, y1: f32, w: f32, color: dvui.Color) void {
    dvui.Path.stroke(.{ .points = &.{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y1 } } }, .{ .thickness = w, .color = .{ .color = color } });
}

/// Whether `p` is within `d` of rect `r`'s outline.
fn onEdge(r: dvui.Rect.Physical, p: dvui.Point.Physical, d: f32) bool {
    const inside_outer = p.x >= r.x - d and p.x <= r.x + r.w + d and p.y >= r.y - d and p.y <= r.y + r.h + d;
    const inside_inner = p.x > r.x + d and p.x < r.x + r.w - d and p.y > r.y + d and p.y < r.y + r.h - d;
    return inside_outer and !inside_inner;
}

fn ring(r: dvui.Rect.Physical, w: f32, color: dvui.Color) void {
    const x0 = r.x + w / 2;
    const y0 = r.y + w / 2;
    const x1 = r.x + r.w - w / 2;
    const y1 = r.y + r.h - w / 2;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } } }, .{ .thickness = w, .color = .{ .color = color }, .closed = true });
}

/// Each view's subscription to the sheet it shows (the reactive model:
/// `sheet_react.zig`): a shown sheet is observed, so its step runs at the
/// end of every transaction that changes what it reads.
const Watch = struct { serial: u64, si: usize, sub: layout.model.sheet_react_.Sub };
var watching: [256]?Watch = @splat(null);

fn watchSheet(v: u8, si: usize) void {
    const rt = doc.state.model.sheet_react orelse return;
    if (watching[v]) |w| {
        // Runtimes told apart by their calc's serial (unique in a run).
        if (w.serial == rt.calc.serial and w.si == si) return;
        // A runtime made again took its subscriptions with it.
        if (w.serial == rt.calc.serial) rt.unsubscribe(w.sub);
        watching[v] = null;
    }
    const sub = rt.subscribe(si) orelse return;
    watching[v] = .{ .serial = rt.calc.serial, .si = si, .sub = sub };
}

pub fn sheetView(v: u8) void {
    const id: layout.model.ObjectId = @fromBackingInt(@intCast(app.vl.views[v].target));
    const si = doc.state.model.sheetIndex(id) orelse return;
    const active = v == app.vl.active;
    if (!active) sheet_focus_for = 0;
    if (doc.sheet_sel.sheet != id) {
        doc.sheet_sel = .{ .sheet = id };
        edit.cancelDraft();
    }
    if (edit.draft) |d| if (d.sheet != id) edit.cancelDraft();
    var outer = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .background = true, .color_fill = .{ .color = app.colors.paper }, .id_extra = v });
    defer outer.deinit();
    // A press activates it.
    if (!active) for (dvui.events()) |*e| {
        if (!dvui.eventMatchSimple(e, outer.data())) continue;
        if (e.evt == .mouse and e.evt.mouse.action == .press) app.view_to_activate = v;
    };
    const m = &doc.state.model;
    watchSheet(v, si);
    const a = dvui.currentWindow().arena();
    // A key chosen elsewhere (on the canvas): its row.
    if (doc.state.context.key() != sheet_seen_ctx) {
        sheet_seen_ctx = doc.state.context.key();
        if (doc.state.context == .tile) {
            const t = doc.state.context.tile;
            const sh0 = m.sheets.items[si];
            for (sh0.dataRows(), 0..) |_, r| {
                const key = links.sheetRowKey(si, r) orelse continue;
                var near: std.ArrayList(TileId) = .empty;
                m.companions(a, key, &near) catch continue;
                if (std.mem.indexOfScalar(TileId, near.items, t) != null) {
                    edit.commitDraft();
                    doc.sheet_sel.row = r + 1;
                    doc.sheet_sel.anchor = null;
                    select.sheet_reveal = true;
                    break;
                }
            }
        }
    }
    const cell_font = ghost_pane.fieldFont();
    formula_bar.formulaBar(id, m.sheets.items[si], cell_font, v);
    var grid = dvui.box(@src(), .{}, .{ .expand = .both, .background = true, .color_fill = .{ .color = cell_fill }, .id_extra = v });
    defer grid.deinit();
    // Its keys, while it, its cell's editor or the input line has the
    // keyboard (not a dialog's field, a menu or a pane's): mode `sheet`
    // showing, `sheet.edit` editing.
    const focused = dvui.focusedWidgetId();
    const in_editor = (if (sheet_editor_id) |eid| focused == eid else false) or (if (sheet_line_id) |lid| focused == lid else false);
    const on_sheet = focused == grid.data().id;
    if (active and edit.draft == null and sheet_focus_for != sheet_display_focus and (line_done or !(if (sheet_line_id) |lid| focused == lid else false))) {
        line_done = false;
        // The keyboard, once (not every frame, which would take it from
        // a menu or a field elsewhere).
        sheet_focus_for = sheet_display_focus;
        dvui.focusWidget(grid.data().id, null, null);
    }
    if (active and on_sheet and edit.draft == null) dvui.wantTextInput(grid.data().contentRectScale().r.toNatural());
    if (active and (in_editor or on_sheet)) for (dvui.events()) |*e| {
        if (e.handled) continue;
        // Typed on before the cell's editor has the keyboard (fast
        // typing: the frame after the first key): added to the edit.
        if (on_sheet and edit.draft != null and e.evt == .text and e.target_widgetId == grid.data().id) {
            switch (e.evt.text.action) {
                .value => |tv| if (tv.txt.len > 0 and edit.draft.?.sheet == id) {
                    e.handle(@src(), grid.data());
                    const d = &edit.draft.?;
                    if (std.mem.concat(a, u8, &.{ d.text(), tv.txt })) |t| d.set(t) else |_| {}
                    dvui.refresh(null, @src(), grid.data().id);
                },
                else => {},
            }
            continue;
        }
        if (on_sheet and edit.draft == null and e.evt == .text and e.target_widgetId == grid.data().id) {
            switch (e.evt.text.action) {
                .value => |tv| if (tv.txt.len > 0) {
                    e.handle(@src(), grid.data());
                    edit.sheetEditWith(tv.txt);
                    dvui.refresh(null, @src(), grid.data().id);
                },
                else => {},
            }
            continue;
        }
        const inv = keymap.match1(e, if (edit.draft != null) kmode("sheet.edit") else kmode("sheet")) orelse continue;
        if (!runSheet(inv)) continue;
        e.handle(@src(), grid.data());
        dvui.refresh(null, @src(), grid.data().id);
    };
    // The sheet as it is after the keys' edits.
    const sh = m.sheets.items[si];
    var bad_rows: std.ArrayList(usize) = .empty;
    var bad_cols: std.ArrayList(usize) = .empty;
    m.sheetProblems(a, id, &bad_rows, &bad_cols) catch {};
    const addr_font = cell_font.larger(-1);
    const geo = Geo.make(a, sh, rowHeight(cell_font));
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
    // Frozen rows and columns (Calc's Freeze Cells): those above and left
    // of the `freeze` cell stay put, `fx` and `fy` across and down; the
    // rest scroll under them.
    const frz = sh.style.freeze() orelse [2]usize{ 0, 0 };
    const fr = @min(frz[0], select.sheet_max_rows - 1);
    const fc = @min(frz[1], select.sheet_max_cols - 1);
    const fx = @min(geo.colX(fc), area_w);
    const fy = @min(geo.rowY(fr), area_h);
    if ((select.sheet_reveal or select.reveal_end) and active) {
        const at: [2]usize = if (select.reveal_end and !select.sheet_reveal) doc.sheet_sel.anchor orelse .{ doc.sheet_sel.row, doc.sheet_sel.col } else .{ doc.sheet_sel.row, doc.sheet_sel.col };
        select.sheet_reveal = false;
        select.reveal_end = false;
        const x0 = geo.colX(@min(at[1], select.sheet_max_cols - 1));
        const x1 = x0 + geo.colW(at[1]);
        const y0 = geo.rowY(@min(at[0], select.sheet_max_rows - 1));
        const y1 = y0 + geo.rowH(at[0]);
        if (at[1] >= fc) {
            if (x0 - scroll[0] < fx) scroll[0] = @max(0, x0 - fx) else if (x1 - scroll[0] > area_w) scroll[0] = @max(0, @min(x0 - fx, x1 - area_w));
        }
        if (at[0] >= fr) {
            if (y0 - scroll[1] < fy) scroll[1] = @max(0, y0 - fy) else if (y1 - scroll[1] > area_h) scroll[1] = @max(0, @min(y0 - fy, y1 - area_h));
        }
    }
    select.page_rows = @max(1, @as(usize, @intFromFloat(@max(0, area_h) / geo.def_h)) -| 1);
    // Physical places: the cells' area starts right of the row numbers
    // and under the column letters.
    const ox = rs.r.x + addr_w * s;
    const oy = rs.r.y + head_h * s;
    const cells_clip: dvui.Rect.Physical = .{ .x = ox, .y = oy, .w = @max(0, area_w * s), .h = @max(0, area_h * s) };
    // How far the bars reach: the cells used, the selection, and a view
    // beyond (the cells go on past them).
    const used = select.lastUsed(sh);
    const ext = [2]f32{
        @max(geo.colX(@min(@max(used[1], doc.sheet_sel.col) + 1, select.sheet_max_cols)), scroll[0] + area_w) + area_w,
        @max(geo.rowY(@min(@max(used[0], doc.sheet_sel.row) + 1, select.sheet_max_rows)), scroll[1] + area_h) + area_h,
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
    const c_first = geo.colAt(fx + scroll[0]);
    const r_first = geo.rowAt(fy + scroll[1]);
    var c_last = c_first;
    while (c_last + 1 < select.sheet_max_cols and geo.colX(c_last + 1) < scroll[0] + area_w) c_last += 1;
    var r_last = r_first;
    while (r_last + 1 < select.sheet_max_rows and geo.rowY(r_last + 1) < scroll[1] + area_h) r_last += 1;
    const cellRect = struct {
        fn f(gg: *const Geo, sc: [2]f32, x: f32, y: f32, sl: f32, r: usize, c: usize, rows: usize, cols: usize) dvui.Rect.Physical {
            const x0 = gg.colX(c);
            const y0 = gg.rowY(r);
            return .{ .x = x + (x0 - sc[0]) * sl, .y = y + (y0 - sc[1]) * sl, .w = (gg.colX(c + cols) - x0) * sl, .h = (gg.rowY(r + rows) - y0) * sl };
        }
    }.f;
    // The panes drawn: frozen rows and columns (not scrolled) and the
    // rest, each clipped to its own part of the cells' area.
    const Pane = struct { r0: usize, r1: usize, c0: usize, c1: usize, sc: [2]f32, clip: dvui.Rect.Physical };
    var pane_buf: [4]Pane = undefined;
    var pane_n: usize = 0;
    for ([2]bool{ true, false }) |frozen_r| {
        if (frozen_r and fr == 0) continue;
        for ([2]bool{ true, false }) |frozen_c| {
            if (frozen_c and fc == 0) continue;
            const cy0 = if (frozen_r) 0 else fy;
            const cy1 = if (frozen_r) fy else area_h;
            const cx0 = if (frozen_c) 0 else fx;
            const cx1 = if (frozen_c) fx else area_w;
            pane_buf[pane_n] = .{
                .r0 = if (frozen_r) 0 else r_first,
                .r1 = if (frozen_r) fr - 1 else r_last,
                .c0 = if (frozen_c) 0 else c_first,
                .c1 = if (frozen_c) fc - 1 else c_last,
                .sc = .{ if (frozen_c) 0 else scroll[0], if (frozen_r) 0 else scroll[1] },
                .clip = .{ .x = ox + cx0 * s, .y = oy + cy0 * s, .w = @max(0, cx1 - cx0) * s, .h = @max(0, cy1 - cy0) * s },
            };
            pane_n += 1;
        }
    }
    const panes = pane_buf[0..pane_n];
    // The scroll a cell is drawn with: none in frozen rows and columns.
    const scOf = struct {
        fn f(sc: [2]f32, frow: usize, fcol: usize, r: usize, c: usize) [2]f32 {
            return .{ if (c < fcol) 0 else sc[0], if (r < frow) 0 else sc[1] };
        }
    }.f;
    const block = select.sheetBlock(sh);
    const many = if (block) |b| b.rows * b.cols > 1 and !(if (sh.mergeAt(b.row, b.col)) |g| std.meta.eql(g, b) else false) else false;
    const shown_col: ?usize = if (doc.state.model.texts_shown.len > 0) doc.state.model.shownColumn(sh) + 1 else null;
    const focus = dvui.themeGet().focus;

    // The pointer: choosing, dragging the fill handle, sizing columns and
    // rows, the wheel.
    const handle_r: ?dvui.Rect.Physical = if (block) |b| blk: {
        const rows = @min(b.rows, select.sheet_max_rows - b.row);
        const cols = @min(b.cols, select.sheet_max_cols - b.col);
        const br = cellRect(&geo, scOf(scroll.*, fr, fc, b.row + rows - 1, b.col + cols - 1), ox, oy, s, b.row, b.col, rows, cols);
        break :blk .{ .x = br.x + br.w - 3.5 * s, .y = br.y + br.h - 3.5 * s, .w = 7 * s, .h = 7 * s };
    } else null;
    // The block's edge, where a drag moves it (as in Calc).
    const block_r: ?dvui.Rect.Physical = if (block) |b| if (b.rows < select.sheet_max_rows and b.cols < select.sheet_max_cols and !sh.readOnly() and edit.draft == null) cellRect(&geo, scOf(scroll.*, fr, fc, b.row, b.col), ox, oy, s, b.row, b.col, b.rows, b.cols) else null else null;
    const editor_r: ?dvui.Rect.Physical = if (edit.draft) |d| if (d.sheet == id and sheet_focus_for != formula_bar.sheet_line_focus) cellRect(&geo, scOf(scroll.*, fr, fc, d.row, d.col), ox, oy, s, d.row, d.col, 1, 1) else null else null;
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .mouse) continue;
        const me = e.evt.mouse;
        const captured = dvui.captured(grid.data().id);
        if (!captured and !dvui.eventMatchSimple(e, grid.data())) continue;
        if (editor_r) |er| if (er.contains(me.p) and !captured) continue;
        const px = (me.p.x - ox) / s + (if ((me.p.x - ox) / s >= fx) scroll[0] else 0);
        const py = (me.p.y - oy) / s + (if ((me.p.y - oy) / s >= fy) scroll[1] else 0);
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
        const on_edge = if (block_r) |br| !on_handle and onEdge(br, me.p, 3 * s) else false;
        const on_bar: ?u1 = if (bars[0].track.contains(me.p)) 0 else if (bars[1].track.contains(me.p)) 1 else null;
        switch (me.action) {
            .position => {
                if (on_edge or press == .move) dvui.cursorSet(.arrow_all) else if (col_edge != null or press == .col_size) dvui.cursorSet(.arrow_w_e) else if (row_edge != null or press == .row_size) dvui.cursorSet(.arrow_n_s) else if (on_handle or press == .fill) dvui.cursorSet(.crosshair);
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
            .press => if (me.button == .right and on_bar == null) {
                // The context menu, on the cell, row or column pressed
                // (chosen first unless it is in the block chosen).
                e.handle(@src(), grid.data());
                app.view_to_activate = v;
                edit.commitDraft();
                const r = @min(geo.rowAt(@max(0, py)), select.sheet_max_rows - 1);
                const c = @min(geo.colAt(@max(0, px)), select.sheet_max_cols - 1);
                const inside = if (select.sheetBlock(sh)) |b| doc.sheet_sel.sheet == id and (in_top or r >= b.row and r < b.row + b.rows) and (in_left or c >= b.col and c < b.col + b.cols) else false;
                if (!inside) {
                    if (in_top and !in_left) {
                        doc.sheet_sel = .{ .sheet = id, .row = 0, .col = c, .anchor = .{ select.sheet_max_rows - 1, c } };
                    } else if (in_left and !in_top) {
                        doc.sheet_sel = .{ .sheet = id, .row = r, .col = 0, .anchor = .{ r, select.sheet_max_cols - 1 } };
                    } else if (!in_top and !in_left) doc.sheet_sel = .{ .sheet = id, .row = r, .col = c };
                }
                menu_at = .{ .v = v, .p = me.p.toNatural() };
                dvui.refresh(null, @src(), grid.data().id);
            } else if (me.button.pointer() and !in_top and !in_left and on_bar == null and edit.draft != null and edit.draft.?.sheet == id and edit.pointAt() != null) {
                // Typing a formula: the cell clicked (a block dragged over)
                // goes into it as an address, the edit going on.
                e.handle(@src(), grid.data());
                const r = @min(geo.rowAt(py), select.sheet_max_rows - 1);
                const c = @min(geo.colAt(px), select.sheet_max_cols - 1);
                edit.point(r, c, r, c);
                press = .{ .point = .{ r, c } };
                dvui.captureMouse(grid.data(), e.num);
                dvui.refresh(null, @src(), grid.data().id);
            } else if (me.button.pointer()) {
                e.handle(@src(), grid.data());
                app.view_to_activate = v;
                dvui.focusWidget(grid.data().id, null, e.num);
                // The keyboard taken again next frame too (a press may
                // leave it elsewhere).
                sheet_focus_for = 0;
                const shift = me.mod.shift();
                const r = @min(geo.rowAt(py), select.sheet_max_rows - 1);
                const c = @min(geo.colAt(px), select.sheet_max_cols - 1);
                if (on_bar) |ax| {
                    // A thumb dragged; the track pressed: a page that way.
                    const b = bars[ax];
                    const p = if (ax == 0) me.p.x else me.p.y;
                    const t0 = if (ax == 0) b.thumb.x else b.thumb.y;
                    const t1 = t0 + (if (ax == 0) b.thumb.w else b.thumb.h);
                    const page = if (ax == 0) area_w else area_h;
                    if (p < t0) scroll[ax] = @max(0, scroll[ax] - page) else if (p > t1) scroll[ax] += page else press = .{ .bar = .{ .axis = ax, .at = scroll[ax], .from = p } };
                } else if (col_edge) |ce| {
                    if (doubleClick(1, 0, ce)) fitColumn(si, id, ce, cell_font) else press = .{ .col_size = .{ .col = ce, .w = geo.colW(ce), .x = me.p.x } };
                } else if (row_edge) |re| {
                    if (doubleClick(2, re, 0)) fitRow(id, re) else press = .{ .row_size = .{ .row = re, .h = geo.rowH(re), .y = me.p.y } };
                } else if (on_edge and !in_top and !in_left) {
                    press = .{ .move = .{ .from = .{ r, c }, .to = .{ r, c } } };
                } else if (on_handle and !sh.readOnly()) {
                    edit.commitDraft();
                    press = .{ .fill = .{ r, c } };
                } else if (in_top and in_left) {
                    select.sheetSelectAll();
                } else if (in_top) {
                    // A column's letter: the whole column.
                    edit.commitDraft();
                    if (shift and doc.sheet_sel.sheet == id and doc.sheet_sel.anchor != null) {
                        doc.sheet_sel.anchor = .{ select.sheet_max_rows - 1, c };
                    } else {
                        doc.sheet_sel = .{ .sheet = id, .row = 0, .col = c, .anchor = .{ select.sheet_max_rows - 1, c } };
                    }
                } else if (in_left) {
                    edit.commitDraft();
                    if (shift and doc.sheet_sel.sheet == id and doc.sheet_sel.anchor != null) {
                        doc.sheet_sel.anchor = .{ r, select.sheet_max_cols - 1 };
                    } else {
                        doc.sheet_sel = .{ .sheet = id, .row = r, .col = 0, .anchor = .{ r, select.sheet_max_cols - 1 } };
                    }
                } else if (shift and doc.sheet_sel.sheet == id) {
                    edit.commitDraft();
                    doc.sheet_sel.anchor = .{ r, c };
                } else {
                    const g = sh.mergeAt(r, c);
                    const rr = if (g) |gg| gg.row else r;
                    const cc = if (g) |gg| gg.col else c;
                    if (doubleClick(0, rr, cc) and doc.sheet_sel.row == rr and doc.sheet_sel.col == cc and edit.draft == null) {
                        // A double click edits the cell (a single one on
                        // the chosen cell does nothing, as in Calc).
                        doc.sheet_sel.anchor = null;
                        edit.startEdit(null);
                    } else {
                        edit.commitDraft();
                        doc.sheet_sel = .{ .sheet = id, .row = rr, .col = cc };
                        select.tab_col = null;
                        select.sheetSelectKey(si);
                        press = .select;
                    }
                }
                if (press != .none) dvui.captureMouse(grid.data(), e.num);
                dvui.refresh(null, @src(), grid.data().id);
            },
            .motion => if (captured) {
                e.handle(@src(), grid.data());
                const r = @min(geo.rowAt(@max(0, py)), select.sheet_max_rows - 1);
                const c = @min(geo.colAt(@max(0, px)), select.sheet_max_cols - 1);
                switch (press) {
                    .select => doc.sheet_sel.anchor = if (r == doc.sheet_sel.row and c == doc.sheet_sel.col) null else .{ r, c },
                    .fill => press = .{ .fill = .{ r, c } },
                    .point => |p0| edit.point(p0[0], p0[1], r, c),
                    .move => |*mv| mv.to = .{ r, c },
                    .col_size => |cs| {
                        const w = @max(8, cs.w + (me.p.x - cs.x) / s);
                        edit.setStyleKeyed(id, .{ .col = @intCast(cs.col), .cols = 1 }, "width", w / px_per_pt, .{ "sheet width", @backingInt(id), cs.col });
                    },
                    .row_size => |rz| {
                        const h = @max(8, rz.h + (me.p.y - rz.y) / s);
                        edit.setStyleKeyed(id, .{ .row = @intCast(rz.row), .rows = 1 }, "height", h / px_per_pt, .{ "sheet height", @backingInt(id), rz.row });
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
                    .fill => |to| edit.fillTo(to),
                    .move => |mv| if (block) |b| {
                        const dr = @as(i64, @intCast(mv.to[0])) - @as(i64, @intCast(mv.from[0]));
                        const dc = @as(i64, @intCast(mv.to[1])) - @as(i64, @intCast(mv.from[1]));
                        // Not moved: a click, on the cell pressed.
                        if (dr != 0 or dc != 0) edit.moveBlock(b, dr, dc) else doc.sheet_sel = .{ .sheet = id, .row = mv.from[0], .col = mv.from[1] };
                    },
                    else => {},
                }
                press = .none;
                dvui.captureMouse(null, e.num);
                dvui.refresh(null, @src(), grid.data().id);
            },
            else => {},
        }
    }
    const blk = select.sheetBlock(sh);

    // Cells: fills and rules first, then their content over them (text
    // runs on over empty cells right of it), merges, the selection, and
    // the column letters and row numbers last, over all.
    for (panes) |pn| {
        const prev = dvui.clip(pn.clip);
        defer dvui.clipSet(prev);
        for (pn.r0..pn.r1 + 1) |r| for (pn.c0..pn.c1 + 1) |c| {
            const cr = cellRect(&geo, pn.sc, ox, oy, s, r, c, 1, 1);
            const look = cellLook(si, sh, r, c);
            const is_shown = if (shown_col) |sc| c == sc else false;
            const fill = if (is_shown) cell_fill.lerp(focus, if (r == 0) 0.3 else 0.06) else look.fill orelse cell_fill;
            cr.fill(.{}, .{ .color = .{ .color = fill } });
            line(cr.x + cr.w, cr.y, cr.x + cr.w, cr.y + cr.h, s, cell_rule);
            line(cr.x, cr.y + cr.h, cr.x + cr.w, cr.y + cr.h, s, cell_rule);
        };
        // Content.
        for (pn.r0..pn.r1 + 1) |r| {
            const dr = r -| 1;
            const missing = r > 0 and r < sh.gridRows() and std.mem.indexOfScalar(usize, bad_rows.items, dr) != null and !app.interfaceRow(sh.gridCell(r, 0));
            for (pn.c0..pn.c1 + 1) |c| {
                if (sh.mergeAt(r, c) != null) continue;
                if (edit.draft) |d| if (d.row == r and d.col == c and editor_r != null) continue;
                const text = sh.gridCell(r, c);
                if (text.len == 0) {
                    // A value an array beside it spilled here.
                    var sb: [64]u8 = undefined;
                    const t = doc.state.model.sheetSpillShown(si, r, c, &sb) orelse continue;
                    const cr = cellRect(&geo, pn.sc, ox, oy, s, r, c, 1, 1);
                    const look = cellLook(si, sh, r, c);
                    const right = numeric(sh.gridFormat(c), t);
                    drawText(cell_font, t, cr, s, gx(look.al, if (right) 1 else 0), cr, look.ink orelse cell_ink);
                    continue;
                }
                const cr = cellRect(&geo, pn.sc, ox, oy, s, r, c, 1, 1);
                const look = cellLook(si, sh, r, c);
                const font = if (look.bold) cell_font.withWeight(.bold) else cell_font;
                const unused = r == 0 and c > 0 and std.mem.indexOfScalar(usize, bad_cols.items, c - 1) != null;
                const ink: dvui.Color = if ((c == 0 and missing) or unused) app.colors.overflow else look.ink orelse cell_ink;
                cellContent(si, sh, r, c, text, cr, s, font, look, ink, &geo, pn.sc, ox, oy, pn.c1, cell_font);
            }
        }
        // Merges: their block filled over the cells' rules, their first
        // cell's content in it.
        var mi = sh.eachMerge();
        while (mi.next()) |g| {
            if (g.row > pn.r1 or g.row + g.rows <= pn.r0 or g.col > pn.c1 or g.col + g.cols <= pn.c0) continue;
            const rr = cellRect(&geo, pn.sc, ox, oy, s, g.row, g.col, g.rows, g.cols);
            const look = cellLook(si, sh, g.row, g.col);
            rr.fill(.{}, .{ .color = .{ .color = look.fill orelse cell_fill } });
            line(rr.x + rr.w, rr.y, rr.x + rr.w, rr.y + rr.h, s, cell_rule);
            line(rr.x, rr.y + rr.h, rr.x + rr.w, rr.y + rr.h, s, cell_rule);
            if (edit.draft) |d| if (d.row == g.row and d.col == g.col and editor_r != null) continue;
            const font = if (look.bold) cell_font.withWeight(.bold) else cell_font;
            cellContent(si, sh, g.row, g.col, sh.gridCell(g.row, g.col), rr, s, font, look, look.ink orelse cell_ink, null, pn.sc, ox, oy, pn.c1, cell_font);
        }
        // Outlines: each line between cells once, over fills and merges.
        if (sh.style.hasOutlines()) {
            for (pn.r0..pn.r1 + 2) |r| for (pn.c0..pn.c1 + 2) |c| {
                if (c <= pn.c1) {
                    const l = sh.style.outline(true, r, c);
                    if (l != .none and !sameMerge(sh, r -| 1, c, r, c, r == 0)) {
                        const cr = cellRect(&geo, pn.sc, ox, oy, s, r, c, 1, 1);
                        outlineLine(cr.x, cr.y, cr.x + cr.w, cr.y, s, l);
                    }
                }
                if (r <= pn.r1) {
                    const l = sh.style.outline(false, c, r);
                    if (l != .none and !sameMerge(sh, r, c -| 1, r, c, c == 0)) {
                        const cr = cellRect(&geo, pn.sc, ox, oy, s, r, c, 1, 1);
                        outlineLine(cr.x, cr.y, cr.x, cr.y + cr.h, s, l);
                    }
                }
            };
        }
        // The selection: a block shaded, the chosen cell ringed, the fill
        // handle at the block's corner.
        if (blk) |b| {
            const br = cellRect(&geo, pn.sc, ox, oy, s, b.row, b.col, @min(b.rows, select.sheet_max_rows - b.row), @min(b.cols, select.sheet_max_cols - b.col));
            if (many) {
                br.fill(.{}, .{ .color = .{ .color = focus.opacity(if (active) 0.16 else 0.08) } });
                ring(br, s, focus.opacity(0.8));
            }
            const sel_g = sh.mergeAt(doc.sheet_sel.row, doc.sheet_sel.col);
            const cr = if (sel_g) |g| cellRect(&geo, pn.sc, ox, oy, s, g.row, g.col, g.rows, g.cols) else cellRect(&geo, pn.sc, ox, oy, s, doc.sheet_sel.row, doc.sheet_sel.col, 1, 1);
            ring(cr, 2 * s, if (active) focus else focus.opacity(0.5));
            if (!sh.readOnly()) {
                const hr: dvui.Rect.Physical = .{ .x = br.x + br.w - 3 * s, .y = br.y + br.h - 3 * s, .w = 6 * s, .h = 6 * s };
                hr.fill(.{}, .{ .color = .{ .color = focus } });
            }
        }
        // The block being moved: where it will go outlined.
        if (press == .move) if (blk) |b| {
            const mv = press.move;
            const r0 = @as(i64, @intCast(b.row)) + @as(i64, @intCast(mv.to[0])) - @as(i64, @intCast(mv.from[0]));
            const c0 = @as(i64, @intCast(b.col)) + @as(i64, @intCast(mv.to[1])) - @as(i64, @intCast(mv.from[1]));
            if (r0 >= 0 and c0 >= 0) ring(cellRect(&geo, pn.sc, ox, oy, s, @intCast(r0), @intCast(c0), b.rows, b.cols), 2 * s, focus.opacity(0.7));
        };
        // The fill handle being dragged: the cells it will fill outlined.
        if (press == .fill) if (blk) |b| {
            const to = press.fill;
            const down = to[0] >= b.row + b.rows;
            const rows = if (down) to[0] + 1 - b.row else b.rows;
            const cols = if (!down and to[1] >= b.col + b.cols) to[1] + 1 - b.col else b.cols;
            ring(cellRect(&geo, pn.sc, ox, oy, s, b.row, b.col, rows, cols), s, focus);
        };
    }
    // The column letters and row numbers, fixed while the cells scroll;
    // those of the selection lit.
    {
        const head_fill = app.colors.titlebar;
        const lit_fill = head_fill.lerp(focus, 0.3);
        // Light guides; those of the selection in the ink.
        const ink = app.colors.chrome_muted.opacity(0.7);
        const lit_ink = dvui.themeGet().color(.window, .text);
        const top: dvui.Rect.Physical = .{ .x = rs.r.x, .y = rs.r.y, .w = rs.r.w, .h = head_h * s };
        top.fill(.{}, .{ .color = .{ .color = head_fill } });
        {
            for (panes) |pn| for (pn.c0..pn.c1 + 1) |c| {
                if (pn.r0 != r_first) continue;
                const prev = dvui.clip(.{ .x = pn.clip.x, .y = rs.r.y, .w = pn.clip.w, .h = head_h * s });
                defer dvui.clipSet(prev);
                const x0 = ox + (geo.colX(c) - pn.sc[0]) * s;
                const w = geo.colW(c) * s;
                const r: dvui.Rect.Physical = .{ .x = x0, .y = rs.r.y, .w = w, .h = head_h * s };
                const lit = if (blk) |b| c >= b.col and c < b.col + b.cols else false;
                if (lit) r.fill(.{}, .{ .color = .{ .color = lit_fill } });
                line(x0 + w, rs.r.y, x0 + w, rs.r.y + head_h * s, s, app.colors.edge.opacity(0.3));
                drawText(addr_font, layout.model.Model.columnLetters(a, c) catch "", r, s, 0.5, r, if (lit) lit_ink else ink);
            };
        }
        const left: dvui.Rect.Physical = .{ .x = rs.r.x, .y = oy, .w = addr_w * s, .h = cells_clip.h };
        left.fill(.{}, .{ .color = .{ .color = head_fill } });
        {
            for (panes) |pn| for (pn.r0..pn.r1 + 1) |r| {
                if (pn.c0 != c_first) continue;
                const prev = dvui.clip(.{ .x = left.x, .y = pn.clip.y, .w = left.w, .h = pn.clip.h });
                defer dvui.clipSet(prev);
                const y0 = oy + (geo.rowY(r) - pn.sc[1]) * s;
                const h = geo.rowH(r) * s;
                const rr: dvui.Rect.Physical = .{ .x = rs.r.x, .y = y0, .w = addr_w * s, .h = h };
                const lit = if (blk) |b| r >= b.row and r < b.row + b.rows else false;
                if (lit) rr.fill(.{}, .{ .color = .{ .color = lit_fill } });
                line(rs.r.x, y0 + h, rs.r.x + addr_w * s, y0 + h, s, app.colors.edge.opacity(0.3));
                var nb: [16]u8 = undefined;
                drawText(addr_font, std.fmt.bufPrint(&nb, "{d}", .{r + 1}) catch "", rr, s, 0.5, rr, if (lit) lit_ink else ink);
            };
        }
        line(ox, rs.r.y, ox, rs.r.y + rs.r.h, s, app.colors.edge.opacity(0.4));
        line(rs.r.x, oy, rs.r.x + rs.r.w, oy, s, app.colors.edge.opacity(0.4));
        // Where the frozen part ends: a firmer line, as Calc's.
        if (fc > 0) line(ox + fx * s, rs.r.y, ox + fx * s, oy + area_h * s, s, app.colors.ink.opacity(0.7));
        if (fr > 0) line(rs.r.x, oy + fy * s, ox + area_w * s, oy + fy * s, s, app.colors.ink.opacity(0.7));
    }
    // The scroll bars.
    for (bars) |b| {
        b.track.fill(.{}, .{ .color = .{ .color = app.colors.titlebar } });
        b.thumb.fill(.{}, .{ .color = .{ .color = app.colors.ink.opacity(if (press == .bar) 0.45 else 0.28) } });
    }
    contextMenu(v);
    // The editor, in the cell being edited.
    sheet_editor_id = null;
    if (editor_r) |er| {
        const d = &edit.draft.?;
        const nat: dvui.Rect = .{ .x = (er.x - rs.r.x) / s, .y = (er.y - rs.r.y) / s, .w = @max(er.w / s, 40), .h = er.h / s };
        var te = dvui.textEntry(@src(), .{}, .{ .rect = nat, .font = cell_font, .id_extra = v, .margin = .{}, .padding = .{ .x = 3, .w = 3 }, .border = .all(2), .color_border = .{ .color = focus }, .background = true, .color_fill = .{ .color = dvui.Color.white }, .color_text = .{ .color = cell_ink } });
        defer te.deinit();
        sheet_editor_id = te.data().id;
        const here = (@as(u64, d.row) << 16) | d.col | (@as(u64, @as(u32, @truncate(@backingInt(id)))) << 32);
        if (sheet_focus_for != here) {
            sheet_focus_for = here;
            te.textSet(d.text(), false);
            dvui.focusWidget(te.data().id, null, null);
            te.textLayout.selection.moveCursor(te.len, false);
        } else if (te.text_changed) {
            d.set(te.textGet());
            edit.point_from = null;
        } else if (!std.mem.eql(u8, te.textGet(), d.text())) te.textSet(d.text(), false);
    }
    // A function the formula's last word begins: shown under the cell
    // (or the input line), Enter takes it (as Calc's tip).
    if (edit.draft != null and edit.draft.?.sheet == id) if (edit.completion()) |cp| {
        const up = std.ascii.allocUpperString(a, cp.name) catch cp.name;
        const tip = std.fmt.allocPrint(a, "{s}()  Enter", .{up}) catch up;
        const at = editor_r orelse cellRect(&geo, scOf(scroll.*, fr, fc, edit.draft.?.row, edit.draft.?.col), ox, oy, s, edit.draft.?.row, edit.draft.?.col, 1, 1);
        const sz = cell_font.textSize(tip);
        const tr: dvui.Rect.Physical = .{ .x = at.x, .y = at.y + at.h + 2 * s, .w = (sz.w + 12) * s, .h = (sz.h + 6) * s };
        tr.fill(.all(3 * s), .{ .color = .{ .color = dvui.Color{ .r = 0xff, .g = 0xff, .b = 0xe0 } } });
        dvui.renderText(.{ .font = cell_font, .text = tip, .rs = .{ .r = tr, .s = s }, .p = .{ .x = tr.x + 6 * s, .y = tr.y + 3 * s }, .color = cell_ink }) catch {};
    };
}

/// A cell's content drawn in its rect `cr`: a value (a number right, text
/// left; a formula's result; flagged when its column does not read it), a
/// colour's swatch, a legend's glyphics as the canvas sets them, or text,
/// which runs on over the empty cells right of it (`geo`; null for a
/// merged cell, kept within).
fn cellContent(si: usize, sh: *const layout.model.LegendSheet, r: usize, c: usize, text_in: []const u8, cr: dvui.Rect.Physical, s: f32, font: dvui.Font, look: Look, ink: dvui.Color, geo: ?*const Geo, scroll: [2]f32, ox: f32, oy: f32, c_last: usize, cell_font: dvui.Font) void {
    if (text_in.len == 0) return;
    // Math between dollars in any sheet's cell (not a title, not a
    // formula), typeset inline on the cell's line as the canvas sets it
    // (the owner, 2026-12-12); the input line and the cell's editor show
    // the markup. A command outside math (\textbf{…}) is set as markup
    // too; an escaped character (\%, \$) is shown without its backslash
    // (`unescaped`, below), the input line and the editor keeping it.
    if (r > 0 and text_in[0] != '=' and (hasMath(text_in) or hasCommand(text_in))) {
        const inner: dvui.Rect.Physical = .{ .x = cr.x + 4 * s, .y = cr.y, .w = @max(0, cr.w - 8 * s), .h = cr.h };
        const prev = dvui.clip(cr);
        defer dvui.clipSet(prev);
        // Ordinary math, as KaTeX sets it, not in the style of the track
        // the cell may feed (the owner, 2026-12-12).
        if (drawCellMixed(font, inner, s, cell_font.lineHeight() * 0.55 * s, layout.Labels.plain_style, text_in, ink, null)) return;
    }
    var ub: [256]u8 = undefined;
    const text = if (r > 0 and text_in[0] != '=') unescaped(&ub, text_in) else text_in;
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
        if (look.format) |f| if (f.format == .colour and !f.label) return;
        var fb: [64]u8 = undefined;
        const shown = if (ms.kind == .reference or ms.kind == .colour) null else formulaShown(si, r, c, &fb);
        const fault = if (shown) |f| f.len > 0 and f[0] == '#' else false;
        var db: [64]u8 = undefined;
        const raw = shown orelse text;
        const right = numeric(ms, raw);
        // In its number format (a number shown so; Text shows as typed).
        const fmt_ = if (look.format) |f| (if (f.format == .general or f.format == .text or f.format == .colour) null else f) else null;
        const t = if (fmt_) |f| (if (std.fmt.parseFloat(f64, std.mem.trim(u8, raw, " "))) |x| layout.sheet.numfmt.show(&db, x, f) else |_| raw) else raw;
        if (!right and geo != null) return spill(font, t, cr, s, look, if (ok and !fault) ink else app.colors.overflow, sh, r, c, geo.?, scroll, ox, oy, c_last);
        drawText(font, t, cr, s, gx(look.al, if (right) 1 else 0), cr, if (ok and !fault) ink else app.colors.overflow);
        return;
    }
    // A markup cell, set as the canvas sets it (not a title or a name).
    if (r > 0 and c > 0) {
        const inner: dvui.Rect.Physical = .{ .x = cr.x + 4 * s, .y = cr.y, .w = @max(0, cr.w - 8 * s), .h = cr.h };
        const prev = dvui.clip(cr);
        defer dvui.clipSet(prev);
        if (drawCellMarkup(inner, 0, cell_font.lineHeight() * 0.55 * s, sheetCellStyle(si, r - 1, c), text, ink)) return;
    }
    var hb: [96]u8 = undefined;
    const is_shown = r == 0 and doc.state.model.texts_shown.len > 0 and sh.columnCount() > 0 and c == doc.state.model.shownColumn(sh) + 1 and c > 1;
    const label = if (is_shown) std.fmt.bufPrint(&hb, "{s} \u{2022} shown", .{text}) catch text else text;
    if (geo) |g| return spill(font, label, cr, s, look, ink, sh, r, c, g, scroll, ox, oy, c_last);
    drawText(font, label, cr, s, gx(look.al, 0), cr, ink);
}

/// Whether `text` holds math between dollars: a `$` (not `\$`) with
/// another after it.
fn hasMath(text: []const u8) bool {
    var open = false;
    for (text, 0..) |ch, i| {
        if (ch != '$' or (i > 0 and text[i - 1] == '\\')) continue;
        if (open) return true;
        open = true;
    }
    return false;
}

/// Whether `text` holds a markup command: a backslash and a letter.
fn hasCommand(text: []const u8) bool {
    for (text[0 .. text.len -| 1], 0..) |ch, i| if (ch == '\\' and std.ascii.isAlphabetic(text[i + 1])) return true;
    return false;
}

/// `text` with each escaped character (`\%`, `\$`, `\\`) as itself, in
/// `buf` (`text` as it is when it has none, or is too long).
fn unescaped(buf: []u8, text: []const u8) []const u8 {
    if (std.mem.indexOfScalar(u8, text, '\\') == null or text.len > buf.len) return text;
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '\\' and i + 1 < text.len and !std.ascii.isAlphanumeric(text[i + 1]) and text[i + 1] != ' ') i += 1;
        buf[n] = text[i];
        n += 1;
    }
    return buf[0..n];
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

/// The text style cell `col` of row `row` of sheet `si` is shown in: that
/// of the slot it fills on its key (a legend sheet), or of the caption or
/// track the row holds the text of (a text sheet); `.none` (the first
/// style) when nothing says.
fn sheetCellStyle(si: usize, row: usize, col: usize) layout.model.StyleId {
    const m = &doc.state.model;
    const sh = m.sheets.items[si];
    const link = links.sheetRowLink(si, row) orelse return .none;
    if (m.tileIndex(link) == null) {
        for (m.sketches.items) |it| for (it.captions.items) |sc| if (sc.id == link) return refId(sc.style);
        if (m.trackWithId(link)) |t| return refId(m.regionsIn(t.parent)[t.region].style);
        return .none;
    }
    if (col == 0 or col > sh.columnCount()) return .none;
    if (m.tileIndex(link) == null) return .none;
    const slot = sh.title(col - 1);
    var near: std.ArrayList(TileId) = .empty;
    m.companions(dvui.currentWindow().arena(), link, &near) catch return .none;
    for (near.items) |t| if (m.tileTrackNamed(t, slot)) |track| {
        for (m.prototypeOf(t).tracks.items) |tt| if (tt.id == track) return refId(tt.style);
    };
    return .none;
}

/// A data sheet's cell mixing text and markup, on one line in `rect`: its
/// plain text in the cell's own font, as any cell's (the owner,
/// 2026-12-12: not the legend style's face), its math between dollars and
/// its commands set by glyphic in `style` on the same baseline, at cap
/// height `cap_px`. False when a piece cannot be set.
fn drawCellMixed(font: dvui.Font, rect: dvui.Rect.Physical, s: f32, cap_px: f32, style: layout.model.StyleId, text: []const u8, ink: dvui.Color, width: ?*f32) bool {
    const labels = if (doc.state.labels) |*l| l else return false;
    const st = labels.context(style) orelse return false;
    if (!(st.cap_height > 0)) return false;
    const gs: f64 = cap_px / st.cap_height;
    // Pieces: text, and whether glyphic sets it.
    var pieces: [32]Piece = undefined;
    var n: usize = 0;
    var i: usize = 0;
    var start: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '\\') {
            i += 1;
            continue;
        }
        if (text[i] != '$') continue;
        // The closing dollar.
        var j = i + 1;
        while (j < text.len and !(text[j] == '$' and text[j - 1] != '\\')) : (j += 1) {}
        if (j >= text.len) break;
        if (i > start) if (!splitText(&pieces, &n, text[start..i], false)) return false;
        if (!splitText(&pieces, &n, text[i + 1 .. j], true)) return false;
        start = j + 1;
        i = j;
    }
    if (start < text.len) if (!splitText(&pieces, &n, text[start..], false)) return false;
    for (pieces[0..n]) |p| if (p.set) {
        var mb: [256]u8 = undefined;
        _ = (labels.line(style, emptyBase(&mb, p.t)) catch return false) orelse return false;
    };
    var asc: f32 = 0;
    const lh = font.textSizeEx("Xg", .{ .ascent_out = &asc }).h;
    const top = rect.y + (rect.h - lh * s) / 2;
    const base = top + asc * s;
    var x = rect.x;
    // Only measured (`width`: its width, unscaled).
    defer if (width) |w| {
        w.* = (x - rect.x) / s;
    };
    const prev = dvui.clip(rect);
    defer dvui.clipSet(prev);
    for (pieces[0..n]) |p| {
        const t = p.t;
        if (!p.set) {
            var ub: [256]u8 = undefined;
            const u = unescaped(&ub, t);
            if (width == null) dvui.renderText(.{ .font = font, .text = u, .rs = .{ .r = rect, .s = s }, .p = .{ .x = x, .y = top }, .color = ink }) catch {};
            x += font.textSize(u).w * s;
            continue;
        }
        var mb: [256]u8 = undefined;
        const r = (labels.line(style, emptyBase(&mb, t)) catch return false) orelse return false;
        const d = r.design;
        const fr: canvas_paint.PxFrame = .{ .ox = x - d.x0 * gs, .oy = base, .s = gs };
        if (width != null) {
            x += @floatCast((d.x1 - d.x0) * gs);
            continue;
        }
        const from_atlas = canvas_paint.drawRenderGlyphs(rect, r, fr, ink);
        const flat = doc.state.flat.getWith(r, app.faceTable(), from_atlas) catch &.{};
        for (flat) |piece| {
            const color: dvui.Color = switch (piece.kind) {
                .ink => ink,
                .faint => ink.opacity(0.35),
                .placeholder => app.colors.select.opacity(0.7),
            };
            canvas_paint.fillRegionIn(piece.region, fr, .{ .flat = color });
        }
        x += @floatCast((d.x1 - d.x0) * gs);
    }
    return true;
}

const Piece = struct { t: []const u8, set: bool };

/// Adds `src` (math between dollars when `math`, without them) to
/// `pieces`, a top-level `\\text{…}` (not a script's) split out as plain
/// text in the cell's font, its spaces kept; false when they are full.
fn splitText(pieces: []Piece, n: *usize, src: []const u8, math: bool) bool {
    const a = dvui.currentWindow().arena();
    var depth: usize = 0;
    var from: usize = 0;
    var i: usize = 0;
    while (i < src.len) : (i += 1) {
        switch (src[i]) {
            '{' => depth += 1,
            '}' => depth -|= 1,
            '\\' => {
                const rest = src[i..];
                const len: usize = if (std.mem.startsWith(u8, rest, "\\textrm{")) 8 else if (std.mem.startsWith(u8, rest, "\\text{")) 6 else 0;
                if (len == 0 or depth > 0 or scriptBefore(src[from..i])) {
                    i += 1;
                    continue;
                }
                var j = i + len;
                var d: usize = 1;
                while (j < src.len) : (j += 1) {
                    if (src[j] == '{') d += 1;
                    if (src[j] == '}') {
                        d -= 1;
                        if (d == 0) break;
                    }
                }
                if (!addPiece(pieces, n, a, src[from..i], math)) return false;
                if (n.* >= pieces.len) return false;
                pieces[n.*] = .{ .t = src[i + len .. @min(j, src.len)], .set = false };
                n.* += 1;
                i = @min(j, src.len);
                from = @min(j + 1, src.len);
            },
            else => {},
        }
    }
    return addPiece(pieces, n, a, src[from..], math);
}

/// Whether math `before` ends on a script mark (`x^`), whose argument the
/// next group is.
fn scriptBefore(before: []const u8) bool {
    const t = std.mem.trimEnd(u8, before, " ");
    return t.len > 0 and (t[t.len - 1] == '^' or t[t.len - 1] == '_');
}

fn addPiece(pieces: []Piece, n: *usize, a: std.mem.Allocator, t: []const u8, math: bool) bool {
    if (std.mem.trim(u8, t, " ").len == 0 and math) return true;
    if (t.len == 0) return true;
    if (n.* >= pieces.len) return false;
    pieces[n.*] = if (math) .{ .t = std.fmt.allocPrint(a, "${s}$", .{t}) catch return false, .set = true } else .{ .t = t, .set = hasCommand(t) };
    n.* += 1;
    return true;
}

/// Math opening on a script (`$^{-1}$`, after text in a cell) with an
/// empty base before it, as TeX sets it, not a placeholder.
fn emptyBase(buf: []u8, t: []const u8) []const u8 {
    if (!(t.len > 2 and t.len + 2 <= buf.len and t[0] == '$' and (t[1] == '^' or t[1] == '_'))) return t;
    return std.fmt.bufPrint(buf, "$\u{200B}{s}", .{t[1..]}) catch t;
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
    const fr: canvas_paint.PxFrame = .{ .ox = rect.x + pad - d.x0 * s, .oy = rect.y + rect.h / 2 + (d.y0 + d.y1) / 2 * s, .s = s };
    const prev_clip = dvui.clip(rect);
    defer dvui.clipSet(prev_clip);
    const from_atlas = canvas_paint.drawRenderGlyphs(rect, r, fr, ink);
    const pieces = doc.state.flat.getWith(r, app.faceTable(), from_atlas) catch return from_atlas;
    for (pieces) |piece| {
        const color: dvui.Color = switch (piece.kind) {
            .ink => ink,
            .faint => ink.opacity(0.35),
            .placeholder => app.colors.select.opacity(0.7),
        };
        canvas_paint.fillRegionIn(piece.region, fr, .{ .flat = color });
    }
    return true;
}

/// Runs a sheet action (a key's, or the context menu's) on the selection;
/// whether it was one.
pub fn runSheet(inv: keymap.Invocation) bool {
    const act = inv.action;
    if (act == kact("sheet.move")) {
        select.sheetMove(inv.arg);
    } else if (act == kact("sheet.jump")) {
        select.sheetMove(20 + inv.arg);
    } else if (act == kact("sheet.extend")) {
        select.sheetExtend(inv.arg);
    } else if (act == kact("sheet.edit.arrow")) {
        // Left and Right: the caret's, unless the edit began by
        // typing over the cell.
        if (edit.draft == null or !edit.draft.?.typed) return false;
        select.sheetMove(inv.arg);
    } else if (act == kact("sheet.merge")) {
        edit.sheetMerge(inv.arg);
    } else if (act == kact("sheet.clear")) {
        edit.sheetClear();
        if (inv.arg == 1) edit.startEdit("");
    } else if (act == kact("sheet.edit")) {
        edit.startEdit(null);
    } else if (act == kact("sheet.edit.leave")) {
        edit.cancelDraft();
    } else if (act == kact("sheet.copy")) {
        edit.sheetCopy();
    } else if (act == kact("sheet.cut")) {
        edit.sheetCut();
    } else if (act == kact("sheet.paste")) {
        edit.sheetPaste();
    } else if (act == kact("sheet.fill")) {
        edit.sheetFill(inv.arg);
    } else if (act == kact("sheet.insert")) {
        edit.sheetInsert(inv.arg == 1);
    } else if (act == kact("sheet.freeze")) {
        edit.sheetFreeze(inv.arg);
    } else if (act == kact("sheet.delete")) {
        edit.sheetDelete(inv.arg == 1);
    } else if (act == kact("sheet.select-all")) {
        select.sheetSelectAll();
    } else return false;
    return true;
}

/// What the status line says about the sheet shown: the block chosen,
/// how many of its cells hold something and, of those holding numbers,
/// their sum and average (as a spreadsheet's status bar); the sheet's
/// size and whether it can be edited.
pub const Status = struct {
    block: []const u8 = "",
    filled: usize = 0,
    numbers: usize = 0,
    sum: f64 = 0,
    rows: usize = 0,
    cols: usize = 0,
    read_only: bool = false,
    kind: []const u8 = "",
};

pub fn status(a: std.mem.Allocator) ?Status {
    const m = &doc.state.model;
    const si = m.sheetIndex(doc.sheet_sel.sheet) orelse return null;
    const sh = m.sheets.items[si];
    var s: Status = .{ .read_only = sh.readOnly(), .kind = properties.sheetKindName(sh.id) };
    // Its used extent: up to the last row and column holding anything.
    for (0..sh.gridRows()) |r| for (0..sh.gridCols()) |c| {
        if (std.mem.trim(u8, sh.gridCell(r, c), " ").len == 0) continue;
        s.rows = @max(s.rows, r + 1);
        s.cols = @max(s.cols, c + 1);
    };
    const g = select.sheetBlock(sh) orelse return s;
    s.block = formula_bar.blockName(a, g);
    // A block past the grid's last row or column (typed into) holds none.
    const r1 = @max(g.row, @min(g.row + g.rows, sh.gridRows()));
    const c1 = @max(g.col, @min(g.col + g.cols, sh.gridCols()));
    var fb: [64]u8 = undefined;
    for (g.row..r1) |r| for (g.col..c1) |c| {
        const t = std.mem.trim(u8, sh.gridCell(r, c), " ");
        if (t.len == 0) continue;
        s.filled += 1;
        const shown = if (t[0] == '=') formulaShown(si, r, c, &fb) orelse continue else t;
        const v = std.fmt.parseFloat(f64, std.mem.trim(u8, shown, " ")) catch continue;
        s.numbers += 1;
        s.sum += v;
    };
    return s;
}
