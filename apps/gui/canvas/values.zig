//! Values of the place a canvas tool asks for: shown beside the pointer,
//! typed (a digit, or Tab) or stepped (+ and -, < and >), as in a sketch
//! (`values_box.zig`, `lib/tools/values.zig`). What a tool's answer sizes it
//! says itself (`Question.size`).
const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const redraw = @import("../redraw.zig");
const values_box = @import("../values_box.zig");
const canvas_colours = @import("colours.zig");
const canvas_run = @import("run.zig");
const values = tools.values;
const Point = layout.geom.Point;

pub var entry: values.Entry = .{};
var typed: values.Values = values.none;
/// The answer they are for.
var of: struct { tool: ?*const tools.canvas.Tool = null, n: usize = 0 } = .{};

/// The next answer, or another tool, has none typed yet.
fn sync() ?tools.canvas.Question {
    const q = canvas_run.placing();
    const n = canvas_run.given().len;
    const tool = canvas_run.using();
    if (q == null or of.tool != tool or of.n != n) {
        typed = values.none;
        entry.at = null;
        if (q == null) entry.chosen = false;
        of = .{ .tool = tool, .n = n };
    }
    return q;
}

fn how(q: tools.canvas.Question) values.How {
    const g = canvas_run.given();
    if (g.len == 0) return .free;
    const from = g[g.len - 1].at;
    return switch (q.size) {
        .none, .made => .free,
        .box => .{ .box = .{ .from = from, .square = q.square } },
        .last, .far, .way => .{ .from = .{ .at = from } },
    };
}

/// Point `p`, snapped, as the values typed have it.
pub fn place(p: Point) Point {
    const q = sync() orelse return p;
    return values.place(&typed, how(q), p);
}

/// Whether the values, or one of them, take typing.
pub fn typing() bool {
    return entry.ready(order(sync() orelse return false));
}

fn order(q: tools.canvas.Question) []const u2 {
    return switch (how(q)) {
        .free => &.{ 0, 1 },
        .box => &.{ 2, 3, 0, 1 },
        .from => switch (q.size) {
            .far => &.{2},
            .way => &.{3},
            else => &.{ 2, 3, 0, 1 },
        },
    };
}

/// Key `k`: whether the values took it.
pub fn key(k: dvui.Event.Key) bool {
    const x = values_box.keyOf(k) orelse return false;
    const q = sync() orelse return false;
    switch (entry.key(x, order(q), true)) {
        .nothing => return false,
        .taken, .left => {},
        .changed => read(q),
        // (Nothing here keeps a dimension: a constraint is made after.)
        .given, .kept => canvas_run.place(),
    }
    redraw.ask();
    return true;
}

/// Text typed: whether a value took it.
pub fn text(t: []const u8) bool {
    const q = sync() orelse return false;
    if (!entry.write(t, order(q))) return false;
    read(q);
    redraw.ask();
    return true;
}

fn read(q: tools.canvas.Question) void {
    const f = entry.at orelse return;
    typed[f] = values_box.read(entry.text(), null, f == 3 and how(q) != .box);
}

/// Where a click now puts it, and its size there: a box's width and height,
/// or how far and which way.
fn now(q: tools.canvas.Question) ?struct { at: Point, size: [2]?f64 } {
    const at = canvas_run.aimed() orelse return null;
    return .{
        .at = at,
        .size = switch (how(q)) {
            .free => .{ null, null },
            .box => |b| blk: {
                const w = @abs(at.x - b.from.x);
                const h = @abs(at.y - b.from.y);
                // (Square, it is made in the smaller.)
                break :blk if (b.square) .{ @min(w, h), @min(w, h) } else .{ w, h };
            },
            .from => |f| .{
                if (q.size == .way) null else std.math.hypot(at.x - f.at.x, at.y - f.at.y),
                if (q.size == .far) null else std.math.radiansToDegrees(std.math.atan2(at.y - f.at.y, at.x - f.at.x)),
            },
        },
    };
}

/// The size being placed one step larger or smaller.
pub fn resize(up: bool, fine: bool) void {
    const q = sync() orelse return;
    const x = now(q) orelse return;
    switch (how(q)) {
        .box => values.resize(&typed, x.size, values_box.sizeStep(fine), up),
        .from => if (x.size[0]) |d| values.resize(&typed, .{ d, null }, values_box.sizeStep(fine), up) else return app.tell("This step has no size to change. "),
        .free => return app.tell("This step has no size to change. "),
    }
    redraw.ask();
}

/// The way it lies, one step round.
pub fn turn(up: bool, fine: bool) void {
    const q = sync() orelse return;
    const x = now(q) orelse return;
    if (how(q) != .from or x.size[1] == null) return app.tell("This step has no angle to turn. ");
    values.turn(&typed, x.size[1].?, values_box.turnStep(fine), up);
    redraw.ask();
}

pub fn draw(area: dvui.Rect.Physical) void {
    const q = sync() orelse return;
    const h = how(q);
    // (Tracks and figures say their own size, in steps of what they hold.)
    if (h == .free and canvas_run.given().len > 0) return;
    const x = now(q) orelse return;
    const k = app.lenPerMm();
    const c = doc.state.view.toPx(area, x.at);
    values_box.draw(area, .{ .x0 = c.x, .y0 = c.y, .x1 = c.x, .y1 = c.y }, .{
        .now = .{
            x.at.x * k,
            x.at.y * k,
            if (x.size[0]) |v| v * k else null,
            if (x.size[1]) |v| v * (if (h == .box) k else app.angPerDeg()) else null,
        },
        .names = if (h == .box) .{ "w", "h" } else .{ "d", "a" },
        .angle = h != .box,
        .typed = &typed,
        .entry = &entry,
        .sizes = h == .box or (h == .from and x.size[0] != null),
        .turns = h == .from and x.size[1] != null,
    }, .{
        .ground = canvas_colours.now.readout,
        .text = canvas_colours.now.readout_text,
        .held = canvas_colours.now.readout_edge,
        .typing = canvas_colours.now.readout_edge,
    }, dvui.windowNaturalScale());
}
