//! The tabs of the document's views (`lib/ui` `views.zig`; terminology:
//! a window here is one part of the split central region): **the one place
//! a tab is chosen or moved**, and their side of the tool kit
//! (`lib/tools/views`, docs/tools.md): where the tabs were drawn, what the
//! pointer is on, and where a tab dragged would go, shown.
//!
//! What a click, a key, a menu or another file asks (`choose`, `do`) is
//! done once the views are drawn, when they are being: the canvas's state
//! goes from one view to another with it, and a window drawn may go.

const dvui = @import("dvui");
const tools = @import("graven_tools");
const docviews = @import("graven_ui").views;
const app = @import("main.zig");
const doc = @import("doc.zig");
const off_thread = @import("off_thread.zig");
const redraw = @import("redraw.zig");
const words = @import("words.zig");
const kit = tools.views;

/// How far a press may stray and still be a click, points.
const slack = 6;

/// A tab as drawn this frame: its view, its window (a leaf), where.
const Hit = struct { view: u8, leaf: u8, r: dvui.Rect.Physical };
var hits: [docviews.max_views]Hit = undefined;
var hit_n: usize = 0;
/// Each window drawn this frame: its tab strip and its body.
pub var shown: [docviews.max_nodes]bool = @splat(false);
pub var strip: [docviews.max_nodes]dvui.Rect.Physical = @splat(.{});
pub var body: [docviews.max_nodes]dvui.Rect.Physical = @splat(.{});

/// The views are being drawn; what is asked for meanwhile.
var drawing = false;
var asked: ?docviews.Action = null;

var made: ?kit.Session = null;
/// Where the pointer was last, something being held.
var pointer: dvui.Point.Physical = .{};

/// At the end, before the host it works on.
pub fn deinit() void {
    if (made) |*s| s.deinit();
    made = null;
}

/// Other views altogether: what is held or asked for is of none of them.
pub fn drop() void {
    asked = null;
    if (made) |*s| s.drop();
}

/// View `v`'s tab shown in its window, the view made the active one.
pub fn choose(v: u8) void {
    do(.{ .choose = v });
}

/// Does `a`: now, or once the views are drawn.
pub fn do(a: docviews.Action) void {
    if (drawing) asked = a else now(a);
    redraw.ask();
}

fn now(a: docviews.Action) void {
    switch (a) {
        .choose => |v| if (v < docviews.max_views and app.vl.open[v]) app.activateView(v),
        .place => |p| {
            if (!app.vl.do(a)) return;
            // Kept (no longer a preview), active, and the keys its (the
            // canvas's widget is made anew there, so focused when next
            // drawn).
            app.view_preview[p.view] = false;
            app.activateView(p.view);
            if (app.vl.views[p.view].kind == .canvas) app.canvas_focus_next = true else dvui.focusWidget(null, null, null);
        },
    }
}

/// The views are drawn from here to `end`.
pub fn begin() void {
    hit_n = 0;
    shown = @splat(false);
    // Escape lets go of a tab being dragged, before a view can take it.
    if (dragging()) for (dvui.events()) |*e| if (!e.handled and e.evt == .key and e.evt.key.code == .escape and e.evt.key.action == .down) {
        e.handle(@src(), dvui.currentWindow().data());
        _ = letGo();
    };
    drawing = true;
}

/// The views are drawn: the pointer given to the session, then what was
/// asked for done.
pub fn end() void {
    drawing = false;
    events();
    draw();
    if (asked) |a| {
        asked = null;
        now(a);
    }
}

/// View `v`'s tab is drawn at `r`, in window `leaf`.
pub fn drawn(v: u8, leaf: u8, r: dvui.Rect.Physical) void {
    if (hit_n == hits.len) return;
    hits[hit_n] = .{ .view = v, .leaf = leaf, .r = r };
    hit_n += 1;
}

/// Where view `v`'s tab was drawn last.
pub fn rectOf(v: u8) ?dvui.Rect.Physical {
    for (hits[0..hit_n]) |h| if (h.view == v) return h.r;
    return null;
}

fn tabAt(p: dvui.Point.Physical) ?Hit {
    for (hits[0..hit_n]) |h| if (h.r.contains(p)) return h;
    return null;
}

fn view() kit.Session.View {
    return .{ .of = &app.vl, .rev = app.vl.mark() };
}

/// The session, while something is held whose view is open.
fn current() ?*kit.Session {
    const s = if (made) |*x| x else return null;
    if (s.run.tool == null or s.run.n == 0) return null;
    if (!app.vl.open[s.run.given[0].view.?]) {
        s.drop();
        return null;
    }
    return s;
}

fn dragging() bool {
    return (current() orelse return false).dragging();
}

/// Escape, or undo, with a tab being dragged: whether there was one.
pub fn letGo() bool {
    if (!dragging()) return false;
    _ = made.?.escape(.cancel);
    redraw.ask();
    return true;
}

fn answer(p: dvui.Point.Physical) kit.Answer {
    const s = dvui.windowNaturalScale();
    return .{ .at = .{ .x = p.x / s, .y = p.y / s }, .to = placeAt(p) };
}

fn events() void {
    for (dvui.events()) |*e| {
        if (e.evt != .mouse) continue;
        const m = e.evt.mouse;
        switch (m.action) {
            .press => if (m.button.pointer()) {
                if (made) |*s| s.drop();
                const h = tabAt(m.p) orelse continue;
                if (!app.vl.open[h.view]) continue;
                if (made == null) made = .init(doc.state.gpa, off_thread.host());
                pointer = m.p;
                var a = answer(m.p);
                a.view = h.view;
                made.?.choose(&kit.move);
                if (made.?.answer(view(), a) != null) made.?.choose(null);
            },
            .motion => if (current()) |s| {
                pointer = m.p;
                s.aim(view(), answer(m.p), slack);
                _ = s.tick(view());
            },
            .release => if (m.button.pointer()) if (current()) |s| {
                // (Not moved, it is a click, which the tab's label takes.)
                if (s.release(view(), answer(m.p), slack) != null) continue;
                e.handle(@src(), dvui.currentWindow().data());
                // (Refused: it would be where it is.)
                if (s.tick(view())) |o| if (o == .made) {
                    asked = o.made.action;
                    s.handedOver(view());
                };
            },
            else => {},
        }
    }
}

/// Where a tab let go at `p` goes: over a strip, among its tabs; over a
/// window's body, its outer quarter by the nearest edge that half of it,
/// its middle among its tabs. Null outside every window, and where a tab
/// let go stays: over its own label, and the middle of its own window.
fn placeAt(p: dvui.Point.Physical) ?docviews.Place {
    const l = &app.vl;
    const src = if (current()) |s| l.leafOf(s.run.given[0].view.?) orelse docviews.none else docviews.none;
    for (0..docviews.max_nodes) |k| {
        if (!shown[k]) continue;
        const of = l.currentOf(@intCast(k));
        if (strip[k].contains(p)) {
            const h = tabAt(p);
            return .{ .tabs = .{ .of = of, .before = if (h) |x| x.view else docviews.none } };
        }
        const b = body[k];
        if (!b.contains(p) or b.w <= 0 or b.h <= 0) continue;
        const fx = (p.x - b.x) / b.w;
        const fy = (p.y - b.y) / b.h;
        const edge = @min(@min(fx, 1 - fx), @min(fy, 1 - fy));
        if (edge < 0.25) return .{ .side = .{
            .of = of,
            .dir = if (edge == fx or edge == 1 - fx) .across else .down,
            .first = edge == fx or (edge != 1 - fx and edge == fy),
        } };
        return if (src == k) null else .{ .tabs = .{ .of = of } };
    }
    return null;
}

/// Where a tab placed at `to` lands, to show it: a bar in a strip, a
/// window's body, or its half.
fn landing(to: docviews.Place) dvui.Rect.Physical {
    const k = app.vl.leafOf(to.view()) orelse return .{};
    const b = body[k];
    switch (to) {
        .tabs => |t| {
            const s = dvui.windowNaturalScale();
            const st = strip[k];
            var right = st.x;
            for (hits[0..hit_n]) |h| {
                if (h.view == t.before) return .{ .x = h.r.x - 2 * s, .y = st.y, .w = 3 * s, .h = st.h };
                if (h.leaf == k) right = @max(right, h.r.x + h.r.w);
            }
            return if (st.contains(pointer)) .{ .x = right + 2 * s, .y = st.y, .w = 3 * s, .h = st.h } else b;
        },
        .side => |sd| return if (sd.dir == .across)
            .{ .x = if (sd.first) b.x else b.x + b.w / 2, .y = b.y, .w = b.w / 2, .h = b.h }
        else
            .{ .x = b.x, .y = if (sd.first) b.y else b.y + b.h / 2, .w = b.w, .h = b.h / 2 },
    }
}

/// Over the views, a tab being dragged: where it would go, and its name by
/// the pointer.
fn draw() void {
    if (!dragging()) return;
    const session = &made.?;
    const s = dvui.windowNaturalScale();
    const colors = app.colors;
    dvui.cursorSet(.hand);
    const prev_clip = dvui.clipGet();
    dvui.clipSet(dvui.windowRectPixels());
    defer dvui.clipSet(prev_clip);
    if (session.shown) |x| if (x.action) |a| if (a == .place) {
        const r = landing(a.place.to);
        r.fill(.all(3 * s), .{ .color = .{ .color = colors.select.opacity(0.18) } });
        r.stroke(.all(3 * s), .{ .thickness = 1.5 * s, .color = .{ .color = colors.select.opacity(0.8) } });
    };
    var lb: [96]u8 = undefined;
    const label = app.viewLabel(&lb, session.run.given[0].view.?);
    const font = words.font(.small);
    const size = font.textSize(label);
    const box: dvui.Rect.Physical = .{ .x = pointer.x + 12 * s, .y = pointer.y + 8 * s, .w = (size.w + 12) * s, .h = (size.h + 6) * s };
    box.fill(.all(4 * s), .{ .color = .{ .color = colors.titlebar.opacity(0.95) } });
    box.stroke(.all(4 * s), .{ .thickness = s, .color = .{ .color = colors.edge.opacity(0.6) } });
    dvui.renderText(.{ .font = font, .text = label, .rs = .{ .r = box, .s = s }, .p = .{ .x = box.x + 6 * s, .y = box.y + 3 * s }, .color = dvui.themeGet().color(.window, .text) }) catch {};
}
