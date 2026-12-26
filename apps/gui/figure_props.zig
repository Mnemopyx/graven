const std = @import("std");
const signals = @import("signals.zig");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const canvas_images = @import("canvas/images.zig");
const skl = layout.model.sketch_;
const icons = @import("icons.zig");
const canvas_theme = @import("canvas/theme.zig");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("fields.zig");
const elements = @import("elements.zig");
const ui_labels = @import("labels.zig");
const i18n = @import("i18n.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const ref_planes = @import("view3d/ref_planes.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const doc = @import("doc.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const SkTool = @import("sketch/tools.zig").SkTool;
const app = @import("main.zig");
const files = @import("files.zig");
const sheet_edit = @import("sheet/edit.zig");
const canvas_colours = @import("canvas/colours.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_paint = @import("canvas/paint.zig");
const figure_tol = layout.model.figure_tolerance;

/// The document's image files: how many, and Import image.
pub fn imageFilesProperties() void {
    const saved_group = app.pushGroup("images");
    defer app.popGroup(saved_group);
    app.propText("Images", "{d}", .{doc.state.model.image_files.items.len}, 1);
    app.keyButton(@src(), "import-image", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// An image file's properties: its name, file, pixels, and the fill
/// styles painting with it.
pub fn imageFileProperties(index: usize) void {
    const saved_group = app.pushGroup("image-file");
    defer app.popGroup(saved_group);
    if (index >= doc.state.model.image_files.items.len) return;
    const f = doc.state.model.image_files.items[index].*;
    app.propText("Name", "{s}", .{f.name}, 1);
    if (f.source.len > 0) app.propText("From", "{s}", .{f.source}, 2);
    app.propText("Pixels", "{d} × {d}", .{ f.px_w, f.px_h }, 3);
    var uses: usize = 0;
    for (doc.state.model.fill_styles.items) |st| if (st.pattern == .image and st.pattern.image.image == f.id) {
        uses += 1;
    };
    app.propText("Fill styles", "{d}", .{uses}, 4);
    canvas_images.fileProperties(f.data, f.format, 100);
}

pub fn figuresProperties() void {
    const saved_group = app.pushGroup("figures");
    defer app.popGroup(saved_group);
    app.propText("Figures", "{d}", .{doc.state.model.figures.items.len}, 1);
    app.keyButton(@src(), "import-svg", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A figure's properties: its name, where it came from, its size and
/// paths, a drawing of its ink; Remove figure.
pub fn figureProperties(index: usize) void {
    const saved_group = app.pushGroup("figure");
    defer app.popGroup(saved_group);
    if (index >= doc.state.model.figures.items.len) return;
    const f = doc.state.model.figures.items[index].*;
    if (app.textProp("Name", doc.state.model.nameOf(f), 1)) |v| app.act(.renameFigure, .{ index, v }) catch {};
    if (f.source.len > 0) app.propText("From", "{s}", .{f.source}, 2);
    // A drawing over a sketch: its ink follows the sketch, never a file.
    const over = doc.state.model.sketchIndex(layout.model.refId(f.sketch));
    if (over) |ski| app.propText("Drawing over", "{s}", .{doc.state.model.nameOf(doc.state.model.sketches.items[ski])}, 7);
    const ink = figureInk(index) orelse return;
    const b = layout.figure.inkBounds(ink);
    if (b.isEmpty()) app.propText("Size", "{s}", .{"no ink"}, 3) else app.propText("Size", "{d:.2} × {d:.2} mm", .{ b.width(), b.height() }, 3);
    var strokes: usize = 0;
    for (f.paths) |p| {
        if (p.stroke != null) strokes += 1;
    }
    app.propText("Paths", "{d} ({d} stroked)", .{ f.paths.len, strokes }, 4);
    const uses = doc.state.model.figureUses(index);
    app.propText("Placed", "{d} {s}", .{ uses, if (uses == 1) "time" else "times" }, 6);
    // The ink, fitted into a box the pane's width.
    {
        var box = dvui.box(@src(), .{}, .{ .expand = .horizontal, .min_size_content = .{ .w = 120, .h = 220 }, .margin = .{ .y = 8 }, .background = true, .color_fill = .{ .color = canvas_colours.now.page }, .border = .all(1), .id_extra = 5 });
        defer box.deinit();
        drawInk(box.data().contentRectScale().r, index, ink, b);
    }
    if (over == null) app.keyButton(@src(), "replace-from-svg", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "remove-figure", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// An SVG drawing read, for a new figure or one there is.
const Drawing = struct {
    what: What,

    const What = union(enum) {
        /// The new figure made the context, and named in a sheet's cell.
        new: ?sheet_edit.NamingCell,
        replace: layout.model.ObjectId,
    };
    pub const Got = layout.svg.Result;

    pub fn read(_: *Drawing, j: *files.Job) !Got {
        const bytes = try j.bytes(64 << 20);
        try j.t.at("reading an SVG drawing");
        const r = layout.svg.parse(j.a, bytes) catch return j.refuse("That file is not an SVG drawing. ");
        if (r.paths.len == 0) return j.refuse("That drawing has no shapes Graven reads yet. ");
        return r;
    }

    pub fn give(w: *Drawing, j: *files.Job, r: Got) void {
        switch (w.what) {
            .new => |cell| add(j, r, cell),
            .replace => |id| {
                const i = doc.state.model.figureIndex(id) orelse return app.tell("The figure to replace has been removed. ");
                app.act(.replaceFigure, .{ i, r.paths, j.base() }) catch return app.tell("The figure was not replaced. ");
                app.tell("Replaced: every placement follows. ");
            },
        }
    }

    fn add(j: *files.Job, r: Got, cell: ?sheet_edit.NamingCell) void {
        var nb: [96]u8 = undefined;
        const name = doc.state.model.freshOrSame(&nb, .figures, j.stem(), "Figure");
        const i = app.act(.addFigure, .{ name, r.paths, j.base() }) catch return app.tell("The figure was not added. ");
        doc.state.context = .{ .figure_def = i };
        const rep = r.report;
        const sb = &app.import_status_buf;
        doc.state.status = if (rep.skipped() + rep.gradients + rep.dashes == 0)
            std.fmt.bufPrint(sb, "Imported {d} shapes as figure {s}. ", .{ rep.shapes, name }) catch "Imported. "
        else
            std.fmt.bufPrint(sb, "Imported {d} shapes as figure {s}; not read yet: {d} text, {d} use, {d} images, {d} clipped or masked, {d} gradients (painted black), {d} dashed (drawn solid). ", .{ rep.shapes, name, rep.text, rep.uses, rep.images, rep.clips, rep.gradients, rep.dashes }) catch "Imported, with parts not read yet. ";
        if (cell) |c| c.name(j.path, doc.state.model.nameOf(doc.state.model.figures.items[i]));
    }
};

/// Replace from SVG: the file's drawing becomes the chosen figure's, and
/// every placement of it follows.
pub fn replaceFigureFrom(path: []const u8) void {
    const index = switch (doc.state.context) {
        .figure_def => |i| i,
        else => return,
    };
    files.read(Drawing, path, .{ .what = .{ .replace = doc.state.model.figures.items[index].id } });
}

/// A figure's ink, kept until the figure changes.
var figure_ink: struct {
    arena: ?std.heap.ArenaAllocator = null,
    of: layout.model.ObjectId = .none,
    turn: u64 = 0,
    shapes: []const layout.art.Shape = &.{},
    regions: []const geom.fill.Region = &.{},
} = .{};

fn figureInk(index: usize) ?[]const layout.art.Shape {
    if (index >= doc.state.model.figures.items.len) return null;
    const fi = &figure_ink;
    const id = doc.state.model.figures.items[index].id;
    if (fi.of == id and fi.arena != null and !signals.changed(id, fi.turn)) return fi.shapes;
    if (fi.arena) |*ar| ar.deinit();
    fi.arena = .init(doc.state.gpa);
    const a = fi.arena.?.allocator();
    fi.of = id;
    fi.turn = signals.turn();
    fi.shapes = layout.figure.ink(a, doc.state.model.figures.items[index].*, figure_tol) catch &.{};
    const regions = a.alloc(geom.fill.Region, fi.shapes.len) catch return fi.shapes;
    for (fi.shapes, regions) |sh, *r| {
        const lines = a.alloc([]const geom.Point, sh.outline.wires.len) catch return fi.shapes;
        for (sh.outline.wires, lines) |c, *l| {
            var pts: std.ArrayList(geom.Point) = .empty;
            for (c.segments) |seg| app.flatten(a, &pts, seg, figure_tol) catch {};
            l.* = pts.items;
        }
        r.* = geom.fill.nonzero(a, lines, figure_tol * 0.1) catch .{ .loops = &.{}, .triangles = &.{} };
    }
    fi.regions = regions;
    return fi.shapes;
}

/// Figure `id` made the context: chosen in the Browser, its node shown.
pub fn showFigure(id: layout.model.ObjectId) void {
    const fi = doc.state.model.figureIndex(id) orelse {
        app.tell("Its figure has been removed. ");
        return;
    };
    doc.selection.clearRetainingCapacity();
    doc.state.context = .{ .figure_def = fi };
}

/// Draws figure `index`'s ink (`shapes`, bounds `b`) fitted into `r`.
fn drawInk(r: dvui.Rect.Physical, index: usize, shapes: []const layout.art.Shape, b: geom.Box) void {
    _ = index;
    if (b.isEmpty() or !(b.width() > 0 or b.height() > 0)) return;
    const pad: f64 = 8 * dvui.windowNaturalScale();
    const sx = (@as(f64, r.w) - 2 * pad) / @max(b.width(), 1e-9);
    const sy = (@as(f64, r.h) - 2 * pad) / @max(b.height(), 1e-9);
    const s = @max(0, @min(sx, sy));
    const ox = @as(f64, r.x) + (@as(f64, r.w) - b.width() * s) / 2;
    const oy = @as(f64, r.y) + (@as(f64, r.h) + b.height() * s) / 2;
    const lifo = dvui.currentWindow().lifo();
    const Index = dvui.Vertex.Index;
    for (shapes, 0..) |sh, k| {
        if (k >= figure_ink.regions.len) break;
        const col = switch (sh.paint.fill) {
            .solid => |c| c,
            else => continue,
        };
        const pma: dvui.Color.PMA = .fromColor(.{ .r = col.r, .g = col.g, .b = col.b, .a = col.a });
        const tris = figure_ink.regions[k].triangles;
        const batch = 20000;
        var from: usize = 0;
        while (from < tris.len) : (from += batch) {
            const part = tris[from..@min(from + batch, tris.len)];
            var tb = dvui.Triangles.Builder.init(lifo, 3 * part.len, 3 * part.len) catch return;
            defer tb.deinit(lifo);
            for (part, 0..) |t, j| {
                var v: [3]dvui.Point.Physical = undefined;
                for (t, &v) |q, *o| o.* = .{ .x = @floatCast(ox + (q.x - b.x0) * s), .y = @floatCast(oy - (q.y - b.y0) * s) };
                for (v) |pos| tb.appendVertex(.{ .pos = pos, .col = pma });
                const i: Index = @intCast(3 * j);
                tb.appendTriangles(&canvas_paint.ccw(v[0], v[1], v[2], i, i + 1, i + 2));
            }
            dvui.renderTriangles(tb.build_unowned(), null) catch {};
        }
    }
}

/// File, Import figure (SVG): the file's drawing as a new figure, named
/// after the file, made the context.
pub fn importFigure(path: []const u8) void {
    files.read(Drawing, path, .{ .what = .{ .new = null } });
}

/// As `importFigure`, its name then put in sheet cell `cell`.
pub fn importFigureTo(path: []const u8, cell: sheet_edit.NamingCell) void {
    files.read(Drawing, path, .{ .what = .{ .new = cell } });
}
