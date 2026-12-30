const std = @import("std");
const verbs = @import("verbs.zig");
const title_bar = @import("title_bar.zig");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const ghost_pane = @import("ghost.zig");
const icons = @import("icons.zig");
const ext_icon = @import("ext_icon.zig");
const menus = @import("menus.zig");
const canvas_run = @import("canvas/run.zig");
const wasm_widgets = @import("wasm_widgets.zig");
const iconfile = @import("iconfile.zig");
const display = @import("display.zig");
const keymap = @import("keymap.zig");
const maturity = @import("maturity.zig");
const ui_labels = @import("labels.zig");
const words = @import("words.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("fields.zig");
const elements = @import("elements.zig");
const i18n = @import("i18n.zig");
const gen_objects = @import("gen_objects.zig");
const sheet_view = @import("sheet/root.zig");
const manufacture_view = @import("manufacture_view.zig");
const style_props = @import("style_props.zig");
const app = @import("main.zig");
const doc = @import("doc.zig");
const canvas_pointer = @import("canvas/pointer.zig");
const canvas_grids = @import("canvas/grids.zig");
const project_tool = @import("view3d/project_tool.zig");
const ref_planes = @import("view3d/ref_planes.zig");
const sketch_ribbon = @import("sketch/ribbon.zig");
const canvas_paint = @import("canvas/paint.zig");
const canvas_layers = @import("canvas/layers.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_ribbon = @import("canvas/ribbon.zig");
const canvas_rulers = @import("canvas/rulers.zig");
const ribbon_tiles = @import("ribbon_tiles.zig");
const active_view = @import("control/active_view.zig");

/// The key-size pop-up (a right-click on the ribbon): open, where, and
/// the frame it was asked for in (it is drawn from the next).
pub var ribbon_size_menu = false;

var ribbon_size_from: dvui.Rect.Natural = .{};

var ribbon_size_frame: i128 = 0;

fn ribbonSizeMenuClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    ribbon_size_menu = false;
}

/// The ribbon's key sizes, the one in use marked; a choice is kept in this
/// machine's settings.
fn ribbonSizeMenu() void {
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&ribbon_size_menu), .close = ribbonSizeMenuClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = ribbon_size_from, .style = .popup }, .{});
    defer fm.deinit();
    inline for (comptime std.enums.values(app.RibbonSize), 0..) |z, i| {
        const tag = app.uniqueTag(z.tag());
        app.recordDrawn(tag, i);
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag, .margin = .all(1), .padding = .{ .x = 8, .w = 8, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        var lb: [48]u8 = undefined;
        const text = std.fmt.bufPrint(&lb, "{s}{s}", .{ if (app.ribbon_size == z) "•  " else "    ", z.label() }) catch z.label();
        dvui.labelNoFmt(@src(), text, .{}, .{ .padding = .all(0), .margin = .all(0) });
        if (bw.clicked()) app.pushButtonEvent(tag, i);
        bw.drawFocus();
        bw.deinit();
    }
}

/// The ribbon keys' pitch, logical; what was drawn for 32 scales by
/// `ribbonScale`.
pub fn ribbonPitch() f32 {
    return pitch_override orelse app.ribbon_size.pitch();
}

/// Keys drawn at another pitch than the ribbon's (the title bar's track).
pub var pitch_override: ?f32 = null;

fn ribbonScale() f32 {
    return ribbonPitch() / 32;
}

/// A borrowed (vector) icon's size in a key.
fn ribbonIcon() f32 {
    return 26 * ribbonScale();
}

/// The key's letters: their foot this far above the key's bottom, logical
/// (the owner, 2026-11-22).
fn ribbonKeyMargin() f32 {
    return 3 * ribbonScale();
}

/// A ribbon button, drawn as a key in a row of keys (the owner's choice,
/// 2026-11-22: "A3"): neighbours touching, corners 2 px, each shaded
/// slightly from top to bottom like a raised key, a dark line (22 %) at
/// its right and a light one at its left between it and the next; the
/// icon large in the upper part. `o.color_fill`, when given, tints it (a
/// tool on). Whether it was clicked.
pub fn ribbonKey(src: std.builtin.SourceLocation, name: []const u8, tvg: []const u8, o: dvui.Options, drop: ?Drop, wd: *dvui.WidgetData) bool {
    const drop_arg = ribbon_next_drop_arg;
    ribbon_next_drop_arg = 0;
    var bw: dvui.ButtonWidget = undefined;
    bw.init(src, .{}, .{ .id_extra = o.id_extra, .tag = o.tag, .margin = .all(0), .padding = .all(0), .min_size_content = .{ .w = ribbonPitch(), .h = ribbonPitch() }, .max_size_content = .{ .w = ribbonPitch(), .h = ribbonPitch() }, .gravity_y = 0.5, .background = false, .label = .{ .text = name } });
    // A key with a drop: its top right corner is the drop's ▾, taking its
    // presses before the key does (the owner, 2026-11-22: inside the key,
    // keeping the pitch).
    const corner: ?dvui.Rect.Physical = if (drop != null) blk: {
        const r0 = bw.data().borderRectScale().r;
        const s0 = dvui.windowNaturalScale();
        break :blk .{ .x = r0.x + r0.w - dropCorner_() * s0, .y = r0.y, .w = dropCorner_() * s0, .h = dropCorner_() * s0 };
    } else null;
    if (drop) |d| for (dvui.events()) |*e| {
        if (e.handled or e.evt != .mouse) continue;
        const me = e.evt.mouse;
        if (!me.button.pointer() or !corner.?.contains(me.p)) continue;
        switch (me.action) {
            .press => e.handle(@src(), bw.data()),
            .release => {
                e.handle(@src(), bw.data());
                app.pushButtonEvent(app.uniqueTag(d.id()), drop_arg);
            },
            else => {},
        }
    };
    // A press would take the keyboard focus to the key (and draw its focus
    // ring there); a ribbon key gives it straight back to where it was
    // (the owner, 2026-11-22). Its click still comes: that needs the
    // pointer's capture, not the focus.
    const focus_had = dvui.focusedWidgetId();
    const focus_sub = dvui.focusedSubwindowId();
    bw.processEvents();
    if (dvui.focusedWidgetId() == bw.data().id and focus_had != bw.data().id) {
        dvui.focusWidget(focus_had, focus_sub, null);
    }
    const r = bw.data().borderRectScale().r;
    const s = dvui.windowNaturalScale();
    // Flat (the owner, 2026-12-05): no shade or lines between keys; a
    // soft fill under the pointer, the accent's tint and underline while
    // on, darker pressed.
    const on = o.color_fill != null;
    if (on) {
        r.fill(.all(3 * s), .{ .color = .{ .color = app.colors.accent_tint } });
        (dvui.Rect.Physical{ .x = r.x + 4 * s, .y = r.y + r.h - 2 * s, .w = r.w - 8 * s, .h = 2 * s }).fill(.{}, .{ .color = .{ .color = app.colors.accent } });
    }
    if (drop != null and drop_open == drop and (!drop.?.keyed() or std.meta.eql(drop_anchor.get(drop.?), r.toNatural()))) r.fill(.all(3 * s), .{ .color = .{ .color = openKeyTint() } });
    if (bw.pressed()) {
        r.fill(.all(3 * s), .{ .color = .{ .color = app.colors.chrome_ink.opacity(0.14) } });
    } else if (bw.hovered()) r.fill(.all(3 * s), .{ .color = .{ .color = app.colors.chrome_ink.opacity(0.07) } });
    const ink = dvui.themeGet().color(.control, .text);
    // Graven's own icons from the icon files (the user's first), the
    // whole key; failing that, as vectors: Graven's in their own colours,
    // others in the ink.
    const file_name = icons.gravenNameOf(tvg);
    const drawn = if (file_name) |fname| blk: {
        const cell = iconfile.get(fname) orelse break :blk false;
        // On a dark scheme's flat ribbon: the files' dark-pane colours.
        if (dvui.themeGet().dark) break :blk iconfile.drawIn(fname, r, display.fix(iconfile.schemeInk(cell, .dark) orelse app.colors.chrome_ink), display.fix(dvui.Color.white), .dark);
        break :blk iconfile.draw(fname, r, iconfile.inkOf(cell), display.fix(dvui.Color.white));
    } else false;
    // (None given: its caller draws in it.)
    if (!drawn and tvg.len > 0) {
        const own = file_name != null or ext_icon.owns(tvg);
        const side = (ribbonPitch() - ribbonIcon()) / 2;
        dvui.icon(@src(), name, tvg, if (own) .{ .fill_color = null, .stroke_color = null } else .{ .fill_color = .{ .color = ink }, .stroke_color = .{ .color = ink } }, .{ .expand = .both, .role = .none, .padding = .{ .x = side, .w = side, .y = 1, .h = 2 * side - 1 } });
    }
    if (drop) |d| dropCorner(d, corner.?, r, o.id_extra orelse 0);
    // Dwell (the UI style guide): the pointer or a pen resting on the key,
    // or the keyboard's focus, opens its drop.
    if (drop) |d| dwellOn(bw.data(), d, drop_arg, bw.hovered(), dvui.focusedWidgetId() == bw.data().id);
    const clicked = bw.clicked();
    bw.drawFocus();
    wd.* = bw.data().*;
    bw.deinit();
    return clicked;
}

/// Key text `text` in a fade across the bottom of button `r`: the
/// button's lower edge darkening into a band the key sits in (the owner's
/// choice, 2026-11-22, over badges); stronger while Alt is held.
pub fn keyFade(r: dvui.Rect.Physical, text: []const u8) void {
    // Since 2026-12-05 (the flat ribbon): the key small in the button's
    // bottom right corner, in the chrome's quiet ink; while Alt is held,
    // on the accent's tint in its ink.
    const s = dvui.windowNaturalScale();
    const held = dvui.currentWindow().modifiers.alt();
    // The title bar's smaller keys have no room for it: it covered half the
    // icon (Mnemopyx, 2026-12-30). Shown while Alt is held; the tooltip
    // says it always.
    if (pitch_override != null and !held) return;
    var font = dvui.Font.theme(.body).withSize(9 * ribbonScale()).withWeight(.bold);
    var ascent: f32 = 0;
    var size = font.textSizeEx(text, .{ .ascent_out = &ascent });
    const pad = 2 * ribbonScale() * s;
    // A chord (Ctrl+Shift+U) set smaller to stay inside its own key, never
    // over the next one (Mnemopyx, 2026-12-17: a key's chip is its own).
    const room = r.w - 2 * pad;
    if (size.w * s > room and size.w > 0) {
        font = font.withSize(@max(6.5 * ribbonScale(), font.size * room / (size.w * s)));
        size = font.textSizeEx(text, .{ .ascent_out = &ascent });
    }
    const x = r.x + r.w - size.w * s - pad;
    const y = r.y + r.h - (ribbonKeyMargin() + ascent) * s;
    // A chip under it, so it reads over the icon's corner.
    // No taller than its capitals: the icon behind keeps the rest.
    const caps = 0.74 * font.size * s;
    const foot = y + ascent * s;
    const chip: dvui.Rect.Physical = .{ .x = x - pad / 2, .y = foot - caps - pad / 2, .w = size.w * s + pad, .h = caps + pad };
    chip.fill(.all(2 * s), .{ .color = .{ .color = if (held) app.colors.accent_tint else dvui.themeGet().color(.window, .fill).opacity(0.85) } });
    dvui.renderText(.{ .font = font, .text = text, .rs = .{ .r = r, .s = s }, .p = .{ .x = x, .y = y }, .color = if (held) app.colors.accent else app.colors.chrome_muted }) catch {};
}

// The ribbon's drops ------------------------------------------------------------
//
// A ribbon button with more behind it has a ▾ after it: a pull-down (a
// few choices) or a drop panel (a palette, the window's width, under the
// ribbon, over the views). The ▾ opens it, as does holding the button's
// key (a tap still runs the button). Nothing modal, no OK or Cancel: each
// change applies as made (undo takes it back); it goes on Esc, a click
// elsewhere, or once the pointer has been in it and leaves.

pub const Drop = enum {
    /// The Layers panel.
    layers,
    /// Add shape's kinds.
    shape,
    /// Add rows' kinds: rows, columns, one track.
    tracks,
    /// The Text style panel.
    styles,
    /// Add array's kind and cell counts.
    array,
    /// A sketch tool's variants (`drop_sk_group` says which tool): a
    /// strip of their icons (the owner, 2026-11-29).
    sketch_tool,
    /// The extensions, by name (the owner, 2026-12-07: chosen from the
    /// ribbon key's pull-down).
    extensions,
    /// What can be done with the thing selected (verbs.zig).
    actions,
    /// The title bar's Import and Export keys' lists (Mnemopyx,
    /// 2026-12-29: the File menu's commands on keys of their own).
    import_files,
    export_files,
    /// A key's own list of its choices, the actions of its variants
    /// (`openList`): any tile with `drop = "list"`.
    list,

    /// Shown over any view (the others are a canvas's).
    fn anyView(d: Drop) bool {
        return d == .import_files or d == .export_files or d == .list;
    }

    /// Several keys open it, each from its own place.
    fn keyed(d: Drop) bool {
        return d == .sketch_tool or d == .list;
    }

    fn panel(d: Drop) bool {
        return d == .layers or d == .styles;
    }

    fn id(d: Drop) []const u8 {
        return switch (d) {
            .layers => "ribbon.layers",
            .shape => "ribbon.drop.shape",
            .tracks => "ribbon.drop.tracks",
            .styles => "ribbon.styles",
            .array => "ribbon.drop.array",
            .sketch_tool => "ribbon.drop.sketch-tool",
            .extensions => "ribbon.drop.extensions",
            .actions => "ribbon.actions",
            .import_files => "app.import",
            .export_files => "app.export",
            .list => "ribbon.drop.list",
        };
    }

    /// The tool action whose key, held, opens it.
    pub fn heldBy(a: keymap.ActionId) ?Drop {
        if (a == kact("tool.add-shape")) return .shape;
        if (a == kact("tool.layout-column-of-rows") or a == kact("tool.layout-row-of-columns") or a == kact("tool.layout-single-track") or a == kact("tool.layout-single-column")) return .tracks;
        if (a == kact("ribbon.layers")) return .layers;
        if (a == kact("ribbon.styles")) return .styles;
        if (a == kact("ribbon.actions")) return .actions;
        if (a == kact("tool.add-array")) return .array;
        return null;
    }
};

/// The next ribbon button's drop (set just before drawing it), and what
/// its ▾ passes to the drop's action (which sketch tool's variants).
pub var ribbon_next_drop: ?Drop = null;

pub var ribbon_next_drop_arg: i32 = 0;

/// The next ribbon key's key text, when it is not found from its action
/// (a mode's own keys, as the sketch editor's).
pub var ribbon_next_badge: ?[]const u8 = null;

/// The action whose key the next ribbon key shows, when not its own (a
/// constraint's): what an open key choice lights it by.
pub var ribbon_next_key: ?struct { action: keymap.ActionId, arg: i32 } = null;

/// The drop open, where it hangs from (natural), and when it was opened
/// (its first frame is the next: the click that opened it would close it).
pub var drop_open: ?Drop = null;

var drop_from: dvui.Rect.Natural = .{};

var drop_frame: i128 = 0;

var drop_focus = false;

/// Whether the pointer has been in it (it goes once it leaves).
pub var drop_entered = false;

pub var drop_rect: dvui.Rect.Physical = .{};

/// Each drop's ▾ (or button), where last drawn, natural.
pub var drop_anchor: std.EnumArray(Drop, dvui.Rect.Natural) = .initFill(.{});

/// A key held that opens a drop when held long enough (else, released,
/// it runs its action).
pub var key_hold: ?struct { inv: keymap.Invocation, t0: i64, opened: bool = false } = null;

/// The dwell time (Mnemopyx, 2026-12-20, UI style guide): attention
/// resting on a key with sub-options this long (the pointer or a pen over
/// it, its key held, the keyboard's focus on it) opens its drop, as its
/// ▾ does. A setting (`ui.dwell_ms`, this computer's), 500 ms at first.
pub var dwell_ms: i64 = 500;

/// The key attention rests on, since when, and whether its drop has
/// opened from it.
var dwell: ?struct { id: dvui.Id, r: dvui.Rect.Natural, t0: i64, done: bool = false } = null;

/// The drop about to open was opened by the pointer dwelling (so it goes
/// again when the pointer leaves, even if it never went in); and since
/// when the pointer has been away from it.
var dwell_pending_hover = false;
var drop_by_hover = false;
var away_since: ?i64 = null;

/// Whether resting on the control at `r` (physical) is about to open its
/// drop: its tooltip comes after.
pub fn dropComing(r: dvui.Rect.Physical) bool {
    const w = dwell orelse return false;
    return !w.done and std.meta.eql(w.r, r.toNatural());
}

/// How long the pointer may be away from a drop the pointer's dwell
/// opened (between the key and the drop) before it goes.
const away_grace_ms = 350;

/// Whether the drop open hangs from the control at `r` (physical).
pub fn droppedFrom(r: dvui.Rect.Physical) bool {
    return std.meta.eql(drop_from, r.toNatural()) or std.meta.eql(drop_anchor.get(drop_open orelse return false), r.toNatural());
}

pub fn nowMs() i64 {
    return std.Io.Clock.awake.now(dvui.io).toMilliseconds();
}

/// Key `kd` with drop `d`: attention resting on it (`hovered`, `focused`)
/// for the dwell time opens its drop, as its ▾ would (with `arg`).
fn dwellOn(kd: *const dvui.WidgetData, d: Drop, arg: i32, hovered: bool, focused: bool) void {
    const id = kd.id;
    if (!hovered and !focused) {
        if (dwell) |w| if (w.id == id) {
            dwell = null;
        };
        return;
    }
    const now = nowMs();
    if (dwell == null or dwell.?.id != id) dwell = .{ .id = id, .r = kd.borderRectScale().r.toNatural(), .t0 = now };
    const w = &dwell.?;
    if (w.done) return;
    if (now - w.t0 < dwell_ms) {
        dvui.timer(kd.id, @intCast((dwell_ms - (now - w.t0)) * 1000));
        return;
    }
    w.done = true;
    // Already open from this key: nothing to do.
    const r = kd.borderRectScale().r.toNatural();
    if (drop_open == d and (!d.keyed() or std.meta.eql(drop_anchor.get(d), r))) return;
    dwell_pending_hover = hovered;
    app.pushButtonEvent(app.uniqueTag(d.id()), arg);
    redraw.ask();
}

/// The keys with lists of their choices: each its list and where it was
/// last drawn, by the index its ▾ passes (`listArg`).
const ListKey = struct { names: []const []const u8 = &.{}, rect: dvui.Rect.Natural = .{} };
var list_keys: [24]ListKey = @splat(.{});
var list_key_count: usize = 0;
var list_open: usize = 0;

/// The index a key whose list is `names` passes to its ▾, its place
/// `rect` kept for its list to hang from.
pub fn listArg(names: []const []const u8, rect: ?dvui.Rect.Natural) i32 {
    for (list_keys[0..list_key_count], 0..) |*k, i| if (k.names.ptr == names.ptr) {
        if (rect) |r| k.rect = r;
        return @intCast(i);
    };
    if (list_key_count == list_keys.len) return 0;
    list_keys[list_key_count] = .{ .names = names, .rect = rect orelse .{} };
    list_key_count += 1;
    return @intCast(list_key_count - 1);
}

/// Key `arg`'s list opened (again: shut).
pub fn openList(arg: i32) void {
    const i: usize = @intCast(arg);
    if (i >= list_key_count) return;
    const same = drop_open == .list and list_open == i;
    list_open = i;
    drop_anchor.set(.list, list_keys[i].rect);
    if (!same) drop_open = null;
    openDrop(.list);
}

pub fn openDrop(d: ?Drop) void {
    if (d != null and drop_open == d) {
        drop_open = null;
        return;
    }
    // The keyboard's place, to give back when it goes (not while another
    // drop had it).
    if (drop_open == null) drop_focus_back = .{ .widget = dvui.focusedWidgetId(), .sub = dvui.focusedSubwindowId() };
    drop_open = d;
    drop_frame = dvui.frameTimeNS();
    // Opened by the pointer resting on its key: no keyboard taken, and it
    // goes once the pointer is away from key and drop.
    drop_by_hover = dwell_pending_hover;
    dwell_pending_hover = false;
    away_since = null;
    drop_focus = !drop_by_hover;
    drop_entered = false;
    if (d) |x| drop_from = drop_anchor.get(x);
    redraw.ask();
}

/// The ▾ after a ribbon button: its drop's button. Returns its rect.
/// A ribbon key's drop: a ▾ in its top right corner `cz`, on a small tab
/// of the icons' dark ink so its light ▾ reads over the icon; tinted while hovered
/// and while its drop is open. (The press is taken in `ribbonKey`.)
fn dropCorner(d: Drop, cz: dvui.Rect.Physical, key: dvui.Rect.Physical, id_extra: usize) void {
    const tag = app.uniqueTag(d.id());
    app.recordDrawn(tag, 0);
    const s = dvui.windowNaturalScale();
    const corners: dvui.CornerRect.Physical = .{ .bl = .theme(3 * s) };
    cz.fill(corners, .{ .color = .{ .color = app.colors.drop_tab } });
    // One drop serves every sketch tool's ▾: open here when it hangs from
    // this key.
    const here = drop_open == d and (d != .sketch_tool or std.meta.eql(drop_anchor.get(d), key.toNatural()));
    if (here) {
        cz.fill(corners, .{ .color = .{ .color = dvui.themeGet().focus.opacity(0.8) } });
    } else if (cz.contains(dvui.currentWindow().mouse_pt)) cz.fill(corners, .{ .color = .{ .color = dvui.themeGet().focus.opacity(0.45) } });
    // Its element, for finding it by name.
    var zb = dvui.box(@src(), .{}, .{ .rect = .{ .x = ribbonPitch() - dropCorner_(), .y = 0, .w = dropCorner_(), .h = dropCorner_() }, .tag = tag, .id_extra = 7000 + 100 * @as(usize, @backingInt(d)) + id_extra });
    zb.deinit();
    // The ▾: a solid triangle in the light ink.
    const ink = app.colors.drop_mark;
    const cx = cz.x + cz.w / 2 + 0.5 * s;
    const cy = cz.y + cz.h / 2 - 0.5 * s;
    const hw = 3.2 * ribbonScale() * s;
    const hh = 1.9 * ribbonScale() * s;
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, 3, 3) catch return;
    defer tb.deinit(lifo);
    const col: dvui.Color.PMA = .fromColor(ink);
    const p = [3]dvui.Point.Physical{ .{ .x = cx - hw, .y = cy - hh }, .{ .x = cx + hw, .y = cy - hh }, .{ .x = cx, .y = cy + hh } };
    for (p) |q| tb.appendVertex(.{ .pos = q, .col = col });
    tb.appendTriangles(&canvas_paint.ccw(p[0], p[1], p[2], 0, 1, 2));
    dvui.renderTriangles(tb.build_unowned(), null) catch {};
    // The drop hangs from the key (a sketch tool's from the key whose ▾
    // opened it: `skKeyRects`).
    if (!d.keyed()) drop_anchor.set(d, key.toNatural());
}

/// A ribbon key's drop corner's side, logical.
fn dropCorner_() f32 {
    return 12 * ribbonScale();
}

/// Each frame: a key held long enough opens its drop; the drop open drawn
/// (a hanging panel, as every drop is); a drop just closed gives the
/// keyboard back.
pub fn ribbonDrops() void {
    if (key_hold) |*h| if (!h.opened) {
        const now = std.Io.Clock.awake.now(dvui.io).toMilliseconds();
        if (now - h.t0 >= dwell_ms) {
            h.opened = true;
            if (Drop.heldBy(h.inv.action)) |d| if (drop_open != d) openDrop(d);
        } else dvui.timer(dvui.currentWindow().data().id, @intCast((dwell_ms - (now - h.t0)) * 1000));
    };
    // The title bar's lists stay over any view (and the start screen);
    // the thing selected's actions over any view; the rest are a
    // canvas's, and none of the ribbon's shows over a start screen.
    if (drop_open) |o| if (!o.anyView() and ((app.activeKind() != .canvas and o != .actions) or app.canvas_prompt or doc.state.model.isEmptyPart())) {
        drop_open = null;
    };
    const d = drop_open orelse {
        dropGiveBack();
        return;
    };
    // From the frame after it was asked for.
    if (drop_frame == dvui.frameTimeNS()) {
        redraw.ask();
        return;
    }
    var hp = hangBegin(@src(), drop_anchor.get(d).scale(dvui.windowNaturalScale(), dvui.Rect.Physical), @backingInt(d), true);
    defer hp.end();
    drop_rect = hp.rect;
    drop_win = hp.fw.data().id;
    dropFocus(hp.fw.data().id);
    // It closes itself: Esc, a press outside it (its key's own press
    // toggles it), the pointer leaving once it has been in.
    for (dvui.events()) |*e| switch (e.evt) {
        .key => |k| if (k.action == .down and k.code == .escape and !e.handled) {
            e.handle(@src(), hp.fw.data());
            drop_open = null;
        },
        .mouse => |m| if (m.action == .press and !hp.rect.contains(m.p) and !drop_from.scale(dvui.windowNaturalScale(), dvui.Rect.Physical).contains(m.p)) {
            drop_open = null;
        },
        else => {},
    };
    dropLeave(hp.rect);
    switch (d) {
        .layers => layersPanel(),
        .styles => stylesPanel(),
        .shape => shapeMenu(),
        .tracks => tracksMenu(),
        .array => arrayMenu(),
        .sketch_tool => sketch_ribbon.skVariantStrip(),
        .extensions => extensionsMenu(),
        .actions => actionsMenu(),
        .import_files => actionList(&import_actions),
        .export_files => actionList(&export_actions),
        .list => actionList(list_keys[list_open].names),
    }
}

/// The drop's window, while it is drawn (its keyboard given back when it
/// goes), and where the keyboard was when it opened.
pub var drop_win: ?dvui.Id = null;

var drop_focus_back: struct { widget: ?dvui.Id = null, sub: ?dvui.Id = null } = .{};

/// A drop gone: the keyboard back where it was, unless something else has
/// taken it since (a click into a pane).
fn dropGiveBack() void {
    const w = drop_win orelse return;
    drop_win = null;
    if (dvui.focusedSubwindowId() != w) return;
    dvui.focusSubwindow(drop_focus_back.sub, null);
    dvui.focusWidget(drop_focus_back.widget, drop_focus_back.sub, null);
    redraw.ask();
}

fn dropFocus(id: dvui.Id) void {
    if (!drop_focus) return;
    drop_focus = false;
    dvui.focusSubwindow(id, null);
}

// Hanging panels ----------------------------------------------------------------
//
// What hangs from the ribbon is drawn one way (the owner, 2026-11-27:
// drop panels to behave consistently): a panel as dark as the panes, its
// top under its key, as wide as its content (the window's top edge
// stays free beside it), its left edge under the key it hangs from (moved
// in to stay on the window), the key carried down into it by the bridge.
// Not moved, not resized; its height follows its content. Every drop is
// one (Layers, Text style, Add shape, Add rows, Add array: opened by the
// ▾, the key held or the key itself, gone on Esc, a press outside or the
// pointer leaving), and so are the sketch tools' options, which stay
// while their tool is on.

/// Where each hanging panel was (its size, from its content).
var hang_rects: [12]dvui.Rect = @splat(.{});

/// The sketch tools' options' slot (the drops' are their `Drop` value).
pub const hang_sketch_tool = 11;

const Hanging = struct {
    fw: *dvui.FloatingWindowWidget,
    prev_theme: dvui.Theme,
    /// Its border rect, physical.
    rect: dvui.Rect.Physical,

    pub fn end(h: *Hanging) void {
        h.fw.deinit();
        dvui.themeSet(h.prev_theme);
    }
};

/// A panel hanging from ribbon key `key` (physical), slot `slot`: drawn
/// into until `end`.
/// A floating window takes the keyboard when it first shows: a drop keeps
/// it (`take_focus`), the sketch tools' options give it straight back (the
/// canvas's keys go on working); a click into it takes it, as any window.
pub fn hangBegin(src: std.builtin.SourceLocation, key: dvui.Rect.Physical, slot: usize, take_focus: bool) Hanging {
    const ns = dvui.windowNaturalScale();
    const had_sub = dvui.focusedSubwindowId();
    const had_widget = dvui.focusedWidgetId();
    const prev = dvui.themeGet();
    dvui.themeSet(ghost_pane.darkTheme(prev));
    const fill = dvui.themeGet().color(.window, .fill).opacity(0.97);
    // Under its own key, not the whole ribbon (whose keys may run to more
    // rows; the owner, 2026-11-27): a hair below the key, as the ribbon's
    // border is below a key in its last row.
    const top = (key.y + key.h) / ns + 1;
    // Its key joined to it (drawn first: the panel covers the bridge's foot).
    dropBridge(key, top, fill);
    const win = dvui.windowRect();
    const r = &hang_rects[slot];
    r.y = top;
    r.x = @max(0, @min(key.x / ns, win.w - r.w));
    const fw = dvui.floatingWindow(src, .{ .rect = r, .resize = .none }, .{
        .id_extra = slot,
        .min_size_content = .{ .w = key.w / ns },
        .background = true,
        .color_fill = .{ .color = fill },
        .border = .{ .x = 1, .w = 1, .h = 1 },
        .color_border = .{ .color = dvui.Color.black.opacity(0.5) },
        .corners = .{ .bl = .theme(5), .br = .theme(5) },
        .box_shadow = null,
    });
    fw.autoSize();
    if (!take_focus and dvui.focusedSubwindowId() == fw.data().id and had_sub != fw.data().id) {
        if (dvui.firstFrame(fw.data().id)) {
            dvui.focusSubwindow(had_sub, null);
            dvui.focusWidget(had_widget, had_sub, null);
        }
    }
    return .{ .fw = fw, .prev_theme = prev, .rect = fw.data().borderRectScale().r };
}

/// Once the pointer has been in the drop (`r`) and is away from it and
/// its button, the drop goes; not while a key held is still down.
fn dropLeave(r: dvui.Rect.Physical) void {
    const m = dvui.currentWindow().mouse_pt;
    const s = dvui.windowNaturalScale();
    const near = r.outset(.all(12 * s));
    const anchor = drop_from.scale(s, dvui.Rect.Physical).outset(.all(6 * s));
    if (near.contains(m)) {
        drop_entered = true;
        away_since = null;
        return;
    }
    // Opened by dwelling: away from both key and drop for a moment, it
    // goes (a slant from the key to an option keeps it).
    if (drop_by_hover and key_hold == null) {
        if (anchor.contains(m)) {
            away_since = null;
            return;
        }
        const now = nowMs();
        const t0 = away_since orelse now;
        away_since = t0;
        if (now - t0 >= away_grace_ms) {
            drop_open = null;
            drop_by_hover = false;
            redraw.ask();
        } else dvui.timer(dvui.currentWindow().data().id, @intCast((away_grace_ms - (now - t0)) * 1000));
        return;
    }
    if (drop_entered and !anchor.contains(m) and key_hold == null) {
        drop_open = null;
        redraw.ask();
    }
}

/// A row of a drop's list, its label from the left; pressed: its action.
fn dropItem(comptime list: []const u8, name: []const u8, arg: i32, on: bool, id_extra: usize) void {
    const tag = app.listTag(list, name);
    app.recordDrawn(tag, arg);
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(id_extra)), .tag = tag, .margin = .all(1), .padding = .{ .x = 10, .w = 14, .y = 4, .h = 5 }, .color_fill = if (on) .{ .color = dvui.themeGet().focus.opacity(0.3) } else null, .background = on });
    bw.processEvents();
    bw.drawBackground();
    dvui.labelNoFmt(@src(), name, .{}, .{ .padding = .all(0), .margin = .all(0) });
    if (bw.clicked()) app.pushButtonEvent(tag, arg);
    bw.drawFocus();
    bw.deinit();
}

/// What can be done with the thing selected (verbs.zig), its keys beside
/// them: the same list as a right-click on it in the Browser.
fn actionsMenu() void {
    const o = verbs.offer(dvui.currentWindow().arena(), doc.state.context);
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 220 }, .padding = .all(6) });
    defer box.deinit();
    words.text(@src(), o.ctx.kindName(), .{}, .{ .font = words.font(.small), .color_text = .{ .color = words.ink(.quiet) }, .padding = .{ .x = 10, .y = 2, .h = 4 } });
    if (o.verbs.len == 0) words.text(@src(), "It has no actions of its own.", .{}, .{ .padding = .{ .x = 10, .y = 2, .h = 6 } });
    for (o.verbs, 0..) |v, i| {
        if (v.apart) _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = i, .margin = .{ .y = 4, .h = 4 } });
        const tag = app.uniqueTag(v.id);
        app.recordDrawn(tag, v.arg);
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = title_bar.nameId(v.id, v.arg), .tag = tag, .margin = .all(1), .padding = .{ .x = 10, .w = 10, .y = 4, .h = 5 }, .background = false });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            dvui.labelNoFmt(@src(), v.name(), .{}, .{ .expand = .horizontal, .padding = .all(0), .margin = .all(0) });
            var kb: [48]u8 = undefined;
            if (verbs.shortcut(&kb, v)) |sc| dvui.labelNoFmt(@src(), sc, .{}, .{ .padding = .{ .x = 28 }, .margin = .all(0), .color_text = .{ .color = words.ink(.quiet) } });
        }
        if (bw.clicked()) {
            verbs.do(o.ctx, v);
            drop_open = null;
        }
        bw.drawFocus();
        const tip = if (elements.find(v.id)) |e| ui_labels.tipOf(e, false) else "";
        if (tip.len > 0) app.showTip(@src(), bw.data().borderRectScale().r, tip, null, tipExtra(9000 + i));
        bw.deinit();
    }
}

/// The options of every strip whose key was drawn last frame, open or
/// closed, for command search (Mnemopyx, 2026-12-20: selectable options
/// in closed strips must be findable). Each is run as a press of it.
pub fn stripOptions(a: std.mem.Allocator) []const app.StripOption {
    var out: std.ArrayList(app.StripOption) = .empty;
    var shape = false;
    var tracks = false;
    var array = false;
    var geo: [sketch_ribbon.sk_palette_ids.len]bool = @splat(false);
    for (app.drawnLastFrame()) |b| {
        const base = if (std.mem.indexOfScalar(u8, b.id, '#')) |k| b.id[0..k] else b.id;
        if (std.mem.eql(u8, base, "tool.add-shape")) shape = true;
        if (std.mem.startsWith(u8, base, "tool.layout-")) tracks = true;
        if (std.mem.eql(u8, base, "tool.add-array")) array = true;
        for (sketch_ribbon.sk_palette_ids, 0..) |pid, g| if (std.mem.eql(u8, base, pid)) {
            geo[g] = true;
        };
    }
    if (shape) for (shape_names, 0..) |n, i| {
        out.append(a, .{ .tag = std.fmt.allocPrint(a, "ribbon.shape.{s}", .{app.nameKey(n)}) catch continue, .arg = @intCast(i), .label = std.fmt.allocPrint(a, "Add shape: {s}", .{n}) catch n }) catch {};
    };
    if (tracks) for (track_names, 0..) |n, i| {
        out.append(a, .{ .tag = std.fmt.allocPrint(a, "ribbon.tracks.{s}", .{app.nameKey(n)}) catch continue, .arg = @intCast(i), .label = n }) catch {};
    };
    if (array) for (array_names, 0..) |n, i| {
        out.append(a, .{ .tag = std.fmt.allocPrint(a, "ribbon.array.{s}", .{app.nameKey(n)}) catch continue, .arg = @intCast(i), .label = n }) catch {};
    };
    for (geo, 0..) |on, g| if (on) sketch_ribbon.variantOptions(g, &out, a);
    return out.items;
}

const import_actions = [_][]const u8{ "file.import-text", "file.import-figure", "file.import-model", "file.import-program", "file.import-legend-sheet", "file.place-image" };
const export_actions = [_][]const u8{ "file.export-legend-sheet", "file.export-part", "file.export-3mf", "file.export-mesh", "file.export-drawing-svg", "file.export-drawing-svg-outlined", "file.export-svg" };

/// A drop listing actions by their menu items' names, each with its key:
/// a choice runs it and the drop goes.
fn actionList(names: []const []const u8) void {
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 260 }, .padding = .all(4) });
    defer box.deinit();
    const ar = dvui.currentWindow().arena();
    for (names, 0..) |name, i| {
        const a = keymap.R.actionByName(name) orelse continue;
        if (maturity.hidden(name)) continue;
        const id = std.fmt.allocPrint(ar, "menu.{s}", .{name}) catch continue;
        const label = ui_labels.of(id) orelse name;
        const tag = app.uniqueTag(id);
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .id_extra = i, .tag = tag, .expand = .horizontal, .margin = .all(0), .padding = .{ .x = 10, .y = 5, .w = 10, .h = 5 }, .corners = .all(3), .border = .all(0), .background = true, .color_fill = .{ .color = dvui.Color.transparent }, .color_fill_hover = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.1) } });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            dvui.labelNoFmt(@src(), i18n.text(label), .{}, .{ .padding = .all(0), .gravity_y = 0.5 });
            var kb: [48]u8 = undefined;
            if (badgeOfAction(&kb, a, 0)) |k| dvui.labelNoFmt(@src(), k, .{}, .{ .padding = .{ .x = 16 }, .gravity_x = 1, .gravity_y = 0.5, .color_text = .{ .color = words.ink(.quiet) } });
        }
        const clicked = bw.clicked() or app.pressedByScript(tag);
        bw.drawFocus();
        bw.deinit();
        if (clicked) {
            drop_open = null;
            _ = app.runAction(.{ .action = a, .arg = 0 });
        }
    }
}

pub const shape_names = [_][]const u8{ "Rectangle", "Rounded rectangle", "Circle", "Ellipse", "Polygon" };

fn shapeMenu() void {
    var items: [shape_names.len]sketch_ribbon.StripItem = undefined;
    for (shape_names, 0..) |n, i| items[i] = .{ .tag = app.listTag("ribbon.shape", n), .icon = shapeIcon(i), .tip = n, .arg = @intCast(i), .on = doc.state.tool == .add_art and @backingInt(app.shape_kind) == i };
    sketch_ribbon.variantStrip(&items);
}

/// The Extensions key's pull-down: every extension by name, what it does
/// beside it; choosing one places it (or opens its widgets) and makes it
/// the key's.
fn extensionsMenu() void {
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 220 }, .padding = .all(6) });
    defer box.deinit();
    for (wasm_widgets.exts, 0..) |x, i| {
        const tag = app.listTag("ribbon.extension", x.id);
        var lb: [64]u8 = undefined;
        const label = if (wasm_widgets.makesGeometry(i)) std.fmt.bufPrint(&lb, "Place a {s}", .{x.name}) catch x.name else x.name;
        if (dvui.button(@src(), i18n.text(label), .{}, .{ .id_extra = i, .tag = tag, .expand = .horizontal, .margin = .{ .y = 2, .h = 2 }, .style = if (wasm_widgets.isLoaded(i)) .highlight else .control })) app.pushButtonEvent(tag, @intCast(i));
    }
    // Installed packages that did not load, and why.
    for (wasm_widgets.refused.items, 0..) |r, k| {
        var rb: [320]u8 = undefined;
        const line = std.fmt.bufPrint(&rb, "{s}: not loaded, {s}", .{ std.fs.path.basename(r.path), r.why }) catch r.why;
        dvui.labelNoFmt(@src(), line, .{}, .{ .id_extra = k, .font = words.font(.small), .color_text = .{ .color = words.ink(.quiet) }, .margin = .{ .y = 4 } });
    }
}

/// Add shape's kinds' icons (the sketch tools' that draw the same).
pub fn shapeIcon(i: usize) []const u8 {
    const g: ?[]const u8 = switch (i) {
        0 => icons.graven(.tool_rect_corners),
        1 => icons.graven(.roundrect_corners),
        2 => icons.graven(.tool_circle_centre),
        3 => icons.graven(.tool_ellipse_centre),
        4 => icons.graven(.tool_polygon),
        else => null,
    };
    return g orelse icons.graven(.add_shape) orelse dvui.entypo.circle;
}

const array_names = [_][]const u8{ "Rectangular array", "Polar array" };

/// Add array's drop: its kind, its counts, and Apply (which arms the tool:
/// the next drag lays out the cells).
fn arrayMenu() void {
    var items: [array_names.len]sketch_ribbon.StripItem = undefined;
    for (array_names, 0..) |n, i| items[i] = .{ .tag = app.listTag("ribbon.array", n), .icon = (if (i == 1) icons.graven(.tool_polar_array) else icons.graven(.tool_rect_array)) orelse dvui.entypo.grid, .tip = n, .arg = @intCast(i), .on = (i == 1) == app.array_tool.polar };
    sketch_ribbon.variantStrip(&items);
    const saved = app.pushGroup("array");
    defer app.popGroup(saved);
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .min_size_content = .{ .w = 200 }, .padding = .{ .x = 10, .w = 10, .y = 4, .h = 6 } });
    defer box.deinit();
    const labels: [2][]const u8 = if (app.array_tool.polar) .{ "Around", "Rings" } else .{ "Columns", "Rows" };
    inline for (0..2) |i| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i });
        defer row.deinit();
        app.propName(labels[i]);
        const cur: *u32 = if (app.array_tool.polar) (if (i == 0) &app.array_tool.around else &app.array_tool.rings) else (if (i == 0) &app.array_tool.cols else &app.array_tool.rows);
        if (accepted.numberField(@src(), f64, @floatFromInt(cur.*), 1, 999, .{ .id_extra = i, .expand = .horizontal })) |v| cur.* = @intFromFloat(@round(v));
    }
    if (app.array_tool.polar) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 });
        defer row.deinit();
        app.propName("Sweep, °");
        if (accepted.numberField(@src(), f64, app.array_tool.sweep, 1, 360, .{ .id_extra = 3, .expand = .horizontal })) |v| app.array_tool.sweep = v;
    }
    app.keyButton(@src(), "apply", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
}

const track_names = [_][]const u8{ "Layout: column of rows", "Layout: row of columns", "Layout: single track", "Layout: single column" };

fn tracksMenu() void {
    var items: [track_names.len]sketch_ribbon.StripItem = undefined;
    for (track_names, 0..) |n, i| items[i] = .{ .tag = app.listTag("ribbon.tracks", n), .icon = trackIcon(i), .tip = n, .arg = @intCast(i), .on = doc.state.tool == .add_tracks and trackVariant() == i };
    sketch_ribbon.variantStrip(&items);
    // One that closes on itself goes round the panel chosen.
    if (doc.state.context == .panel) app.actionButton(@src(), "panel.add-closed-track", null, 0, .{ .expand = .horizontal, .margin = .all(4) });
}

/// The content layout tool's variant now (its kind and direction), in
/// `track_names` order.
pub fn trackVariant() usize {
    return switch (app.tracks_tool.kind) {
        .region => if (app.tracks_tool.major == .row) 0 else 1,
        .track => if (app.tracks_tool.major == .row) 2 else 3,
    };
}

pub fn trackIcon(i: usize) []const u8 {
    const g: ?[]const u8 = switch (i) {
        0 => icons.graven(.add_rows),
        1 => icons.graven(.add_columns),
        2 => icons.graven(.add_track),
        else => icons.graven(.add_column_track),
    };
    return g orelse dvui.entypo.menu;
}

/// The style the Text style panel shows as chosen.
fn chosenTextStyle() ?layout.model.StyleId {
    if (doc.text_style) |s| if (doc.state.model.styleIndex(s) != null) return s;
    if (doc.state.model.styles.items.len > 0) return doc.state.model.styles.items[0].id;
    return null;
}

/// The Text style panel: the document's text styles (the default Label
/// offered while it has none), Add a style, and beside them the chosen
/// style's settings. Choosing one sets new text rows in it.
fn stylesPanel() void {
    const saved_group = app.pushGroup("styles-palette");
    defer app.popGroup(saved_group);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 8, .w = 8, .y = 4, .h = 6 } });
    defer row.deinit();
    const chosen = chosenTextStyle();
    {
        var left = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 300 }, .max_size_content = .width(300), .padding = .all(6) });
        defer left.deinit();
        words.text(@src(), "Text styles", .{}, .{ .font = words.font(.note), .color_text = .{ .color = words.ink(.quiet) }, .margin = .{ .x = 2, .h = 4 } });
        const styles = doc.state.model.styles.items;
        const n = @max(styles.len, 1);
        for (0..n) |k| {
            const name = if (styles.len == 0) "Label (default)" else doc.state.model.nameOf(styles[k]);
            const arg: i32 = if (styles.len == 0) -1 else @intCast(k);
            const on = if (styles.len == 0) true else chosen != null and styles[k].id == chosen.?;
            var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = if (on) dvui.themeGet().color(.highlight, .fill) else dvui.themeGet().color(.window, .fill) }, .corners = .all(3), .margin = .{ .y = 1, .h = 1 }, .id_extra = k });
            defer r.deinit();
            app.listItem("styles-palette", name);
            const base = app.next_element orelse "styles-palette";
            app.next_element = null;
            const tag = app.uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.choose", .{base}) catch base);
            app.checkElement(tag, .button, name);
            app.recordDrawn(tag, arg);
            var bw: dvui.ButtonWidget = undefined;
            bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = k, .tag = tag, .padding = .{ .x = 6, .w = 4, .y = 4, .h = 5 }, .margin = .all(0), .background = false });
            bw.processEvents();
            dvui.labelNoFmt(@src(), name, .{}, .{ .padding = .all(0), .margin = .all(0) });
            if (bw.clicked()) app.pushButtonEvent(tag, arg);
            bw.deinit();
        }
        app.keyButton(@src(), "add-a-style", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 }, .tag = app.uniqueTag("styles-palette.add-style") });
    }
    var right = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 380 }, .max_size_content = .width(380), .padding = .{ .x = 16, .y = 6 } });
    defer right.deinit();
    const sid = chosen orelse {
        words.text(@src(), "Label: made when chosen, or when text is first set", .{}, .{ .color_text = .{ .color = words.ink(.quiet) } });
        return;
    };
    const si = doc.state.model.styleIndex(sid) orelse return;
    dvui.labelNoFmt(@src(), doc.state.model.nameOf(doc.state.model.styles.items[si]), .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .h = 4 } });
    style_props.styleProperties(sid) catch {};
}

/// The Layers panel: the stack (as the palette), and beside it the chosen
/// layer's settings.
fn layersPanel() void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 8, .w = 8, .y = 4, .h = 6 } });
    defer row.deinit();
    {
        var left = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 300 }, .max_size_content = .width(300) });
        defer left.deinit();
        canvas_layers.layersPalette();
    }
    if (doc.shown_space >= doc.state.model.spaces.items.len) return;
    const sp = doc.state.model.spaces.items[doc.shown_space].*;
    var right = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 340 }, .max_size_content = .width(340), .padding = .{ .x = 16, .y = 6 } });
    defer right.deinit();
    if (doc.chosen_view_layer) |v| {
        dvui.labelNoFmt(@src(), v.label(), .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .h = 4 } });
        viewLayerProperties(doc.shown_space, v);
        return;
    }
    const li = sp.layerIndex(canvas_layers.newObjectLayer()) orelse return;
    dvui.labelNoFmt(@src(), doc.state.model.nameOf(sp.layers.items[li]), .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .h = 4 } });
    canvas_layers.layerProperties(doc.shown_space, li) catch {};
}

/// A view layer's settings: what it is, shown or not, its place in the
/// stack, and the grid's look for the grid. The view's, kept for the
/// session, not saved with the document.
fn viewLayerProperties(space: usize, v: canvas_layers.ViewLayer) void {
    const saved_group = app.pushGroup("view-layer");
    defer app.popGroup(saved_group);
    app.propText(app.asElement("view-layer.kind"), "{s}", .{"Drawn by the editor, in this canvas's or frame's stack"}, 1);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2 });
        defer row.deinit();
        app.propName(app.asElement("view-layer.shown"));
        var on = v.shown();
        if (app.tcheckbox(@src(), &on, "Visible", .{ .id_extra = 2 })) v.toggle();
    }
    var ebuf: [64]canvas_layers.StackEntry = undefined;
    const entries = canvas_layers.stackEntries(space, &ebuf);
    const at = for (entries, 0..) |e, k| {
        if (e == .view and e.view == v) break k;
    } else 0;
    app.propText(app.asElement("view-layer.place"), "{d} of {d}, from the bottom", .{ at + 1, entries.len }, 3);
    if (v == .grid and space < doc.state.model.spaces.items.len) {
        // Its spacing (the document's), in the document's units; empty:
        // adaptive.
        const u = app.docUnits();
        const spacing = doc.state.model.spaces.items[space].grid_spacing;
        var sb: [32]u8 = undefined;
        const shown_text = if (spacing > 0) std.fmt.bufPrint(&sb, "{d}", .{@round(spacing * u.perMm() * 10000) / 10000}) catch "" else "";
        var lb: [32]u8 = undefined;
        const label = std.fmt.bufPrint(&lb, "Spacing, {s}", .{u.symbol()}) catch "Spacing";
        if (app.sizesProp(app.elementLabel("view-layer.spacing", label), shown_text, 5)) |list| {
            if (list.len == 0) {
                app.act(.setGridSpacing, .{ space, 0 }) catch {};
            } else if (list.len == 1 and list[0] > 0) app.act(.setGridSpacing, .{ space, list[0] / u.perMm() }) catch {};
        }
        app.propText(app.asElement("view-layer.spacing-note"), "{s}", .{if (spacing > 0) "lines at it, stronger every ten" else "empty: adaptive, following the zoom"}, 6);
        // How grids are drawn: a preference, every document alike.
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4 });
        defer row.deinit();
        app.propName(app.asElement("view-layer.look"));
        const names = [_][]const u8{ "Lines", "Dots", "Pluses" };
        var choice: usize = switch (canvas_grids.gridLook()) {
            .dots => 1,
            .pluses => 2,
            else => 0,
        };
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 4 })) {
            canvas_grids.grid_mode = switch (choice) {
                1 => .dots,
                2 => .pluses,
                else => .lines,
            };
        }
    }
}

/// While the ribbon is drawn: its buttons carry key badges.
pub var in_ribbon = false;

/// The key that runs button `tag`'s action (in canvas mode, else
/// globally), short: Shift as ⇧. Null when it has no key.
pub fn badgeText(buf: *[48]u8, tag: []const u8, arg: i32) ?[]const u8 {
    const a = app.buttonActionId(tag) orelse return null;
    var kb: [48]u8 = undefined;
    // The active modes' keys, innermost first (a sketch's), then the
    // canvas's, then the view's (0 zooms to the context); a single key
    // over a chorded one.
    const st = keymap.stack();
    var i = st.len;
    const sc = while (i > 0) {
        i -= 1;
        if (keymap.shortcutPreferring(&kb, st[i], a, arg, false)) |x| break x;
    } else keymap.shortcutPreferring(&kb, kmode("canvas"), a, arg, false) orelse keymap.shortcutPreferring(&kb, kmode("view"), a, arg, false) orelse return null;
    // Modifiers come as symbols already (⇧R).
    @memcpy(buf[0..sc.len], sc);
    return buf[0..sc.len];
}

/// `badgeText` for action `a` itself (a key showing another action's
/// key: a constraint's).
pub fn badgeOfAction(buf: *[48]u8, a: keymap.ActionId, arg: i32) ?[]const u8 {
    var kb: [48]u8 = undefined;
    const st = keymap.stack();
    var i = st.len;
    const sc = while (i > 0) {
        i -= 1;
        if (keymap.shortcutPreferring(&kb, st[i], a, arg, false)) |x| break x;
    } else keymap.shortcutPreferring(&kb, kmode("canvas"), a, arg, false) orelse keymap.shortcutPreferring(&kb, kmode("view"), a, arg, false) orelse return null;
    @memcpy(buf[0..sc.len], sc);
    return buf[0..sc.len];
}

/// A key's mixed state (a tri-state's dash): half its fill, a bar across
/// its foot.
pub fn mixedMark(r: dvui.Rect.Physical) void {
    const focus = dvui.themeGet().focus;
    r.fill(.all(3 * dvui.windowNaturalScale()), .{ .color = .{ .color = focus.opacity(0.15) } });
    const k = dvui.windowNaturalScale();
    const y = r.y + r.h - 4 * k;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = r.x + r.w * 0.3, .y = y }, .{ .x = r.x + r.w * 0.7, .y = y } } }, .{ .thickness = 2 * k, .color = .{ .color = focus } });
}

fn badgeFont(held: bool) dvui.Font {
    return dvui.Font.theme(.body).withSize(if (held) 10 else 8.5);
}

/// Key text `text` as a small badge at the lower right of button `r`, in
/// the room left after it: faint, full strength while Alt is held.
pub fn keyBadge(r: dvui.Rect.Physical, text: []const u8) void {
    const s = dvui.windowNaturalScale();
    const held = dvui.currentWindow().modifiers.alt();
    const font = badgeFont(held);
    const size = font.textSize(text);
    const pad = 1.5 * s;
    const box: dvui.Rect.Physical = .{ .x = r.x + r.w - 3 * s, .y = r.y + r.h - size.h * s + 1 * s, .w = size.w * s + 2 * pad, .h = size.h * s };
    const prev_clip = dvui.clipGet();
    dvui.clipSet(dvui.windowRectPixels());
    defer dvui.clipSet(prev_clip);
    const ink = dvui.themeGet().color(.window, .text);
    box.fill(.all(2 * s), .{ .color = .{ .color = if (held) ghost_pane.oklch(0.28, 0.08, ghost_pane.pane_hue, 1) else app.colors.titlebar.lighten(-6) } });
    dvui.renderText(.{ .font = font, .text = text, .rs = .{ .r = box, .s = s }, .p = .{ .x = box.x + pad, .y = box.y }, .color = if (held) dvui.Color.white else ink.opacity(chrome.quiet()) }) catch {};
}

/// The ribbon: under the menu bar, the window's width, the active view's
/// tools (a canvas view's today), each with its key.
pub fn ribbon() void {
    // Its keys flow into more rows when one is full (the owner, 2026-11-27):
    // the rows of keys are the ribbon's own, not boxes of their own
    // (`keyRow`), so they wrap key by key.
    var bar = dvui.flexbox(@src(), .{ .justify_content = .start }, .{ .expand = .horizontal, .min_size_content = .{ .h = ribbonH() }, .background = true, .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) }, .border = .{ .h = 1 }, .color_border = .{ .color = app.colors.hairline }, .padding = .{ .x = 6, .w = 6 } });
    defer bar.deinit();
    {
        const br = bar.data().borderRectScale();
        ribbon_bottom = (br.r.y + br.r.h) / dvui.windowNaturalScale();
        // A right-click anywhere on it: the key sizes.
        for (dvui.events()) |*e| {
            if (e.evt != .mouse or e.handled) continue;
            const me = e.evt.mouse;
            if (me.action != .press or me.button != .right or !br.r.contains(me.p)) continue;
            e.handle(@src(), bar.data());
            const ns = dvui.windowNaturalScale();
            ribbon_size_from = .{ .x = me.p.x / ns, .y = me.p.y / ns, .w = 1, .h = 1 };
            ribbon_size_menu = true;
            ribbon_size_frame = dvui.frameTimeNS();
        }
    }
    defer if (ribbon_size_menu and ribbon_size_frame != dvui.frameTimeNS()) ribbonSizeMenu();
    defer if (app.constrain_menu != null and app.constrain_menu_frame != dvui.frameTimeNS()) app.constrainMenu();
    defer if (canvas_pointer.constrain_objects_menu and app.constrain_menu_frame != dvui.frameTimeNS()) canvas_pointer.objectsMenu();
    in_ribbon = true;
    defer in_ribbon = false;
    // One live ribbon: made the active view's configuration when the view
    // changes (control/active_view.zig), drawn here (ribbon_tiles.zig),
    // its keys looked up in the view's context.
    if (!active_view.syncRibbon()) return;
    const prev = doc.state.context;
    defer doc.state.context = prev;
    active_view.selected = prev;
    doc.state.context = active_view.ribbonContext();
    ribbon_tiles.draw();
}

/// The ribbon's Extensions group, after Text style (the owner,
/// 2026-12-07): the loaded extensions' icons, in the order they were
/// loaded (the one last chosen lit; using one again places another), then
/// the Extensions key, whose pull-down loads and chooses one.
pub fn extensionKeys() void {
    if (!in_ribbon and doc.state.context != .space) return;
    const saved_group = app.pushGroup("tool");
    defer app.popGroup(saved_group);
    ribbonGap(@src());
    for (wasm_widgets.loaded(), 0..) |li, n| {
        const i: usize = li;
        if (i >= wasm_widgets.exts.len) continue;
        var cwd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), "extension-chosen", gen_objects.extIcon(i), @intCast(i), .{
            .id_extra = i,
            .data_out = &cwd,
            .color_fill = if (if (wasm_widgets.exts[i].tools.len > 0) canvas_run.extensionTool() == wasm_widgets.exts[i].tools[0] else wasm_widgets.chosen == i) .{ .color = dvui.themeGet().focus.opacity(0.35) } else null,
        });
        if (ext_icon.problems[i]) |why|
            app.richTip(@src(), cwd.borderRectScale().r, i18n.text(wasm_widgets.exts[i].name), null, null, std.fmt.allocPrint(dvui.currentWindow().arena(), "Its own icon is not used: {s}", .{why}) catch null, tipExtra(2 * n))
        else
            app.richTip(@src(), cwd.borderRectScale().r, i18n.text(wasm_widgets.exts[i].name), null, null, null, tipExtra(2 * n + 1));
    }
    var ewd: dvui.WidgetData = undefined;
    ribbon_next_drop = .extensions;
    app.keyIcon(@src(), "extensions", icons.graven(.extensions) orelse dvui.entypo.squared_plus, 0, .{ .data_out = &ewd });
    app.elementTip(@src(), ewd.borderRectScale().r, "tool.extensions", false, 0);
}

/// While a drop panel is open: the key that opened it carried on down
/// across the gap the panel is inset by, its shading (as the key's foot
/// shows it, in the key's fade) running into the panel's `colour`, and
/// flaring into the panel with concave fillets at the sides, so the key and
/// its panel read as one (a folder tab's join; the owner, 2026-11-22).
fn dropBridge(key: dvui.Rect.Physical, panel_top: f32, colour: dvui.Color) void {
    const s = dvui.windowNaturalScale();
    // The key's foot: its lower shade tinted as an open key is, under the
    // fade's ink at its strength there.
    const base = display.fix(dvui.Color{ .r = 0xe6, .g = 0xe4, .b = 0xdf });
    const tinted = mix(base, colour, 0.3);
    const fade_ink = ghost_pane.oklch(0.26, 0.07, ghost_pane.pane_hue, 1);
    const held = dvui.currentWindow().modifiers.alt();
    const foot = mix(tinted, fade_ink, if (held) 0.92 else 0.55);
    const x0 = key.x + 1 * s;
    const x1 = key.x + key.w - 1 * s;
    const top = key.y + key.h - 1 * s;
    // Down to the panel's top (`panel_top`, logical), a hair into it.
    const bottom = panel_top * s + 1.5 * s;
    if (bottom <= top) return;
    const f = @max(1, @min(4 * s, bottom - top));
    const at = struct {
        fn c(y: f32, y0: f32, y1: f32, c0: dvui.Color, c1: dvui.Color) dvui.Color.PMA {
            const t = std.math.clamp((y - y0) / @max(y1 - y0, 1e-3), 0, 1);
            return .fromColor(mix(c0, c1, t));
        }
    }.c;
    const lifo = dvui.currentWindow().lifo();
    const n_arc = 8;
    var b = dvui.Triangles.Builder.init(lifo, 4 + 2 * (n_arc + 2), 6 + 2 * 3 * n_arc) catch return;
    defer b.deinit(lifo);
    // The stem: the key's foot down to the panel's colour.
    const p = [4]dvui.Point.Physical{ .{ .x = x0, .y = top }, .{ .x = x1, .y = top }, .{ .x = x1, .y = bottom }, .{ .x = x0, .y = bottom } };
    for (p) |q| b.appendVertex(.{ .pos = q, .col = at(q.y, top, bottom, foot, colour) });
    b.appendTriangles(&canvas_paint.ccw(p[0], p[1], p[2], 0, 1, 2));
    b.appendTriangles(&canvas_paint.ccw(p[0], p[2], p[3], 0, 2, 3));
    // Each fillet: a fan from the stem's foot corner over a quarter arc
    // centred out and up from it, coloured as the stem is at each height.
    var vi: dvui.Vertex.Index = 4;
    for ([_]f32{ -1, 1 }) |side| {
        const corner: dvui.Point.Physical = .{ .x = if (side < 0) x0 else x1, .y = bottom };
        const c: dvui.Point.Physical = .{ .x = corner.x + side * f, .y = bottom - f };
        const first = vi;
        b.appendVertex(.{ .pos = corner, .col = at(corner.y, top, bottom, foot, colour) });
        vi += 1;
        var arc: [n_arc + 1]dvui.Point.Physical = undefined;
        for (0..n_arc + 1) |i| {
            const t = @as(f32, @floatFromInt(i)) / n_arc * (std.math.pi / 2.0);
            arc[i] = .{ .x = c.x - side * f * @cos(t), .y = c.y + f * @sin(t) };
            b.appendVertex(.{ .pos = arc[i], .col = at(arc[i].y, top, bottom, foot, colour) });
            vi += 1;
        }
        for (0..n_arc) |i| {
            const k: dvui.Vertex.Index = @intCast(i);
            b.appendTriangles(&canvas_paint.ccw(corner, arc[i], arc[i + 1], first, first + 1 + k, first + 2 + k));
        }
    }
    // Past the ribbon's own clip, down to the panel.
    const prev_clip = dvui.clipGet();
    dvui.clipSet(dvui.windowRectPixels());
    defer dvui.clipSet(prev_clip);
    dvui.renderTriangles(b.build_unowned(), null) catch {};
}

/// Colour `a` moved `t` (0..1) of the way to `b`, alpha too.
pub fn mix(a: dvui.Color, b: dvui.Color, t: f32) dvui.Color {
    const m = struct {
        fn f(x: u8, y: u8, tt: f32) u8 {
            return @intFromFloat(@round(@as(f32, @floatFromInt(x)) * (1 - tt) + @as(f32, @floatFromInt(y)) * tt));
        }
    }.f;
    return .{ .r = m(a.r, b.r, t), .g = m(a.g, b.g, t), .b = m(a.b, b.b, t), .a = m(a.a, b.a, t) };
}

/// A ribbon button for action `id` (a registry button), its tooltip the
/// registry's label.
pub fn ribbonButton(src: std.builtin.SourceLocation, comptime id: []const u8, tvg: []const u8) void {
    const e = comptime elements.get(id);
    // Its widget id from the element's name (hand-picked numbers collided).
    const id_extra = title_bar.nameId(id, 0);
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(src, e.label, tvg, 0, .{ .data_out = &wd, .tag = app.uniqueTag(id), .id_extra = id_extra });
    app.richTip(src, wd.borderRectScale().r, e.label, null, null, null, tipExtra(id_extra));
}

/// A tooltip's `id_extra` beside its button's, both made from the same
/// `src`: the button's own again made the tooltip the button's id (the
/// key grew under the pointer; "duplicate widget id").
pub fn tipExtra(id_extra: usize) usize {
    return id_extra +% 0x7100_0000;
}

/// A divider between groups of keys: a key's height (in the ribbon's
/// flow, nothing stretches it).
/// Its widget id from the caller's place (`src`), not a picked number.
pub fn ribbonGap(src: std.builtin.SourceLocation) void {
    ribbonGapN(src, 0);
}

/// `ribbonGap` drawn from one place more than once (a ribbon track's
/// gaps): `n` tells them apart.
pub fn ribbonGapN(src: std.builtin.SourceLocation, n: usize) void {
    _ = dvui.separator(src, .{ .expand = .vertical, .min_size_content = .{ .h = ribbonPitch() - 8 }, .margin = .{ .x = 6, .w = 6, .y = 4, .h = 4 }, .id_extra = n });
}

/// A row of keys: in the ribbon, nothing of its own (its keys go straight
/// into the ribbon's flow, so they wrap one by one); elsewhere a
/// horizontal box with options `opts`.
const KeyRow = struct {
    box: ?*dvui.BoxWidget,
    pub fn deinit(r: *KeyRow) void {
        if (r.box) |b| b.deinit();
    }
};

pub fn keyRow(src: std.builtin.SourceLocation, opts: dvui.Options) KeyRow {
    if (in_ribbon) return .{ .box = null };
    return .{ .box = dvui.box(src, .{ .dir = .horizontal }, opts) };
}

/// A ribbon icon button tagged `id` (its badge after it); its rect.
fn keyIconData(src: std.builtin.SourceLocation, name: []const u8, tvg: []const u8, wd: *dvui.WidgetData, comptime id: []const u8) dvui.Rect.Physical {
    _ = comptime elements.get(id);
    // Open: tinted with its panel's colour, which the bridge carries down.
    const open = if (drop_open) |d| std.mem.eql(u8, d.id(), id) else false;
    app.keyIcon(src, name, tvg, 0, .{ .data_out = wd, .tag = app.uniqueTag(id), .color_fill = if (open) .{ .color = openKeyTint() } else null });
    return wd.borderRectScale().r;
}

/// A key whose drop is open: tinted with its panel's colour, which the
/// bridge carries down.
pub fn openKeyTint() dvui.Color {
    return ghost_pane.darkTheme(dvui.themeGet()).color(.window, .fill).opacity(0.3);
}

/// The ribbon's height, logical: its keys' and no more (the owner,
/// 2026-11-22: no margin above and below them).
fn ribbonH() f32 {
    return ribbonPitch();
}

/// Where the ribbon ends, logical (window coordinates): drop panels hang
/// from it.
var ribbon_bottom: f32 = 64;
