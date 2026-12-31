const clipboard = @import("clipboard.zig");
const std = @import("std");
const redraw = @import("redraw.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const desktop = @import("desktop.zig");
const fontwin = @import("fontwin.zig");
const inspector = @import("inspector.zig");
const signals = @import("signals.zig");
const links_window = @import("links_window.zig");
const menus = @import("menus.zig");
const maturity = @import("maturity.zig");
const canvas_theme = @import("canvas/theme.zig");
const construction_style = @import("canvas/construction.zig");
const docviews = @import("graven_ui").views;
const keymap = @import("keymap.zig");
const words = @import("words.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const bg_grid = @import("grid.zig");
const ui_labels = @import("labels.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const ribbon_tiles = @import("ribbon_tiles.zig");
const sheet_view = @import("sheet/root.zig");
const browser_pane = @import("browser_pane.zig");
const app = @import("main.zig");
const doc = @import("doc.zig");
const writing = @import("writing.zig");
const canvas_grids = @import("canvas/grids.zig");
const flow_view = @import("flow/root.zig");
const canvas_paint = @import("canvas/paint.zig");
const canvas_images = @import("canvas/images.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_navigate = @import("canvas/navigate.zig");
const canvas_rulers = @import("canvas/rulers.zig");
const canvas_layers = @import("canvas/layers.zig");

/// The title bar's rectangle and the controls on it, in physical pixels,
/// from the last frame: the hit test reads them.
var frame_bar: dvui.Rect.Physical = .{};

var frame_holes: [16]dvui.Rect.Physical = undefined;

var frame_hole_count: usize = 0;

/// Physical pixels per window coordinate (SDL's hit test gives points).
var frame_density: f32 = 1;
/// Where the average frame time goes, kept free on the title bar's right
/// this frame; null until the bar is laid out.
pub var frame_time_slot: ?dvui.RectScale = null;
/// The widest frame time the slot is sized for.
const frame_time_widest = "000.0 ms";

/// The average frame time in its slot, right-aligned: drawn directly at the
/// frame's end, after every widget, so the frame's own time is all in it.
pub fn drawFrameTime(ms: f64) void {
    const slot = frame_time_slot orelse return;
    var buf: [32]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{d:.1} ms", .{ms}) catch return;
    const font = dvui.Font.theme(.body);
    const size = font.textSize(text).scale(slot.s, dvui.Size.Physical);
    const at: dvui.Point.Physical = .{ .x = slot.r.x + slot.r.w - size.w, .y = slot.r.y + (slot.r.h - size.h) / 2 };
    dvui.renderText(.{ .font = font, .text = text, .rs = slot, .p = at, .color = app.colors.chrome_ink.opacity(chrome.quiet()) }) catch {};
}

const title_height = 34;

/// Width of the window edges that resize it, window coordinates.
const resize_edge = 6;

pub fn initWindowFrame(win: *dvui.Window) void {
    if (dvui.backend.kind != .sdl3) return;
    const c = dvui.backend.c;
    const window = win.backend.impl.window;
    _ = c.SDL_SetWindowTitle(window, "untitled — Graven");
    if (platform.env("GRAVEN_NATIVE_FRAME") != null) return;
    _ = c.SDL_SetWindowBordered(window, false);
    _ = c.SDL_SetWindowHitTest(window, hitTest, null);
}

/// Where a point in the window drags or resizes it: resize along the
/// edges (unless maximised), drag on the title bar away from its controls.
fn hitTest(win: ?*dvui.backend.c.SDL_Window, area: [*c]const dvui.backend.c.SDL_Point, _: ?*anyopaque) callconv(.c) dvui.backend.c.SDL_HitTestResult {
    const c = dvui.backend.c;
    const p = area.*;
    var w: c_int = 0;
    var h: c_int = 0;
    _ = c.SDL_GetWindowSize(win, &w, &h);
    const maximized = (c.SDL_GetWindowFlags(win) & c.SDL_WINDOW_MAXIMIZED) != 0;
    if (!maximized) {
        const l = p.x < resize_edge;
        const r = p.x >= w - resize_edge;
        const t = p.y < resize_edge;
        const b = p.y >= h - resize_edge;
        if (t and l) return c.SDL_HITTEST_RESIZE_TOPLEFT;
        if (t and r) return c.SDL_HITTEST_RESIZE_TOPRIGHT;
        if (b and l) return c.SDL_HITTEST_RESIZE_BOTTOMLEFT;
        if (b and r) return c.SDL_HITTEST_RESIZE_BOTTOMRIGHT;
        if (t) return c.SDL_HITTEST_RESIZE_TOP;
        if (b) return c.SDL_HITTEST_RESIZE_BOTTOM;
        if (l) return c.SDL_HITTEST_RESIZE_LEFT;
        if (r) return c.SDL_HITTEST_RESIZE_RIGHT;
    }
    const pp: dvui.Point.Physical = .{ .x = @as(f32, @floatFromInt(p.x)) * frame_density, .y = @as(f32, @floatFromInt(p.y)) * frame_density };
    if (!frame_bar.contains(pp)) return c.SDL_HITTEST_NORMAL;
    for (frame_holes[0..frame_hole_count]) |hole| if (hole.contains(pp)) return c.SDL_HITTEST_NORMAL;
    return c.SDL_HITTEST_DRAGGABLE;
}

/// Marks a control on the title bar, so pressing it is not a window drag.
pub fn frameHole(r: dvui.Rect.Physical) void {
    if (frame_hole_count < frame_holes.len) {
        frame_holes[frame_hole_count] = r;
        frame_hole_count += 1;
    }
}

const WindowButton = enum { minimize, maximize, close };

/// A window control: a round button showing only on hover, with a thin
/// glyph, as GTK and COSMIC draw them.
fn windowButton(kind: WindowButton) bool {
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{
        .id_extra = @backingInt(kind),
        .min_size_content = .{ .w = 18, .h = 18 },
        .padding = .all(5),
        .margin = .{ .x = 3, .w = 3 },
        .corners = .round(14),
        .gravity_y = 0.5,
        .background = false,
        .border = .all(0),
    });
    bw.processEvents();
    if (bw.hovered() or bw.pressed()) bw.data().borderRectScale().r.fill(.round(14 * dvui.windowNaturalScale()), .{ .color = .{ .color = dvui.themeGet().color(.control, .text).opacity(if (bw.pressed()) 0.2 else 0.1) } });
    const clicked = bw.clicked();
    const r = bw.data().contentRectScale().r;
    frameHole(bw.data().borderRectScale().r);
    const ns = dvui.windowNaturalScale();
    const ink: dvui.ColorOrGradient = .{ .color = dvui.themeGet().color(.control, .text) };
    const cx = r.x + r.w / 2;
    const cy = r.y + r.h / 2;
    const k = 4.5 * ns;
    switch (kind) {
        .minimize => dvui.Path.stroke(.{ .points = &.{ .{ .x = cx - k, .y = cy + k * 0.6 }, .{ .x = cx + k, .y = cy + k * 0.6 } } }, .{ .thickness = 1.3 * ns, .color = ink }),
        .maximize => (dvui.Rect.Physical{ .x = cx - k, .y = cy - k, .w = 2 * k, .h = 2 * k }).stroke(.square, .{ .thickness = 1.3 * ns, .color = ink }),
        .close => {
            dvui.Path.stroke(.{ .points = &.{ .{ .x = cx - k, .y = cy - k }, .{ .x = cx + k, .y = cy + k } } }, .{ .thickness = 1.3 * ns, .color = ink });
            dvui.Path.stroke(.{ .points = &.{ .{ .x = cx - k, .y = cy + k }, .{ .x = cx + k, .y = cy - k } } }, .{ .thickness = 1.3 * ns, .color = ink });
        },
    }
    bw.deinit();
    return clicked;
}

/// The title bar: menus at the left, the file and worksheet in the middle,
/// window controls at the right. Everything that is not a control drags
/// the window.
pub fn titleBar() ?dvui.App.Result {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = app.colors.titlebar }, .min_size_content = .{ .h = title_height }, .border = .{ .h = 1 }, .color_border = .{ .color = app.colors.hairline } });
    defer bar.deinit();
    frame_bar = bar.data().borderRectScale().r;
    frame_hole_count = 0;
    const win = dvui.currentWindow();
    const px = win.backend.pixelSize();
    const ws = win.backend.windowSize();
    frame_density = if (ws.w > 0) px.w / ws.w else 1;

    const native_frame = dvui.backend.kind != .sdl3 or platform.env("GRAVEN_NATIVE_FRAME") != null;
    // Window buttons on the left, when the desktop puts them there.
    if (!native_frame) if (windowButtons(app.desk.layout.leftSide())) |r| return r;

    // The wordmark (the owner, 2026-12-05): an accent bar, GRAVEN spaced.
    {
        var wm = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_y = 0.5, .margin = .{ .x = 10, .w = 14 } });
        defer wm.deinit();
        var mark = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 3, .h = 15 }, .max_size_content = .size(.{ .w = 3, .h = 15 }), .gravity_y = 0.5, .background = true, .color_fill = .{ .color = app.colors.accent }, .corners = .all(0), .margin = .{ .w = 7 } });
        mark.deinit();
        dvui.labelNoFmt(@src(), "G\u{2009}R\u{2009}A\u{2009}V\u{2009}E\u{2009}N", .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.heading), .color_text = .{ .color = app.colors.chrome_ink }, .padding = .{ .y = 4, .h = 4 } });
    }

    // The menu bar (Mnemopyx, 2026-12-30: hidden, as every command has a
    // key, a ribbon key or a place in the pointer's pop-up; Alt shows it
    // until a menu is used or a press lands elsewhere).
    altReveal();
    if (menu_bar or alt_shown) if (menu()) |r| return r;
    // The app's own keys (Mnemopyx, 2026-12-29): a track of ribbon tiles,
    // smaller, then command search.
    {
        var track = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_y = 0.5, .margin = .{ .x = 8 } });
        defer track.deinit();
        // Pressed, not a drag of the window.
        frameHole(track.data().borderRectScale().r);
        const was = ribbon_pane.in_ribbon;
        ribbon_pane.in_ribbon = true;
        ribbon_pane.pitch_override = title_height - 6;
        defer {
            ribbon_pane.in_ribbon = was;
            ribbon_pane.pitch_override = null;
        }
        ribbon_tiles.drawApp();
    }
    app.command_search.field();

    // The title fills the middle and is part of the draggable bar.
    {
        // Each name italic while it is the app's choice.
        // Fills the bar's height too, so the title centres against the
        // menus and window buttons rather than sitting at the top.
        var middle = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both });
        defer middle.deinit();
        var title = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 0.5, .gravity_y = 0.5 });
        defer title.deinit();
        // A bullet while there are unsaved changes.
        if (!app.canvas_prompt and doc.hist.isDirty()) dvui.labelNoFmt(@src(), "• ", .{}, .{ .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
        // On the start screen there is no document to name.
        if (app.canvas_prompt) {
            dvui.labelNoFmt(@src(), "Graven", .{}, .{ .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
        } else if (app.activeKind() == .settings) {
            words.text(@src(), "Settings", .{}, .{ .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
        } else {
            words.text(@src(), if (doc.state.file_name_set) doc.state.file_name else "Untitled", .{}, .{ .font = app.styled(.theme(.body), !doc.state.file_name_set), .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
            // Kept in sight: nothing will be written to it.
            if (doc.hist.read_only) words.text(@src(), " (read-only)", .{}, .{ .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
        }
        if (app.activeKind() != .settings) dvui.labelNoFmt(@src(), "  —  ", .{}, .{ .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
        // The active view's tab label, as its tab names it (one rule for
        // every space; units are the status line's, not the title's).
        if (app.activeKind() != .settings) {
            var tb: [128]u8 = undefined;
            const t = if (app.canvas_prompt or doc.state.model.isEmptyPart()) "Start" else if (app.vl.isEmpty()) "" else app.viewLabel(&tb, app.vl.active);
            dvui.labelNoFmt(@src(), t, .{}, .{ .padding = .{ .x = 0, .w = 0, .y = 4, .h = 4 } });
        }
    }

    // Room for the average frame time, drawn there at the frame's end.
    {
        var slot = dvui.box(@src(), .{}, .{ .gravity_y = 0.5, .min_size_content = .{ .w = dvui.Font.theme(.body).textSize(frame_time_widest).w, .h = 18 }, .margin = .{ .x = 8, .w = 10 } });
        frame_time_slot = slot.data().contentRectScale();
        slot.deinit();
    }

    if (!native_frame) if (windowButtons(app.desk.layout.rightSide())) |r| return r;
    return null;
}

/// The window buttons in the desktop's order.
fn windowButtons(buttons: []const desktop.Button) ?dvui.App.Result {
    if (dvui.backend.kind != .sdl3) return null;
    const c = dvui.backend.c;
    const window = dvui.currentWindow().backend.impl.window;
    for (buttons) |b| {
        const kind: WindowButton = switch (b) {
            .minimize => .minimize,
            .maximize => .maximize,
            .close => .close,
        };
        if (!windowButton(kind)) continue;
        switch (kind) {
            .minimize => _ = c.SDL_MinimizeWindow(window),
            .maximize => {
                const maximized = (c.SDL_GetWindowFlags(window) & c.SDL_WINDOW_MAXIMIZED) != 0;
                _ = if (maximized) c.SDL_RestoreWindow(window) else c.SDL_MaximizeWindow(window);
            },
            .close => app.leave(.quit),
        }
    }
    return null;
}

/// A menu item's text: its label after a bullet when `mark` is on (DVUI's
/// interface font has no check mark), indented as far when it is off, as
/// it is when there is no mark.
pub fn menuText(label: []const u8, mark: ?bool) []const u8 {
    const on = mark orelse return label;
    return std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}{s}", .{ if (on) "•  " else "    ", label }) catch label;
}

/// A widget's `id_extra` from its unique element name (and an argument,
/// for one element drawn once per value): distinct names, distinct ids,
/// with no numbers to keep apart by hand.
pub fn nameId(name: []const u8, arg: i64) usize {
    return @truncate(std.hash.Wyhash.hash(@bitCast(arg), name));
}

/// A name as an id part at compile time: `light_table`: light-table.
pub fn kebabName(comptime name: []const u8) []const u8 {
    comptime {
        var out: [name.len]u8 = undefined;
        for (name, 0..) |c, i| out[i] = if (c == '_') '-' else c;
        const r = out;
        return &r;
    }
}

/// A menu item that runs action `a` (with `arg`), labelled by element
/// `label_id` (`mark`: see `menuText`), its shortcut in mode `mode_name`
/// shown at its right from the keymap, so the two never disagree; `faint`
/// when there is nothing for it to do. Whether it was chosen (and the
/// action run).
fn menuAction(comptime label_id: []const u8, mark: ?bool, comptime mode_name: []const u8, a: keymap.ActionId, arg: i32, faint: bool) bool {
    if (maturity.hidden(keymap.R.actionName(a)) or maturity.hidden(label_id)) return false;
    const label = menuText(ui_labels.get(label_id), mark);
    // Its id is its action's name: menu.file.save.
    const tag = app.uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "menu.{s}", .{keymap.R.actionName(a)}) catch "menu");
    // Its widget id from its name and argument, never a number picked by
    // hand (two items picking the same one collided).
    var mi = dvui.menuItem(@src(), .{}, .{ .expand = .horizontal, .id_extra = nameId(label_id, arg), .tag = tag });
    defer mi.deinit();
    const chosen = mi.activeRect() != null or app.pressedByScript(tag);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    const base = mi.style().strip().override(.{ .label = .{ .for_id = mi.data().id } });
    dvui.labelNoFmt(@src(), label, .{}, base.override(.{ .expand = .horizontal, .color_text = if (faint) .{ .color = ink.opacity(chrome.faint()) } else null }));
    var kb: [48]u8 = undefined;
    if (keymap.shortcut(&kb, kmode(mode_name), a, arg)) |sc| {
        dvui.labelNoFmt(@src(), sc, .{}, mi.style().strip().override(.{ .padding = .{ .x = 28, .y = 0, .w = 0, .h = 0 }, .color_text = .{ .color = ink.opacity(chrome.quiet()) } }));
    }
    if (chosen) _ = app.runAction(.{ .action = a, .arg = arg });
    return chosen;
}

/// The menu bar shown (this computer's setting, `ui.menu_bar`); hidden,
/// Alt shows it for a moment.
pub var menu_bar: bool = false;
var alt_shown: bool = false;
/// Alt down with no other key since.
var alt_alone: bool = false;
/// A menu of the shown bar open last frame: once it closes (a command
/// chosen), the bar goes again.
var alt_menu_was_open: bool = false;

/// Alt pressed and let go on its own: the hidden menu bar shown (again:
/// Cut, copy and the rest for what is drawn (clipboard.zig), their keys as
/// `mode` has them: whether one was chosen.
fn drawnRows(comptime mode: []const u8) bool {
    var done = false;
    const none = !clipboard.canCopy();
    if (menuAction("menu.edit.cut", null, mode, kact("edit.cut"), 0, none)) done = true;
    if (menuAction("menu.edit.copy", null, mode, kact("edit.copy"), 0, none)) done = true;
    if (menuAction("menu.edit.paste", null, mode, kact("edit.paste"), 0, !clipboard.canPaste())) done = true;
    if (menuAction("menu.edit.duplicate", null, mode, kact("edit.duplicate"), 0, none)) done = true;
    _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 92 });
    if (menuAction("menu.edit.group", null, mode, kact("edit.group"), 0, !clipboard.canGroup())) done = true;
    if (menuAction("menu.edit.explode", null, mode, kact("edit.explode"), 0, !clipboard.canExplode())) done = true;
    return done;
}

/// hidden). A press outside it with no menu open, or Esc, hides it.
fn altReveal() void {
    if (menu_bar) return;
    const open_now = menus.open();
    if (alt_shown and alt_menu_was_open and !open_now) {
        alt_shown = false;
        redraw.ask();
    }
    alt_menu_was_open = alt_shown and open_now;
    for (dvui.events()) |e| switch (e.evt) {
        .key => |k| {
            const alt = k.code == .left_alt or k.code == .right_alt;
            if (k.action == .down and alt) {
                alt_alone = true;
            } else if (k.action == .down) {
                alt_alone = false;
                if (k.code == .escape and alt_shown and !menus.open()) {
                    alt_shown = false;
                    redraw.ask();
                }
            } else if (k.action == .up and alt and alt_alone) {
                alt_alone = false;
                alt_shown = !alt_shown;
                redraw.ask();
            }
        },
        .mouse => |m| if (m.action == .press and alt_shown and !menus.open() and m.p.y > title_height * dvui.windowNaturalScale()) {
            alt_shown = false;
            redraw.ask();
        },
        else => {},
    };
}

fn menu() ?dvui.App.Result {
    var m = dvui.menu(@src(), .horizontal, .{ .gravity_y = 0.5 });
    frameHole(m.data().borderRectScale().r);
    defer m.deinit();
    if (app.tmenuE(@src(), "menu.file", null, .{ .submenu = true }, .{})) |r| {
        var fw = menus.floatingMenu(@src(), .{ .from = r }, .{});
        defer fw.deinit();
        if (menuAction("menu.file.new", null, "global", kact("file.new"), 0, false)) m.close();
        if (menuAction("menu.file.new-drawing", null, "global", kact("file.new-drawing"), 0, false)) m.close();
        if (menuAction("menu.file.new-sheet", null, "global", kact("file.new-sheet"), 0, false)) m.close();
        if (menuAction("menu.file.new-plan", null, "global", kact("file.new-plan"), 0, app.canvas_prompt)) m.close();
        if (menuAction("menu.file.open", null, "global", kact("file.open"), 0, false)) m.close();
        if (!app.canvas_prompt) if (menuAction("menu.file.close-part", null, "global", kact("file.close-part"), 0, false)) m.close();
        if (!app.canvas_prompt) {
            if (menuAction("menu.file.save", null, "global", kact("file.save"), 0, false)) m.close();
            if (menuAction("menu.file.save-as", null, "global", kact("file.save-as"), 0, false)) m.close();
        }
        const cp = app.canvas_prompt;
        if (menuAction("menu.file.import-text", null, "global", kact("file.import-text"), 0, cp)) m.close();
        if (menuAction("menu.file.import-figure", null, "global", kact("file.import-figure"), 0, cp)) m.close();
        if (menuAction("menu.file.import-model", null, "global", kact("file.import-model"), 0, cp)) m.close();
        if (menuAction("menu.file.import-program", null, "global", kact("file.import-program"), 0, cp)) m.close();
        if (menuAction("menu.file.import-legend-sheet", null, "global", kact("file.import-legend-sheet"), 0, cp)) m.close();
        if (menuAction("menu.file.place-image", null, "global", kact("file.place-image"), 0, cp)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 80 });
        if (menuAction("menu.file.export-legend-sheet", null, "global", kact("file.export-legend-sheet"), 0, cp)) m.close();
        if (menuAction("menu.file.export-part", null, "global", kact("file.export-part"), 0, cp)) m.close();
        if (menuAction("menu.file.export-3mf", null, "global", kact("file.export-3mf"), 0, cp)) m.close();
        if (menuAction("menu.file.export-mesh", null, "global", kact("file.export-mesh"), 0, cp)) m.close();
        if (menuAction("menu.file.export-drawing-svg", null, "global", kact("file.export-drawing-svg"), 0, cp)) m.close();
        if (menuAction("menu.file.export-drawing-svg-outlined", null, "global", kact("file.export-drawing-svg-outlined"), 0, cp)) m.close();
        if (menuAction("menu.file.export-svg", null, "global", kact("file.export-svg"), 0, false)) m.close();
        if (menuAction("menu.fab.check", null, "view", kact("fab.check"), 0, cp)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 81 });
        if (menuAction("menu.file.example-pc-keyboard", null, "global", kact("file.example-pc-keyboard"), 0, false)) m.close();
        if (menuAction("menu.file.example-hp15c", null, "global", kact("file.example-hp15c"), 0, false)) m.close();
        if (menuAction("menu.file.quit", null, "global", kact("file.quit"), 0, false)) m.close();
    }
    if (app.tmenuE(@src(), "menu.edit", null, .{ .submenu = true }, .{})) |r| {
        var fw = menus.floatingMenu(@src(), .{ .from = r }, .{});
        defer fw.deinit();
        if (menuAction("menu.edit.undo", null, "global", kact("edit.undo"), 0, !doc.hist.canUndo())) m.close();
        if (menuAction("menu.edit.redo", null, "global", kact("edit.redo"), 0, !doc.hist.canRedo())) {
            m.close();
        }
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 90 });
        // A sheet shown: its cells (the block chosen).
        if (app.activeKind() == .sheet) {
            if (menuAction("menu.sheet.cut", null, "sheet", kact("sheet.cut"), 0, false)) m.close();
            if (menuAction("menu.sheet.copy", null, "sheet", kact("sheet.copy"), 0, false)) m.close();
            if (menuAction("menu.sheet.paste", null, "sheet", kact("sheet.paste"), 0, false)) m.close();
            if (menuAction("menu.sheet.clear", null, "sheet", kact("sheet.clear"), 0, false)) m.close();
            if (menuAction("menu.sheet.select-all", null, "sheet", kact("sheet.select-all"), 0, false)) m.close();
        } else if (doc.sketch_edit != null) {
            if (drawnRows("sketch")) m.close();
            _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 93 });
            if (menuAction("menu.sketch.select-all", null, "sketch", kact("sketch.select-all"), 0, false)) m.close();
        } else if (app.activeKind() == .canvas and writing.flow() == null) {
            if (drawnRows("canvas")) m.close();
        } else {
            // Text in a track, at the flow cursor.
            const no_sel = writing.flow() == null or writing.selection() == null;
            if (menuAction("menu.text.edit.cut", null, "canvas.flow", kact("text.edit.cut"), 0, no_sel)) m.close();
            if (menuAction("menu.text.edit.copy", null, "canvas.flow", kact("text.edit.copy"), 0, no_sel)) m.close();
            if (menuAction("menu.text.edit.paste", null, "canvas.flow", kact("text.edit.paste"), 0, writing.flow() == null)) m.close();
            if (menuAction("menu.text.edit.paste-plain", null, "canvas.flow", kact("text.edit.paste-plain"), 0, writing.flow() == null)) m.close();
            if (menuAction("menu.text.edit.paste-placed", null, "canvas.flow", kact("text.edit.paste-placed"), 0, !flow_view.edit.canPastePlaced())) m.close();
            if (menuAction("menu.text.select.all", null, "canvas.flow", kact("text.select.all"), 0, writing.flow() == null)) m.close();
        }
    }
    if (app.tmenuE(@src(), "menu.text", null, .{ .submenu = true }, .{})) |r| {
        var fw = menus.floatingMenu(@src(), .{ .from = r }, .{});
        defer fw.deinit();
        if (menuAction("menu.text.fonts", null, "global", kact("text.fonts"), 0, false)) m.close();
        // A new first-order flow, opened in its workspace to be written.
        if (menuAction("menu.flows.new", null, "global", kact("flows.new"), 0, app.canvas_prompt)) m.close();
        // At the flow cursor: bold and italic, and letter case.
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 91 });
        const no_text = writing.flow() == null;
        const no_sel = no_text or writing.selection() == null;
        if (menuAction("menu.text.style.bold", null, "canvas.flow", kact("text.style.bold"), 0, no_text)) m.close();
        if (menuAction("menu.text.style.italic", null, "canvas.flow", kact("text.style.italic"), 0, no_text)) m.close();
        // The other marks: a Native flow's only (other entry styles write
        // theirs in the text).
        const no_native = no_text or doc.state.model.markupOf(writing.flow().?.parent, writing.flow().?.region) != .native;
        if (menuAction("menu.text.style.underline", null, "canvas.flow", kact("text.style.underline"), 0, no_native)) m.close();
        if (menuAction("menu.text.style.strike", null, "canvas.flow", kact("text.style.strike"), 0, no_native)) m.close();
        if (menuAction("menu.text.style.superscript", null, "canvas.flow", kact("text.style.superscript"), 0, no_native)) m.close();
        if (menuAction("menu.text.style.subscript", null, "canvas.flow", kact("text.style.subscript"), 0, no_native)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 93 });
        if (menuAction("menu.text.paragraph.heading-1", null, "canvas.flow", kact("text.paragraph.heading-1"), 0, no_text)) m.close();
        if (menuAction("menu.text.paragraph.heading-2", null, "canvas.flow", kact("text.paragraph.heading-2"), 0, no_text)) m.close();
        if (menuAction("menu.text.paragraph.heading-3", null, "canvas.flow", kact("text.paragraph.heading-3"), 0, no_text)) m.close();
        if (menuAction("menu.text.paragraph.body", null, "canvas.flow", kact("text.paragraph.body"), 0, no_text)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 97 });
        const no_cell = writing.cell() == null;
        if (menuAction("menu.text.insert-table", null, "canvas.flow", kact("text.insert-table"), 0, no_text or !no_cell)) m.close();
        if (menuAction("menu.text.table.add-row", null, "canvas.flow.table", kact("text.table.add-row"), 0, no_cell)) m.close();
        if (menuAction("menu.text.table.add-column", null, "canvas.flow.table", kact("text.table.add-column"), 0, no_cell)) m.close();
        if (menuAction("menu.text.table.remove-row", null, "canvas.flow.table", kact("text.table.remove-row"), 0, no_cell)) m.close();
        if (menuAction("menu.text.table.remove-column", null, "canvas.flow.table", kact("text.table.remove-column"), 0, no_cell)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 92 });
        if (menuAction("menu.text.edit.case-upper", null, "canvas.flow", kact("text.edit.case-upper"), 0, no_sel)) m.close();
        if (menuAction("menu.text.edit.case-lower", null, "canvas.flow", kact("text.edit.case-lower"), 0, no_sel)) m.close();
        if (menuAction("menu.text.edit.case-title", null, "canvas.flow", kact("text.edit.case-title"), 0, no_sel)) m.close();
    }
    if (app.tmenuE(@src(), "menu.view", null, .{ .submenu = true }, .{})) |r| {
        var fw = menus.floatingMenu(@src(), .{ .from = r }, .{});
        defer fw.deinit();
        // Related choices gathered under one item each, their choices in
        // a submenu (the owner, 2026-12-01: a shorter View menu).
        if (menuAction("menu.view.zoom-fit", false, "view", kact("view.zoom-fit"), 0, false)) m.close();
        if (menuAction("menu.view.zoom-all", false, "view", kact("view.zoom-all"), 0, false)) m.close();
        if (menuAction("menu.view.centre", false, "view", kact("view.centre"), 0, false)) m.close();
        if (menuAction("menu.view.zoom-selection", false, "view", kact("view.zoom-selection"), 0, false)) m.close();
        if (app.tmenuE(@src(), "menu.view.zoom", false, .{ .submenu = true }, .{ .expand = .horizontal })) |zr| {
            var zm = menus.floatingMenu(@src(), .{ .from = zr }, .{});
            defer zm.deinit();
            if (menuAction("menu.view.actual-size", false, "view", kact("view.zoom-to"), 100, false)) m.close();
            if (menuAction("menu.view.zoom-200", false, "view", kact("view.zoom-to"), 200, false)) m.close();
            if (menuAction("menu.view.zoom-in", false, "view", kact("view.zoom-in"), 0, false)) m.close();
            if (menuAction("menu.view.zoom-out", false, "view", kact("view.zoom-out"), 0, false)) m.close();
            _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 91 });
            if (menuAction("menu.view.frame-edit", false, "view", kact("view.frame-edit"), 0, false)) m.close();
            if (menuAction("menu.view.reveal", false, "view", kact("view.reveal"), 0, false)) m.close();
            if (menuAction("menu.browser.reveal", false, "view", kact("browser.reveal"), 0, false)) m.close();
            if (menuAction("menu.browser.collapse", false, "browser", kact("browser.collapse"), 0, false)) m.close();
        }
        if (app.tmenuE(@src(), "menu.view.views", false, .{ .submenu = true }, .{ .expand = .horizontal })) |vr| {
            var vm = menus.floatingMenu(@src(), .{ .from = vr }, .{});
            defer vm.deinit();
            if (menuAction("menu.views.split-across", false, "global", kact("views.split-across"), 0, false)) m.close();
            if (menuAction("menu.views.split-down", false, "global", kact("views.split-down"), 0, false)) m.close();
            if (menuAction("menu.views.maximize", app.vl.maximized != docviews.none, "global", kact("views.maximize"), 0, false)) m.close();
            if (menuAction("menu.views.next", false, "global", kact("views.next"), 0, false)) m.close();
            if (menuAction("menu.views.close", false, "global", kact("views.close"), 0, app.vl.open[app.vl.active] and blk: {
                var c: usize = 0;
                for (app.vl.open) |o| {
                    if (o) c += 1;
                }
                break :blk c <= 1;
            })) m.close();
        }
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 92 });
        // DVUI's interface font has no check mark; a bullet marks what is on.
        // The grid: whether this canvas or frame has one (the document's),
        // and how grids are drawn (a preference): lines, dots or pluses;
        // and snapping.
        if (app.tmenuE(@src(), "menu.view.grid-snap", false, .{ .submenu = true }, .{ .expand = .horizontal })) |gr| {
            var gm_ = menus.floatingMenu(@src(), .{ .from = gr }, .{});
            defer gm_.deinit();
            if (menuAction("menu.view.grid", canvas_layers.ViewLayer.grid.shown(), "view", kact("view.grid"), 0, false)) m.close();
            _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 94 });
            if (menuAction("menu.view.snap-grid", canvas_snap.snap_grid, "view", kact("view.snap-grid"), 0, false)) m.close();
            if (menuAction("menu.view.snap-objects", canvas_snap.snap_objects, "view", kact("view.snap-objects"), 0, false)) m.close();
        }
        if (menuAction("menu.view.rulers", canvas_rulers.show_rulers, "view", kact("view.rulers"), -1, false)) m.close();
        if (menuAction("menu.view.depth", false, "view", kact("view.depth"), 0, false)) m.close();
        if (menuAction("menu.view.depth-beside", false, "view", kact("view.depth-beside"), 0, false)) m.close();
        if (menuAction("menu.view.show-text-construction", canvas_paint.show_construction, "view", kact("view.show-text-construction"), 0, false)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 93 });
        // Panes: auto-hide for all, the next layout. How the canvas looks,
        // scrolling, the screen, pane layouts and pins are preferences:
        // Settings (Mnemopyx, 2026-12-20, plan phase 2).
        if (menuAction("menu.panes.toggle-auto", false, "global", kact("panes.toggle-auto"), 0, false)) m.close();
        if (menuAction("menu.panes.layout-next", false, "global", kact("panes.layout-next"), 0, false)) m.close();
    }
    // Tools: developer mode (unfinished features shown).
    if (app.tmenuE(@src(), "menu.tools", null, .{ .submenu = true }, .{})) |r| {
        var fw = menus.floatingMenu(@src(), .{ .from = r }, .{});
        defer fw.deinit();
        if (menuAction("menu.settings.open", false, "global", kact("settings.open"), 0, false)) m.close();
        if (menuAction("menu.tools.command-search", null, "global", kact("tools.command-search"), 0, false)) m.close();
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 6 });
        if (menuAction("menu.tools.developer-mode", maturity.on, "global", kact("tools.developer-mode"), 0, false)) m.close();
        // Developer tools, below it: shown in developer mode only.
        if (maturity.on) _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 2 });
        if (menuAction("menu.tools.inspector", inspector.open, "global", kact("tools.inspector"), 0, false)) m.close();
        if (menuAction("menu.tools.links", links_window.open, "global", kact("tools.links"), 0, false)) m.close();
        if (menuAction("menu.tools.highlight-changes", signals.shown, "global", kact("tools.highlight-changes"), 0, false)) m.close();
        if (menuAction("menu.tools.wasm-widgets", app.extensionOpen(), "global", kact("tools.wasm-widgets"), 0, false)) m.close();
    }
    // Help: the guides (plan 11).
    if (app.tmenuE(@src(), "menu.help", null, .{ .submenu = true }, .{})) |r| {
        var fw = menus.floatingMenu(@src(), .{ .from = r }, .{});
        defer fw.deinit();
        if (menuAction("menu.help.guide", app.guide_open, "global", kact("help.guide"), 0, false)) m.close();
    }
    return null;
}

/// What the inspector reads: the document, the context as a path in it.
pub fn inspectorHost() inspector.Host {
    return .{ .model = &doc.state.model, .context = browser_pane.contextPath(doc.state.context), .accent = app.colors.accent, .accent_tint = app.colors.accent_tint };
}

/// The name of the worksheet the active view shows, if it shows one.
fn sheetShownName() ?[]const u8 {
    const id: @TypeOf(doc.state.model.sheets.items[0].id) = @fromBackingInt(@intCast(app.vl.views[app.vl.active].target));
    const si = doc.state.model.sheetIndex(id) orelse return null;
    return doc.state.model.sheets.items[si].name;
}
