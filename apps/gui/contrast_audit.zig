//! The contrast audit (Mnemopyx, 2026-12-30): every element the interface
//! draws, measured on the ground it really sits on.
//!
//! `contrast_review.checkInterface` judges pairs of theme colours; it knows
//! nothing of an icon, of opacity, or of a new element with colours of its
//! own. The audit needs no list. For one frame DVUI records its drawing
//! instead of doing it; the recording is then drawn into a texture in
//! layers (a layer: commands that touch none of each other, each over all
//! it covers), the pixels read back after each, so every piece of text,
//! icon, mark and line is compared with the pixels it was drawn over
//! (`graven_colour`'s visibility.zig).
//!
//! `GRAVEN_CONTRAST_AUDIT=folder` audits one frame, writes `audit.json` and
//! `audit.png` (the frame) there, and quits. `scripts/contrast-audit.py`
//! runs it over a set of scenes in both schemes and says what fails.

const std = @import("std");
const dvui = @import("dvui");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const chrome = @import("chrome.zig");

const visibility = layout.colour.visibility;
const Color = layout.colour.Color;
const Rect = dvui.Rect.Physical;

/// Frames drawn before the one audited: samples loaded, panes slid in,
/// panels laid out.
const settle = 30;

var asked: ?enum { no, yes } = null;
var frames: u32 = 0;
var recording = false;

/// At a frame's start: has DVUI record this one, if it is to be audited.
/// Whether another frame is wanted to get there.
pub fn beginFrame() bool {
    if (asked == null) asked = if (platform.env("GRAVEN_CONTRAST_AUDIT") != null) .yes else .no;
    if (asked == .no) return false;
    frames += 1;
    if (frames == settle) {
        recording = true;
        _ = dvui.renderingSet(false);
    }
    return true;
}

/// At its end: measures and writes. True once done.
pub fn endFrame() bool {
    if (!recording) return false;
    recording = false;
    _ = dvui.renderingSet(true);
    run(platform.env("GRAVEN_CONTRAST_AUDIT").?) catch |err| std.log.err("contrast audit: {s}", .{@errorName(err)});
    return true;
}

/// Where views show the document's own drawing, in its own colours (a
/// canvas, a sketch, a plan). A sheet, a flow's galley and the settings are
/// the interface's.
var drawings: std.ArrayList(Rect) = .empty;

/// A view's place this frame, showing a drawing.
pub fn drawing(r: Rect) void {
    if (recording) drawings.append(std.heap.smp_allocator, r) catch {};
}

fn inDrawing(p: dvui.Point.Physical) bool {
    for (drawings.items) |r| if (r.contains(p)) return true;
    return false;
}

const Item = struct {
    cmd: dvui.RenderCommand,
    /// In whole pixels, inside the window.
    x0: u32,
    y0: u32,
    x1: u32,
    y1: u32,
    level: u32 = 0,
    kind: ?visibility.Kind,
    text: []const u8 = "",
    size: f32 = 0,
    /// In a pane or a pop-up over the main window.
    floating: bool,
    seen: visibility.Seen = .{},
    strong: []bool = &.{},
    after: []Color = &.{},
    covered: f64 = 0,

    /// Whether `b`'s middle is on this.
    fn holds(a: *const Item, b: *const Item) bool {
        const x = (b.x0 + b.x1) / 2;
        const y = (b.y0 + b.y1) / 2;
        return a.x0 <= x and x < a.x1 and a.y0 <= y and y < a.y1;
    }

    fn touches(a: *const Item, b: *const Item) bool {
        return a.x0 < b.x1 and b.x0 < a.x1 and a.y0 < b.y1 and b.y0 < a.y1;
    }
};

fn run(folder: []const u8) !void {
    const cw = dvui.currentWindow();
    var arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const full = dvui.windowRectPixels();
    const w: u32 = @intFromFloat(full.w);
    const h: u32 = @intFromFloat(full.h);
    const ns = dvui.windowNaturalScale();

    var items: std.ArrayList(Item) = .empty;
    for (cw.subwindows.stack.items, 0..) |*sw, k| {
        for ([2][]const dvui.RenderCommand{ sw.render_cmds.items, sw.render_cmds_after.items }) |list| for (list) |c| {
            const it = itemOf(c, ns, w, h, k > 0) orelse continue;
            // An icon of two layers (icons.zig: a tone under its lines):
            // its tone is a ground, the lines are what is read.
            if (it.kind == .icon and items.items.len > 0) {
                const under = &items.items[items.items.len - 1];
                if (under.kind == .icon and under.x0 + 3 >= it.x0 and under.y0 + 3 >= it.y0 and under.x1 <= it.x1 + 3 and under.y1 <= it.y1 + 3) under.kind = null;
            }
            // A small fill something is written on is its ground: a key's
            // chip, a swatch's box.
            if (it.kind == .text or it.kind == .icon) {
                const near = items.items[items.items.len -| 4..];
                for (near) |*o| if (o.kind == .mark and o.holds(&it)) {
                    o.kind = null;
                };
            }
            try items.append(a, it);
        };
    }
    var levels: u32 = 0;
    for (items.items, 0..) |*it, i| {
        for (items.items[0..i]) |*o| if (o.level >= it.level and o.touches(it)) {
            it.level = o.level + 1;
        };
        levels = @max(levels, it.level + 1);
    }

    const target = try dvui.Texture.Target.create(.{ .width = w, .height = h, .interpolation = .nearest });
    defer target.destroyLater();
    target.clear();
    var before = try a.alloc(Color, w * h);
    @memset(before, .{ .r = 0, .g = 0, .b = 0 });
    var after = try a.alloc(Color, w * h);
    var level: std.ArrayList(dvui.RenderCommand) = .empty;
    for (0..levels) |l| {
        level.clearRetainingCapacity();
        for (items.items) |*it| if (it.level == l) try level.append(a, it.cmd);
        {
            const prev = (dvui.RenderTarget{ .texture = target, .offset = .{} }).setAsCurrent();
            defer _ = prev.setAsCurrent();
            try cw.renderCommands(level.items);
        }
        {
            const px = try dvui.Texture.readTarget(std.heap.smp_allocator, target);
            defer std.heap.smp_allocator.free(px);
            for (px, after) |p, *o| o.* = .{ .r = p.r, .g = p.g, .b = p.b };
        }
        for (items.items) |*it| if (it.level == l and it.kind != null) {
            const iw = it.x1 - it.x0;
            const ih = it.y1 - it.y0;
            const b = try crop(a, before, w, it);
            it.after = try crop(a, after, w, it);
            it.strong = try a.alloc(bool, iw * ih);
            it.seen = try visibility.measure(std.heap.smp_allocator, b, it.after, iw, ih, it.strong);
        };
        std.mem.swap([]Color, &before, &after);
    }
    // `before` holds the frame as it ended: what was drawn over since?
    for (items.items) |*it| if (it.kind) |kind| {
        if (kind == .line or it.seen.pixels == 0) continue;
        const now = try crop(a, before, w, it);
        var all: usize = 0;
        var gone: usize = 0;
        for (it.strong, it.after, now) |s, was, is| if (s) {
            all += 1;
            if (@abs(@as(i32, was.r) - is.r) + @abs(@as(i32, was.g) - is.g) + @abs(@as(i32, was.b) - is.b) > 48) gone += 1;
        };
        if (all > 0) it.covered = @as(f64, @floatFromInt(gone)) / @as(f64, @floatFromInt(all));
    };

    const io = dvui.io;
    _ = platform.makeFolder(io, folder);
    var json: std.Io.Writer.Allocating = .init(a);
    try writeJson(&json.writer, items.items, ns);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ folder, "audit.json" }), .data = json.written() });
    var png: std.Io.Writer.Allocating = try .initCapacity(a, 1 << 20);
    const rgba = try a.alloc(u8, w * h * 4);
    for (before, 0..) |c, i| rgba[i * 4 ..][0..4].* = .{ c.r, c.g, c.b, 255 };
    try dvui.PNGEncoder.write(&png.writer, rgba, w, h);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ folder, "audit.png" }), .data = png.written() });
    std.log.info("contrast audit: {d} drawn in {d} layers, written to {s}", .{ items.items.len, levels, folder });
}

fn crop(a: std.mem.Allocator, from: []const Color, w: u32, it: *const Item) ![]Color {
    const iw = it.x1 - it.x0;
    const out = try a.alloc(Color, iw * (it.y1 - it.y0));
    for (it.y0..it.y1, 0..) |y, k| @memcpy(out[k * iw ..][0..iw], from[y * w + it.x0 ..][0..iw]);
    return out;
}

/// Command `c` as it is judged; null when it draws nothing in the window.
/// A large fill or picture is a ground for others, not judged itself.
fn itemOf(c: dvui.RenderCommand, ns: f32, w: u32, h: u32, floating: bool) ?Item {
    var text: []const u8 = "";
    var size: f32 = 0;
    const r: Rect = switch (c.cmd) {
        .text => |t| blk: {
            text = t.text;
            size = t.font.size * t.rs.s / ns;
            const s = t.font.textSize(t.text);
            const p = t.p orelse t.rs.r.topLeft();
            if (t.rotation != 0) {
                const far = @max(s.w, s.h) * t.rs.s;
                break :blk .{ .x = p.x - far, .y = p.y - far, .w = 2 * far, .h = 2 * far };
            }
            break :blk .{ .x = p.x, .y = p.y, .w = s.w * t.rs.s, .h = s.h * t.rs.s };
        },
        .texture => |t| t.rs.r,
        .pathFillConvex => |p| bounds(p.path.points, p.opts.fade),
        .pathFill => |p| blk: {
            var all: ?Rect = null;
            for (p.contours) |path| {
                const b = bounds(path.points, 1);
                all = if (all) |x| x.unionWith(b) else b;
            }
            break :blk all orelse return null;
        },
        .pathStroke => |p| bounds(p.path.points, p.opts.thickness + p.opts.fade),
        .triangles => |t| t.tri.bounds,
    };
    const seen = r.outsetAll(1).intersect(c.clip);
    if (seen.empty()) return null;
    const fw: f32 = @floatFromInt(w);
    const fh: f32 = @floatFromInt(h);
    const x0 = std.math.clamp(@floor(seen.x), 0, fw);
    const y0 = std.math.clamp(@floor(seen.y), 0, fh);
    const x1 = std.math.clamp(@ceil(seen.x + seen.w), 0, fw);
    const y1 = std.math.clamp(@ceil(seen.y + seen.h), 0, fh);
    if (x1 <= x0 or y1 <= y0) return null;
    const long = @max(r.w, r.h) / ns;
    const thin = @min(r.w, r.h) / ns;
    const kind: ?visibility.Kind = switch (c.cmd) {
        .text => if (std.mem.trim(u8, text, " \t\n").len == 0) null else .text,
        .texture => if (long <= 64) .icon else null,
        .triangles => |t| if (t.tex != null and long > 64) null else if (long <= 64) .icon else null,
        .pathFillConvex, .pathFill => if (thin <= 1.6 or (thin <= 2.5 and long > 24)) .line else if (thin <= 5 or long <= 12) .mark else null,
        .pathStroke => |p| if (long <= 24 and !(p.path.points.len == 2 and p.opts.thickness <= 1.5 * ns)) .mark else .line,
    };
    return .{
        .cmd = c,
        .x0 = @intFromFloat(x0),
        .y0 = @intFromFloat(y0),
        .x1 = @intFromFloat(x1),
        .y1 = @intFromFloat(y1),
        .kind = kind,
        .text = text,
        .size = size,
        .floating = floating,
    };
}

fn bounds(points: []const dvui.Point.Physical, grow: f32) Rect {
    if (points.len == 0) return .{};
    var x0 = points[0].x;
    var y0 = points[0].y;
    var x1 = x0;
    var y1 = y0;
    for (points[1..]) |p| {
        x0 = @min(x0, p.x);
        y0 = @min(y0, p.y);
        x1 = @max(x1, p.x);
        y1 = @max(y1, p.y);
    }
    return .{ .x = x0 - grow / 2, .y = y0 - grow / 2, .w = x1 - x0 + grow, .h = y1 - y0 + grow };
}

/// The element (its tag) `it` belongs to: the smallest that holds its
/// middle.
fn tagOf(it: *const Item) []const u8 {
    const p: dvui.Point.Physical = .{ .x = @floatFromInt((it.x0 + it.x1) / 2), .y = @floatFromInt((it.y0 + it.y1) / 2) };
    var best: []const u8 = "";
    var least = std.math.inf(f32);
    var tags = dvui.currentWindow().tags.iterator();
    while (tags.next()) |e| {
        const d: dvui.TagData = e.value_ptr.*;
        if (!d.visible or !d.rect.contains(p) or d.rect.w * d.rect.h >= least) continue;
        least = d.rect.w * d.rect.h;
        best = e.key_ptr.*;
    }
    return best;
}

fn writeJson(w: *std.Io.Writer, items: []Item, ns: f32) !void {
    try w.print("{{\"scale\":{d},\"dark\":{},\"drawn\":[", .{ ns, dvui.themeGet().dark });
    var first = true;
    for (items) |*it| {
        const kind = it.kind orelse continue;
        // The same pixels again, or none (blank space).
        if (it.seen.pixels == 0) continue;
        if (!first) try w.writeAll(",\n");
        first = false;
        // Said to be unavailable: the whole of it dimmed, or its words.
        const faint = it.cmd.alpha < 0.95 or (it.cmd.cmd == .text and it.cmd.cmd.text.color.a == dvui.Color.black.opacity(chrome.faint()).a);
        const mid: dvui.Point.Physical = .{ .x = @floatFromInt((it.x0 + it.x1) / 2), .y = @floatFromInt((it.y0 + it.y1) / 2) };
        var b0: [7]u8 = undefined;
        var b1: [7]u8 = undefined;
        try w.print("{{\"kind\":\"{s}\",\"tag\":{f},\"text\":{f},\"rect\":[{d},{d},{d},{d}],\"size\":{d:.1},\"faint\":{},\"in_view\":{},\"lc\":{d:.1},\"needed\":{d:.0},\"lost\":{d:.2},\"covered\":{d:.2},\"ink\":\"{s}\",\"ground\":\"{s}\"}}", .{
            @tagName(kind),
            std.json.fmt(tagOf(it), .{}),
            std.json.fmt(it.text, .{}),
            it.x0,
            it.y0,
            it.x1 - it.x0,
            it.y1 - it.y0,
            it.size,
            faint,
            !it.floating and inDrawing(mid),
            it.seen.lc,
            visibility.needed(kind, faint),
            it.seen.lost,
            it.covered,
            it.seen.ink.format(&b0),
            it.seen.ground.format(&b1),
        });
    }
    try w.writeAll("]}\n");
}
