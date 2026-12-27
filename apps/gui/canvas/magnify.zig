//! Magnify (Mnemopyx, 2026-12-27): close up on what a tool is having placed,
//! and back to the view as it was when that is done, given up, or asked for
//! again. It is offered while a tool's question says that its answer is given
//! finely (`Question.fine`, which says where; docs/tools.md): the tool does
//! nothing more for it. It changes only how the document is looked at; panned
//! or zoomed by hand meanwhile, the view still goes back to what it was.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const redraw = @import("../redraw.zig");
const canvas_loupe = @import("loupe.zig");
const sketch_run = @import("../sketch/run.zig");
const sketch_session = @import("../sketch/session.zig");
const geom = layout.geom;

/// How much closer, where the tool does not say how much is to be seen.
const closer = 4.0;

/// How long the view takes to get there.
const takes_ns = 220 * std.time.ns_per_ms;

/// The view as it was, while it is left: whose, and what it returns to.
var left: ?struct { view: u8, generation: u64, look: app.View } = null;

/// Close up, rather than on its way back.
var on = false;

/// Asked for since the last frame.
var asked = false;

/// The view under way to a scale and a place: `about` (worksheet mm) goes
/// from one offset from the middle to another, device pixels.
var move: ?struct {
    since: i128,
    about: geom.Point,
    ppm: [2]f64,
    off: [2]geom.Point,
    /// What the pointer was at, kept there though the view moves under it:
    /// the pointer is put where that has gone.
    keep: ?geom.Point,
    /// It then is the view as it was.
    back: bool,
} = null;

/// Whether the view is close up, or on its way there.
pub fn shown() bool {
    return on;
}

/// The key, or the button.
pub fn toggle() void {
    asked = true;
    redraw.ask();
}

/// Once a frame, before the active canvas view `view` has its events.
pub fn tick(view: u8, area: dvui.Rect.Physical) void {
    if (left) |l| if (l.generation != doc.doc_generation) forget();
    const want = asked;
    asked = false;
    if (left) |l| if (l.view != view) return;
    const fine = if (doc.sketch_edit != null) sketch_run.fine() else null;
    if (on) {
        // (What is made may yet be refused, and asked again.)
        if (want or (fine == null and !sketch_run.making())) goBack(area, want);
    } else if (want) {
        if (fine) |f| goTo(view, area, f) else sketch_session.tellKept(if (sketch_run.finely()) "Magnify closes up on the next steps: give the tool its first point. " else "Magnify closes up on what a tool is placing: none here asks for that now. ");
    }
    step(area);
}

fn forget() void {
    left = null;
    move = null;
    on = false;
}

fn goTo(view: u8, area: dvui.Rect.Physical, f: anytype) void {
    const it = sketch_session.skItem() orelse return;
    const now = doc.state.view;
    if (!(now.ppm > 0)) return;
    const clear = app.centralArea(if (doc.canvas_free) |c| c.free else area);
    const c: geom.Point = .{ .x = it.at.x + f.at.x, .y = it.at.y + f.at.y };
    const pointer = dvui.currentWindow().mouse_pt;
    const within = area.contains(pointer);
    const p = now.toMm(area, pointer);
    const room: f64 = @min(clear.w, clear.h);
    var ppm = now.ppm * closer;
    if (f.across) |w| ppm = @max(room / @max(w, 1e-9), now.ppm);
    // What the pointer has reached stays in sight.
    const out = std.math.hypot(p.x - c.x, p.y - c.y);
    if (within and f.across == null) ppm = std.math.clamp(0.4 * room / @max(out, 1e-9), now.ppm * 1.5, ppm);
    // (On its way back: what it was going back to still is.)
    if (left == null) left = .{ .view = view, .generation = doc.doc_generation, .look = now };
    on = true;
    const middle: geom.Point = .{ .x = clear.x + clear.w / 2 - area.x - area.w / 2, .y = clear.y + clear.h / 2 - area.y - area.h / 2 };
    if (within and canWarp()) {
        start(area, c, ppm, middle, p, false);
    } else {
        // The pointer cannot be moved: the view closes up on it.
        start(area, p, ppm, offset(now, p), null, false);
    }
}

fn goBack(area: dvui.Rect.Physical, by_hand: bool) void {
    on = false;
    const l = left orelse return;
    const now = doc.state.view;
    if (!(now.ppm > 0) or !(l.look.ppm > 0)) return;
    const pointer = dvui.currentWindow().mouse_pt;
    const p = now.toMm(area, pointer);
    // Of the two views, the place that does not move on the screen.
    const k = l.look.ppm / now.ppm;
    const about: geom.Point = if (@abs(1 - k) > 1e-3) .{ .x = (now.cx - k * l.look.cx) / (1 - k), .y = (now.cy - k * l.look.cy) / (1 - k) } else .{ .x = now.cx, .y = now.cy };
    start(area, about, l.look.ppm, offset(l.look, about), if (by_hand and area.contains(pointer) and area.contains(l.look.toPx(area, p)) and canWarp()) p else null, true);
}

/// Where `p` is from the middle of a view that looks as `v`, device pixels.
fn offset(v: app.View, p: geom.Point) geom.Point {
    return .{ .x = (p.x - v.cx) * v.ppm, .y = -(p.y - v.cy) * v.ppm };
}

fn start(area: dvui.Rect.Physical, about: geom.Point, ppm: f64, off: geom.Point, keep: ?geom.Point, back: bool) void {
    _ = area;
    const now = doc.state.view;
    move = .{ .since = dvui.frameTimeNS(), .about = about, .ppm = .{ now.ppm, ppm }, .off = .{ offset(now, about), off }, .keep = keep, .back = back };
}

fn step(area: dvui.Rect.Physical) void {
    const m = &(move orelse return);
    const t = std.math.clamp(@as(f64, @floatFromInt(dvui.frameTimeNS() - m.since)) / takes_ns, 0, 1);
    const v = &doc.state.view;
    const e = t * t * (3 - 2 * t);
    v.fit = null;
    v.origin = false;
    v.ppm = m.ppm[0] * std.math.pow(f64, m.ppm[1] / m.ppm[0], e);
    // The offset goes as the scale does, so nothing swings by on the way.
    const k = if (@abs(m.ppm[1] - m.ppm[0]) > 1e-6 * m.ppm[0]) (v.ppm - m.ppm[0]) / (m.ppm[1] - m.ppm[0]) else e;
    v.cx = m.about.x - std.math.lerp(m.off[0].x, m.off[1].x, k) / v.ppm;
    v.cy = m.about.y + std.math.lerp(m.off[0].y, m.off[1].y, k) / v.ppm;
    if (t >= 1 and m.back) {
        v.* = left.?.look;
        left = null;
    }
    if (m.keep) |p| hold(v.toPx(area, p), t >= 1);
    if (t >= 1) move = null;
    redraw.ask();
}

/// The pointer at `q` for this frame, whatever the hand does while the view
/// moves; at the end the system's put there too.
fn hold(q: dvui.Point.Physical, last: bool) void {
    const cw = dvui.currentWindow();
    for (dvui.events()) |*e| if (e.evt == .mouse and !e.handled) {
        e.evt.mouse.p = q;
    };
    cw.mouse_pt = q;
    if (last) _ = canvas_loupe.warpPointerToPx(q);
}

fn canWarp() bool {
    return canvas_loupe.canWarp() and canvas_loupe.loupe_anchor == null;
}
