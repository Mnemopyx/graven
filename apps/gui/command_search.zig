//! Command search (Mnemopyx, 2026-12-20: the menu bar plan's phase 3): a
//! field in the title bar, F3 to it, that finds any command by its name
//! and runs it, with its key shown beside it so the key is learnt. Every
//! command is an action, so search reaches all of them: the menu bar's,
//! the ribbon's and the buttons'. It is the catalogue the menu bar was.
//!
//! Up and Down choose a result, Enter runs it, Esc clears the field and
//! leaves it; a click runs one too.

const std = @import("std");
const dvui = @import("dvui");
const fitted = @import("fitted.zig");
const redraw = @import("redraw.zig");
const app = @import("main.zig");
const keymap = @import("keymap.zig");
const ui_labels = @import("labels.zig");
const elements = @import("elements.zig");
const maturity = @import("maturity.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const i18n = @import("i18n.zig");
const words = @import("words.zig");
const verbs = @import("verbs.zig");
const doc = @import("doc.zig");

/// A command search can find: its action and the name it is known by.
/// A button drawn on screen (a ribbon key, a tool's strip, a pane's
/// button) carries its own id and argument, run as a press of it.
const Command = struct { action: keymap.ActionId, label: []const u8, tag: ?[]const u8 = null, arg: i32 = 0 };

/// Every action with a name a person reads (its menu item's or its
/// button's), made once.
var commands: std.ArrayList(Command) = .empty;
var listed = false;

fn list() []const Command {
    if (listed) return commands.items;
    listed = true;
    const gpa = std.heap.page_allocator;
    var buf: [160]u8 = undefined;
    for (0..keymap.R.action_count) |k| {
        const a: keymap.ActionId = @intCast(k);
        const name = keymap.R.actionName(a);
        if (std.mem.startsWith(u8, name, "dialog.")) continue;
        const menu_id = std.fmt.bufPrint(&buf, "menu.{s}", .{name}) catch continue;
        // Only what runs something: a menu item or a button, never a
        // value's or a choice's name that happens to share it.
        const e = elements.find(menu_id) orelse elements.find(name) orelse continue;
        if (e.kind != .item and e.kind != .button and e.kind != .toggle) continue;
        const label = ui_labels.of(e.id) orelse continue;
        // A label with something to fill in names a family, not a command.
        if (std.mem.indexOfScalar(u8, label, '{') != null) continue;
        commands.append(gpa, .{ .action = a, .label = label }) catch {};
    }
    return commands.items;
}

/// F3 asks for the field's focus; it is given when the field is drawn.
pub var focus_wanted = false;
/// The results are shown (the field has the focus, or the pointer is over
/// them on its way to a click).
var shown = false;
var chosen: usize = 0;
var results_rect: dvui.Rect.Physical = .{};
var query_buf: [96]u8 = undefined;
var query_len: usize = 0;

const most = 12;

/// How well `label` (or the action's name) matches `q`: 0 not at all;
/// higher is better (it is the name, the name starts with it, a word does, it is inside).
fn score(c: Command, q: []const u8) u32 {
    const label = i18n.text(c.label);
    if (std.ascii.eqlIgnoreCase(label, q)) return 5;
    if (std.ascii.startsWithIgnoreCase(label, q)) return 4;
    var it = std.mem.tokenizeAny(u8, label, " ,:·/()-");
    while (it.next()) |w| if (std.ascii.startsWithIgnoreCase(w, q)) return 3;
    if (std.ascii.findIgnoreCase(label, q) != null) return 2;
    if (std.ascii.findIgnoreCase(keymap.R.actionName(c.action), q) != null) return 1;
    return 0;
}

/// The best matches for `q`, at most `most`, best first (in the order
/// actions are declared among equals).
fn matches(out: *[most]Command, q: []const u8) []const Command {
    var n: usize = 0;
    var want: u32 = 5;
    const on_screen = onScreen();
    while (want > 0) : (want -= 1) {
        for ([_][]const Command{ on_screen, list() }) |from| for (from) |c| {
            if (n == most) return out[0..n];
            if (maturity.hidden(keymap.R.actionName(c.action))) continue;
            if (score(c, q) != want) continue;
            // Once each: a name already offered (on screen first) is not
            // offered again.
            for (out[0..n]) |o| {
                if (std.mem.eql(u8, o.label, c.label)) break;
            } else {
                out[n] = c;
                n += 1;
            }
        };
    }
    return out[0..n];
}

/// The buttons drawn last frame that run something, by their registry
/// labels: what is on screen can be found by name too.
fn onScreen() []const Command {
    const a = dvui.currentWindow().arena();
    var out: std.ArrayList(Command) = .empty;
    for (app.drawnLastFrame()) |b| {
        if (std.mem.startsWith(u8, b.id, "command-search") or std.mem.startsWith(u8, b.id, "settings.section") or std.mem.startsWith(u8, b.id, "dialog.")) continue;
        const e = elements.find(b.id) orelse continue;
        if (e.kind != .button) continue;
        const name = e.action orelse e.id;
        const act = keymap.R.actionByName(name) orelse continue;
        const label = ui_labels.of(e.id) orelse continue;
        if (std.mem.indexOfScalar(u8, label, '{') != null) continue;
        out.append(a, .{ .action = act, .label = label, .tag = b.id, .arg = b.arg }) catch break;
    }
    // The options of the strips whose keys are on screen, closed or open.
    for (ribbon_pane.stripOptions(a)) |o| {
        const e = elements.find(o.tag) orelse continue;
        const act = keymap.R.actionByName(e.action orelse e.id) orelse continue;
        out.append(a, .{ .action = act, .label = o.label, .tag = o.tag, .arg = o.arg }) catch break;
    }
    // What can be done with the thing selected, behind its Actions key.
    for (verbs.offer(a, doc.state.context).verbs) |v| {
        const act = app.buttonActionId(v.id) orelse continue;
        out.append(a, .{ .action = act, .label = v.name(), .tag = v.id, .arg = v.arg }) catch break;
    }
    return out.items;
}

/// The field, in the title bar.
pub fn field() void {
    var te = fitted.entry(@src(), .{ .placeholder = i18n.text("Search commands  F3") }, .{
        .tag = "command-search.field",
        .min_size_content = .{ .w = 240 },
        .max_size_content = .width(240),
        .gravity_y = 0.5,
        .margin = .{ .x = 12, .w = 8 },
        .corners = .all(4),
    });
    defer te.deinit();
    // A press on it is its own, not a drag of the window.
    app.title_bar.frameHole(te.data().borderRectScale().r);
    if (focus_wanted) {
        focus_wanted = false;
        // (A prompt just put away had the keys: the main window takes them.)
        dvui.focusSubwindow(null, null);
        dvui.focusWidget(te.data().id, null, null);
    }
    const focused = dvui.focusedWidgetId() == te.data().id;
    var found: [most]Command = undefined;
    const q = std.mem.trim(u8, te.textGet(), " ");
    if (!std.mem.eql(u8, q, query_buf[0..query_len])) {
        query_len = @min(q.len, query_buf.len);
        @memcpy(query_buf[0..query_len], q[0..query_len]);
        chosen = 0;
    }
    const res = if (q.len > 0) matches(&found, q) else &.{};
    // Enter: the text entry takes the key itself and says so.
    var run: ?Command = if (focused and te.enter_pressed and chosen < res.len) res[chosen] else null;
    if (focused) for (dvui.events()) |*e| {
        if (e.handled or e.evt != .key) continue;
        const k = e.evt.key;
        if (k.action != .down and k.action != .repeat) continue;
        switch (k.code) {
            .escape => {
                e.handle(@src(), te.data());
                te.textSet("", false);
                leave();
            },
            .down => {
                e.handle(@src(), te.data());
                if (res.len > 0) chosen = (chosen + 1) % res.len;
            },
            .up => {
                e.handle(@src(), te.data());
                if (res.len > 0) chosen = (chosen + res.len - 1) % res.len;
            },
            .enter => {
                e.handle(@src(), te.data());
                if (chosen < res.len) run = res[chosen];
            },
            else => {},
        }
    };
    const pointer_in = results_rect.contains(dvui.currentWindow().mouse_pt);
    shown = q.len > 0 and (focused or (shown and pointer_in));
    if (shown and run == null) if (results(te.data().borderRectScale().r, res)) |c| {
        run = c;
    };
    if (!shown) results_rect = .{};
    if (run) |c| {
        te.textSet("", false);
        query_len = 0;
        shown = false;
        results_rect = .{};
        leave();
        // A button on screen: pressed, as a click on it is (on the context).
        if (c.tag) |t| {
            if (verbs.find(dvui.currentWindow().arena(), t)) |v| doc.state.context = v.ctx;
            app.pushButtonEvent(t, c.arg);
        } else if (!app.runButtonAction(.{ .action = c.action, .arg = 0 })) {
            app.tellFmt("{s}: nothing for it to do here. ", .{i18n.text(c.label)});
        }
        redraw.ask();
    }
}

/// The field's focus given back to the window.
fn leave() void {
    dvui.focusWidget(null, null, null);
}

/// The results under the field `at`: each its name, its key at the right,
/// the chosen one tinted. The one clicked, if one was.
fn results(at: dvui.Rect.Physical, res: []const Command) ?Command {
    const s = dvui.windowNaturalScale();
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{}, .{
        .rect = .{ .x = at.x / s, .y = (at.y + at.h) / s + 2, .w = 420, .h = 0 },
        .min_size_content = .{ .w = 420 },
        .background = true,
        .color_fill = .{ .color = app.colors.surface },
        .border = .all(1),
        .color_border = .{ .color = app.colors.hairline },
        .corners = .all(4),
        .padding = .all(4),
    });
    defer fw.deinit();
    defer results_rect = fw.data().borderRectScale().r;
    if (res.len == 0) {
        dvui.labelNoFmt(@src(), i18n.text("No command has that name."), .{}, .{ .color_text = .{ .color = app.colors.chrome_muted }, .padding = .{ .x = 8, .y = 6, .w = 8, .h = 6 } });
        return null;
    }
    var clicked: ?Command = null;
    for (res, 0..) |c, i| {
        const on = i == chosen;
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{
            .id_extra = i,
            .expand = .horizontal,
            .tag = app.uniqueTag("command-search.result"),
            .margin = .all(0),
            .padding = .{ .x = 8, .y = 5, .w = 8, .h = 5 },
            .corners = .all(3),
            .border = .all(0),
            .background = true,
            .color_fill = .{ .color = if (on) app.colors.accent_tint else app.colors.surface.opacity(0) },
            .color_fill_hover = .{ .color = if (on) app.colors.accent_tint else app.colors.chrome_ink.opacity(0.06) },
            .color_fill_press = .{ .color = app.colors.chrome_ink.opacity(0.12) },
        });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            dvui.labelNoFmt(@src(), i18n.text(c.label), .{}, .{ .gravity_y = 0.5, .padding = .all(0), .color_text = .{ .color = app.colors.chrome_ink } });
            // Where it belongs (its action's first part), faint.
            const name = keymap.R.actionName(c.action);
            const area = name[0 .. std.mem.indexOfScalar(u8, name, '.') orelse name.len];
            dvui.labelNoFmt(@src(), area, .{}, .{ .gravity_y = 0.5, .padding = .{ .x = 10 }, .font = words.font(.small), .color_text = .{ .color = app.colors.chrome_muted } });
            var kb: [48]u8 = undefined;
            if (ribbon_pane.badgeOfAction(&kb, c.action, c.arg)) |key| {
                dvui.labelNoFmt(@src(), key, .{}, .{ .gravity_x = 1, .gravity_y = 0.5, .padding = .{ .x = 6, .y = 1, .w = 6, .h = 1 }, .background = true, .corners = .all(3), .border = .all(1), .color_border = .{ .color = app.colors.hairline }, .color_fill = .{ .color = app.colors.desk }, .font = words.font(.small), .color_text = .{ .color = app.colors.chrome_ink } });
            }
        }
        if (bw.hovered()) chosen = i;
        if (bw.clicked()) clicked = c;
        bw.deinit();
    }
    return clicked;
}
