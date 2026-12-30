//! The ribbon's view (Mnemopyx, 2026-12-14: the ribbon "a sequence of
//! tiles on a track"; 2026-12-15: MVC for UI as for CAD elements). Its
//! model is `lib/ui` (`graven_ui`): the layout read from
//! `ribbons/default.toml` (format said there) and the one live sequence
//! of tile instances, reconfigured in place when the active view changes
//! (2026-12-15: "a live reconfiguration of the same underlying sequence
//! and track structure"). Nothing in code picks which ribbon shows: the
//! active view names its configuration, and the ribbon draws the live
//! sequence. The control for a view change is control/active_view.zig.
//!
//! This file resolves the model's names (actions, icons, drops, state
//! queries) once, and draws each tile as the ribbon key it always was
//! (`app.keyIcon`, `ribbon_pane.ribbonKey`): events, focus, tooltips and
//! element tags are DVUI's and the GUI tests' as before.
//!
//! What a tile shows as Graven runs (on, faint, hidden, its variant, its
//! icon, its tooltip's other text) is its `State`. For Graven's own
//! actions it comes from a named state query (`states` in
//! canvas/ribbon.zig and sketch/ribbon.zig), on the fast path; an
//! extension will push its tiles' states when what they depend on
//! changes (2026-12-14), into the same shape. A tile with no state is
//! shown, applies and is off. Where each tile was last drawn is kept
//! (`rectOf`), so what hangs from a key finds it by the tile's name.

const std = @import("std");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const core = @import("graven_core");
const ui = @import("graven_ui");
const app = @import("main.zig");
const elements = @import("elements.zig");
const icons = @import("icons.zig");
const keymap = @import("keymap.zig");
const ui_labels = @import("labels.zig");
const first_keys = @import("first_keys.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const canvas_ribbon = @import("canvas/ribbon.zig");
const sketch_ribbon = @import("sketch/ribbon.zig");
const sheet_ribbon = @import("sheet/ribbon.zig");
const programs = @import("programs.zig");
const sequence = @import("sequence.zig");
const slicing = @import("slicing.zig");

/// What a tile shows now.
pub const State = struct {
    /// Drawn at all (a prototype's keys only with a prototype chosen).
    shown: bool = true,
    /// It applies to the context: faint when not.
    applies: bool = true,
    /// Its tool or mode is on: lit.
    on: bool = false,
    /// Partly on (a tri-state's dash: some of the selection is).
    mixed: bool = false,
    /// Its tint, over `on`'s (a pending change's).
    fill: ?dvui.Color = null,
    /// Its icon now, over the data's (the shape Add shape draws).
    icon: ?[]const u8 = null,
    /// Which of its variants it stands for now.
    variant: usize = 0,
    /// Its tooltip's other text (`Element.tip_alt`).
    alt_tip: bool = false,
    /// Said after its label in its tooltip (the variant it places next),
    /// or, with `tip_of`, its tooltip's note (the other variants).
    detail: ?[]const u8 = null,
    /// The element whose tip its tooltip shows now (a Geometry key's
    /// variant, named as it places: Onshape's "Center point circle").
    tip_of: ?[]const u8 = null,
    /// No drop now (a tool with a single variant).
    no_drop: bool = false,
    /// The argument its action runs with now, and its drop's, over the
    /// data's (a Geometry tool's index, a constraint's kind).
    arg: ?i32 = null,
    drop_arg: ?i32 = null,
    /// Its key now, over the keymap's for its action (a Geometry key's:
    /// the tool it places).
    badge: ?[]const u8 = null,
    /// With `badge`: its first key, when it is a sequence.
    first_key: ?keymap.FirstKey = null,
};

pub const StateFn = *const fn (*const ui.Tile) State;

/// What the view makes of a tile's names, once.
const Resolved = struct {
    elements: []const elements.Element = &.{},
    actions: []const []const u8 = &.{},
    icon: ?icons.GIcon = null,
    /// Its variants' icons (each its own tile's), shown as it stands for
    /// each.
    variant_icons: []const ?icons.GIcon = &.{},
    entypo: ?[]const u8 = null,
    drop: ?ribbon_pane.Drop = null,
    panel: ?ribbon_pane.Drop = null,
    key_action: ?keymap.ActionId = null,
    tip: ?elements.Element = null,
    state: ?StateFn = null,
    provider: ?Provider = null,
};

const Provider = enum {
    /// The loaded extensions' keys and the Extensions key.
    extensions,
    /// The sketch tool's options, hanging from its key.
    @"sketch-tool-options",
    /// A sheet's cell outline widget.
    @"sheet-outline",
};

const default_text = @embedFile("ribbons/default.toml");

var model: ?struct {
    layout: ui.Layout,
    live: ui.Live,
    resolved: std.AutoHashMapUnmanaged(*const ui.Tile, Resolved) = .empty,
    drawn_at: std.AutoHashMapUnmanaged(core.Id, dvui.Rect.Natural) = .empty,
    arena: std.heap.ArenaAllocator,
} = null;
var load_failed = false;

fn gpa() std.mem.Allocator {
    return dvui.currentWindow().gpa;
}

/// Reads the default layout. What it names that Graven does not have
/// (an action, an icon, a drop) is logged and passed over, so a layout
/// from elsewhere never stops the ribbon.
fn load() void {
    const g = gpa();
    var problems: std.ArrayList([]const u8) = .empty;
    defer {
        for (problems.items) |p| {
            std.log.err("ribbon layout: {s}", .{p});
            g.free(p);
        }
        problems.deinit(g);
    }
    const layout = ui.Layout.parse(g, default_text, &problems) catch {
        load_failed = true;
        return;
    };
    const live = ui.Live.init(g) catch {
        load_failed = true;
        return;
    };
    model = .{ .layout = layout, .live = live, .arena = .init(g) };
    const m = &model.?;
    for (m.layout.views) |v| for (v.tiles) |*t| {
        const r = resolve(m.arena.allocator(), t) catch continue;
        m.resolved.put(g, t, r) catch {};
    };
}

fn resolve(a: std.mem.Allocator, t: *const ui.Tile) !Resolved {
    var r: Resolved = .{};
    switch (t.kind) {
        .gap, .spacer => return r,
        .provider => {
            r.provider = std.meta.stringToEnum(Provider, t.name) orelse blk: {
                std.log.err("ribbon layout: no provider \"{s}\"", .{t.name});
                break :blk null;
            };
            return r;
        },
        .key => {},
    }
    const name = t.name;
    if (t.icon) |s| r.icon = std.meta.stringToEnum(icons.GIcon, s) orelse blk: {
        std.log.err("ribbon layout: {s}: no icon \"{s}\"", .{ name, s });
        break :blk null;
    };
    if (t.entypo) |s| r.entypo = entypoNamed(s) orelse blk: {
        std.log.err("ribbon layout: {s}: no Entypo icon \"{s}\"", .{ name, s });
        break :blk null;
    };
    inline for (.{ "drop", "panel" }) |field| {
        if (@field(t, field)) |s| @field(r, field) = std.meta.stringToEnum(ribbon_pane.Drop, s) orelse blk: {
            std.log.err("ribbon layout: {s}: no drop \"{s}\"", .{ name, s });
            break :blk null;
        };
    }
    if (t.key_action) |s| r.key_action = actionNamed(s) orelse blk: {
        std.log.err("ribbon layout: {s}: no action \"{s}\"", .{ name, s });
        break :blk null;
    };
    if (t.tip) |s| r.tip = elements.find(s) orelse blk: {
        std.log.err("ribbon layout: {s}: no element \"{s}\"", .{ name, s });
        break :blk null;
    };
    if (t.variant_icons.len > 0) {
        const vi = try a.alloc(?icons.GIcon, t.variant_icons.len);
        for (t.variant_icons, vi) |s, *o| o.* = if (s) |n| std.meta.stringToEnum(icons.GIcon, n) else null;
        r.variant_icons = vi;
    }
    const acts_in = if (t.variants.len > 0) t.variants else &[_][]const u8{name};
    var els: std.ArrayList(elements.Element) = .empty;
    var acts: std.ArrayList([]const u8) = .empty;
    for (acts_in) |id| {
        const e = elements.find(id) orelse {
            std.log.err("ribbon layout: {s}: no element \"{s}\"", .{ name, id });
            continue;
        };
        try els.append(a, e);
        try acts.append(a, id);
    }
    r.elements = try els.toOwnedSlice(a);
    r.actions = try acts.toOwnedSlice(a);
    const query = t.state orelse name;
    r.state = stateNamed(query);
    if (t.state != null and r.state == null) std.log.err("ribbon layout: {s}: no state \"{s}\"", .{ name, query });
    return r;
}

/// The state query named `name`: Graven's own, by area.
fn stateNamed(name: []const u8) ?StateFn {
    return canvas_ribbon.states.get(name) orelse sketch_ribbon.states.get(name) orelse sheet_ribbon.states.get(name) orelse programs.states.get(name) orelse sequence.states.get(name) orelse slicing.states.get(name);
}

fn actionNamed(name: []const u8) ?keymap.ActionId {
    for (0..keymap.R.action_count) |k| {
        const a: keymap.ActionId = @intCast(k);
        if (std.mem.eql(u8, keymap.R.actionName(a), name)) return a;
    }
    return null;
}

fn entypoNamed(name: []const u8) ?[]const u8 {
    @setEvalBranchQuota(100_000);
    inline for (comptime std.meta.declarations(dvui.entypo)) |decl| {
        if (std.mem.eql(u8, decl, name)) return @field(dvui.entypo, decl);
    }
    return null;
}

/// The live ribbon made view configuration `name` in place, when it is
/// not that already (control/active_view.zig asks, on a view change).
pub fn configure(name: []const u8) void {
    if (model == null and !load_failed) load();
    const m = &(model orelse return);
    if (std.mem.eql(u8, name, m.live.view)) return;
    m.live.reconfigure(gpa(), &m.layout, name) catch |err| std.log.err("ribbon: {s}", .{@errorName(err)});
}

/// The live ribbon: each tile its key, gaps only between two shown keys.
pub fn draw() void {
    const m = &(model orelse return);
    drawLive(m, &m.live);
}

/// The title bar's own track (Mnemopyx, 2026-12-29): the layout's "app"
/// configuration, a live sequence of its own, drawn as the ribbon's keys
/// are (each its key, tooltip and state), whatever view is active.
var app_live: ?ui.Live = null;

pub fn drawApp() void {
    if (model == null and !load_failed) load();
    const m = &(model orelse return);
    if (app_live == null) {
        var l = ui.Live.init(gpa()) catch return;
        l.reconfigure(gpa(), &m.layout, "app") catch |err| {
            std.log.err("title bar track: {s}", .{@errorName(err)});
            l.deinit(gpa());
            return;
        };
        app_live = l;
    }
    drawLive(m, &app_live.?);
}

fn drawLive(m: anytype, live: *const ui.Live) void {
    var gap_due = false;
    var any_before = false;
    first_keys.begin();
    var group: Group = .{};
    var n: u32 = 0;
    while (n < live.len()) : (n += 1) {
        const inst = live.at(n);
        const tile = inst.tile;
        const r = m.resolved.get(tile) orelse continue;
        switch (tile.kind) {
            .gap => gap_due = any_before,
            .spacer => _ = dvui.spacer(@src(), .{ .expand = .horizontal, .id_extra = n }),
            .provider => if (r.provider) |p| switch (p) {
                // Its own gap first.
                .extensions => ribbon_pane.extensionKeys(),
                .@"sketch-tool-options" => sketch_ribbon.toolOptions(),
                .@"sheet-outline" => {
                    if (gap_due) ribbon_pane.ribbonGapN(@src(), n);
                    gap_due = false;
                    any_before = true;
                    sheet_ribbon.outlineWidget();
                },
            },
            .key => {
                if (r.elements.len == 0) continue;
                if (n >= group.end) group = .of(m, live, n);
                const st: State = group.states[n - group.start] orelse continue;
                if (gap_due) ribbon_pane.ribbonGapN(@src(), n);
                gap_due = false;
                any_before = true;
                // The first key its group shares, once, before the first of
                // the group that has it.
                const first = group.shared(firstKeyOf(tile, &r, st));
                if (first) |f| if (!group.drawn(f)) first_keys.draw(f);
                const rect = drawKey(tile, &r, st, first);
                m.drawn_at.put(gpa(), inst.id, rect.toNatural()) catch {};
            },
        }
    }
}

/// Where tile `name` was last drawn in the ribbon (natural), if it was.
pub fn rectOf(name: []const u8) ?dvui.Rect.Natural {
    const m = &(model orelse return null);
    var n: u32 = 0;
    while (n < m.live.len()) : (n += 1) {
        const inst = m.live.at(n);
        if (std.mem.eql(u8, inst.tile.name, name)) return m.drawn_at.get(inst.id);
    }
    return null;
}

/// The keys from one gap to the next, as this frame has them: their states
/// (asked once), and the first keys their sequences share. A key shared by
/// two or more gets a button of its own (Mnemopyx, 2026-12-27: "the G
/// should have its own leading button ... Each G then gets factored out of
/// its tool button").
const Group = struct {
    start: u32 = 0,
    end: u32 = 0,
    /// By tile; null: not shown.
    states: [max]?State = @splat(null),
    firsts: [max_firsts]struct { key: keymap.FirstKey, count: u32, drawn: bool } = undefined,
    n: usize = 0,

    const max = 64;
    const max_firsts = 8;

    fn of(m: anytype, live: *const ui.Live, from: u32) Group {
        var g: Group = .{ .start = from, .end = from };
        while (g.end < live.len() and g.end - from < max) : (g.end += 1) {
            const tile = live.at(g.end).tile;
            if (tile.kind == .gap or tile.kind == .spacer) break;
            const r = m.resolved.get(tile) orelse continue;
            if (tile.kind != .key or r.elements.len == 0) continue;
            const st: State = if (r.state) |f| f(tile) else .{};
            if (!st.shown) continue;
            g.states[g.end - from] = st;
            g.count(firstKeyOf(tile, &r, st) orelse continue);
        }
        return g;
    }

    fn count(g: *Group, f: keymap.FirstKey) void {
        for (g.firsts[0..g.n]) |*o| if (o.key.eql(f)) {
            o.count += 1;
            return;
        };
        if (g.n == max_firsts) return;
        g.firsts[g.n] = .{ .key = f, .count = 1, .drawn = false };
        g.n += 1;
    }

    /// `f` when another of the group has it too.
    fn shared(g: *const Group, f: ?keymap.FirstKey) ?keymap.FirstKey {
        const k = f orelse return null;
        for (g.firsts[0..g.n]) |o| if (o.key.eql(k)) return if (o.count > 1) k else null;
        return null;
    }

    /// Whether `f`'s button is drawn already; it is from now on.
    fn drawn(g: *Group, f: keymap.FirstKey) bool {
        for (g.firsts[0..g.n]) |*o| if (o.key.eql(f)) {
            defer o.drawn = true;
            return o.drawn;
        };
        return true;
    }
};

/// The first key of the sequence `tile` shows as its key, if it is one.
fn firstKeyOf(tile: *const ui.Tile, r: *const Resolved, st: State) ?keymap.FirstKey {
    if (st.badge != null) return st.first_key;
    if (r.key_action) |a| return keymap.firstKeyOf(a, tile.key_arg);
    const id = r.actions[@min(st.variant, r.actions.len - 1)];
    return keymap.firstKeyOf(app.buttonActionId(id) orelse return null, st.arg orelse tile.arg);
}

/// `first`: the key its group shares, shown on a button of its own and
/// left out here.
fn drawKey(tile: *const ui.Tile, r: *const Resolved, st: State, first: ?keymap.FirstKey) dvui.Rect.Physical {
    const arg = st.arg orelse tile.arg;
    const k = @min(st.variant, r.actions.len - 1);
    const id = r.actions[k];
    const e = r.elements[k];
    const tag = app.uniqueTag(id);
    const last = if (std.mem.lastIndexOfScalar(u8, id, '.')) |i| id[i + 1 ..] else id;
    const own_icon: ?icons.GIcon = if (k < r.variant_icons.len) r.variant_icons[k] orelse r.icon else r.icon;
    const tvg = st.icon orelse (if (own_icon) |g| icons.gravenAny(g) else null) orelse r.entypo orelse dvui.entypo.squared_plus;
    const prev_a = dvui.alpha(if (st.applies) 1 else chrome.faint());
    defer dvui.alphaSet(prev_a);
    // A panel's key: tinted with its panel's colour while it is open.
    const panel_open = r.panel != null and ribbon_pane.drop_open == r.panel;
    const fill: ?dvui.Color = if (panel_open) ribbon_pane.openKeyTint() else if (st.fill) |c| c else if (st.on) dvui.themeGet().focus.opacity(0.35) else null;
    if (!st.no_drop) {
        ribbon_pane.ribbon_next_drop = r.drop;
        if (r.drop != null) ribbon_pane.ribbon_next_drop_arg = st.drop_arg orelse tile.drop_arg;
        // A list of its choices: which key's, passed to its ▾.
        if (r.drop == .list) ribbon_pane.ribbon_next_drop_arg = ribbon_pane.listArg(r.actions, null);
    }
    // Its key: another action's, when it shows one; Enter as ↵, to fit.
    var kb: [48]u8 = undefined;
    const badge = if (st.badge) |b| b else if (r.key_action) |a| ribbon_pane.badgeOfAction(&kb, a, tile.key_arg) else ribbon_pane.badgeText(&kb, tag, arg);
    if (badge) |b| ribbon_pane.ribbon_next_badge = if (std.mem.eql(u8, b, "Enter")) "\u{21B5}" else if (first) |f| first_keys.without(f, b) else b;
    if (r.key_action) |a| ribbon_pane.ribbon_next_key = .{ .action = a, .arg = tile.key_arg };
    const extra = title_bar.nameId(tag, arg);
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), last, tvg, arg, .{
        .tag = tag,
        .id_extra = extra,
        .data_out = &wd,
        .color_fill = if (fill) |c| .{ .color = c } else null,
    });
    const rect = wd.borderRectScale().r;
    if (st.mixed) ribbon_pane.mixedMark(rect);
    if (r.panel) |p| ribbon_pane.drop_anchor.set(p, rect.toNatural());
    if (r.drop == .list) _ = ribbon_pane.listArg(r.actions, rect.toNatural());
    tooltip(r, e, st, rect, ribbon_pane.tipExtra(extra), badge);
    return rect;
}

/// A tile's tooltip: its template's, its variant after its label, or its
/// element's (its label when it has none), its key after it.
fn tooltip(r: *const Resolved, e: elements.Element, st: State, rect: dvui.Rect.Physical, id_extra: usize, key: ?[]const u8) void {
    const label = ui_labels.of(e.id) orelse e.label;
    // The element's own tip first; a template's (a constraint's "{}:
    // constrain the selection") only where it has none.
    if (e.tip.len == 0) if (r.tip) |t| {
        var tb: [160]u8 = undefined;
        const text = ui_labels.fill(&tb, ui_labels.of(t.id) orelse t.label, .{label});
        const parts = app.tipParts(text, label);
        return app.richTip(@src(), rect, parts.name, key, parts.what, null, id_extra);
    };
    if (st.tip_of) |id| if (elements.find(id)) |ve| {
        const vl = ui_labels.of(ve.id) orelse ve.label;
        const parts = app.tipParts(if (ve.tip.len > 0) ui_labels.tipOf(ve, false) else vl, vl);
        return app.richTip(@src(), rect, parts.name, key, parts.what, st.detail, id_extra);
    };
    if (st.detail) |v| {
        // A key with variants: what it does, then the one it places now.
        const parts = app.tipParts(if (e.tip.len > 0) ui_labels.tipOf(e, st.alt_tip) else label, label);
        var nb: [160]u8 = undefined;
        const note = std.fmt.bufPrint(&nb, "Now: {s}", .{v}) catch v;
        return app.richTip(@src(), rect, parts.name, key, parts.what, note, id_extra);
    }
    app.elementTipFor(@src(), rect, e, st.alt_tip, id_extra, key);
}
