//! The pop-up at the pointer (Mnemopyx, 2026-12-15: right-click and
//! touch-hold are the object-oriented way to act directly on the
//! selection, always with another way to do the same; 2026-12-30: the
//! Edit menu's commands move here as the menu bar goes).
//!
//! One pop-up for every place that opens one at the pointer: a view (a
//! canvas, a sketch, a flow's galley), where it lists the Edit commands of
//! what is being edited (cut, copy, paste, select all) and then the verbs
//! of the thing under the pointer; and a Browser row, where it lists the
//! row's verbs. Its rows are actions and registry buttons, so each has a
//! key or a ribbon key too. A new place opens it with `open`; a new edit
//! command is a line in `editRows`; a thing's verbs are verbs.zig's.

const clipboard = @import("clipboard.zig");
const std = @import("std");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const app = @import("main.zig");
const doc = @import("doc.zig");
const keymap = @import("keymap.zig");
const menus = @import("menus.zig");
const redraw = @import("redraw.zig");
const ui_labels = @import("labels.zig");
const verbs = @import("verbs.zig");
const words = @import("words.zig");
const writing = @import("writing.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const flow_view = @import("flow/root.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_paint = @import("canvas/paint.zig");

/// Where it was opened from: drawn there (a pane's pop-up stays open
/// while its pane has the keyboard).
pub const From = enum { view, browser };

const Open = struct {
    ctx: app.Context,
    p: dvui.Point.Natural,
    from: From,
    /// With the Edit commands of what is being edited.
    edit: bool,
    /// It opens the frame after the press, past the press's own focus
    /// event (which closes a pop-up it lands outside of).
    fresh: bool = true,
};

var at: ?Open = null;

/// Opened at `p` (physical) on `ctx`'s verbs, from `from`; `edit`: the
/// Edit commands first.
pub fn open(ctx: app.Context, p: dvui.Point.Physical, from: From, edit: bool) void {
    // Its pane, or the window, keeps the keyboard while it is open.
    dvui.focusSubwindow(dvui.subwindowCurrentId(), null);
    at = .{ .ctx = ctx, .p = p.toNatural(), .from = from, .edit = edit };
    redraw.ask();
}

pub fn isOpen() bool {
    return at != null;
}

/// An Edit command: its action, and whether it can act now.
const EditRow = struct { action: []const u8, can: bool, on: ?bool = null };

/// The Edit commands of what is being edited now (the Edit menu's).
fn editRows(buf: []EditRow) []const EditRow {
    var n: usize = 0;
    const put = struct {
        fn f(b: []EditRow, k: *usize, a: []const u8, can: bool) void {
            if (k.* == b.len) return;
            b[k.*] = .{ .action = a, .can = can };
            k.* += 1;
        }
    }.f;
    if (writing.flow() != null) {
        const sel = writing.selection() != null;
        put(buf, &n, "text.edit.cut", sel);
        put(buf, &n, "text.edit.copy", sel);
        put(buf, &n, "text.edit.paste", true);
        put(buf, &n, "text.edit.paste-plain", true);
        if (flow_view.edit.canPastePlaced()) put(buf, &n, "text.edit.paste-placed", true);
        put(buf, &n, "text.select.all", true);
    } else if (doc.sketch_edit != null or app.activeKind() == .canvas) {
        const some = clipboard.canCopy();
        put(buf, &n, "edit.cut", some);
        put(buf, &n, "edit.copy", some);
        put(buf, &n, "edit.paste", clipboard.canPaste());
        put(buf, &n, "edit.duplicate", some);
        if (doc.sketch_edit != null) put(buf, &n, "sketch.select-all", true);
    }
    return buf[0..n];
}

/// The view's own commands, after the thing's verbs (the View menu's
/// that have no key or ribbon key of their own): on a canvas, centring
/// its content, revealing the context in the Browser, and two switches.
fn viewRows(buf: []EditRow) []const EditRow {
    if (app.activeKind() != .canvas or doc.sketch_edit != null) return buf[0..0];
    const rows = [_]EditRow{
        .{ .action = "view.centre", .can = true },
        .{ .action = "view.reveal", .can = true },
        .{ .action = "view.snap-objects", .can = true, .on = canvas_snap.snap_objects },
        .{ .action = "view.show-text-construction", .can = true, .on = canvas_paint.show_construction },
    };
    const n = @min(buf.len, rows.len);
    @memcpy(buf[0..n], rows[0..n]);
    return buf[0..n];
}

fn closed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    at = null;
}

/// The pop-up, while open, where it was opened from.
pub fn draw(from: From) void {
    const o = at orelse return;
    if (o.from != from) return;
    if (o.fresh) {
        at.?.fresh = false;
        redraw.ask();
        return;
    }
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = &at, .close = closed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = .{ .x = o.p.x, .y = o.p.y, .w = 0, .h = 0 } }, .{});
    defer fm.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    var rows_buf: [8]EditRow = undefined;
    const rows = if (o.edit) editRows(&rows_buf) else &[_]EditRow{};
    var view_buf: [8]EditRow = undefined;
    const view_rows = if (o.edit) viewRows(&view_buf) else &[_]EditRow{};
    if (actionRows(fm, rows, ink)) return;
    const ar = dvui.currentWindow().arena();
    const vs = verbs.of(ar, o.ctx);
    if (rows.len > 0 and vs.len > 0) _ = dvui.separator(@src(), .{ .expand = .horizontal });
    if (rows.len == 0 and vs.len == 0 and view_rows.len == 0) words.text(@src(), "Nothing to do here.", .{}, .{ .padding = .{ .x = 8, .w = 8, .y = 4, .h = 4 }, .color_text = .{ .color = words.ink(.quiet) } });
    for (vs, 0..) |v, i| {
        if (v.apart) _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 100 + i });
        var kb: [48]u8 = undefined;
        if (row(v.id, v.name(), verbs.shortcut(&kb, v), true, null, v.arg, ink)) {
            fm.close();
            verbs.do(o.ctx, v);
            return;
        }
    }
    if (view_rows.len > 0 and (rows.len > 0 or vs.len > 0)) _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = 1 });
    _ = actionRows(fm, view_rows, ink);
}

/// Rows running actions; whether one was chosen (and run).
fn actionRows(fm: *dvui.FloatingMenuWidget, rows: []const EditRow, ink: dvui.Color) bool {
    const ar = dvui.currentWindow().arena();
    for (rows) |r| {
        const a = keymap.R.actionByName(r.action) orelse continue;
        const id = std.fmt.allocPrint(ar, "menu.{s}", .{r.action}) catch continue;
        var kb: [48]u8 = undefined;
        if (row(id, ui_labels.of(id) orelse r.action, ribbon_pane.badgeOfAction(&kb, a, 0), r.can, r.on, 0, ink)) {
            fm.close();
            _ = app.runAction(.{ .action = a, .arg = 0 });
            return true;
        }
    }
    return false;
}

/// A row: its label, its key at the right; faint when it cannot act.
/// Whether it was chosen.
fn row(tag_id: []const u8, label: []const u8, key: ?[]const u8, can: bool, on: ?bool, arg: i32, ink: dvui.Color) bool {
    const prev_a = dvui.alpha(if (can) 1 else chrome.faint());
    defer dvui.alphaSet(prev_a);
    var mi = dvui.menuItem(@src(), .{}, .{ .expand = .horizontal, .id_extra = title_bar.nameId(tag_id, arg), .tag = app.uniqueTag(tag_id) });
    defer mi.deinit();
    const chosen = mi.activeRect() != null;
    var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer r.deinit();
    const base = mi.style().strip().override(.{ .label = .{ .for_id = mi.data().id } });
    // A switch: a check while it is on, room for one while off.
    if (on) |o| dvui.labelNoFmt(@src(), if (o) "\u{2713}" else "", .{}, base.override(.{ .min_size_content = .{ .w = 18 } }));
    dvui.labelNoFmt(@src(), label, .{}, base.override(.{ .expand = .horizontal }));
    if (key) |k| dvui.labelNoFmt(@src(), k, .{}, mi.style().strip().override(.{ .padding = .{ .x = 28, .y = 0, .w = 0, .h = 0 }, .color_text = .{ .color = ink.opacity(chrome.quiet()) } }));
    return chosen and can;
}

/// A touch held still on a view: the pop-up opens once it has been held
/// for the dwell (the UI style guide's), as a right-click would.
var hold: ?struct { p: dvui.Point.Physical, t0: i64 } = null;

/// A touch pressed at `p` on a view (the press picks as a click does).
pub fn holdBegin(p: dvui.Point.Physical) void {
    hold = .{ .p = p, .t0 = nowMs() };
}

/// The touch moved to `p` (past a few pixels: no hold) or was lifted.
pub fn holdMoved(p: dvui.Point.Physical) void {
    const h = hold orelse return;
    const s = dvui.windowNaturalScale();
    if (@abs(p.x - h.p.x) > 8 * s or @abs(p.y - h.p.y) > 8 * s) hold = null;
}

pub fn holdEnd() void {
    hold = null;
}

/// Each frame: a hold long enough opens the pop-up.
pub fn holdTick() void {
    const h = hold orelse return;
    const now = nowMs();
    const wait: i64 = @intCast(ribbon_pane.dwell_ms);
    if (now - h.t0 < wait) {
        dvui.timer(dvui.currentWindow().data().id, @intCast((wait - (now - h.t0)) * 1000));
        return;
    }
    hold = null;
    open(doc.state.context, h.p, .view, true);
}

fn nowMs() i64 {
    return @intCast(std.Io.Clock.awake.now(dvui.io).toMilliseconds());
}
