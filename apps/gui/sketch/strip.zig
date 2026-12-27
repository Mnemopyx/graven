//! The strip beside what is selected in a sketch (Mnemopyx, 2026-12-24): a
//! row of what kinds of thing are selected, each a button that keeps only
//! those, and a row of the constraints that fit what is left, as buttons
//! with tooltips, lit where they hold already. The buttons are the
//! ribbon's own; the ribbon keeps the full list.
const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const geom = layout.geom;
const app = @import("../main.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const keymap = @import("../keymap.zig");
const icons = @import("../icons.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const menus = @import("../menus.zig");
const canvas_select = @import("../canvas/select.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_session = @import("session.zig");
const sketch_constrain = @import("constrain.zig");
const sketch_draw = @import("draw.zig");
const sketch_events = @import("events.zig");
const sketch_ink = @import("ink.zig");
const sketch_pick = @import("pick.zig");
const sketch_place = @import("place.zig");
const sketch_ribbon = @import("ribbon.zig");
const sketch_run = @import("run.zig");
const sketch_select = @import("select.zig");
const sketch_tools = @import("tools.zig");
const SkPick = sketch_pick.SkPick;

/// What kind of thing a pick is, as constraints tell them apart.
pub const Sort = enum {
    lines,
    circles,
    curves,
    points,
    objects,
    constraints,

    fn element(k: Sort) []const u8 {
        return switch (k) {
            inline else => |x| "sketch.only." ++ @tagName(x),
        };
    }
};
const sorts = std.enums.values(Sort);

fn sortOf(s: *const skl.Sketch, p: SkPick) Sort {
    const g: skl.GeomId = switch (p) {
        .constraint => return .constraints,
        .crossing => return .points,
        .wire => return .curves,
        .curve => |g| g,
        .piece => |f| f.geom,
        .point => |r| if (sketch_select.skPickObject(s, p) == null) return .points else r.geom,
    };
    if (sketch_select.skPickObject(s, p)) |o| {
        const only = sketch_select.skOnlyCurve(s, o) orelse return .objects;
        return ofGeometry(s, only);
    }
    return ofGeometry(s, g);
}

fn ofGeometry(s: *const skl.Sketch, g: skl.GeomId) Sort {
    return switch (s.geometry.items[g].kind) {
        .segment, .line, .ray => .lines,
        .circle, .arc => .circles,
        .point => .points,
        else => .curves,
    };
}

/// The selection the buttons narrow: as it was before some of it was kept,
/// while that is still what is selected.
fn whole() []const SkPick {
    return if (narrowed()) doc.sk_whole.items else doc.sk_sel.items;
}

fn narrowed() bool {
    if (doc.sk_part.items.len == 0 or doc.sk_part.items.len != doc.sk_sel.items.len) return false;
    for (doc.sk_part.items, doc.sk_sel.items) |a, b| if (!std.meta.eql(a, b)) return false;
    return true;
}

const Counts = std.EnumArray(Sort, usize);

/// How many of each kind `picks` holds, an object chosen whole as one.
fn count(s: *const skl.Sketch, picks: []const SkPick) Counts {
    var n: Counts = .initFill(0);
    var seen: std.AutoHashMapUnmanaged(skl.GroupId, void) = .empty;
    const a = dvui.currentWindow().arena();
    for (picks) |p| {
        if (sketch_select.skPickObject(s, p)) |o| {
            const had = seen.getOrPut(a, o) catch continue;
            if (had.found_existing) continue;
        }
        n.getPtr(sortOf(s, p)).* += 1;
    }
    return n;
}

/// Only `k` of what was selected is kept; asked again, all of it is back.
/// With `add`, `k` goes in or out beside the kinds kept.
pub fn keep(k: Sort, add: bool) void {
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    const now = count(s, doc.sk_sel.items);
    if (!narrowed()) {
        doc.sk_whole.clearRetainingCapacity();
        doc.sk_whole.appendSlice(doc.state.gpa, doc.sk_sel.items) catch return;
    }
    var kept: std.EnumSet(Sort) = .empty;
    for (sorts) |x| if (now.get(x) > 0) kept.insert(x);
    const alone = kept.count() == 1 and kept.contains(k);
    if (add) {
        kept.toggle(k);
        if (kept.count() == 0) return;
    } else kept = if (alone) .full else .initOne(k);
    doc.sk_sel.clearRetainingCapacity();
    // What is an object is asked with all of it selected: with a part, it
    // would be being worked inside.
    doc.sk_sel.appendSlice(doc.state.gpa, doc.sk_whole.items) catch return;
    const a = dvui.currentWindow().arena();
    var part: std.ArrayList(SkPick) = .empty;
    for (doc.sk_whole.items) |p| if (kept.contains(sortOf(s, p))) part.append(a, p) catch return;
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_sel.appendSlice(doc.state.gpa, part.items) catch return;
    doc.sk_part.clearRetainingCapacity();
    // All of it back: nothing kept from it.
    if (part.items.len < doc.sk_whole.items.len) doc.sk_part.appendSlice(doc.state.gpa, part.items) catch return;
}

/// Where the strip stands, kept while the same is selected in the same
/// view: a constraint moving the geometry, or a kind kept, leaves the
/// buttons under the pointer.
var stood: struct { of: u64 = 0, at: dvui.Point.Physical = .{}, up: bool = true } = .{};

fn standing(area: dvui.Rect.Physical, it: sketch_session.SkPlace, picks: []const SkPick, h: f32) bool {
    const v = doc.state.view;
    var hash: std.hash.Wyhash = .init(0);
    std.hash.autoHashStrat(&hash, .{ doc.doc_generation, picks.len, @as(u64, @bitCast(@as(f64, v.cx))), @as(u64, @bitCast(@as(f64, v.cy))), @as(u64, @bitCast(@as(f64, v.ppm))), @as(u32, @bitCast(area.x)), @as(u32, @bitCast(area.y)), @as(u32, @bitCast(area.w)), @as(u32, @bitCast(area.h)) }, .Shallow);
    for (picks) |p| std.hash.autoHash(&hash, switch (p) {
        .point => |r| [3]u32{ 0, r.geom, @backingInt(r.role) },
        .curve => |g| [3]u32{ 1, g, 0 },
        .constraint => |c| [3]u32{ 2, c, 0 },
        .piece => |f| [3]u32{ 3, f.geom, 0 },
        .crossing => |x| [3]u32{ 4, x.a, x.b },
        .wire => |w| [3]u32{ 5, w, 0 },
    });
    const of = hash.final();
    if (stood.of == of) return true;
    const s = it.sketch;
    var lo: dvui.Point.Physical = .{ .x = std.math.inf(f32), .y = std.math.inf(f32) };
    var hi: dvui.Point.Physical = .{ .x = -std.math.inf(f32), .y = -std.math.inf(f32) };
    for (picks) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |g| g,
            .piece => |f| f.geom,
            .point => |r| {
                take(&lo, &hi, sketch_session.skPx(area, it, s.point(r) catch continue), 0);
                continue;
            },
            .constraint => |c| {
                if (c < s.constraints.items.len) if (sketch_annotate.skDimAnchor(area, c)) |q| take(&lo, &hi, q, 0);
                // Clear of all that a set's mark lights.
                for (sketch_draw.alikeWith(s, dvui.currentWindow().arena(), p)) |g| {
                    if (s.geometry.items[g].reference) continue;
                    for ([_]@FieldType(skl.PointRef, "role"){ .start, .end }) |role| take(&lo, &hi, sketch_session.skPx(area, it, s.point(.{ .geom = g, .role = role }) catch continue), 0);
                }
                continue;
            },
            else => continue,
        };
        // The axes reach across the view: what is drawn places it.
        if (s.geometry.items[g].reference) continue;
        for ([_]@FieldType(skl.PointRef, "role"){ .start, .end, .point }) |role| {
            const q = s.point(.{ .geom = g, .role = role }) catch continue;
            take(&lo, &hi, sketch_session.skPx(area, it, q), 0);
        }
        switch (s.geometry.items[g].kind) {
            .circle => |c| take(&lo, &hi, sketch_session.skPx(area, it, sketch_pick.skVal(s, c.c)), @floatCast(s.vars.items[c.r] * v.ppm)),
            .arc => |c| take(&lo, &hi, sketch_session.skPx(area, it, sketch_pick.skVal(s, c.c)), @floatCast(sketch_pick.skDist(sketch_pick.skVal(s, c.c), sketch_pick.skVal(s, c.a)) * v.ppm)),
            else => {},
        }
    }
    if (lo.x > hi.x) return false;
    const ns = dvui.windowNaturalScale();
    // Clear of the marks beside what is selected, and a dimension over it.
    const gap = 40 * ns;
    const m = 8 * ns;
    const above = lo.y - gap - h >= area.y + m;
    // Under one thing selected stand its values: the strip goes under them.
    const under = if (sketch_place.skBoxPick(s) != null) 116 * ns else gap;
    const below = !above and hi.y + under + h <= area.y + area.h - m;
    stood = .{ .of = of, .up = !below, .at = .{
        .x = std.math.clamp(lo.x, area.x + m, @max(area.x + m, area.x + area.w - 280 * ns)),
        .y = if (above) @min(lo.y - gap, area.y + area.h - m) else if (below) hi.y + under else area.y + m + h,
    } };
    return true;
}

fn take(lo: *dvui.Point.Physical, hi: *dvui.Point.Physical, p: dvui.Point.Physical, r: f32) void {
    lo.* = .{ .x = @min(lo.x, p.x - r), .y = @min(lo.y, p.y - r) };
    hi.* = .{ .x = @max(hi.x, p.x + r), .y = @max(hi.y, p.y + r) };
}

/// Whether the strip has its place now: something selected, and nothing
/// being drawn, dragged, inked, typed or read.
fn wanted() bool {
    return doc.sk_sel.items.len > 0 and sketch_tools.sk_tool == .none and !sketch_tools.sk_xf and
        sketch_ink.sk_ink_tool == .none and !sketch_run.holding() and sketch_events.sk_pan == null and
        doc.sk_dim == null and !sketch_draw.sk_summary and !menus.open();
}

const Fits = [sketch_ribbon.sk_constrain_kinds.len]?sketch_constrain.SkFit;

pub fn draw(area: dvui.Rect.Physical) void {
    if (!wanted()) {
        // After a drag it finds its place again, clear of what moved.
        if (sketch_run.holding()) stood.of = 0;
        return;
    }
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    const all = whole();
    const now = count(s, doc.sk_sel.items);
    const n = if (narrowed()) counts: {
        // As it was with all of it selected (`keep`).
        const part = doc.sk_sel;
        doc.sk_sel = doc.sk_whole;
        defer doc.sk_sel = part;
        break :counts count(s, all);
    } else now;
    var several: usize = 0;
    for (sorts) |k| several += @intFromBool(n.get(k) > 0);

    var fits: Fits = undefined;
    var fitting: usize = 0;
    for (sketch_ribbon.sk_constrain_kinds, &fits) |c, *f| {
        f.* = sketch_constrain.skFit(c.k);
        fitting += @intFromBool(f.* != null);
    }
    const held = members(s);
    const dims = sketch_constrain.skDimensionsChosen(s);
    if (several < 2 and fitting == 0 and held.len == 0 and dims.len == 0) return;

    const ns = dvui.windowNaturalScale();
    // Room for both rows, whichever are shown.
    if (!standing(area, it, all, 72 * ns)) return;

    var fw: dvui.FloatingWidget = undefined;
    frame(@src(), &fw, stood.at, stood.up);
    defer fw.deinit();
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{});
    defer col.deinit();
    // The kinds stand nearest what is selected, so they stay put as the
    // constraints that fit come and go beyond them.
    if (stood.up) {
        constraintRow(&fits, fitting);
        dimensionRow(s, dims);
        setRow(s, held);
        kindRow(n, now, several);
    } else {
        kindRow(n, now, several);
        setRow(s, held);
        dimensionRow(s, dims);
        constraintRow(&fits, fitting);
    }
}

/// The set members the selection is about: those whose sigils are chosen,
/// or the one place in a set of the one curve chosen.
fn members(s: *const skl.Sketch) []const skl.ConstraintId {
    var out: std.ArrayList(skl.ConstraintId) = .empty;
    const a = dvui.currentWindow().arena();
    for (doc.sk_sel.items) |p| switch (p) {
        .constraint => |c| if (c < s.constraints.items.len and s.constraints.items[c].kind == .member and !sketch_annotate.skConstraintTucked(s, c)) out.append(a, c) catch {},
        else => {},
    };
    if (out.items.len > 0 or doc.sk_sel.items.len != 1) return out.items;
    const g = switch (doc.sk_sel.items[0]) {
        .curve => |g| g,
        else => return &.{},
    };
    for (s.constraints.items, 0..) |c, i| if (c.kind == .member) switch (c.kind.member.who) {
        .geom => |x| if (x == g and !sketch_annotate.skConstraintTucked(s, @intCast(i))) out.append(a, @intCast(i)) catch {},
        else => {},
    };
    // In several: its sigils say which.
    return if (out.items.len == 1) out.items else &.{};
}

/// The box small rows of buttons stand in beside what is chosen: above
/// `at` when `up`, else below it.
pub fn frame(src: std.builtin.SourceLocation, fw: *dvui.FloatingWidget, at: dvui.Point.Physical, up: bool) void {
    fw.init(src, .{ .from = at, .from_gravity_x = 1, .from_gravity_y = if (up) 0 else 1 }, .{
        .background = true,
        .border = .all(1),
        .color_border = .{ .color = app.colors.chrome_ink.opacity(0.22) },
        .corners = .all(7),
        .padding = .all(4),
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .box_shadow = .{ .color = .black, .offset = .{ .x = 0, .y = 2 }, .fade = 6, .alpha = 0.18 },
    });
}

/// A lock, shut where the dimensions chosen hold their sizes, open where
/// they only show them; its key L (Mnemopyx, 2026-12-24).
fn dimensionRow(s: *const skl.Sketch, dims: []const skl.ConstraintId) void {
    if (dims.len == 0) return;
    lockButton("sketch.dimension.lock", sketch_constrain.skAllLocked(s, dims));
}

pub fn lockIcon(locked: bool) []const u8 {
    return icons.gravenAny(if (locked) .con_locked else .con_unlocked) orelse dvui.entypo.lock;
}

/// The lock's button `id`, a sketch's or the canvas's, with its key.
pub fn lockButton(id: []const u8, locked: bool) void {
    const was = ribbon_pane.in_ribbon;
    ribbon_pane.in_ribbon = true;
    defer ribbon_pane.in_ribbon = was;
    const e = elements.find(id) orelse return;
    const tag = app.uniqueTag(id);
    const key = "L";
    ribbon_pane.ribbon_next_badge = key;
    var wd: dvui.WidgetData = undefined;
    app.keyIcon(@src(), tag, lockIcon(locked), 0, .{ .tag = tag, .data_out = &wd, .color_fill = if (locked) .{ .color = app.colors.accent_tint } else null });
    app.elementTipFor(@src(), wd.borderRectScale().r, e, false, 0, key);
}

/// The one member that can be made its set's leader.
fn leadable(s: *const skl.Sketch, held: []const skl.ConstraintId) ?skl.ConstraintId {
    if (held.len != 1 or s.constraints.items[held[0]].kind.member.rel.needsLeader()) return null;
    return held[0];
}

fn setRow(s: *const skl.Sketch, held: []const skl.ConstraintId) void {
    if (held.len == 0) return;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
    defer row.deinit();
    if (leadable(s, held)) |c| textButton("sketch.set.lead", s.constraints.items[c].kind.member.leads);
    textButton("sketch.set.leave", false);
}

fn textButton(comptime id: []const u8, on: bool) void {
    const n = title_bar.nameId(id, 0);
    const e = elements.find(id) orelse return;
    const tag = app.uniqueTag(id);
    var wd: dvui.WidgetData = undefined;
    app.keyButtonText(@src(), ui_labels.of(id) orelse e.label, 0, button_look.override(.{
        .tag = tag,
        .data_out = &wd,
        .id_extra = n,
        .color_fill = if (on) .{ .color = app.colors.accent_tint } else null,
    }));
    app.elementTipFor(@src(), wd.borderRectScale().r, e, false, n, null);
}

const button_look: dvui.Options = .{ .margin = .all(1), .padding = .{ .x = 8, .y = 3, .w = 8, .h = 3 }, .corners = .all(5) };

/// The member chosen leads its set; asked again, none does.
pub fn onLead() void {
    const it = sketch_session.skItem() orelse return;
    const c = leadable(it.sketch, members(it.sketch)) orelse return;
    const locked = sketch_constrain.skLocked();
    _ = sketch_session.skEdit(.{ .lead = .{ .c = c, .on = !it.sketch.constraints.items[c].kind.member.leads } });
    sketch_constrain.skTellUnlocked(locked);
}

/// The members chosen are taken out of their sets.
pub fn onLeave() void {
    const it = sketch_session.skItem() orelse return;
    const held = members(it.sketch);
    if (held.len == 0) return;
    if (sketch_session.skEdit(.{ .unconstrain_all = held }) == null) return;
    // Their sigils are gone.
    var i = doc.sk_sel.items.len;
    while (i > 0) {
        i -= 1;
        if (doc.sk_sel.items[i] == .constraint) _ = doc.sk_sel.orderedRemove(i);
    }
}

fn kindRow(n: Counts, now: Counts, several: usize) void {
    if (several < 2) return;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
    defer row.deinit();
    for (sorts) |k| if (n.get(k) > 0) kindButton(k, n.get(k), now.get(k) > 0 and narrowed());
}

fn constraintRow(fits: *const Fits, fitting: usize) void {
    if (fitting == 0) return;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
    defer row.deinit();
    const was = ribbon_pane.in_ribbon;
    ribbon_pane.in_ribbon = true;
    defer ribbon_pane.in_ribbon = was;
    for (sketch_ribbon.sk_constrain_kinds, fits.*, 0..) |c, f, i| {
        const fit = f orelse continue;
        const tag = app.uniqueTag(c.id);
        const e = elements.find(c.id) orelse continue;
        // Its key, as on the ribbon.
        var kb: [48]u8 = undefined;
        const key: ?[]const u8 = if (c.key_action) |x| (if (actionNamed(x)) |act| ribbon_pane.badgeOfAction(&kb, act, 0) else null) else null;
        ribbon_pane.ribbon_next_badge = key;
        var wd: dvui.WidgetData = undefined;
        app.keyIcon(@src(), tag, icons.gravenAny(c.icon) orelse dvui.entypo.dot_single, @backingInt(c.k), .{ .tag = tag, .data_out = &wd, .id_extra = i, .color_fill = if (fit.on()) .{ .color = app.colors.accent_tint } else null });
        app.elementTipFor(@src(), wd.borderRectScale().r, e, false, i, key);
    }
}

fn actionNamed(name: []const u8) ?keymap.ActionId {
    for (0..keymap.R.action_count) |k| {
        const a: keymap.ActionId = @intCast(k);
        if (std.mem.eql(u8, keymap.R.actionName(a), name)) return a;
    }
    return null;
}

/// "Lines 4": keeps only the lines.
fn kindButton(k: Sort, n: usize, on: bool) void {
    const id = k.element();
    const e = elements.find(id) orelse return;
    const tag = app.uniqueTag(id);
    const text = std.fmt.allocPrint(dvui.currentWindow().arena(), "{s} {d}", .{ ui_labels.of(id) orelse e.label, n }) catch return;
    var wd: dvui.WidgetData = undefined;
    app.keyButtonText(@src(), text, @backingInt(k), .{
        .tag = tag,
        .data_out = &wd,
        .id_extra = @backingInt(k),
        .margin = button_look.margin,
        .padding = button_look.padding,
        .corners = button_look.corners,
        .color_fill = if (on) .{ .color = app.colors.accent_tint } else null,
    });
    app.elementTipFor(@src(), wd.borderRectScale().r, e, false, @backingInt(k), null);
}

pub fn onButton(arg: i32) void {
    keep(@fromBackingInt(@intCast(arg)), canvas_select.primaryMod(dvui.currentWindow().modifiers));
}
