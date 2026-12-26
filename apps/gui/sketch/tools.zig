//! The sketch editor's drawing tools, by name: shared by the editor
//! (main.zig) and its keys (keymap.zig), whose bindings name a tool as the
//! argument of `sketch.tool.*`.
const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;
const canvas_theme = @import("../canvas/theme.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const sketch_session = @import("session.zig");
const sketch_ink = @import("ink.zig");
const sketch_run = @import("run.zig");
const kit = @import("graven_tools");
const canvas_transform = @import("../canvas/transform.zig");
const figure_tol = layout.model.figure_tolerance;

pub const SkTool = enum { none, point, segment, polyline, bezier, arc_centre, arc_3pt, arc_tangent, ellipse_arc, circle, circle_2pt, circle_3pt, circle_tangent, ellipse_centre, ellipse_axis, line, ray, polar_grid, rect_array, polygon, tessellate, dial, rect_corners, rect_centre, round_rect_centre, round_rect_corners, slot, arc_slot, arc_slot_flat, fillet, chamfer, trim, extend, split, mirror, radial, offset, draw_mirror, draw_radial, draw_offset, text };

/// The geometry buttons, in order, and each one's sub-options (its tools),
/// the first its default. A button remembers the sub-option last used.
pub const SkGeo = enum { point, line, polyline, arc, circle, polygon, array, tessellate, dial, round_rect, slot, fillet, modify, copy, as_drawn, text };

pub const sk_geo_tools = [_][]const SkTool{ &.{.point}, &.{ .segment, .ray, .line }, &.{ .polyline, .bezier }, &.{ .arc_centre, .arc_3pt, .arc_tangent, .ellipse_arc }, &.{ .circle, .circle_2pt, .circle_3pt, .circle_tangent, .ellipse_centre, .ellipse_axis }, &.{.polygon}, &.{ .polar_grid, .rect_array }, &.{.tessellate}, &.{.dial}, &.{ .rect_corners, .rect_centre, .round_rect_centre, .round_rect_corners }, &.{ .slot, .arc_slot, .arc_slot_flat }, &.{ .fillet, .chamfer }, &.{ .trim, .extend, .split }, &.{ .mirror, .radial, .offset }, &.{ .draw_mirror, .draw_radial, .draw_offset }, &.{.text} };

pub var sk_geo_last = [_]SkTool{ .point, .segment, .polyline, .arc_centre, .circle, .polygon, .polar_grid, .tessellate, .dial, .rect_corners, .slot, .fillet, .trim, .mirror, .draw_offset, .text };

/// What the tools are set to: counts and kinds, kept until changed.
pub var options: kit.Options = .{};

/// "As you draw" (Mnemopyx, 2026-12-23): which linked copies every
/// drawing tool makes as it draws, and how. Not tools of their own:
/// choosing one switches it, the drawing tool staying on.
pub var as_drawn: struct {
    mirror: bool = false,
    radial: bool = false,
    offset: bool = false,
    /// The line reflected across and the point turned about, in the
    /// sketch being edited: its upright axis and its origin when null.
    line: ?skl.GeomId = null,
    centre: ?skl.PointRef = null,
    /// The parallels' distance (mm), and their side: left of what is
    /// drawn, inside when it closes; or the other; or both.
    distance: f64 = 5,
    other_side: bool = false,
    both: bool = false,

    pub fn any(w: @This()) bool {
        return w.mirror or w.radial or w.offset;
    }

    pub fn axis(w: @This(), s: *const skl.Sketch) skl.GeomId {
        if (w.line) |l| if (skl.symmetry.canReflect(s, l)) return l;
        return 2;
    }

    pub fn about(w: @This(), s: *const skl.Sketch) skl.PointRef {
        if (w.centre) |c| if (c.geom < s.geometry.items.len and !s.geometry.items[c.geom].removed) return c;
        return .{ .geom = 0, .role = .point };
    }

    /// The copies turned and reflected, when any are.
    pub fn symmetry(w: @This(), s: *const skl.Sketch) ?skl.symmetry.Spec {
        if (!w.mirror and !w.radial) return null;
        return .{ .centre = if (w.radial) w.about(s) else null, .line = if (w.mirror) w.axis(s) else null, .copies = if (w.radial) options.around else 1, .mirrored = w.mirror };
    }
} = .{};

/// Whether "As you draw" variant `t` is on; null for a tool of its own.
pub fn skAsDrawnOn(t: SkTool) ?bool {
    return switch (t) {
        .draw_mirror => as_drawn.mirror,
        .draw_radial => as_drawn.radial,
        .draw_offset => as_drawn.offset,
        else => null,
    };
}

fn skToggleAsDrawn(t: SkTool) void {
    const on = !skAsDrawnOn(t).?;
    switch (t) {
        .draw_mirror => as_drawn.mirror = on,
        .draw_radial => as_drawn.radial = on,
        else => as_drawn.offset = on,
    }
    // What is chosen is what it is about.
    if (on and t != .draw_offset) _ = skAsDrawnTake();
    sketch_session.tellKept(switch (t) {
        .draw_mirror => if (on) "Mirror as you draw: on. What you draw is reflected across the lit line. " else "Mirror as you draw: off. ",
        .draw_radial => if (on) "Radial symmetry as you draw: on. What you draw is repeated round the lit point. " else "Radial symmetry as you draw: off. ",
        else => if (on) "Offset as you draw: on. What you draw gets its parallels; one too tight for a turn shows in red. " else "Offset as you draw: off. ",
    });
}

/// The line or point chosen made the axis or the centre of what is on.
pub fn skAsDrawnTake() bool {
    const it = sketch_session.skItem() orelse return false;
    if (doc.sk_sel.items.len != 1) return false;
    switch (doc.sk_sel.items[0]) {
        .curve => |g| if (as_drawn.mirror and skl.symmetry.canReflect(it.sketch, g)) {
            as_drawn.line = g;
            return true;
        },
        .point => |r| if (as_drawn.radial) {
            as_drawn.centre = r;
            return true;
        },
        else => {},
    }
    return false;
}

/// A geometry tool's icon (the click-point rule: its clicks hot).
pub fn skToolIcon(t: SkTool) icons.GIcon {
    return switch (t) {
        .point => .tool_point,
        .segment => .tool_segment,
        .ray => .tool_ray,
        .line => .tool_line,
        .polyline => .tool_polyline,
        .bezier => .tool_bezier,
        .arc_centre => .tool_arc_centre,
        .arc_3pt => .tool_arc_3pt,
        .circle => .tool_circle_centre,
        .circle_3pt => .tool_circle_3pt,
        .circle_2pt => .tool_circle_2pt,
        .circle_tangent => .tool_circle_tangent,
        .arc_tangent => .tool_arc_tangent,
        .ellipse_centre => .tool_ellipse_centre,
        .ellipse_axis => .tool_ellipse_axis,
        .ellipse_arc => .tool_ellipse_arc,
        .polygon => .tool_polygon,
        .polar_grid => .tool_polar_grid,
        .rect_array => .tool_rect_array,
        .tessellate => .tool_tessellate,
        .dial => .tool_dial,
        .rect_corners => .tool_rect_corners,
        .rect_centre => .tool_rect_centre,
        .round_rect_centre => .roundrect_centre,
        .round_rect_corners => .roundrect_corners,
        .slot => .tool_slot,
        .arc_slot => .tool_arc_slot,
        .arc_slot_flat => .tool_arc_slot_flat,
        .fillet => .tool_fillet,
        .chamfer => .tool_chamfer,
        .trim => .tool_trim,
        .extend => .tool_extend,
        .split => .tool_split,
        .mirror => .tool_mirror,
        .radial => .tool_radial,
        .offset => .tool_offset,
        .draw_mirror => .draw_mirror,
        .draw_radial => .draw_radial,
        .draw_offset => .draw_offset,
        .text => .tool_text,
        else => .geo_point,
    };
}

/// The geometry button tool `t` belongs to.
pub fn skGeoOf(t: SkTool) ?SkGeo {
    for (sk_geo_tools, 0..) |tools, g| for (tools) |x| {
        if (x == t) return @fromBackingInt(@intCast(g));
    };
    return null;
}

/// Whether tool `t` can be chosen now: rays and lines are construction
/// geometry only.
pub fn skToolAllowed(t: SkTool) bool {
    return (t != .ray and t != .line) or sk_construction;
}

/// Chooses tool `t` (remembered for its button), starting it afresh.
pub fn skChooseTool(t: SkTool) void {
    if (!skToolAllowed(t)) return;
    if (skAsDrawnOn(t) != null) {
        sk_geo_last[@backingInt(SkGeo.as_drawn)] = t;
        return skToggleAsDrawn(t);
    }
    // An area tool starts at the face under the pointer.
    if (t == .tessellate and sk_tool != .tessellate) sketch_ink.sk_area_level = 0;
    sk_tool = t;
    sketch_run.chose(t);
    sketch_ink.sk_ink_tool = .none;
    doc.sk_lock = null;
    sk_xf = false;
    if (skGeoOf(t)) |g| sk_geo_last[@backingInt(g)] = t;
    // Selection first: closed paths chosen are tessellated at once.
    if (t == .tessellate) sketch_ink.skTessellateSelection();
}

/// A digit: the variant of the tool that is on, before its first click (a
/// polygon's sides, a tessellation's tile's, else its place in its button's
/// strip). Digits chose the buttons until all tools went under G
/// (Mnemopyx, 2026-12-25).
pub fn skVariant(n: u8) void {
    const g = skGeoOf(sk_tool) orelse return app.tell("The geometry tools start with G: G C a circle, G L a line. ");
    if (sketch_run.clicks().len > 0) return app.tell("A digit chooses the tool's variant before its first click. ");
    if (g == .polygon or g == .tessellate) return skSides(g, n);
    const tools = sk_geo_tools[@backingInt(g)];
    if (n < 1 or n > tools.len or tools.len == 1) return app.tell("This tool has no variant with that number. ");
    if (!skToolAllowed(tools[n - 1])) return app.tell("Rays and lines without end are construction only: G N first. ");
    skChooseTool(tools[n - 1]);
}

/// The polygon tool with `n` sides, or the tessellate tool with tiles of
/// `n`, chosen when it is not on.
pub fn skSides(g: SkGeo, n: i32) void {
    const polygon = g == .polygon;
    if (if (polygon) n < 3 or n > 8 else std.mem.indexOfScalar(i32, &.{ 3, 4, 6 }, n) == null)
        return app.tell(if (polygon) "A polygon's digit is its sides, 3 to 8. " else "A tessellation's digit is its tile's sides: 3, 4 or 6. ");
    if (polygon) options.sides = @intCast(n) else options.tile = @intCast(n);
    const t: SkTool = if (polygon) .polygon else .tessellate;
    if (sk_tool != t) skChooseTool(t);
}

/// M: the active button's next sub-option it allows.
pub fn skCycleTool() void {
    const g = skGeoOf(sk_tool) orelse return;
    const tools = sk_geo_tools[@backingInt(g)];
    var k: usize = for (tools, 0..) |x, i| {
        if (x == sk_tool) break i;
    } else 0;
    for (0..tools.len) |_| {
        k = (k + 1) % tools.len;
        if (skToolAllowed(tools[k])) return skChooseTool(tools[k]);
    }
}

/// The geometry selected that has a construction tag to show or change
/// (`skl.composite.tagOf`): curves, and the curves of objects chosen.
fn skTagged(s: *const skl.Sketch, a: std.mem.Allocator) []skl.GeomId {
    var out: std.ArrayList(skl.GeomId) = .empty;
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |g| g,
            .piece => |f| f.geom,
            .point, .constraint, .crossing, .wire => continue,
        };
        if (skl.composite.tagOf(s, g) == null) continue;
        if (std.mem.indexOfScalar(skl.GeomId, out.items, g) != null) continue;
        out.append(a, g) catch break;
    }
    return out.items;
}

/// What the construction key shows (the owner, 2026-12-02: as FreeCAD's
/// toggle): with geometry selected, its tag (`.mixed` when it differs);
/// with none, the tag new geometry gets. Read from the selection each
/// time, never kept.
const SkTagShown = enum { profile, construction, mixed };

pub fn skConstructionShown() SkTagShown {
    const default: SkTagShown = if (sk_construction) .construction else .profile;
    const it = sketch_session.skItem() orelse return default;
    const gs = skTagged(it.sketch, dvui.currentWindow().arena());
    if (gs.len == 0) return default;
    var any_on = false;
    var any_off = false;
    for (gs) |g| {
        if (it.sketch.geometry.items[g].construction) any_on = true else any_off = true;
    }
    return if (any_on and any_off) .mixed else if (any_on) .construction else .profile;
}

/// The construction key (G): with geometry selected, its tag changed
/// (mixed: all made construction), the default for new geometry left as
/// it is; with none, the default for new geometry toggled.
pub fn skToggleConstruction() void {
    if (sketch_session.skItem()) |it| {
        const gs = skTagged(it.sketch, dvui.currentWindow().arena());
        if (gs.len > 0) {
            const on = skConstructionShown() != .construction;
            if (sketch_session.skEdit(.{ .construction = .{ .gs = gs, .on = on } }) != null)
                app.tell(if (on) "Made construction: it guides, never output. " else "Made profile geometry: it is drawn and output. ");
            return;
        }
    }
    skSetConstruction(!sk_construction);
    app.tell(if (sk_construction) "New geometry is construction (G N again: profile). " else "New geometry is profile geometry (G N again: construction). ");
}

/// Sets construction geometry on or off for new geometry; off, a ray or
/// line tool falls back to the segment.
fn skSetConstruction(on: bool) void {
    sk_construction = on;
    if (!on and (sk_tool == .ray or sk_tool == .line)) skChooseTool(.segment);
    if (!on) sk_geo_last[@backingInt(SkGeo.line)] = .segment;
}

pub var sk_tool: SkTool = .none;

/// The Transform tool in the sketch editor (Q): a drag rotates, skews or
/// scales the chosen object about its origin (M switches), as on the
/// canvas; a click with nothing chosen chooses.
pub var sk_xf = false;

pub fn skToggleTransform() void {
    sk_xf = !sk_xf;
    if (sk_xf) {
        sk_tool = .none;
        sketch_ink.sk_ink_tool = .none;
        if (canvas_transform.xfTarget() == null) app.tell("Transform: choose an object first (a click on it). ");
    }
}

/// New geometry is construction geometry.
pub var sk_construction = false;

/// A sketch tool's label (its element, `sketch.tool.<name>`).
pub fn skToolName(t: SkTool) []const u8 {
    return switch (t) {
        inline else => |x| ui_labels.get("sketch.tool." ++ comptime title_bar.kebabName(@tagName(x))),
    };
}

/// A sketch tool's element id's last part.
pub fn skToolId(t: SkTool) []const u8 {
    return switch (t) {
        inline else => |x| comptime title_bar.kebabName(@tagName(x)),
    };
}
