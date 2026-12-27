//! The links between scopes, counted (Mnemopyx, 2026-12-26: "a look at
//! propagation rates and bottlenecks"): Tools › Links between scopes, in
//! developer mode. One row a link: how much it hears, how much it lets
//! through, how long that waits for the filter and how long the receiver
//! then takes, the longer of the two marked. A filter's own figures under
//! it, where it has some.

const std = @import("std");
const dvui = @import("dvui");
const app = @import("main.zig");
const following = @import("following.zig");
const i18n = @import("i18n.zig");
const redraw = @import("redraw.zig");
const links = following.links;

pub var open = false;
var rect: dvui.Rect = .{ .x = 80, .y = 120, .w = 840, .h = 210 };

/// Every link there is, from what to what.
const Row = struct { from: []const u8, to: []const u8, link: *links.Newest, filter: []const u8 };

fn rows(out: *[1]Row) []const Row {
    const k = following.choice();
    out[0] = .{ .from = "Sketch being edited", .to = "Canvases and 3D views", .link = &following.link, .filter = if (k < following.kinds.len) following.kinds[k].title else "On update" };
    return out;
}

const heads = [_][]const u8{ "Link", "Filter", "Heard", "Sent on", "Waits", "Laid out in", "Busy" };
const widths = [_]f32{ 280, 170, 70, 70, 70, 90, 50 };

/// Drawn when open.
pub fn window() void {
    if (!open) return;
    const saved = app.pushGroup("dialog.links");
    defer app.popGroup(saved);
    var fw = dvui.floatingWindow(@src(), .{ .rect = &rect, .resize = .none, .window_avoid = .none }, app.overlayOptions(21).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } }));
    defer fw.deinit();
    fw.dragAreaSet(fw.data().rectScale().r);
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(14) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), i18n.text("Links between scopes"), .{}, .{ .font = dvui.Font.theme(.heading) });
    const faint = dvui.themeGet().color(.window, .text).opacity(0.7);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .margin = .{ .y = 6 } });
        defer row.deinit();
        for (heads, 0..) |h, k| cell(k, i18n.text(h), faint, false);
    }
    const now = following.now();
    var buf: [1]Row = undefined;
    for (rows(&buf), 0..) |x, r| {
        const c = x.link.counted(now);
        const waits = c.held.average();
        const takes = c.receiving.average();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = r });
            defer row.deinit();
            var b: [heads.len][64]u8 = undefined;
            cell(0, print(&b[0], "{s} to {s}", .{ x.from, x.to }), null, false);
            cell(1, i18n.text(x.filter), null, false);
            cell(2, print(&b[2], "{d:.1} /s", .{c.rate(c.signals)}), null, false);
            cell(3, print(&b[3], "{d:.1} /s", .{c.rate(c.updates)}), null, false);
            cell(4, time(&b[4], waits), null, waits > takes);
            cell(5, time(&b[5], takes), null, takes >= waits and takes > 0);
            cell(6, print(&b[6], "{d:.0} %", .{100 * c.load()}), null, false);
        }
        var b: [256]u8 = undefined;
        var w: std.Io.Writer = .fixed(&b);
        w.print("{d} heard, {d} sent on; longest wait {s}, longest to lay out {s}", .{ c.signals, c.updates, time(&t1, c.held.longest), time(&t2, c.receiving.longest) }) catch {};
        if (x.link.filter) |f| {
            const own = f.figures(&c);
            for (own.list()) |g| w.print("; {s} {d:.1} {s}", .{ g.name, g.value, g.unit }) catch {};
        }
        dvui.labelNoFmt(@src(), w.buffered(), .{}, .{ .id_extra = r, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = faint } });
    }
    dvui.labelNoFmt(@src(), i18n.text("In bold: the slower part of the way. Averages since counting began."), .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = faint } });
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 6 } });
        defer row.deinit();
        app.keyButton(@src(), "count-anew", 0, .{});
        app.keyButton(@src(), "close", 0, .{});
    }
    // (Rates fall by themselves: looked at twice a second.)
    const id = fw.data().id.update("links");
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, 500_000);
}

var t1: [24]u8 = undefined;
var t2: [24]u8 = undefined;

fn cell(k: usize, text: []const u8, colour: ?dvui.Color, slow: bool) void {
    const f = dvui.Font.theme(.body).larger(-1);
    dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = k, .min_size_content = .{ .w = widths[k] - 12 }, .max_size_content = .{ .w = widths[k] - 12, .h = 40 }, .padding = .{ .x = 0, .w = 12, .y = 2, .h = 2 }, .font = if (slow) f.withWeight(.bold) else f, .color_text = .{ .color = colour orelse if (slow) app.colors.accent else dvui.themeGet().color(.window, .text) } });
}

fn print(buf: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, fmt, args) catch "";
}

/// Nanoseconds, as a person reads them.
pub fn time(buf: []u8, ns: i64) []const u8 {
    const x: f64 = @floatFromInt(ns);
    if (ns < std.time.ns_per_ms) return print(buf, "{d:.0} µs", .{x / 1e3});
    if (ns < 10 * std.time.ns_per_ms) return print(buf, "{d:.1} ms", .{x / 1e6});
    if (ns < std.time.ns_per_s) return print(buf, "{d:.0} ms", .{x / 1e6});
    return print(buf, "{d:.2} s", .{x / 1e9});
}

/// Its buttons.
pub fn countAnew() void {
    following.link.recount(following.now());
    redraw.ask();
}

test "times at human scales" {
    var b: [24]u8 = undefined;
    try std.testing.expectEqualStrings("250 µs", time(&b, 250_000));
    try std.testing.expectEqualStrings("1.5 ms", time(&b, 1_500_000));
    try std.testing.expectEqualStrings("250 ms", time(&b, 250_000_000));
    try std.testing.expectEqualStrings("2.00 s", time(&b, 2_000_000_000));
}
