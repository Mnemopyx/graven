//! The values of the answer being placed, beside the pointer, in sketches
//! and on the canvas alike: drawn, and the keys that type and step them read
//! (`lib/tools/values.zig` has what they do). Mnemopyx, 2026-12-22: typed
//! values only set where things are; in a sketch, Shift+Enter keeps what was
//! typed as a dimension too (Mnemopyx, 2026-12-30).
const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const app = @import("main.zig");
const canvas_events = @import("canvas/events.zig");
const words = @import("words.zig");
const values = tools.values;

/// What key `k` is to them; null: never theirs.
pub fn keyOf(k: dvui.Event.Key) ?values.Entry.Key {
    if (k.action == .up) return null;
    if (k.mod.control() or k.mod.alt() or k.mod.command()) return null;
    return switch (k.code) {
        .tab => if (k.mod.shift()) .back else .tab,
        .backspace => .erase,
        .enter, .kp_enter => if (k.mod.shift()) .keep else .enter,
        .escape => .escape,
        .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine, .period => if (k.mod.shift()) .other else .digit,
        .kp_0, .kp_1, .kp_2, .kp_3, .kp_4, .kp_5, .kp_6, .kp_7, .kp_8, .kp_9, .kp_decimal => .digit,
        else => .other,
    };
}

/// `text` read as every field's is ("1in", "+2", "50%" of `now`), in the
/// shown space's units, as mm or degrees; null while it does not read
/// (emptied, a unit half typed).
pub fn read(text: []const u8, now: ?f64, angle: bool) ?f64 {
    const t = layout.units.read(text, now, if (angle) app.spaceAngle() else app.partLength(), true) orelse return null;
    return t.v * layout.units.base(t.unit.?);
}

/// How far + and - step a size at the zoom shown, mm: a tenth of the grid's
/// step (an inch is halved, not cut in ten); `fine`: a tenth of that.
pub fn sizeStep(fine: bool) f64 {
    const part: f64 = if (canvas_events.gridScale() == .imperial) 8 else 10;
    return canvas_events.nudgeStep(false) / if (fine) part * part else part;
}

/// How far < and > turn, degrees.
pub fn turnStep(fine: bool) f64 {
    return if (fine) 1 else 15;
}

pub const Ink = struct { ground: dvui.Color, text: dvui.Color, held: dvui.Color, typing: dvui.Color };

pub const Shown = struct {
    /// In the space's units; those there are none of are not shown.
    now: values.Values,
    /// What the third and the fourth are called: "d" and "a", "w" and "h".
    names: [2][]const u8 = .{ "d", "a" },
    /// The fourth is an angle.
    angle: bool = true,
    /// What is typed or stepped, mm and degrees.
    typed: *const values.Values = &values.none,
    /// Null: only shown.
    entry: ?*const values.Entry = null,
    /// Whether + and -, < and > step them.
    sizes: bool = false,
    turns: bool = false,
};

/// Beside `near` (window pixels) in `area`: a tight round-rect whose ground
/// contrasts with the page and is partly clear, so what is behind still
/// shows, set in the interface's font (Mnemopyx: a drawing aid, not
/// drawing). Its border shows whether Tab has chosen it; the value being
/// typed is underlined, values typed and not yet applied are in the accent;
/// the keys that step a value stand beside it.
pub fn draw(area: dvui.Rect.Physical, near: struct { x0: f32, y0: f32, x1: f32, y1: f32 }, s: Shown, ink: Ink, px: f32) void {
    var bufs: [4][40]u8 = undefined;
    var texts: [4][]const u8 = undefined;
    var names: [4][]const u8 = undefined;
    var field: [4]u2 = undefined;
    var n: usize = 0;
    const labels = [_][]const u8{ "x", "y", s.names[0], s.names[1] };
    const typing_at: ?u2 = if (s.entry) |e| e.at else null;
    for (s.now, labels, 0..) |v, nm, fi| if (v) |x| {
        const f: u2 = @intCast(fi);
        const per = if (f == 3 and s.angle) app.angPerDeg() else app.lenPerMm();
        texts[n] = if (typing_at == f)
            s.entry.?.text()
        else
            std.fmt.bufPrint(&bufs[n], "{d:.2}", .{if (s.typed[f]) |t| t * per else x}) catch return;
        names[n] = nm;
        field[n] = f;
        n += 1;
    };
    if (n == 0) return;
    const font = words.font(.note);
    const lh = font.textSize("0").h * px;
    const name_w = font.textSize(s.names[0]).w * px;
    var val_w: f32 = font.textSize("-0000.00").w * px;
    for (texts[0..n]) |t| val_w = @max(val_w, font.textSize(t).w * px);
    const padx = 9 * px;
    const pady = 5 * px;
    const gapc = 8 * px;
    const keys: [4][]const u8 = .{ "", "", if (s.sizes) "+ −" else "", if (s.turns) "< >" else "" };
    var key_w: f32 = 0;
    for (field[0..n]) |f| if (keys[f].len > 0) {
        key_w = @max(key_w, gapc + font.textSize(keys[f]).w * px);
    };
    const bw = padx + name_w + gapc + val_w + key_w + padx;
    const bh = pady * 2 + lh * @as(f32, @floatFromInt(n));
    const gap = 16 * px;
    // Inside the view, above what stands over its foot, flipping sides near
    // its edges.
    const foot = area.y + area.h - app.footOver() * px;
    var x = near.x1 + gap;
    var y = near.y1 + gap;
    if (x + bw > area.x + area.w) x = near.x0 - gap - bw;
    if (y + bh > foot) y = near.y0 - gap - bh;
    x = @max(x, area.x + px);
    y = @max(y, area.y + px);
    const box: dvui.Rect.Physical = .{ .x = x, .y = y, .w = bw, .h = bh };
    // Round whatever the theme's corners (Mnemopyx: obviously rounded).
    const rad: dvui.CornerRect.Physical = .round(@min(9 * px, bh / 2));
    box.fill(rad, .{ .color = .{ .color = ink.ground.opacity(0.78) } });
    if (s.entry != null and s.entry.?.chosen)
        box.stroke(rad, .{ .thickness = 2 * px, .color = .{ .color = ink.typing } })
    else
        box.stroke(rad, .{ .thickness = px, .color = .{ .color = ink.text.opacity(0.25) } });
    for (texts[0..n], names[0..n], field[0..n], 0..) |t, nm, f, i| {
        const ly = y + pady + lh * @as(f32, @floatFromInt(i));
        dvui.renderText(.{ .font = font, .text = nm, .rs = .{ .r = .{ .x = x + padx, .y = ly, .w = name_w, .h = lh }, .s = px }, .color = ink.text.opacity(0.6) }) catch {};
        if (keys[f].len > 0) {
            const kw = font.textSize(keys[f]).w * px;
            dvui.renderText(.{ .font = font, .text = keys[f], .rs = .{ .r = .{ .x = x + bw - padx - kw, .y = ly, .w = kw, .h = lh }, .s = px }, .color = ink.text.opacity(0.5) }) catch {};
        }
        const tw = font.textSize(t).w * px;
        // Values right-aligned in their column.
        const vx = x + padx + name_w + gapc + val_w - tw;
        if (typing_at == f) {
            const u: dvui.Rect.Physical = .{ .x = x + padx + name_w + gapc, .y = ly + lh - 1.5 * px, .w = val_w, .h = 1.5 * px };
            u.fill(.{}, .{ .color = .{ .color = ink.typing } });
            const c: dvui.Rect.Physical = .{ .x = vx + tw + px, .y = ly + 2 * px, .w = 1.5 * px, .h = lh - 4 * px };
            c.fill(.{}, .{ .color = .{ .color = ink.text } });
        }
        if (t.len > 0) dvui.renderText(.{ .font = font, .text = t, .rs = .{ .r = .{ .x = vx, .y = ly, .w = tw, .h = lh }, .s = px }, .color = if (typing_at == f or s.typed[f] != null) ink.held else ink.text }) catch {};
    }
}
