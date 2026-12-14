//! The ribbon as tiles on a track, from data (Mnemopyx, 2026-12-14: "a
//! sequence of tiles on a track"; the goal, runtime-configurable,
//! data-driven UI, so extensions reach the same UI features as the
//! compiled app and users can arrange their tools).
//!
//! A ribbon layout (`ribbons/default.toml`, its format said there) is
//! read once into tracks: each a sequence of tiles, each tile naming its
//! action by the element registry's id, with its icon, argument, drop and
//! variants. Graven's own ribbons are drawn from it the way any other
//! layout will be: nothing about which keys there are, or their order, is
//! in code.
//!
//! What a tile shows as Graven runs (on, faint, hidden, which variant,
//! its icon now) is its state, a `State` the frame reads. For Graven's
//! own actions it is worked out by a function per action (`states` in
//! canvas/ribbon.zig), on the fast path; an extension will push its
//! tiles' states when what they depend on changes (Mnemopyx, 2026-12-14),
//! into the same shape, so a tile cannot tell which it has. A tile with
//! no state function is shown, applies and is off.
//!
//! Each tile is drawn as the ribbon key it always was (`app.keyIcon`,
//! `ribbon_pane.ribbonKey`): events, focus, tooltips and element tags are
//! DVUI's and the GUI tests' as before.
//!
//! Stage 1 of the migration: the canvas ribbon. Not yet: the sketch,
//! sheet and plan ribbons, extensions' own tiles, users' layouts.

const std = @import("std");
const dvui = @import("dvui");
const toml = @import("graven_config").toml;
const app = @import("main.zig");
const elements = @import("elements.zig");
const icons = @import("icons.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const canvas_ribbon = @import("canvas/ribbon.zig");

/// What a tile shows now.
pub const State = struct {
    /// Drawn at all (a prototype's keys only with a prototype chosen).
    shown: bool = true,
    /// It applies to the context: faint when not.
    applies: bool = true,
    /// Its tool or mode is on: lit.
    on: bool = false,
    /// Its icon now, over the data's (the shape Add shape draws).
    icon: ?[]const u8 = null,
    /// Which of its variants it stands for now.
    variant: usize = 0,
};

pub const StateFn = *const fn () State;

pub const Tile = struct {
    pub const Kind = union(enum) {
        /// A key running an action.
        key,
        /// A gap between groups.
        gap,
        /// Tiles Graven supplies as it runs.
        provider: Provider,
    };

    kind: Kind = .key,
    /// The tile's id: its action's, or its own when it has variants.
    id: []const u8 = "",
    /// The actions it stands for (its own id alone, unless it has
    /// variants), each the registry's element.
    actions: []const []const u8 = &.{},
    elements: []const elements.Element = &.{},
    icon: ?icons.GIcon = null,
    arg: i32 = 0,
    drop: ?ribbon_pane.Drop = null,
    /// The drop panel the key itself opens.
    panel: ?ribbon_pane.Drop = null,
    state: ?StateFn = null,
};

pub const Provider = enum { extensions };

pub const Track = struct {
    name: []const u8,
    tiles: []const Tile,
};

const default_text = @embedFile("ribbons/default.toml");

var arena_state: ?std.heap.ArenaAllocator = null;
var tracks: []const Track = &.{};

/// The track named `name`, the layout read when first asked for.
pub fn track(name: []const u8) ?*const Track {
    if (arena_state == null) load(dvui.currentWindow().gpa);
    for (tracks) |*t| if (std.mem.eql(u8, t.name, name)) return t;
    return null;
}

/// Reads the default layout. What it names that Graven does not have
/// (an action, an icon, a drop) is logged and passed over, so a layout
/// from elsewhere never stops the ribbon.
fn load(gpa: std.mem.Allocator) void {
    arena_state = .init(gpa);
    const a = arena_state.?.allocator();
    tracks = parse(a, default_text) catch |err| blk: {
        std.log.err("ribbon layout: {s}", .{@errorName(err)});
        break :blk &.{};
    };
}

fn parse(a: std.mem.Allocator, text: []const u8) ![]const Track {
    var diag: toml.Diagnostic = .{};
    var d = toml.parse(a, text, &diag) catch |err| {
        std.log.err("ribbon layout, line {d}: {s}", .{ diag.line, diag.message });
        return err;
    };
    defer d.deinit();
    var out: std.ArrayList(Track) = .empty;
    for (d.entries.items) |e| {
        if (!std.mem.startsWith(u8, e.key, "ribbon.")) continue;
        const list = switch (e.value) {
            .array => |xs| xs,
            else => {
                std.log.err("ribbon layout: {s} is not a list of tiles", .{e.key});
                continue;
            },
        };
        var tiles: std.ArrayList(Tile) = .empty;
        for (list) |v| {
            const name = switch (v) {
                .string => |s| s,
                else => continue,
            };
            if (try tileNamed(a, &d, name)) |t| try tiles.append(a, t);
        }
        try out.append(a, .{ .name = try a.dupe(u8, e.key["ribbon.".len..]), .tiles = try tiles.toOwnedSlice(a) });
    }
    return out.toOwnedSlice(a);
}

fn tileNamed(a: std.mem.Allocator, d: *const toml.Doc, name: []const u8) !?Tile {
    if (std.mem.eql(u8, name, "|")) return .{ .kind = .gap };
    if (name.len > 1 and name[0] == '@') {
        const p = std.meta.stringToEnum(Provider, name[1..]) orelse {
            std.log.err("ribbon layout: no provider \"{s}\"", .{name});
            return null;
        };
        return .{ .kind = .{ .provider = p } };
    }
    var t: Tile = .{ .id = try a.dupe(u8, name) };
    const prop = struct {
        fn get(dd: *const toml.Doc, buf: []u8, id: []const u8, key: []const u8) ?toml.Value {
            const k = std.fmt.bufPrint(buf, "tile.\"{s}\".{s}", .{ id, key }) catch return null;
            return dd.get(k);
        }
    }.get;
    var kb: [256]u8 = undefined;
    if (prop(d, &kb, name, "icon")) |v| if (v == .string) {
        t.icon = std.meta.stringToEnum(icons.GIcon, v.string) orelse blk: {
            std.log.err("ribbon layout: {s}: no icon \"{s}\"", .{ name, v.string });
            break :blk null;
        };
    };
    if (prop(d, &kb, name, "arg")) |v| if (v == .integer) {
        t.arg = std.math.cast(i32, v.integer) orelse 0;
    };
    inline for (.{ "drop", "panel" }) |field| {
        if (prop(d, &kb, name, field)) |v| if (v == .string) {
            @field(t, field) = std.meta.stringToEnum(ribbon_pane.Drop, v.string) orelse blk: {
                std.log.err("ribbon layout: {s}: no drop \"{s}\"", .{ name, v.string });
                break :blk null;
            };
        };
    }
    var actions: std.ArrayList([]const u8) = .empty;
    if (prop(d, &kb, name, "variants")) |v| if (v == .array) {
        for (v.array) |x| if (x == .string) try actions.append(a, try a.dupe(u8, x.string));
    };
    if (actions.items.len == 0) try actions.append(a, t.id);
    var els: std.ArrayList(elements.Element) = .empty;
    var acts: std.ArrayList([]const u8) = .empty;
    for (actions.items) |id| {
        const e = elements.find(id) orelse {
            std.log.err("ribbon layout: {s}: no element \"{s}\"", .{ name, id });
            continue;
        };
        try els.append(a, e);
        try acts.append(a, id);
    }
    if (acts.items.len == 0) return null;
    t.actions = try acts.toOwnedSlice(a);
    t.elements = try els.toOwnedSlice(a);
    t.state = canvas_ribbon.states.get(name);
    return t;
}

/// Draws track `name` into the ribbon's flow: each tile its key, gaps
/// only between two shown keys (`after_keys`: keys were drawn before it,
/// so a gap at its start shows).
pub fn draw(name: []const u8, after_keys: bool) void {
    const t = track(name) orelse return;
    var gap_due = false;
    var any_before = after_keys;
    for (t.tiles, 0..) |*tile, n| switch (tile.kind) {
        .gap => gap_due = any_before,
        .provider => |p| switch (p) {
            // Its own gap first.
            .extensions => ribbon_pane.extensionKeys(),
        },
        .key => {
            const st: State = if (tile.state) |f| f() else .{};
            if (!st.shown) continue;
            if (gap_due) ribbon_pane.ribbonGapN(@src(), n);
            gap_due = false;
            any_before = true;
            drawKey(tile, st);
        },
    };
}

fn drawKey(tile: *const Tile, st: State) void {
    const k = @min(st.variant, tile.actions.len - 1);
    const id = tile.actions[k];
    const tag = app.uniqueTag(id);
    const last = if (std.mem.lastIndexOfScalar(u8, id, '.')) |i| id[i + 1 ..] else id;
    const tvg = st.icon orelse (if (tile.icon) |g| icons.gravenAny(g) else null) orelse dvui.entypo.squared_plus;
    const prev_a = dvui.alpha(if (st.applies) 1 else 0.4);
    defer dvui.alphaSet(prev_a);
    // A panel's key: tinted with its panel's colour while it is open.
    const panel_open = tile.panel != null and ribbon_pane.drop_open == tile.panel;
    const fill: ?dvui.Color = if (panel_open) ribbon_pane.openKeyTint() else if (st.on) dvui.themeGet().focus.opacity(0.35) else null;
    ribbon_pane.ribbon_next_drop = tile.drop;
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), last, tvg, tile.arg, .{
        .tag = tag,
        .id_extra = title_bar.nameId(tag, tile.arg),
        .data_out = &wd,
        .color_fill = if (fill) |c| .{ .color = c } else null,
    });
    const r = wd.borderRectScale().r;
    if (tile.panel) |p| ribbon_pane.drop_anchor.set(p, r.toNatural());
    app.elementTipFor(@src(), r, tile.elements[k], ribbon_pane.tipExtra(title_bar.nameId(tag, tile.arg)));
}

