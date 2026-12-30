//! G's pull-downs (Mnemopyx, 2026-12-25: "A tap of G not followed for 500ms
//! or a hold of G pulls down every geometry option vertically under its
//! default choice. Esc backs out and closes the pull-downs. Second key
//! selection chooses that tool and closes pull-downs."). The dwell time
//! after G goes down, held or let go, every Geometry button's other tools
//! hang under it, each with the keys still to type; a letter that needs one
//! more key (G F, then F or C) leaves only the tools that go on from it. A
//! click chooses too, as do the arrow keys with Enter.
//!
//! Nothing is kept of the choice here: it is the keymap's (`keymap.choice`),
//! and which tools go on from it is read from the bindings.

const std = @import("std");
const dvui = @import("dvui");
const fitted = @import("../fitted.zig");
const chrome = @import("../chrome.zig");
const redraw = @import("../redraw.zig");
const app = @import("../main.zig");
const icons = @import("../icons.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const ghost_pane = @import("../ghost.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const sketch_ribbon = @import("ribbon.zig");
const sketch_tools = @import("tools.zig");
const SkTool = sketch_tools.SkTool;

/// One thing a pull-down offers.
const Item = union(enum) {
    tool: SkTool,
    /// The polygon tool with that many sides.
    sides: u8,

    fn arg(it: Item) i32 {
        return switch (it) {
            .tool => |t| @backingInt(t),
            .sides => |n| n,
        };
    }

    fn id(it: Item) []const u8 {
        return switch (it) {
            .tool => |t| std.fmt.allocPrint(dvui.currentWindow().arena(), "sketch.tool.{s}", .{sketch_tools.skToolId(t)}) catch "sketch.tool.none",
            .sides => |n| polygons[n - 3],
        };
    }

    /// All its keys, for its tooltip (its own key shows those left).
    fn allKeys(it: Item) ?[]const u8 {
        switch (it) {
            .tool => |t| return keysOf(t),
            .sides => |n| {
                var kb: [48]u8 = undefined;
                const b = ribbon_pane.badgeText(&kb, polygons[n - 3], n) orelse return null;
                return dvui.currentWindow().arena().dupe(u8, b) catch null;
            },
        }
    }

    /// Its keys left to type in the choice open.
    fn keys(it: Item, buf: *[48]u8) ?[]const u8 {
        return switch (it) {
            .tool => |t| restOf(buf, t),
            .sides => |n| keymap.choiceRest(buf, elementAction(polygons[n - 3]) orelse return null, n),
        };
    }
};

const polygons = [_][]const u8{ "polygon.triangle", "polygon.square", "polygon.pentagon", "polygon.hexagon", "polygon.heptagon", "polygon.octagon" };

fn elementAction(id: []const u8) ?keymap.ActionId {
    return app.buttonActionId(id);
}

const groups = sketch_tools.sk_geo_tools.len;
const Column = struct { group: usize, items: [8]Item = undefined, n: usize = 0, rect: dvui.Rect.Natural = .{} };

/// The pull-downs drawn last (none: not open), and what the arrow keys are
/// on: a column, and in it 0 for its button, then its items.
var columns: [groups]Column = undefined;
var shown: usize = 0;
var cursor: ?struct { col: usize, row: usize } = null;

// Keys --------------------------------------------------------------------------

/// Tool `t`'s binding in the sketch.
fn bindingOf(t: SkTool) ?keymap.R.Binding {
    var best: ?keymap.R.Binding = null;
    for (keymap.R.tables[kmode("sketch")]) |b| {
        if (b.action != kact("sketch.tool.*") or b.arg != @backingInt(t)) continue;
        if (best == null or b.len() < best.?.len()) best = b;
    }
    return best;
}

/// The keys that choose tool `t`: its own ("G 3 C"), or its button's first
/// tool's and its digit among its variants ("G C 2"). In the frame's arena.
pub fn keysOf(t: SkTool) ?[]const u8 {
    const ar = dvui.currentWindow().arena();
    var kb: [48]u8 = undefined;
    if (bindingOf(t)) |b| return ar.dupe(u8, spelled(&kb, b, 0) orelse return null) catch null;
    const g = sketch_tools.sk_geo_tools[@backingInt(sketch_tools.skGeoOf(t) orelse return null)];
    const i = std.mem.indexOfScalar(SkTool, g, t) orelse return null;
    const b = bindingOf(g[0]) orelse return null;
    return std.fmt.allocPrint(ar, "{s} {d}", .{ spelled(&kb, b, 0) orelse return null, i + 1 }) catch null;
}

/// The first of those keys (G), for the button the ribbon's tools share.
pub fn firstKeyOf(t: SkTool) ?keymap.FirstKey {
    const b = bindingOf(t) orelse bindingOf(sketch_tools.sk_geo_tools[@backingInt(sketch_tools.skGeoOf(t) orelse return null)][0]) orelse return null;
    return if (b.len() > 1) .{ .mode = kmode("sketch"), .key = b.key(0) } else null;
}

fn spelled(buf: []u8, b: keymap.R.Binding, from: usize) ?[]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    for (from..b.len()) |i| {
        var cb: [32]u8 = undefined;
        if (i > from) w.writeByte(' ') catch return null;
        w.writeAll(keymap.chordText(&cb, b.key(i)) orelse return null) catch return null;
    }
    return w.buffered();
}

/// With a choice open: the keys still to type for tool `t`, or null when
/// it does not go on to it.
fn restOf(buf: *[48]u8, t: SkTool) ?[]const u8 {
    const c = keymap.choice orelse return null;
    if (c.mode != kmode("sketch")) return null;
    if (keymap.choiceRest(buf, kact("sketch.tool.*"), @backingInt(t))) |r| return r;
    if (bindingOf(t) != null) return null;
    const g = sketch_tools.sk_geo_tools[@backingInt(sketch_tools.skGeoOf(t) orelse return null)];
    const i = std.mem.indexOfScalar(SkTool, g, t) orelse return null;
    const b = bindingOf(g[0]) orelse return null;
    if (!b.goesOnFrom(c.typed())) return null;
    const first = spelled(buf, b, c.len) orelse return null;
    const more = std.fmt.bufPrint(buf[first.len..], " {d}", .{i + 1}) catch return null;
    return buf[0 .. first.len + more.len];
}

/// The same for a button's action `a` (`arg`) no binding goes on to: a
/// Geometry button (the tool it places now), a tool without keys of its own.
pub fn rest(buf: *[48]u8, a: keymap.ActionId, arg: i32) ?[]const u8 {
    if (arg < 0) return null;
    if (a == kact("sketch.palette.*")) return if (arg < groups) restOf(buf, sketch_tools.sk_geo_last[@intCast(arg)]) else null;
    if (a == kact("sketch.tool.*")) return restOf(buf, std.enums.fromInt(SkTool, @as(u8, @intCast(arg))) orelse return null);
    return null;
}

/// Whether the choice open is of geometry tools: shown here, not in the
/// list of keys at the canvas's corner.
pub fn offered() bool {
    const c = keymap.choice orelse return false;
    if (c.mode != kmode("sketch")) return false;
    for (keymap.R.tables[c.mode]) |b| if (b.action == kact("sketch.tool.*") and b.goesOnFrom(c.typed())) return true;
    return false;
}

// Shown -------------------------------------------------------------------------

/// Each frame, over the panes: the pull-downs, once G has waited.
pub fn draw() void {
    const was = shown;
    shown = 0;
    keymap.choice_view = null;
    if (!offered() or doc.sketch_edit == null) {
        cursor = null;
        if (was > 0) redraw.ask();
        return;
    }
    const age = keymap.choiceAge().?;
    if (age < ribbon_pane.dwell_ms) {
        dvui.timer(dvui.currentWindow().data().id, @intCast((ribbon_pane.dwell_ms - age) * 1000));
        return;
    }
    if (was == 0) redraw.ask();
    ribbon_pane.drop_open = null;
    keymap.choice_view = .{ .holds = holds, .key = key };
    layOut();
    if (cursor) |*c| {
        if (shown == 0) cursor = null else {
            c.col = @min(c.col, shown - 1);
            c.row = @min(c.row, columns[c.col].n);
        }
    }
    const prev = dvui.themeGet();
    dvui.themeSet(ghost_pane.darkTheme(prev));
    defer dvui.themeSet(prev);
    const in = ribbon_pane.in_ribbon;
    ribbon_pane.in_ribbon = true;
    defer ribbon_pane.in_ribbon = in;
    for (columns[0..shown], 0..) |*c, i| if (c.n > 0) drawColumn(c, i);
    drawCursor();
    // Let go on one of them: chosen (its click is run next frame).
    for (dvui.events()) |*e| if (e.evt == .mouse and e.evt.mouse.action == .release and holds(e.evt.mouse.p)) {
        keymap.leaveChoice();
        redraw.ask();
    };
}

/// What hangs under which button, and where.
fn layOut() void {
    const pitch = ribbon_pane.ribbonPitch();
    // Under the lowest of the Geometry buttons, whichever row they are in.
    var top: f32 = 0;
    for (sketch_ribbon.sk_key_rects, 0..) |r, g| if (bindingOf(sketch_tools.sk_geo_tools[g][0]) != null and under(g)) {
        top = @max(top, r.y + r.h + 1);
    };
    for (sketch_tools.sk_geo_tools, 0..) |tools, g| {
        const r = sketch_ribbon.sk_key_rects[g];
        if (r.w == 0 or !under(g)) continue;
        var c: Column = .{ .group = g };
        var kb: [48]u8 = undefined;
        var any = restOf(&kb, sketch_tools.sk_geo_last[g]) != null;
        for (tools) |t| if (t != sketch_tools.sk_geo_last[g]) add(&c, .{ .tool = t }, &any);
        if (tools[0] == .polygon) for (3..9) |n| add(&c, .{ .sides = @intCast(n) }, &any);
        if (!any) continue;
        c.rect = .{ .x = r.x, .y = top, .w = pitch, .h = pitch * @as(f32, @floatFromInt(c.n)) + 2 };
        // Two rows of buttons: a lower one's go below an upper one's.
        for (columns[0..shown]) |o| if (o.n > 0 and @abs(o.rect.x - c.rect.x) < pitch - 1) {
            c.rect.y = o.rect.y + o.rect.h + 1;
        };
        columns[shown] = c;
        shown += 1;
    }
}

/// Whether button `g`'s tools are G's (Tessellate's are Fill's).
fn under(g: usize) bool {
    const b = bindingOf(sketch_tools.sk_geo_tools[g][0]) orelse return false;
    return b.key(0).eql(keymap.choice.?.keys[0]);
}

fn add(c: *Column, it: Item, any: *bool) void {
    var kb: [48]u8 = undefined;
    if (it.keys(&kb) != null) any.* = true;
    c.items[c.n] = it;
    c.n += 1;
}

fn drawColumn(c: *const Column, index: usize) void {
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .stay_above_parent = false, .mouse_events = true }, .{
        .id_extra = index,
        .rect = dvui.Rect.cast(c.rect),
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .corners = .{ .bl = .theme(5), .br = .theme(5) },
        .padding = .{},
        .margin = .{},
    });
    defer fw.deinit();
    dvui.raiseSubwindow(fw.data().id);
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .padding = .{}, .margin = .{} });
    defer col.deinit();
    for (c.items[0..c.n], 0..) |it, i| drawItem(it, i);
}

fn drawItem(it: Item, i: usize) void {
    var cell = dvui.box(@src(), .{}, .{ .id_extra = i, .padding = .{}, .margin = .{} });
    defer cell.deinit();
    const id = it.id();
    const allowed = it != .tool or sketch_tools.skToolAllowed(it.tool);
    const prev_a = dvui.alpha(if (allowed) 1 else chrome.faint());
    defer dvui.alphaSet(prev_a);
    const on = switch (it) {
        .tool => |t| sketch_tools.skAsDrawnOn(t) orelse (sketch_tools.sk_tool == t),
        .sides => |n| sketch_tools.sk_tool == .polygon and sketch_tools.options.sides == n,
    };
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), id, switch (it) {
        .tool => |t| icons.gravenAny(sketch_tools.skToolIcon(t)) orelse dvui.entypo.dot_single,
        .sides => "",
    }, it.arg(), .{
        .tag = app.uniqueTag(id),
        .id_extra = i,
        .data_out = &wd,
        .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
    });
    if (it == .sides) drawPolygon(wd.borderRectScale().r, it.sides);
    const parts = app.tipParts(tipOf(it), null);
    app.richTip(@src(), wd.borderRectScale().r, parts.name, it.allKeys(), parts.what, if (allowed) null else "Construction only: G N first", i);
}

/// The polygon of `n` sides, level at its foot, in the icons' place on
/// key `r`.
fn drawPolygon(r: dvui.Rect.Physical, n: u8) void {
    const c: dvui.Point.Physical = .{ .x = r.x + r.w * 0.44, .y = r.y + r.h * 0.42 };
    const radius = r.w * 0.27;
    var pts: [8]dvui.Point.Physical = undefined;
    for (pts[0..n], 0..) |*p, i| {
        const a = std.math.pi * (0.5 + (2 * @as(f32, @floatFromInt(i)) + 1) / @as(f32, @floatFromInt(n)));
        // A polygon's corners, not drawn round.
        p.* = .{ .x = c.x + radius * @cos(a), .y = c.y + radius * @sin(a) };
    }
    dvui.Path.stroke(.{ .points = pts[0..n] }, .{ .thickness = 1.5 * dvui.windowNaturalScale(), .closed = true, .color = .{ .color = dvui.themeGet().color(.control, .text) } });
}

fn tipOf(it: Item) []const u8 {
    return switch (it) {
        .tool => |t| sketch_ribbon.variantTip(t),
        .sides => |n| ui_labels.of(polygons[n - 3]) orelse "Polygon",
    };
}

// The arrow keys, and clicks ----------------------------------------------------

/// Whether a press at `p` is on a pull-down.
fn holds(p: dvui.Point.Physical) bool {
    const s = dvui.windowNaturalScale();
    for (columns[0..shown]) |c| if (c.n > 0 and c.rect.scale(s, dvui.Rect.Physical).contains(p)) return true;
    return false;
}

/// A key the choice does not bind: the arrows go over the tools, Enter
/// chooses the one they are on.
fn key(code: dvui.enums.Key) void {
    if (shown == 0) return;
    if (code == .enter or code == .kp_enter) {
        const c = cursor orelse return;
        const col = columns[c.col];
        if (c.row == 0) {
            app.pushButtonEvent(sketch_ribbon.sk_palette_ids[col.group], @intCast(col.group));
        } else {
            const it = col.items[c.row - 1];
            app.pushButtonEvent(it.id(), it.arg());
        }
        keymap.leaveChoice();
        return;
    }
    if (code != .left and code != .right and code != .up and code != .down) return;
    defer redraw.ask();
    const c = if (cursor) |*x| x else {
        cursor = .{ .col = 0, .row = 0 };
        return;
    };
    switch (code) {
        .left => c.col = (c.col + shown - 1) % shown,
        .right => c.col = (c.col + 1) % shown,
        .up => c.row -|= 1,
        else => c.row += 1,
    }
    c.row = @min(c.row, columns[c.col].n);
}

/// The one the arrow keys are on: ringed, its name beside it.
fn drawCursor() void {
    const c = cursor orelse return;
    const col = columns[c.col];
    const pitch = ribbon_pane.ribbonPitch();
    var r = sketch_ribbon.sk_key_rects[col.group];
    if (c.row > 0) r = .{ .x = col.rect.x, .y = col.rect.y + pitch * @as(f32, @floatFromInt(c.row - 1)), .w = pitch, .h = pitch };
    const name = app.tipParts(if (c.row == 0) sketch_ribbon.variantTip(sketch_tools.sk_geo_last[col.group]) else tipOf(col.items[c.row - 1]), null).name;
    const font = dvui.Font.theme(.body);
    const w = font.textSize(name).w + 20;
    const win = dvui.windowRect();
    const right = r.x + r.w + 4 + w <= win.w;
    const ns = dvui.windowNaturalScale();
    var fw: dvui.FloatingWidget = undefined;
    fitted.float(@src(), &fw, .{ .at = .{ .x = (if (right) r.x + r.w + 4 else r.x - 4) * ns, .y = (r.y + r.h / 2) * ns }, .x = if (right) 1 else 0, .y = 0.5 }, .{ .stay_above_parent = false, .mouse_events = false }, .{
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().focus },
        .corners = .all(4),
        .padding = .{},
        .margin = .{},
    });
    defer fw.deinit();
    dvui.raiseSubwindow(fw.data().id);
    dvui.labelNoFmt(@src(), name, .{}, .{ .font = font, .color_text = .{ .color = dvui.Color.white }, .gravity_x = 0.5, .gravity_y = 0.5 });
    const s = dvui.windowNaturalScale();
    const clip = dvui.clipGet();
    dvui.clipSet(dvui.windowRectPixels());
    defer dvui.clipSet(clip);
    r.scale(s, dvui.Rect.Physical).stroke(.all(4 * s), .{ .thickness = 2.5 * s, .color = .{ .color = dvui.Color.white } });
}
