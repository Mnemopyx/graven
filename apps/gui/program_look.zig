//! How a machine program is shown in a view (Mnemopyx, 2026-12-28, "a color
//! key, coloring by speed, width or time, and a layer slider"): what its
//! moves are coloured by and which are shown, with the key that says so at
//! the view's left, and the layer the playhead is on at its right. These are
//! the view's, as its camera is: nothing of them is saved.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const display = @import("display.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("i18n.zig");
const words = @import("words.zig");
const programs = @import("programs.zig");
const compared = @import("program_compare.zig");
const title_bar = @import("title_bar.zig");
const gcode = layout.gcode;
const By = gcode.measures.By;
const Feature = gcode.Feature;

pub const Look = struct {
    /// Null: what the program's dialect is usually coloured by.
    by: ?By = null,
    hidden: std.EnumSet(Feature) = .empty,
    travels: bool = false,
    /// Only the layer the playhead is on.
    one_layer: bool = false,
    /// How the parts it makes show, as designed.
    design: Design = .hidden,

    pub const Design = enum {
        hidden,
        through,
        /// Where the print and they differ (`program_compare.zig`).
        differences,

        pub fn label(d: Design) []const u8 {
            return switch (d) {
                .hidden => "Hidden",
                .through => "See-through",
                .differences => "Differences",
            };
        }
    };

    pub fn colourBy(l: Look, d: gcode.Dialect) By {
        const offered = By.of(d);
        const by = l.by orelse return offered[0];
        return for (offered) |o| {
            if (o == by) break by;
        } else offered[0];
    }
};

pub var looks: [docviews.max_views]Look = @splat(.{});

// Colours -----------------------------------------------------------------------

/// A feature's colour (the slicers' usual ones).
fn featureColour(f: Feature) dvui.Color {
    return switch (f) {
        .outer_wall => .{ .r = 0xff, .g = 0x8c, .b = 0x1a },
        .inner_wall => .{ .r = 0xff, .g = 0xd2, .b = 0x4a },
        .infill => .{ .r = 0xb3, .g = 0x2e, .b = 0x2e },
        .solid_infill => .{ .r = 0x9a, .g = 0x4f, .b = 0xd6 },
        .top => .{ .r = 0xf2, .g = 0x4a, .b = 0x5a },
        .bottom => .{ .r = 0x5a, .g = 0x8f, .b = 0xd6 },
        .ironing => .{ .r = 0xf5, .g = 0xa3, .b = 0xc7 },
        .bridge => .{ .r = 0x4f, .g = 0x9e, .b = 0xe8 },
        .support => .{ .r = 0x3c, .g = 0xb3, .b = 0x6c },
        .skirt => .{ .r = 0x2f, .g = 0xb5, .b = 0xa8 },
        .purge => .{ .r = 0x8a, .g = 0x7c, .b = 0x6a },
        .other => .{ .r = 0xc8, .g = 0xc8, .b = 0xc8 },
        .none => .{ .r = 0xe0, .g = 0x9a, .b = 0x3c },
    };
}

const travel_colour: dvui.Color = .{ .r = 0x3c, .g = 0x6c, .b = 0xd8 };

/// The colour `t` (0 to 1) of the way from least to most.
fn ramp(t: f32) dvui.Color {
    const stops = [_]dvui.Color{
        .{ .r = 0x2c, .g = 0x3c, .b = 0x9c },
        .{ .r = 0x1f, .g = 0x90, .b = 0xc0 },
        .{ .r = 0x46, .g = 0xb4, .b = 0x6a },
        .{ .r = 0xf0, .g = 0xc2, .b = 0x3c },
        .{ .r = 0xd8, .g = 0x3a, .b = 0x2c },
    };
    const x = std.math.clamp(t, 0, 1) * (stops.len - 1);
    const i: usize = @min(@as(usize, @intFromFloat(x)), stops.len - 2);
    return stops[i].lerp(stops[i + 1], x - @as(f32, @floatFromInt(i)));
}

/// Charred where it burnt, darker for more power.
fn char(power: f32) dvui.Color {
    const pw = std.math.clamp(power, 0.05, 1);
    return .{ .r = @intFromFloat(0x6a - 0x40 * pw), .g = @intFromFloat(0x3a - 0x28 * pw), .b = @intFromFloat(0x1c - 0x14 * pw) };
}

const Coloured = struct { key: u64 = 0, colours: [][4]u8 = &.{} };
var coloured: [docviews.max_views]Coloured = @splat(.{});

/// A colour for each of program `r`'s beads as view `v` shows them, and the
/// key they go by; worked out again when what they show changes.
pub fn colours(v: u8, r: *const programs.Read) ?struct { key: u64, colours: []const [4]u8 } {
    const p = r.program orelse return null;
    const look = looks[v];
    const by = look.colourBy(p.dialect);
    var h = std.hash.Wyhash.init(@intFromPtr(r.beads.beads.ptr));
    h.update(std.mem.asBytes(&r.beads.beads.len));
    h.update(&.{ @backingInt(by), @intFromBool(look.travels), @intFromBool(look.design == .differences) });
    h.update(std.mem.asBytes(&look.hidden.bits.mask));
    h.update(std.mem.asBytes(&display.get()));
    if (display.profileInUse()) |x| h.update(x.name);
    const key = h.final();
    const c = &coloured[v];
    if (c.key == key and c.colours.len == r.beads.beads.len) return .{ .key = key, .colours = c.colours };
    if (c.colours.len != r.beads.beads.len) {
        gpa.free(c.colours);
        c.colours = &.{};
        c.colours = gpa.alloc([4]u8, r.beads.beads.len) catch return null;
    }
    // (Few colours, many beads: each corrected for the display once.)
    var steps: [256][4]u8 = undefined;
    for (&steps, 0..) |*s, i| {
        const t = @as(f32, @floatFromInt(i)) / 255;
        s.* = bytes(if (by == .power) char(t) else ramp(t));
    }
    var features: [std.enums.values(Feature).len][4]u8 = undefined;
    for (std.enums.values(Feature), &features) |f, *s| s.* = bytes(featureColour(f));
    const travel = bytes(travel_colour);
    // Differences stand out from a print nearly grey.
    if (look.design == .differences) for ([_][][4]u8{ &steps, &features }) |set| for (set) |*s| {
        for (s[0..3]) |*x| x.* = @intCast((@as(u32, x.*) + 5 * 0xc4) / 6);
    };
    for (c.colours, r.beads.move) |*out, k| {
        out.* = if (!gcode.measures.made(p, k))
            (if (look.travels) travel else @splat(0))
        else if (look.hidden.contains(p.feature[k]))
            @splat(0)
        else switch (by) {
            .feature => features[@backingInt(p.feature[k])],
            .power => steps[@intFromFloat(255 * std.math.clamp(p.amount[k], 0, 1))],
            else => steps[@intFromFloat(255 * r.measures.part(by, r.measures.value(p, k, by)))],
        };
    }
    c.key = key;
    return .{ .key = key, .colours = c.colours };
}

/// (Large: not the debugging allocator's.)
const gpa = std.heap.c_allocator;

pub fn deinit() void {
    for (&coloured) |*c| {
        gpa.free(c.colours);
        c.* = .{};
    }
}

fn bytes(c: dvui.Color) [4]u8 {
    const f = display.fix(c);
    return .{ f.r, f.g, f.b, 255 };
}

// The key ------------------------------------------------------------------------

pub const key_width: f32 = 204;
const slider_width: f32 = 40;
/// Under the view's caption, and under its cube.
const key_top: f32 = 44;
const slider_top: f32 = 190;

/// Whether a view `width` (natural) wide has room for the key beside what
/// it shows, not over it.
pub fn keyFits(width: f32) bool {
    return width >= 1000;
}

/// Where the key and the layer slider were last drawn in each view: the
/// pointer's there, not the view's.
var covered: [docviews.max_views][2]dvui.Rect.Physical = @splat(@splat(.{}));

pub fn covers(v: u8, p: dvui.Point.Physical) bool {
    for (covered[v]) |r| if (r.contains(p)) return true;
    return false;
}

pub fn clear(v: u8) void {
    covered[v] = @splat(.{});
}

/// View `v`'s key to program `r`: what it is coloured by, each colour and
/// what it stands for, and what is shown.
pub fn drawKey(v: u8, r: *const programs.Read) void {
    const p = r.program orelse return;
    const look = &looks[v];
    const by = look.colourBy(p.dialect);
    var pane = dvui.box(@src(), .{ .dir = .vertical }, .{ .rect = .{ .x = 8, .y = key_top, .w = key_width - 8, .h = keyHeight(p, r, by, look.design) }, .background = true, .color_fill = .{ .color = app.colors.desk.opacity(0.9) }, .padding = .all(6), .corners = .all(4), .id_extra = title_bar.nameId("program.look", v) });
    defer pane.deinit();
    covered[v][0] = pane.data().borderRectScale().r;
    {
        const offered = By.of(p.dialect);
        const names = dvui.currentWindow().arena().alloc([]const u8, offered.len) catch return;
        var now: usize = 0;
        for (offered, names, 0..) |o, *n, i| {
            n.* = o.label();
            if (o == by) now = i;
        }
        words.text(@src(), "Color by", .{}, .{ .font = words.font(.small) });
        app.listItem("program.look", "by");
        if (app.tdropdown(@src(), names, .{ .choice = &now }, .{}, .{ .expand = .horizontal })) look.by = offered[now];
    }
    if (by == .feature) {
        for (std.enums.values(Feature)) |f| {
            const secs = r.measures.feature[@backingInt(f)];
            if (secs == 0) continue;
            var on = !look.hidden.contains(f);
            if (row(f.label(), featureColour(f), &on, secs)) look.hidden.toggle(f);
        }
    } else scale(r, by);
    _ = row("Travels", travel_colour, &look.travels, r.measures.travel);
    if (p.layers.len > 1) {
        app.listItem("program.look", "this layer only");
        _ = app.tcheckbox(@src(), &look.one_layer, "This layer only", .{});
    }
    if (p.dialect.additive()) {
        const names = comptime blk: {
            var n: [std.enums.values(Look.Design).len][]const u8 = undefined;
            for (std.enums.values(Look.Design), &n) |d, *o| o.* = d.label();
            break :blk n;
        };
        words.text(@src(), "Design", .{}, .{ .font = words.font(.small) });
        var now: usize = @backingInt(look.design);
        app.listItem("program.look", "design");
        if (app.tdropdown(@src(), &names, .{ .choice = &now }, .{}, .{ .expand = .horizontal })) look.design = @fromBackingInt(@intCast(now));
        if (look.design == .differences) differencesKey(v);
    }
}

/// How much of the print and of the design is without the other.
fn differencesKey(v: u8) void {
    const note: dvui.Options = .{ .padding = .all(2), .font = words.font(.note) };
    const r = compared.report(v) orelse return words.text(@src(), "Comparing…", .{}, note);
    for ([_]layout.print_compare.Side{ r.extra, r.missing }, [_]dvui.Color{ compared.extra_colour, compared.missing_colour }, [_][]const u8{ "Extra", "Missing" }, 0..) |side, colour, name, i| {
        var line = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .min_size_content = .{ .h = row_height }, .max_size_content = .height(row_height), .id_extra = i });
        defer line.deinit();
        swatch(colour);
        const o = note.override(.{ .gravity_y = 0.5 });
        words.text(@src(), name, .{}, o);
        if (side.volume < 0.01)
            words.text(@src(), "none", .{}, o.override(.{ .gravity_x = 1 }))
        else
            words.label(@src(), "{d:.1} mm³, to {d:.1} mm", .{ side.volume, side.most }, o.override(.{ .gravity_x = 1 }));
    }
    if (@abs(r.higher) >= 0.05)
        words.label(@src(), "{d:.2} mm {s} than designed", .{ @abs(r.higher), i18n.text(if (r.higher > 0) "taller" else "shorter") }, note)
    else
        words.label(@src(), "Over {d:.2} mm apart counts", .{layout.print_compare.tolerance}, note);
}

const row_height: f32 = 26;

fn keyHeight(p: gcode.Program, r: *const programs.Read, by: By, design: Look.Design) f32 {
    var rows: f32 = 1;
    if (by == .feature) {
        for (r.measures.feature) |s| rows += @floatFromInt(@intFromBool(s > 0));
    } else rows += @floatFromInt(scaleSteps(r, by));
    if (p.layers.len > 1) rows += 1;
    if (design == .differences) rows += 3;
    return 12 + rows * row_height + 66 + (if (p.dialect.additive()) @as(f32, 72) else 0);
}

/// A colour of the key: what it stands for, whether that is shown, and how
/// long it takes.
fn row(name: []const u8, colour: dvui.Color, on: *bool, secs: f64) bool {
    var line = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .min_size_content = .{ .h = row_height }, .max_size_content = .height(row_height), .id_extra = title_bar.nameId(name, 0) });
    defer line.deinit();
    swatch(colour);
    app.listItem("program.look", name);
    const changed = app.tcheckbox(@src(), on, name, .{ .gravity_y = 0.5, .padding = .all(2), .font = words.font(.note) });
    var cb: [16]u8 = undefined;
    dvui.labelNoFmt(@src(), programs.clock(&cb, secs), .{}, .{ .gravity_x = 1, .gravity_y = 0.5, .padding = .all(2), .font = words.font(.small), .color_text = .{ .color = words.ink(.quiet) } });
    return changed;
}

fn swatch(colour: dvui.Color) void {
    var s = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 12, .h = 12 }, .max_size_content = .size(.{ .w = 12, .h = 12 }), .gravity_y = 0.5, .margin = .{ .w = 4 }, .background = true, .color_fill = .{ .color = display.fix(colour) }, .corners = .all(2) });
    s.deinit();
}

/// How many values the key gives: one where they are all the same.
fn scaleSteps(r: *const programs.Read, by: By) usize {
    const range = r.measures.range.get(by);
    return if (range[1] - range[0] > 1e-3 * @abs(range[1])) 4 else 1;
}

/// The colours from the least of what `by` measures to the most.
fn scale(r: *const programs.Read, by: By) void {
    const range = r.measures.range.get(by);
    const steps = scaleSteps(r, by);
    const flat = steps == 1;
    for (0..steps) |i| {
        var line = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .min_size_content = .{ .h = row_height }, .max_size_content = .height(row_height), .id_extra = i });
        defer line.deinit();
        // The most at the top.
        const t: f32 = if (flat) 0.5 else 1 - @as(f32, @floatFromInt(i)) / 3;
        const value = if (flat) range[1] else range[0] + (range[1] - range[0]) * t;
        swatch(if (by == .power) char(value / 100) else ramp(t));
        var cb: [16]u8 = undefined;
        if (by == .layer_time)
            dvui.labelNoFmt(@src(), programs.clock(&cb, value), .{}, .{ .gravity_y = 0.5, .padding = .all(2), .font = words.font(.note) })
        else if (by == .width)
            words.label(@src(), "{d:.2} {s}", .{ value, by.unit() }, .{ .gravity_y = 0.5, .padding = .all(2), .font = words.font(.note) })
        else
            words.label(@src(), "{d:.0} {s}", .{ value, by.unit() }, .{ .gravity_y = 0.5, .padding = .all(2), .font = words.font(.note) });
    }
}

/// The layer the playhead is on, from the first at the foot to the last at
/// the top, at `right` (natural, from the view's left) down to `bottom`.
/// The layer it is moved to.
pub fn layerSlider(v: u8, p: gcode.Program, now: u32, right: f32, bottom: f32) ?u32 {
    if (p.layers.len < 2 or bottom - slider_top < 120) return null;
    var pane = dvui.box(@src(), .{ .dir = .vertical }, .{ .rect = .{ .x = right - slider_width - 6, .y = slider_top, .w = slider_width, .h = bottom - slider_top - 8 }, .background = true, .color_fill = .{ .color = app.colors.desk.opacity(0.9) }, .corners = .all(4), .id_extra = title_bar.nameId("program.layer", v) });
    defer pane.deinit();
    covered[v][1] = pane.data().borderRectScale().r;
    words.label(@src(), "{d}", .{now + 1}, .{ .gravity_x = 0.5, .padding = .all(2), .font = words.font(.small) });
    const most: f32 = @floatFromInt(p.layers.len - 1);
    var part: f32 = @as(f32, @floatFromInt(now)) / most;
    if (!dvui.slider(@src(), .{ .fraction = &part, .dir = .vertical }, .{ .expand = .both, .gravity_x = 0.5, .min_size_content = .{ .w = 18, .h = 60 }, .tag = "program.layer" })) return null;
    const want: u32 = @intFromFloat(@round(part * most));
    return if (want == now) null else want;
}
