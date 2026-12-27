const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const writing = @import("../writing.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("session.zig");
const sketch_select = @import("select.zig");
const canvas_select = @import("../canvas/select.zig");
const sketch_pick = @import("pick.zig");
const sketch_tools = @import("tools.zig");
const canvas_arrays = @import("../canvas/arrays.zig");
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// What a caption may be added to: the one selected point (on a side, a
/// circle or an arc), or the one selected side or curve (which
/// `addCaption` checks).
pub fn skCaptionFrom() ?skl.caption.From {
    const picks = sketch_select.skEffective(dvui.currentWindow().arena());
    if (picks.len != 1) return null;
    return switch (picks[0]) {
        .point => |r| .{ .point = r },
        .curve => |g| blk: {
            const it = sketch_session.skItem() orelse break :blk null;
            if (g >= it.sketch.geometry.items.len) break :blk null;
            break :blk switch (it.sketch.geometry.items[g].kind) {
                .segment, .circle, .arc => .{ .curve = g },
                else => null,
            };
        },
        else => null,
    };
}

/// The sketch view being edited, by ID.
fn skViewId() ?layout.model.ObjectId {
    const r = doc.sketch_edit orelse return null;
    if (r.space >= doc.state.model.spaces.items.len) return null;
    const sid = doc.state.model.sketches.items[r.sketch].id;
    for (doc.state.model.spaces.items[r.space].sketch_views.items) |v| {
        if (refId(v.sketch) == sid and doc.state.model.posOf(v).x == r.at.x and doc.state.model.posOf(v).y == r.at.y) return v.id;
    }
    return null;
}

/// Add caption: a leader from the selected point and a track of text held
/// to its end; the sketch is left, the cursor waiting in the track.
pub fn skAddCaption() void {
    const p = skCaptionFrom() orelse {
        app.tell("Add caption: select a point on a side or curve, or a side or curve. ");
        return;
    };
    const view = skViewId() orelse {
        app.tell("A caption needs the sketch placed on a canvas or panel: this one is only being defined. ");
        return;
    };
    const key = app.mergeKey(.{ "caption", view, std.meta.activeTag(p), doc.state.model.revision });
    const style = app.labelStyleIn(key) catch {
        app.tell("Add caption: no text style for it. ");
        return;
    };
    // A style just made is not set up until the next frame: the face's
    // pitch at the Label style's 3 mm caps meanwhile.
    const pitch = canvas_arrays.styleLinePitch(style) orelse canvas_arrays.styleLinePitch(null) orelse {
        app.tell("Add caption: no text style for it. ");
        return;
    };
    const cap = app.actM(key, .addCaption, .{ view, p, style, pitch, 30 }) catch |err| {
        app.tell(if (err == error.NotOnACurve) "A caption goes on a side, a circle or an arc, or a point on one. " else "The caption could not be added. ");
        return;
    };
    // Its text in the caption's style, with no paragraph style, so the
    // track's alignment (toward the leader) holds.
    if (doc.state.model.trackFlow(cap.parent, cap.region)) |fl| {
        const tid = style_props.defaultTemplate() catch null;
        if (tid) |t| _ = doc.hist.join(&doc.state.model, .setFlowStyle, .{ fl.id, style, @as(?layout.model.ParaId, null), @as(?layout.model.Leading, null), t }) catch {};
    }
    sketch_session.leaveSketch();
    doc.state.context = .{ .region = .{ .parent = cap.parent, .region = cap.region } };
    writing.put(.{ .parent = cap.parent, .region = cap.region, .index = 0 });
}

/// The Text tool's click (Mnemopyx, 2026-12-23: Hershey text in sketches):
/// a track of text held to the point clicked, `on` when there is one, else
/// one made at `p`; the sketch is left, the cursor waiting in the track.
pub fn skAddText(p: geom.Point, on: ?sketch_pick.SkPick) void {
    const view = skViewId() orelse {
        app.tell("Text goes in a sketch's own space. ");
        return;
    };
    const held: ?skl.PointRef = if (on) |x| switch (x) {
        .point => |r| r,
        else => null,
    } else null;
    const t = app.act(.addSketchText, .{ view, p, held, text_width }) catch {
        app.tell("The text could not be added. ");
        return;
    };
    sketch_tools.sk_tool = .none;
    sketch_session.leaveSketch();
    doc.state.context = .{ .region = .{ .parent = t.parent, .region = t.region } };
    writing.put(.{ .parent = t.parent, .region = t.region, .index = 0 });
    app.tell("Type the text; Esc when done. It is a note until it is inked: Ink in its properties, or the stroke tool. ");
}

/// How wide a new text's rows are, mm.
const text_width = 60;

/// The stroke tool's click at `q` (the space's frame) on a text: inked in
/// the current stroke style, or, inked in it already, its ink taken off.
/// False when no text of a sketch is there.
pub fn skInkTextAt(q: geom.Point) bool {
    const t = canvas_select.trackUnder(q) orelse return false;
    const r = doc.state.model.regionsIn(t.parent)[t.region];
    if (r.caption.obj() == null) return false;
    const cur = doc.state.model.currentStroke();
    const inked = !r.annotation and cur != null and refId(r.pen) == cur.?;
    app.act(.setTextInk, .{ r.id, !inked, ObjectId.none }) catch return true;
    app.tell(if (inked) "The text's ink taken off: a note again. " else "The text inked in the current stroke style. ");
    return true;
}

/// The Ink row of a track's properties: the pen its text is drawn with,
/// or, in a sketch, none (a note).
pub fn textInkProperties(parent: Parent, region: usize) void {
    const m = &doc.state.model;
    const r = m.regionsIn(parent)[region];
    // A use's copy follows its base.
    if (r.caption.obj()) |_| if (parent == .panel) return;
    const in_sketch = r.caption.obj() != null;
    if (!in_sketch and r.pen.obj() == null and m.stroke_styles.items.len == 0) return;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    app.propName(app.asElement("track.ink"));
    const a = dvui.currentWindow().arena();
    const pens = m.stroke_styles.items;
    // Before the first pen is made, one entry stands for it.
    const n = @max(pens.len, 1);
    const names = a.alloc([]const u8, 1 + n) catch return;
    names[0] = if (in_sketch) "None: annotation" else "The font's own pen";
    names[1] = "Pen (0.3 mm black)";
    var choice: usize = if (r.pen.obj() == null and !r.annotation and in_sketch) 1 else 0;
    for (pens, 1..) |st, k| {
        names[k] = m.nameOf(st);
        if (refId(r.pen) == st.id) choice = k;
    }
    if (!app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) return;
    if (choice == 0 and !in_sketch) return app.act(.clearTextPen, .{r.id}) catch {};
    app.act(.setTextInk, .{ r.id, choice != 0, if (choice > 0 and pens.len > 0) pens[choice - 1].id else ObjectId.none }) catch {};
}
