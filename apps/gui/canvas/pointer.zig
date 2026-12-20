const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const menus = @import("../menus.zig");
const spark = @import("../cursor.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const elements = @import("../elements.zig");
const i18n = @import("../i18n.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;
const canvas_select = @import("select.zig");
const app = @import("../main.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_draw = @import("../sketch/draw.zig");
const canvas_insets = @import("insets.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");

// The spark as the cursor --------------------------------------------------
//
// A point standing in for the pointer scintillates (see "Engagement
// points"). Where SDL can make an animated cursor, the spark is the
// cursor: its image holds the spark where the point is, off from the
// hotspot by the point's offset from the pointer, and the compositor plays
// it, so Graven draws nothing while it runs. Made afresh when the offset
// changes; otherwise (no animated cursors, a point too far for a cursor's
// image, or GRAVEN_DRAWN_SPARK set) the spark is drawn, redrawing the
// canvas 25 times a second.

var spark_cursor: ?*dvui.backend.c.SDL_Cursor = null;

/// One made before, to free once it is no longer the cursor.
var spark_old: ?*dvui.backend.c.SDL_Cursor = null;

var spark_key: u64 = 0;

/// Whether a spark cursor was asked for this frame.
var spark_wanted = false;

var spark_drawn_only: ?bool = null;

fn sparkColor(c: dvui.Color) spark.Color {
    return .{ .r = @as(f32, @floatFromInt(c.r)) / 255, .g = @as(f32, @floatFromInt(c.g)) / 255, .b = @as(f32, @floatFromInt(c.b)) / 255, .a = @as(f32, @floatFromInt(c.a)) / 255 };
}

/// Point `q` (device pixels) standing in for the pointer, as the cursor;
/// with `arrow`, the pointer's own arrow shows at the hotspot. Whether it
/// could be (else the caller draws the spark).
pub fn sparkCursor(q: dvui.Point.Physical, arrow: bool) bool {
    if (dvui.backend.kind != .sdl3) return false;
    if (spark_drawn_only == null) spark_drawn_only = platform.env("GRAVEN_DRAWN_SPARK") != null;
    if (spark_drawn_only.?) return false;
    const c = dvui.backend.c;
    const win = dvui.currentWindow();
    const m = win.mouse_pt;
    const ns = dvui.windowNaturalScale();
    // Cursor images are in the window's own (logical) pixels.
    const dx = @round((q.x - m.x) / ns);
    const dy = @round((q.y - m.y) / ns);
    const key = app.mergeKey(.{ @as(i32, @intFromFloat(dx)), @as(i32, @intFromFloat(dy)), arrow, @as(i32, @intFromFloat(@round(ns * 100))) });
    if (spark_cursor == null or key != spark_key) {
        const made = makeSpark(dx, dy, arrow, ns) orelse return false;
        if (spark_cursor) |old| {
            if (spark_old) |o| c.SDL_DestroyCursor(o);
            spark_old = old;
        }
        spark_cursor = made;
        spark_key = key;
    }
    spark_wanted = true;
    keepSpark();
    return true;
}

/// Makes the animated cursor for a spark `dx`, `dy` from the pointer.
fn makeSpark(dx: f32, dy: f32, arrow: bool, ns: f32) ?*dvui.backend.c.SDL_Cursor {
    const c = dvui.backend.c;
    const base: spark.Spec = .{
        .dx = dx,
        .dy = dy,
        .arrow = arrow,
        .a = sparkColor(app.colors.select),
        .b = sparkColor(app.colors.overflow),
        .ink = sparkColor(app.colors.ink),
        .paper = sparkColor(app.colors.paper),
    };
    const sz1 = spark.size(base) orelse return null;
    var hi = base;
    hi.scale = ns;
    const szh: ?spark.Size = if (ns > 1.01) spark.size(hi) else null;
    var infos: [spark.frames]c.SDL_CursorFrameInfo = undefined;
    var made: usize = 0;
    defer for (infos[0..made]) |f| c.SDL_DestroySurface(f.surface);
    for (0..spark.frames) |k| {
        const surf = sparkSurface(base, sz1, k) orelse return null;
        infos[k] = .{ .surface = surf, .duration = spark.frame_ms };
        made += 1;
        // At the screen's scale, where it is not 1.
        if (szh) |sh| if (sparkSurface(hi, sh, k)) |alt| {
            _ = c.SDL_AddSurfaceAlternateImage(surf, alt);
            c.SDL_DestroySurface(alt);
        };
    }
    return c.SDL_CreateAnimatedCursor(&infos, @intCast(made), @intCast(sz1.hot_x), @intCast(sz1.hot_y));
}

fn sparkSurface(sp: spark.Spec, sz: spark.Size, k: usize) ?*dvui.backend.c.SDL_Surface {
    const c = dvui.backend.c;
    const surf = c.SDL_CreateSurface(@intCast(sz.w), @intCast(sz.h), c.SDL_PIXELFORMAT_RGBA32) orelse return null;
    const a = dvui.currentWindow().arena();
    const buf = a.alloc(u8, sz.w * sz.h * 4) catch {
        c.SDL_DestroySurface(surf);
        return null;
    };
    spark.frame(sp, sz, k, buf);
    const pitch: usize = @intCast(surf.*.pitch);
    const dst: [*]u8 = @ptrCast(surf.*.pixels orelse {
        c.SDL_DestroySurface(surf);
        return null;
    });
    for (0..sz.h) |y| @memcpy(dst[y * pitch ..][0 .. sz.w * 4], buf[y * sz.w * 4 ..][0 .. sz.w * 4]);
    return surf;
}

/// Keeps the spark the cursor: DVUI sets the cursor only when the one asked
/// for changes, so it is asked for the one it set last (if that was "none",
/// a visible one first, then the spark again next frame).
fn keepSpark() void {
    const c = dvui.backend.c;
    const cur = spark_cursor orelse return;
    const back = dvui.currentWindow().backend.impl;
    if (back.cursor_last == .hidden) {
        dvui.cursorSet(.arrow);
        dvui.refresh(null, @src(), null);
        return;
    }
    dvui.cursorSet(back.cursor_last);
    if (c.SDL_GetCursor() != cur) _ = c.SDL_SetCursor(cur);
}

/// Once a frame, after drawing: a spark cursor not asked for this frame
/// gives way to DVUI's again, and one no longer the cursor is freed.
pub fn sparkFrameEnd() void {
    if (dvui.backend.kind != .sdl3) return;
    const c = dvui.backend.c;
    if (spark_old) |o| if (c.SDL_GetCursor() != o) {
        c.SDL_DestroyCursor(o);
        spark_old = null;
    };
    if (!spark_wanted) if (spark_cursor) |cur| {
        // DVUI puts its own back at the frame's end.
        dvui.currentWindow().backend.impl.cursor_last = .bad;
        if (spark_old) |o| c.SDL_DestroyCursor(o);
        spark_old = cur;
        spark_cursor = null;
        dvui.refresh(null, @src(), null);
    };
    spark_wanted = false;
}

/// A label beside canvas point `q` (device pixels): what a press there does.
pub fn annunciate(area: dvui.Rect.Physical, q: dvui.Point.Physical, text: []const u8) void {
    const font = dvui.Font.theme(.body).larger(-2);
    const ns = dvui.windowNaturalScale();
    var r = canvas_insets.annotationRect(area, .{ .x = q.x + 14 * ns, .y = q.y - 6 * ns }, font, 300);
    // Its text, its padding and its border.
    r.w = font.textSize(text).w + 2 * (app.annotation_pad + 2) + 8;
    dvui.labelNoFmt(@src(), text, .{}, .{
        .rect = r,
        .padding = .{ .x = app.annotation_pad + 2, .w = app.annotation_pad + 2, .y = app.annotation_pad, .h = app.annotation_pad },
        .background = true,
        .color_fill = .{ .color = app.colors.paper.opacity(0.92) },
        .color_text = .{ .color = app.colors.ink },
        .border = .all(1),
        .color_border = .{ .color = app.colors.select.opacity(0.6) },
        .corners = .all(3),
        .font = font,
        .id_extra = 71000,
    });
}

/// A point standing in for the pointer: a ring of short rays that turns,
/// in two colours that trade places, brightening and dimming quickly, so
/// the eye finds it at once (the interface's sign for it).
pub fn scintillate(q: dvui.Point.Physical, r: f32) void {
    canvas_tracks.animate();
    const t: f32 = @floatCast(@as(f64, @floatFromInt(@divTrunc(dvui.frameTimeNS(), std.time.ns_per_ms))) / 1000);
    const ns = dvui.windowNaturalScale();
    const glow = spark.glow(t);
    const rays = spark.rays;
    for (0..rays) |i| {
        const ang = @as(f32, @floatFromInt(i)) * 2 * std.math.pi / rays + spark.angle(t);
        const c = @cos(ang);
        const s_ = @sin(ang);
        const inner = r * 0.75;
        const outer = r * 1.55;
        const col = if (spark.firstColour(i, t)) app.colors.select else app.colors.overflow;
        dvui.Path.stroke(.{ .points = &.{ .{ .x = q.x + c * inner, .y = q.y + s_ * inner }, .{ .x = q.x + c * outer, .y = q.y + s_ * outer } } }, .{ .thickness = 2 * ns, .color = .{ .color = col.opacity(glow) } });
    }
    sketch_draw.skRing(q, r * 0.55, app.colors.select, 1.5 * ns);
    // The exact point.
    const l: f32 = r * 0.4;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = q.x - l, .y = q.y }, .{ .x = q.x + l, .y = q.y } } }, .{ .thickness = ns, .color = .{ .color = app.colors.ink } });
    dvui.Path.stroke(.{ .points = &.{ .{ .x = q.x, .y = q.y - l }, .{ .x = q.x, .y = q.y + l } } }, .{ .thickness = ns, .color = .{ .color = app.colors.ink } });
}

/// An action of mode `canvas.engage`: Tab locks onto the next engagement
/// point (Shift+Tab the one before), Esc lets go. Whether it was done.
pub fn engageAction(inv: keymap.Invocation) bool {
    switch (inv.action) {
        kact("canvas.engage.lock") => return canvas_select.engageLock(inv.arg == 1),
        kact("canvas.engage.release") => {
            if (doc.engage_lock == null) return false;
            doc.engage_lock = null;
            return true;
        },
        else => return false,
    }
}

// The drawn pointer -------------------------------------------------------
//
// Drawing and dragging, the system pointer is hidden over the canvas and a
// ring with a crosshair drawn in its place (the owner, 2026-11-30): what is
// drawn goes where a snap puts it, and how far that is from the pointer
// shows against the ring, whose edge is the pick radius.

pub var pointer_last_px: dvui.Point.Physical = .{};

/// How far from the pointer a click picks a point (logical pixels): the
/// sketch's hits and the canvas's engagement points, and the ring
/// pointer's radius.
pub const pick_radius: f32 = 10;

/// Whether the pointer over the canvas is drawn (read from what is under
/// way, not kept).
pub fn drawnPointerWanted() bool {
    // Layers first (the owner, 2026-12-01): a menu, a drop-down or a
    // floating pane over the canvas is above it, so under the pointer it
    // has the system pointer.
    if (!pointerOnThisLayer()) return false;
    // An open menu is the focus until dismissed: the system pointer shows
    // everywhere, the canvas too (`menus`).
    if (menus.open()) return false;
    // Selecting too (the owner, 2026-11-30): over the canvas the ring is
    // the pointer, unless a mark of its own stands in (a hand, a lock).
    return canvas_select.pointer_mark == null or doc.sketch_edit != null;
}

/// Whether the topmost layer (DVUI subwindow: the main window, a floating
/// pane, a menu, a drop-down, a dialog) under the pointer is the one being
/// drawn now. What is drawn in place of the system pointer is drawn only
/// on the layer that has the pointer; a layer above it keeps the system's.
fn pointerOnThisLayer() bool {
    const cw = dvui.currentWindow();
    return cw.subwindows.windowFor(cw.mouse_pt) == dvui.subwindowCurrentId();
}

/// The drawn pointer (`pickRing`) at the pointer, where it is over the canvas `area`.
pub fn drawPointer(area: dvui.Rect.Physical) void {
    if (!drawnPointerWanted()) return;
    const cw = dvui.currentWindow();
    const q = cw.mouse_pt;
    if (!area.contains(q)) return;
    // A pointer with a meaning of its own asked for this frame (resize
    // arrows, a move, text's I-beam) is left to show.
    if (cw.cursor_requested) |c| if (c != .arrow and c != .crosshair and c != .hidden) return;
    cw.cursor_requested = .hidden;
    pickRing(q);
}

/// The ring pointer centred on `q` (device pixels): a ghost ring whose
/// outer edge is the pick radius, so what it takes in is what a click
/// picks (and what is highlighted under it); a point or an edge is
/// centred in it by eye. A light crosshair inside, short of the centre.
/// Dark ink outlined in white, the inside faintly tinted. (The owner,
/// 2026-11-30, chose it over a plain ring and a ticked reticle.)
pub fn pickRing(q: dvui.Point.Physical) void {
    const ns = dvui.windowNaturalScale();
    const r = pick_radius * ns;
    var pts: [48]dvui.Point.Physical = undefined;
    for (&pts, 0..) |*p, k| {
        const t: f32 = @as(f32, @floatFromInt(k)) / pts.len * 2 * std.math.pi;
        p.* = .{ .x = q.x + (r - 0.5 * ns) * @cos(t), .y = q.y + (r - 0.5 * ns) * @sin(t) };
    }
    dvui.Path.fillConvex(.{ .points = &pts }, .{ .color = .{ .color = app.colors.select.opacity(0.06) } });
    // A thin white outline round the dark ring, as the other pointer
    // sprites have (the owner, 2026-12-01), so it shows on dark ink too.
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = 2.6 * ns, .color = .{ .color = dvui.Color.white }, .closed = true });
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = 1.2 * ns, .color = .{ .color = app.colors.ink.opacity(0.9) }, .closed = true });
    const lo = 2.5 * ns;
    const hi = r - 2 * ns;
    const c = app.colors.ink.opacity(0.4);
    const dirs = [_][2]f32{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 } };
    for (dirs) |d| dvui.Path.stroke(.{ .points = &.{ .{ .x = q.x + d[0] * lo, .y = q.y + d[1] * lo }, .{ .x = q.x + d[0] * hi, .y = q.y + d[1] * hi } } }, .{ .thickness = ns, .color = .{ .color = c } });
}

/// The hand or lock at the pointer, over the selection.
pub fn drawPointerMark() void {
    const pm = canvas_select.pointer_mark orelse return;
    const px = dvui.windowNaturalScale();
    const size: f32 = 22 * px;
    const r: dvui.Rect.Physical = .{ .x = pm.p.x - size / 2, .y = pm.p.y - size / 2, .w = size, .h = size };
    const ink = dvui.themeGet().color(.control, .text);
    switch (pm.mark) {
        .grab => icons.drawAt(.hand, r, ink, app.colors.paper),
        .grabbing => icons.drawAt(.hand_grabbing, r, ink, app.colors.paper),
        .locked => icons.drawAt(.lock, r, ink, app.colors.overflow.opacity(0.5)),
        .cursor => {},
    }
}

/// The selection: a translucent box over each selected container, and
/// the lone one's resize handles.
pub fn drawSelection(area: dvui.Rect.Physical) void {
    if (doc.selection.items.len == 0) return;
    const px = dvui.windowNaturalScale();
    const bds = dvui.currentWindow().arena().alloc(?Boundary, doc.selection.items.len) catch return;
    canvas_tracks.boundariesOfObjects(doc.selection.items, bds);
    for (doc.selection.items, bds) |id, maybe| {
        // A container whose boundary is not a plain rectangle (a panel
        // made from a sketch, line art, a figure's wrap): haloed along its
        // real path, not a box standing in for it.
        if (maybe) |bd| if (bd.asBox() == null) {
            canvas_tracks.haloPath(area, bd, app.colors.select);
            continue;
        };
        // A group: its members, each by its own boundary, not a box round
        // them all (the owner, 2026-12-01: nothing is bounded unasked).
        if (doc.state.model.group(id)) |grp| {
            drawGroupMembers(area, grp.members.items, 0);
            continue;
        }
        const b = canvas_select.containerBox(id) orelse continue;
        const r = doc.state.view.rect(area, b);
        r.fill(.square, .{ .color = .{ .color = app.colors.select.opacity(0.14) } });
        r.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = app.colors.select.opacity(0.7) } });
    }
    var hb: [8]canvas_select.Handle = undefined;
    for (hb[0..canvas_select.resizeHandles(&hb)]) |h| {
        const q = doc.state.view.toPx(area, h.at);
        const s: f32 = 4.5 * px;
        // A selection's drag points glow, set apart from the drawing.
        if (doc.canvas_eq == null and doc.track_cursor == null) canvas_tracks.haloPoint(q, s, app.colors.select);
        const grip: dvui.Rect.Physical = .{ .x = q.x - s, .y = q.y - s, .w = 2 * s, .h = 2 * s };
        grip.fill(.square, .{ .color = .{ .color = app.colors.paper } });
        grip.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = app.colors.select } });
    }
}

/// A chosen group's members shown chosen, each by its boundary (a
/// group within, by its members in turn).
pub fn drawGroupMembers(area: dvui.Rect.Physical, members: []const layout.model.ObjectId, depth: u32) void {
    if (depth > 16) return;
    const px = dvui.windowNaturalScale();
    const bds = dvui.currentWindow().arena().alloc(?Boundary, members.len) catch return;
    canvas_tracks.boundariesOfObjects(members, bds);
    for (members, bds) |mid, maybe| {
        if (doc.state.model.group(mid)) |g| {
            drawGroupMembers(area, g.members.items, depth + 1);
            continue;
        }
        if (maybe) |bd| if (bd.asBox() == null) {
            canvas_tracks.haloPath(area, bd, app.colors.select);
            continue;
        };
        const b = canvas_select.containerBox(mid) orelse continue;
        const r = doc.state.view.rect(area, b);
        r.fill(.square, .{ .color = .{ .color = app.colors.select.opacity(0.14) } });
        r.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = app.colors.select.opacity(0.7) } });
    }
}

/// The text track (one sized to a text style) whose segment `at` lies in,
/// in the shown space.
pub fn textTrackAt(at: geom.Point) ?struct { parent: Parent, region: usize } {
    for (0..doc.state.model.parentCount()) |pk| {
        const pi = doc.state.model.parentAt(pk);
        if (!app.shownIn(pi)) continue;
        const pl = app.placedOf(pi) orelse continue;
        const regions = doc.state.model.regionsIn(pi);
        for (pl.tracks) |t| {
            if (t.member >= regions.len or regions[t.member].style.obj() == null) continue;
            const loc = flow_view.trackLocal(pi, t, at);
            if (canvas_pick.contains(loc.b, loc.at)) return .{ .parent = pi, .region = t.member };
        }
    }
    return null;
}

/// A click with the Constrain tool: the first feature, then the second,
/// which opens the prompt.
pub fn constrainClick() void {
    const hit = doc.constrain_hover orelse return;
    if (doc.constrain_first) |first| {
        if (doc.constrain_batch != null and first.end.feature.vertical() != hit.end.feature.vertical()) {
            app.tell(if (first.end.feature.vertical()) "Pick a horizontal feature: a line, an edge, a top or bottom. " else "Pick a vertical feature: a line, an edge, a left or right. ");
            return;
        }
        if (constrain_measure) {
            constrain_measure = false;
            doc.constrain_first = null;
            doc.constrain_hover = null;
            doc.state.tool = .select;
            addMeasure(first.end, hit.end);
            return;
        }
        const value = constrain.measure(&doc.state.model, .{ .a = first.end, .b = hit.end }) orelse 0;
        const k = app.docUnits().perMm();
        doc.constrain_prompt = .{ .a = first.end, .b = hit.end, .value = @round(@abs(value) * k * 10) / 10, .side = if (value < 0) -1 else 1, .batch = doc.constrain_batch != null };
        doc.constrain_first = null;
        doc.constrain_hover = null;
        doc.state.tool = .select;
        return;
    }
    if (hit.end.object == .none) return;
    doc.constrain_batch = null;
    doc.constrain_first = hit;
}

/// The batch's constraints, one undo step: each object's feature kept
/// `mm` from `to` (each on its own side, as measured), or each gap between
/// neighbours `mm`.
fn applyBatch(to: ConstraintEnd, mm: f64) void {
    const cb = doc.constrain_batch orelse return;
    canvas_select.drag_count += 1;
    const key = app.mergeKey(.{ "constrain-batch", canvas_select.drag_count });
    var made: usize = 0;
    switch (cb.kind) {
        .edge => for (cb.ids[0..cb.n]) |id| {
            const a: ConstraintEnd = .{ .object = id, .feature = cb.feature };
            const measured = constrain.measure(&doc.state.model, .{ .a = a, .b = to }) orelse continue;
            _ = app.actM(key, .addConstraint, .{.{ .a = a, .b = to, .value = mm, .side = if (measured < 0) -1 else 1 }}) catch continue;
            made += 1;
        },
        // Neighbours in order: the next one's near edge `mm` past the
        // last one's far edge (down: below its bottom).
        .gap => for (1..cb.n) |k| {
            const prev = cb.ids[k - 1];
            const next = cb.ids[k];
            const c: layout.model.Constraint = if (cb.down)
                .{ .a = .{ .object = next, .feature = .top }, .b = .{ .object = prev, .feature = .bottom }, .value = mm, .side = -1 }
            else
                .{ .a = .{ .object = next, .feature = .left }, .b = .{ .object = prev, .feature = .right }, .value = mm, .side = 1 };
            _ = app.actM(key, .addConstraint, .{c}) catch continue;
            made += 1;
        },
    }
    const B = struct {
        var buf: [64]u8 = undefined;
    };
    app.tell(std.fmt.bufPrint(&B.buf, "{d} constraints made. ", .{made}) catch "");
}

/// The objects chosen for constraining (the selection, else the chosen
/// object), into `out`; how many.
fn chosenObjects(out: []layout.model.ObjectId) usize {
    var n: usize = 0;
    for (doc.selection.items) |id| {
        if (n == out.len) break;
        if (constrain.boxOf(&doc.state.model, id) == null) continue;
        out[n] = id;
        n += 1;
    }
    if (n == 0) if (canvas_levels.objectOfContext(doc.state.context)) |id| if (constrain.boxOf(&doc.state.model, id) != null) {
        out[0] = id;
        n = 1;
    };
    return n;
}

/// K on chosen objects: their pop-up (equal widths and heights, gaps,
/// edges to a feature picked next). Whether there were any.
pub fn openObjectsMenu() bool {
    var cb: @TypeOf(doc.constrain_batch.?) = .{};
    cb.n = chosenObjects(&cb.ids);
    if (cb.n == 0) return false;
    doc.constrain_batch = cb;
    constrain_objects_menu = true;
    const m = dvui.currentWindow().mouse_pt;
    const ns = dvui.windowNaturalScale();
    app.constrain_menu_from = .{ .x = m.x / ns, .y = m.y / ns, .w = 1, .h = 1 };
    app.constrain_menu_frame = dvui.frameTimeNS();
    dvui.refresh(null, @src(), null);
    return true;
}

/// The objects' pop-up is open.
pub var constrain_objects_menu = false;

pub fn closeObjectsMenu() void {
    constrain_objects_menu = false;
    app.closeConstrainMenu();
}

fn objectsMenuClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    closeObjectsMenu();
}

const objects_menu_ids = .{ "constrain-objects.equal-width", "constrain-objects.equal-height", "constrain-objects.gap", "constrain-objects.top", "constrain-objects.bottom", "constrain-objects.left", "constrain-objects.right", "constrain-objects.measure" };

/// The objects' pop-up: each choice with its key; those needing two or
/// more objects dimmed with one.
pub fn objectsMenu() void {
    if (!constrain_objects_menu) return;
    const cb = doc.constrain_batch orelse {
        constrain_objects_menu = false;
        return;
    };
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&constrain_objects_menu), .close = objectsMenuClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = app.constrain_menu_from, .style = .popup }, .{});
    defer fm.deinit();
    inline for (objects_menu_ids, 0..) |id, i| {
        const tag = app.uniqueTag(id);
        app.recordDrawn(tag, 0);
        const off = i < 3 and cb.n < 2;
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag, .margin = .all(1), .padding = .{ .x = 8, .w = 8, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            const ink = dvui.themeGet().color(.window, .text);
            dvui.labelNoFmt(@src(), comptime elements.get(id).label, .{}, .{ .padding = .all(0), .margin = .all(0), .expand = .horizontal, .color_text = if (off) .{ .color = ink.opacity(0.4) } else null });
            var kb: [24]u8 = undefined;
            if (keymap.shortcut(&kb, kmode("canvas.constrain-objects"), kact(id), 0)) |sc| dvui.labelNoFmt(@src(), sc, .{}, .{ .padding = .{ .x = 16 }, .margin = .all(0), .color_text = .{ .color = ink.opacity(0.55) } });
        }
        if (bw.clicked()) app.pushButtonEvent(tag, 0);
        bw.drawFocus();
        bw.deinit();
    }
}

/// Equal widths (or heights) for the chosen objects: one set of peers
/// (no member a reference; the owner, 2026-11-24), the first chosen
/// setting the starting size (2026-11-26), one undo step.
pub fn equalSizes(vertical: bool) void {
    const cb = doc.constrain_batch orelse return;
    closeObjectsMenu();
    doc.constrain_batch = null;
    if (cb.n < 2) {
        app.tell("Equal sizes need two or more objects chosen. ");
        return;
    }
    canvas_select.drag_count += 1;
    const key = app.mergeKey(.{ "constrain-equal", canvas_select.drag_count });
    _ = app.actM(key, .addEqualSet, .{ cb.ids[0..cb.n], vertical }) catch {
        app.tell("Those sizes could not be held equal. ");
        return;
    };
    app.tell(if (vertical) "Equal heights. " else "Equal widths. ");
}

/// Gaps between the chosen objects: in order across (or down, when they
/// are stacked), the value asked for, the first gap's as it is offered.
pub fn gapsPrompt() void {
    var cb = doc.constrain_batch orelse return;
    closeObjectsMenu();
    if (cb.n < 2) {
        doc.constrain_batch = null;
        app.tell("Gaps need two or more objects chosen. ");
        return;
    }
    // Stacked when they spread further down than across.
    var lo: geom.Point = .{ .x = std.math.inf(f64), .y = std.math.inf(f64) };
    var hi: geom.Point = .{ .x = -std.math.inf(f64), .y = -std.math.inf(f64) };
    for (cb.ids[0..cb.n]) |id| {
        const b = constrain.boxOf(&doc.state.model, id) orelse continue;
        const c: geom.Point = .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
        lo = .{ .x = @min(lo.x, c.x), .y = @min(lo.y, c.y) };
        hi = .{ .x = @max(hi.x, c.x), .y = @max(hi.y, c.y) };
    }
    cb.down = hi.y - lo.y > hi.x - lo.x;
    cb.kind = .gap;
    const Ctx = struct { down: bool };
    const order = struct {
        fn lt(cx: Ctx, x: layout.model.ObjectId, y: layout.model.ObjectId) bool {
            const bx = constrain.boxOf(&doc.state.model, x).?;
            const by = constrain.boxOf(&doc.state.model, y).?;
            return if (cx.down) bx.y1 > by.y1 else bx.x0 < by.x0;
        }
    }.lt;
    std.mem.sort(layout.model.ObjectId, cb.ids[0..cb.n], Ctx{ .down = cb.down }, order);
    doc.constrain_batch = cb;
    const b0 = constrain.boxOf(&doc.state.model, cb.ids[0]).?;
    const b1 = constrain.boxOf(&doc.state.model, cb.ids[1]).?;
    const gap = if (cb.down) b0.y0 - b1.y1 else b1.x0 - b0.x1;
    const k = app.docUnits().perMm();
    doc.constrain_prompt = .{ .a = .{ .object = cb.ids[1], .feature = if (cb.down) .top else .left }, .b = .{ .object = cb.ids[0], .feature = if (cb.down) .bottom else .right }, .value = @round(@abs(gap) * k * 10) / 10, .batch = true };
}

/// Each chosen object's `f` kept to a feature: the next click picks it.
pub fn edgesPick(f: Feature) void {
    var cb = doc.constrain_batch orelse return;
    closeObjectsMenu();
    cb.kind = .edge;
    cb.feature = f;
    doc.constrain_batch = cb;
    const id = cb.ids[0];
    const parent = constrain.parentOf(&doc.state.model, id) orelse return;
    const b = canvas_select.offsetBox(constrain.boxOf(&doc.state.model, id) orelse return, constrain.frameOffset(&doc.state.model, parent));
    const p0: geom.Point, const p1: geom.Point = switch (f) {
        .top => .{ .{ .x = b.x0, .y = b.y1 }, .{ .x = b.x1, .y = b.y1 } },
        .bottom => .{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 } },
        .left => .{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x0, .y = b.y1 } },
        else => .{ .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 } },
    };
    doc.state.tool = .constrain;
    doc.constrain_first = .{ .end = .{ .object = id, .feature = f }, .parent = parent, .p0 = p0, .p1 = p1 };
    app.tell(if (f.vertical()) "Click what their edges keep to: a horizontal line, an edge, a top or bottom. " else "Click what their edges keep to: a vertical line, an edge, a left or right. ");
}

/// A constraint just added that contradicts what holds is kept as a
/// reference dimension instead (in the same undo step): it shows what is
/// there, and moves nothing.
fn keepOrMeasure(key: u64, id: layout.model.ObjectId) void {
    const issues = constrain.check(&doc.state.model, doc.state.gpa) catch return;
    defer doc.state.gpa.free(issues);
    for (issues) |i| if (i.constraint == id and (i.kind == .conflict or i.kind == .inverted)) {
        _ = app.actM(key, .setConstraintDriving, .{ id, false, 0.0, 1.0 }) catch return;
        app.tell("That contradicts the constraints already there: kept as a reference dimension (in parentheses). ");
        return;
    };
}

/// A reference dimension made between two picks (M): what they measure,
/// shown, never driving.
fn addMeasure(a: ConstraintEnd, b: ConstraintEnd) void {
    const measured = constrain.measure(&doc.state.model, .{ .a = a, .b = b }) orelse {
        app.tell("Those two cannot be measured. ");
        return;
    };
    _ = app.act(.addConstraint, .{.{ .a = a, .b = b, .value = @abs(measured), .side = if (measured < 0) -1 else 1, .driving = false }}) catch {
        app.tell("That dimension could not be added. ");
        return;
    };
    app.tell("Reference dimension: it follows what it measures. ");
}

/// The Constrain tool's next two picks make a reference dimension.
pub var constrain_measure = false;

fn featureName(f: Feature) []const u8 {
    return i18n.text(featureNameUs(f));
}

fn featureNameUs(f: Feature) []const u8 {
    return switch (f) {
        .left => "left edge",
        .right => "right edge",
        .centre_x => "center",
        .origin_x => "origin",
        .bottom => "bottom edge",
        .top => "top edge",
        .centre_y => "middle",
        .origin_y => "origin",
        .baseline => "first baseline",
    };
}

pub fn isControlPoint(id: layout.model.ObjectId) bool {
    for (0..doc.state.model.parentCount()) |k| for (doc.state.model.regionsIn(doc.state.model.parentAt(k))) |r| for (r.path.items) |cp| if (cp.id == id) return true;
    return false;
}

/// An object's name, as the tree shows it, or "the panel"/"the canvas"
/// for a parent.
pub fn objectName(id: layout.model.ObjectId) []const u8 {
    const m = &doc.state.model;
    if (id == .none) return "the parent";
    for (m.spaces.items) |sp| {
        if (sp.id == id) return doc.state.model.nameOf(sp);
        for (sp.regions.items) |r| {
            if (r.id == id) return doc.state.model.nameOf(r);
            for (r.path.items, 0..) |cp, k| if (cp.id == id)
                return std.fmt.allocPrint(dvui.currentWindow().arena(), "{s} path point {d}", .{ doc.state.model.nameOf(r), k + 1 }) catch doc.state.model.nameOf(r);
        }
    }
    for (m.panels.items) |p| {
        if (p.id == id) return doc.state.model.nameOf(p);
        for (p.regions.items) |r| {
            if (r.id == id) return doc.state.model.nameOf(r);
            for (r.path.items, 0..) |cp, k| if (cp.id == id)
                return std.fmt.allocPrint(dvui.currentWindow().arena(), "{s} path point {d}", .{ doc.state.model.nameOf(r), k + 1 }) catch doc.state.model.nameOf(r);
        }
        for (p.art.items) |x| if (x.id == id) return x.name;
    }
    for (m.spaces.items) |s| {
        for (s.images.items) |im| if (im.id == id) return doc.state.model.nameOf(im);
        for (s.guides.items, 0..) |g, k| if (g.id == id) return if (doc.state.model.nameOf(g).len > 0) doc.state.model.nameOf(g) else std.fmt.allocPrint(dvui.currentWindow().arena(), "construction line {d}", .{k + 1}) catch "a construction line";
        for (s.figure_places.items) |fp| if (fp.id == id) return doc.state.model.nameOf(fp);
    }
    return "(removed)";
}

/// "the right edge of Panel 1", or of "itself" when it is `self`.
pub fn endText(buf: []u8, end: ConstraintEnd, self: ?layout.model.ObjectId) []const u8 {
    if (end.object == .none) return std.fmt.bufPrint(buf, "the parent's {s}", .{featureName(end.feature)}) catch "";
    if (self != null and end.object == self.?) return std.fmt.bufPrint(buf, "its {s}", .{featureName(end.feature)}) catch "";
    return std.fmt.bufPrint(buf, "{s}'s {s}", .{ objectName(end.object), featureName(end.feature) }) catch "";
}

/// The prompt after the second pick: the relation, and its value.
pub fn constrainPromptWindow() void {
    const saved_group = app.pushGroup("dialog.constrain");
    defer app.popGroup(saved_group);
    const pr = &(doc.constrain_prompt orelse return);
    const c = app.region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 470;
    const h: f32 = 215;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + 40, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, app.overlayOptions(13));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), "Constrain", .{}, .{ .font = dvui.Font.theme(.heading) });
    var b1: [120]u8 = undefined;
    var b2: [120]u8 = undefined;
    if (pr.batch) if (doc.constrain_batch) |cb| {
        if (cb.kind == .gap)
            dvui.label(@src(), "The {d} gaps between {d} objects, {s}", .{ cb.n - 1, cb.n, if (cb.down) "down" else "across" }, .{ .font = dvui.Font.theme(.body).larger(-1), .margin = .{ .y = 4 } })
        else
            dvui.label(@src(), "Each of {d} objects' {s}, against {s}", .{ cb.n, featureName(cb.feature), endText(&b2, pr.b, null) }, .{ .font = dvui.Font.theme(.body).larger(-1), .margin = .{ .y = 4 } });
    } else dvui.label(@src(), "{s}, against {s}", .{ endText(&b1, pr.a, null), endText(&b2, pr.b, pr.a.object) }, .{ .font = dvui.Font.theme(.body).larger(-1), .margin = .{ .y = 4 } });
    var go = false;
    var cancel = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => go = true,
            kact("dialog.cancel") => cancel = true,
            else => continue,
        }
        e.handle(@src(), fw.data());
    }
    const two_objects = pr.b.object != pr.a.object;
    if (!pr.batch) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        defer row.deinit();
        app.propName("Relation");
        const names = [_][]const u8{ "Distance between them", "Size difference" };
        var choice: usize = if (pr.equal) 1 else 0;
        if (app.tdropdown(@src(), names[0..if (two_objects) 2 else 1], .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) {
            pr.equal = choice == 1;
            const k = app.docUnits().perMm();
            const measured = constrain.measure(&doc.state.model, .{ .kind = if (pr.equal) .equal_size else .offset, .a = pr.a, .b = pr.b }) orelse 0;
            pr.value = if (pr.equal) 0 else @round(@abs(measured) * k * 10) / 10;
            pr.side = if (measured < 0) -1 else 1;
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        var nb: [32]u8 = undefined;
        app.prop_plain = true;
        app.propName(std.fmt.bufPrint(&nb, "Value, {s}", .{app.docUnits().symbol()}) catch "Value");
        var twd: dvui.WidgetData = undefined;
        const te = dvui.textEntryNumber(@src(), f64, .{ .value = &pr.value, .min = 0, .max = 100000 }, .{ .expand = .horizontal, .data_out = &twd });
        if (pr.new) {
            dvui.focusSubwindow(fw.data().id, null);
            dvui.focusWidget(twd.id, fw.data().id, null);
            pr.new = false;
        }
        if (te.enter_pressed) go = true;
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer row.deinit();
        app.keyButton(@src(), "cancel", 0, .{});
        app.keyButton(@src(), "apply", 0, .{});
        // Its buttons as Enter and Esc: the answer pressed.
        if (app.dialogAnswered(kact("dialog.confirm"))) go = true;
        if (app.dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (cancel) {
        doc.constrain_prompt = null;
        doc.constrain_batch = null;
        dvui.refresh(null, @src(), null);
        return;
    }
    if (!go) return;
    const value_mm = pr.value / app.docUnits().perMm();
    if (pr.batch) {
        applyBatch(pr.b, @abs(value_mm));
        doc.constrain_prompt = null;
        doc.constrain_batch = null;
        // The keyboard back on the canvas (the prompt's window had it).
        const main_sw = dvui.currentWindow().data().id;
        dvui.focusSubwindow(main_sw, null);
        if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, main_sw, null);
        dvui.refresh(null, @src(), null);
        return;
    }
    canvas_select.drag_count += 1;
    const add_key = app.mergeKey(.{ "constrain-add", canvas_select.drag_count });
    if (app.actM(add_key, .addConstraint, .{.{ .kind = if (pr.equal) .equal_size else .offset, .a = pr.a, .b = pr.b, .value = @abs(value_mm), .side = pr.side }})) |new_id| {
        keepOrMeasure(add_key, new_id);
    } else |_| {
        app.tell("That constraint could not be added. ");
    }
    doc.constrain_prompt = null;
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    dvui.refresh(null, @src(), null);
}
