//! Each extension's icon in the ribbon (the owner, 2026-12-07): the SVG
//! its zip carries as its `icon` resource (rules: ext_icon_rules.zig),
//! else one made for it: a block in a role slot's colour (chosen by its
//! id, so always the same) carrying its initials.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const strokefont = layout.geom.strokefont;
const rules = @import("ext_icon_rules.zig");
const wasm_widgets = @import("wasm_widgets.zig");
const platform = @import("graven_platform");

const n_exts = wasm_widgets.max_exts;
var cache: [n_exts]?[]const u8 = @splat(null);
/// Whether the cache was made for a dark scheme.
var cache_dark = false;
/// Why an extension's own icon was not used (null: it was, or it has none).
pub var problems: [n_exts]?[]const u8 = @splat(null);
/// Whether its icon was made by Graven (it ships none, or a bad one).
pub var generated: [n_exts]bool = @splat(false);

/// Extension `i`'s icon (TinyVG), made the first time it is asked for.
pub fn icon(i: usize) ?[]const u8 {
    if (i >= wasm_widgets.exts.len) return null;
    const gpa = dvui.currentWindow().gpa;
    const dark = dvui.themeGet().dark;
    if (dark != cache_dark) {
        for (&cache) |*c| if (c.*) |t| {
            gpa.free(t);
            c.* = null;
        };
        cache_dark = dark;
    }
    if (cache[i]) |t| return t;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const x = &wasm_widgets.exts[i];
    // GRAVEN_EXT_ICON=made: every extension's icon made by Graven, to see
    // the fallback.
    const own = if (platform.env("GRAVEN_EXT_ICON")) |v| !std.mem.eql(u8, v, "made") else true;
    if (if (own) wasm_widgets.resourceOf(x, "icon") else null) |svg| {
        if (rules.problem(svg)) |why| {
            problems[i] = why;
        } else if (dvui.svgToTvg(gpa, if (dark) rules.darkened(arena.allocator(), svg) catch svg else svg)) |t| {
            cache[i] = t;
            return t;
        } else |_| problems[i] = "it could not be read as SVG";
        std.log.warn("extension {s}: its icon is not used: {s}", .{ x.id, problems[i].? });
    }
    const made = madeFor(arena.allocator(), x.id, x.name) catch return null;
    const svg = if (dark) rules.darkened(arena.allocator(), made) catch made else made;
    const t = dvui.svgToTvg(gpa, svg) catch return null;
    cache[i] = t;
    generated[i] = true;
    return t;
}

/// Whether `tvg` is an extension's icon (drawn in its own colours).
pub fn owns(tvg: []const u8) bool {
    for (cache) |c| if (c) |t| if (t.ptr == tvg.ptr) return true;
    return false;
}

/// The icon Graven makes for an extension that ships none: a rounded block
/// in the slot `id` picks, its initials on it in the stroke font, in ink.
pub fn madeFor(a: std.mem.Allocator, id: []const u8, name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    const fill = rules.slot_colours[rules.slotFor(id)];
    try out.print(a, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><rect x=\"2.5\" y=\"2.5\" width=\"19\" height=\"19\" rx=\"2.5\" fill=\"{s}\" stroke=\"{s}\" stroke-width=\"1.35\"/>", .{ fill, rules.ink });
    var buf: [2]u8 = undefined;
    const text = rules.initials(name, &buf);
    // Cap height 9 for one letter, 8 for two (kept inside the block).
    const size: f64 = if (text.len == 1) 9 else @min(8, 14 / @max(strokefont.width(text), 0.1));
    const Ctx = struct { a: std.mem.Allocator, out: *std.ArrayList(u8), err: bool = false };
    var ctx: Ctx = .{ .a = a, .out = &out };
    strokefont.strokes(text, .{ .at = .{ .x = 12, .y = 12 }, .size = size, .y_down = true, .align_x = 0.5, .align_y = 0.5 }, &ctx, struct {
        fn emit(c: *Ctx, pts: []const layout.geom.Point) void {
            c.out.appendSlice(c.a, "<path d=\"") catch {
                c.err = true;
                return;
            };
            for (pts, 0..) |p, k| c.out.print(c.a, "{s}{d:.2} {d:.2} ", .{ if (k == 0) "M" else "L", p.x, p.y }) catch {
                c.err = true;
            };
            c.out.print(c.a, "\" fill=\"none\" stroke=\"{s}\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>", .{rules.ink}) catch {
                c.err = true;
            };
        }
    }.emit);
    if (ctx.err) return error.OutOfMemory;
    try out.appendSlice(a, "</svg>");
    return out.items;
}
