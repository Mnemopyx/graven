//! SVG now; the OCCT bridge handoff, Gerber and mirrored output later.

const std = @import("std");
const font = @import("graven_font");
const place = @import("graven_layout").place;
const art = @import("graven_layout").art;
const figure = @import("graven_layout").figure;
const measure = @import("graven_layout").model.measure;
const model = @import("graven_layout").model;

const geom = @import("graven_geom");

pub const SvgOptions = struct {
    /// Margin around `box`, mm.
    margin: f64 = 1,
    fill: []const u8 = "#000",
    /// Drawn as lines in this colour, not filled (a cutter's paths).
    stroke: ?[]const u8 = null,
    stroke_width: f64 = 0.01,
};

/// Outlines (mm, y up) as one SVG path per outline, filled nonzero, with
/// the page sized to `box` plus a margin. Quadratics are written as Q,
/// cubics as C: nothing is flattened.
pub fn svg(gpa: std.mem.Allocator, outlines: []const geom.Region, box: geom.Box, opts: SvgOptions) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    const x0 = box.x0 - opts.margin;
    const y1 = box.y1 + opts.margin;
    const width = box.width() + 2 * opts.margin;
    const height = box.height() + 2 * opts.margin;
    try w.print(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}mm\" height=\"{d}mm\" viewBox=\"0 0 {d} {d}\">\n",
        .{ width, height, width, height },
    );
    // Flip y: SVG's y points down.
    if (opts.stroke) |st|
        try w.print("<g transform=\"matrix(1 0 0 -1 {d} {d})\" fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\">\n", .{ -x0, y1, st, opts.stroke_width })
    else
        try w.print("<g transform=\"matrix(1 0 0 -1 {d} {d})\" fill=\"{s}\" fill-rule=\"nonzero\">\n", .{ -x0, y1, opts.fill });
    for (outlines) |o| {
        if (o.wires.len == 0) continue;
        try w.writeAll("<path d=\"");
        for (o.wires) |c| {
            const s0 = c.segments[0].start();
            try w.print("M{d} {d}", .{ s0.x, s0.y });
            for (c.segments) |s| switch (s) {
                .line => |p| try w.print("L{d} {d}", .{ p[1].x, p[1].y }),
                .quad => |p| try w.print("Q{d} {d} {d} {d}", .{ p[1].x, p[1].y, p[2].x, p[2].y }),
                .cubic => |p| try w.print("C{d} {d} {d} {d} {d} {d}", .{ p[1].x, p[1].y, p[2].x, p[2].y, p[3].x, p[3].y }),
                .conic => |k| try conicData(w, k),
                .arc => |ar| {
                    var buf: [4]geom.Segment = undefined;
                    for (ar.conics(&buf)) |k| try conicData(w, k.conic);
                },
            };
            try w.writeAll("Z");
        }
        try w.writeAll("\"/>\n");
    }
    try w.writeAll("</g>\n</svg>\n");
    return out.toOwnedSlice();
}

pub const PanelSvgOptions = struct {
    margin: f64 = 2,
    ink: []const u8 = "#1d1d1b",
    /// A panel with an outline of its own (see `Placed.edge`): its body,
    /// holes cut through, and its edge.
    body: []const u8 = "#f2efe8",
    edge: []const u8 = "#333333",
    edge_width: f64 = 0.2,
    /// Draw the placed labels (v1's renders).
    labels: bool = true,
    /// Further outlines drawn in the ink, mm in the panel frame (engine
    /// v2's legends, set in place of v1's).
    extra: []const geom.Region = &.{},
    /// The document's image files, for image fills (none: drawn in their
    /// tints).
    images: []const *model.ImageFile = &.{},
};

/// A placed panel for display: each tile drawn from its prototype's art as
/// placement stretched it (gradients as SVG gradients), labels as their
/// exact outlines (Q and C kept). Display output only; production geometry
/// goes through union and DRC.
pub fn panelSvg(gpa: std.mem.Allocator, placed: *const place.Placed, faces: []const *font.Face, opts: PanelSvgOptions) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    // A panel's drawing is the panel: its content is clipped to its edge
    // (below), so the edge bounds it.
    const box = if (placed.edge) |e| e.bounds() else placed.bounds;
    const x0 = box.x0 - opts.margin;
    const y1 = box.y1 + opts.margin;
    const width = box.width() + 2 * opts.margin;
    const height = box.height() + 2 * opts.margin;
    try w.print(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}mm\" height=\"{d}mm\" viewBox=\"0 0 {d} {d}\">\n",
        .{ width, height, width, height },
    );
    try w.print("<g transform=\"matrix(1 0 0 -1 {d} {d})\">\n", .{ -x0, y1 });
    var gradients: usize = 0;
    var pics: Pictures = .{ .images = opts.images };
    // The panel's body: its outline with the cutouts and holes cut out of
    // it, exactly (a hole across the edge leaves a notch, overlapping holes
    // cut their union).
    if (placed.edge) |e| {
        try w.print("<path fill=\"{s}\" fill-rule=\"evenodd\" stroke=\"{s}\" stroke-width=\"{d}\" d=\"", .{ opts.body, opts.edge, opts.edge_width });
        try pathData(w, placed.body orelse e);
        try w.writeAll("\"/>\n");
    }
    // Cutouts with no panel around them (loose, on a canvas): outlined.
    if (placed.edge == null) for (placed.art) |pa| if (pa.cutout) for (pa.shapes) |s| {
        try w.print("<path fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\" d=\"", .{ opts.edge, opts.edge_width });
        try pathData(w, s.outline);
        try w.writeAll("\"/>\n");
    };
    // Tiles, then the panel's line art over them.
    var shapes: std.ArrayList(art.Shape) = .empty;
    for (placed.tiles) |t| if (t.grid != .hole) try shapes.appendSlice(a, t.shapes);
    for (placed.art) |pa| if (!pa.cutout) try shapes.appendSlice(a, pa.shapes);
    // Paragraph rules, in their pens' colours.
    for (placed.rules) |r| try shapes.appendSlice(a, r.shapes);
    // Whatever lies over a panel is clipped to its edge, as made (fab.zig):
    // fills and glyphs exactly (geom.boolean.clip), a stroke reaching the
    // edge by the panel's outline as a clip path.
    var clip_written = false;
    for (shapes.items) |s0| {
        var s = s0;
        if (placed.edge) |e| {
            const kept = try geom.boolean.clip(a, &.{s.outline}, e);
            s.outline = if (kept.len > 0) kept[0] else continue;
        }
        if (s.outline.wires.len == 0) continue;
        var fill_buf: [32]u8 = undefined;
        if (s.paint.fill == .image) if (try pics.paint(w, s.outline, s.paint.fill.image)) {
            if (s.paint.edge) |e| {
                var b: [16]u8 = undefined;
                try w.print("<path fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\" d=\"", .{ try colour(&b, e), s.paint.edge_width });
                try pathData(w, s.outline);
                try w.writeAll("\"/>\n");
            }
            continue;
        };
        const fill: []const u8 = switch (s.paint.fill) {
            .none => "none",
            .image => |im| try colour(&fill_buf, im.tint),
            .solid => |c| try colour(&fill_buf, c),
            .linear => |l| blk: {
                // In user space, so it sits where placement put it.
                var b0: [16]u8 = undefined;
                var b1: [16]u8 = undefined;
                try w.print("<linearGradient id=\"g{d}\" gradientUnits=\"userSpaceOnUse\" x1=\"{d}\" y1=\"{d}\" x2=\"{d}\" y2=\"{d}\">", .{ gradients, l.from.x, l.from.y, l.to.x, l.to.y });
                try w.print("<stop offset=\"0\" stop-color=\"{s}\"/><stop offset=\"1\" stop-color=\"{s}\"/></linearGradient>\n", .{ try colour(&b0, l.start), try colour(&b1, l.end) });
                gradients += 1;
                break :blk try std.fmt.bufPrint(&fill_buf, "url(#g{d})", .{gradients - 1});
            },
        };
        // A stroke reaching the edge: clipped by the panel's outline.
        const clipped = if (placed.edge) |pe| blk: {
            if (s.paint.edge == null) break :blk false;
            const hw = s.paint.edge_width / 2;
            const ob = s.outline.bounds();
            if (!geom.boolean.touches(pe, .{ .x0 = ob.x0 - hw, .y0 = ob.y0 - hw, .x1 = ob.x1 + hw, .y1 = ob.y1 + hw })) break :blk false;
            if (!clip_written) {
                try w.writeAll("<clipPath id=\"panel-edge\"><path d=\"");
                try pathData(w, pe);
                try w.writeAll("\"/></clipPath>\n");
                clip_written = true;
            }
            break :blk true;
        } else false;
        try w.print("<path fill=\"{s}\"", .{fill});
        if (clipped) try w.writeAll(" clip-path=\"url(#panel-edge)\"");
        if (s.paint.edge) |e| {
            var b: [16]u8 = undefined;
            try w.print(" stroke=\"{s}\" stroke-width=\"{d}\"", .{ try colour(&b, e), s.paint.edge_width });
        }
        try w.writeAll(" d=\"");
        try pathData(w, s.outline);
        try w.writeAll("\"/>\n");
    }
    try w.print("<g fill=\"{s}\" fill-rule=\"nonzero\">\n", .{opts.ink});
    for (opts.extra) |o| try path(w, o);
    if (opts.labels) for (placed.labels) |l| {
        if (l.annotation) continue;
        const outlines = try l.render.outlines(a, faces);
        // Text in a colour of its own (a tile track's): a group of that fill.
        if (l.color) |c| try w.print("<g fill=\"#{x:0>2}{x:0>2}{x:0>2}\">\n", .{ c.r, c.g, c.b });
        for (outlines) |o| {
            const moved = try o.transformed(a, l.frame());
            if (placed.edge) |e| {
                for (try geom.boolean.clip(a, &.{moved}, e)) |k| try path(w, k);
            } else try path(w, moved);
        }
        if (l.color != null) try w.writeAll("</g>\n");
    };
    try w.writeAll("</g>\n</g>\n</svg>\n");
    return out.toOwnedSlice();
}

pub const FigureSvgOptions = struct {
    /// Its title: the figure's name (`Model.nameOf`).
    title: []const u8 = "",
    /// Margin round the drawing, mm.
    margin: f64 = 1,
    /// Strokes written as the outlines of the area their pens cover
    /// (`figure.ink`: caps, joins and dashes made into filled shapes), for
    /// a cutter or a tool that ignores stroke attributes; off, as their
    /// centrelines with SVG stroke attributes.
    outline_strokes: bool = false,
    /// How closely flattened curves follow the true ones when outlining,
    /// mm.
    tol: f64 = 0.002,
};

/// A drawing (a figure, mm, y up) as SVG: only its ink, back to front, in
/// a page sized to it. By default each stroked path is its centreline,
/// exact (lines, Q, C, arcs as A), with the stroke's colour, width, cap,
/// join, miter limit and dashes as SVG attributes; fills are filled paths
/// (even-odd as kept). With `outline_strokes`, every mark is a filled
/// outline instead, made by the shared stroker (`figure.ink`).
pub fn figureSvg(gpa: std.mem.Allocator, f: figure.Figure, opts: FigureSvgOptions) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    const shapes: []const art.Shape = if (opts.outline_strokes) try figure.ink(a, f, opts.tol) else &.{};
    var box: geom.Box = .empty;
    if (opts.outline_strokes) {
        for (shapes) |s| box = box.join(s.outline.bounds());
    } else box = f.bounds();
    if (box.isEmpty()) box = .{ .x0 = 0, .y0 = 0, .x1 = 0, .y1 = 0 };
    const x0 = box.x0 - opts.margin;
    const y1 = box.y1 + opts.margin;
    const width = box.width() + 2 * opts.margin;
    const height = box.height() + 2 * opts.margin;
    try w.print(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}mm\" height=\"{d}mm\" viewBox=\"0 0 {d} {d}\">\n",
        .{ width, height, width, height },
    );
    try w.writeAll("<title>");
    try xmlText(w, opts.title);
    try w.writeAll("</title>\n");
    // Flip y: SVG's y points down.
    try w.print("<g transform=\"matrix(1 0 0 -1 {d} {d})\">\n", .{ -x0, y1 });
    var b0: [32]u8 = undefined;
    if (opts.outline_strokes) {
        for (shapes) |s| {
            if (s.outline.wires.len == 0) continue;
            const c = switch (s.paint.fill) {
                .solid => |c| c,
                else => continue,
            };
            try w.print("<path fill=\"{s}\" fill-rule=\"nonzero\" d=\"", .{try colour(&b0, c)});
            try pathData(w, s.outline);
            try w.writeAll("\"/>\n");
        }
    } else for (f.paths) |p| {
        if (p.fill) |c| {
            try w.print("<path fill=\"{s}\" fill-rule=\"{s}\" d=\"", .{ try colour(&b0, c), @tagName(p.fill_rule) });
            try subpathsData(w, p.subpaths, true);
            try w.writeAll("\"/>\n");
        }
        if (p.stroke) |st| {
            if (!(measure.mmOf(st.width) > 0)) continue;
            try w.print("<path fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\" stroke-linecap=\"{s}\" stroke-linejoin=\"{s}\"", .{ try colour(&b0, st.color), measure.mmOf(st.width), @tagName(st.cap), @tagName(st.join) });
            if (st.join == .miter) try w.print(" stroke-miterlimit=\"{d}\"", .{st.miter_limit});
            if (st.dash.len > 0) {
                try w.writeAll(" stroke-dasharray=\"");
                for (st.dash, 0..) |d, i| try w.print("{s}{d}", .{ if (i == 0) "" else " ", @max(0, d) });
                try w.writeAll("\"");
                if (st.dash_offset != 0) try w.print(" stroke-dashoffset=\"{d}\"", .{st.dash_offset});
            }
            try w.writeAll(" d=\"");
            try subpathsData(w, p.subpaths, false);
            try w.writeAll("\"/>\n");
        }
    }
    try w.writeAll("</g>\n</svg>\n");
    return out.toOwnedSlice();
}

/// Subpaths as path data, exactly; a closed one (or, with `close_all`,
/// every one: a fill closes an open one with a line) ends in Z.
fn subpathsData(w: *std.Io.Writer, subs: []const figure.Subpath, close_all: bool) !void {
    for (subs) |sp| {
        if (sp.segments.len == 0) continue;
        try segmentsData(w, sp.segments);
        if (sp.closed or close_all) try w.writeAll("Z");
    }
}

fn segmentsData(w: *std.Io.Writer, segs: []const geom.Segment) !void {
    const s0 = segs[0].start();
    try w.print("M{d} {d}", .{ s0.x, s0.y });
    for (segs) |s| switch (s) {
        .line => |p| try w.print("L{d} {d}", .{ p[1].x, p[1].y }),
        .quad => |p| try w.print("Q{d} {d} {d} {d}", .{ p[1].x, p[1].y, p[2].x, p[2].y }),
        .cubic => |p| try w.print("C{d} {d} {d} {d} {d} {d}", .{ p[1].x, p[1].y, p[2].x, p[2].y, p[3].x, p[3].y }),
        .conic => |k| try conicData(w, k),
        .arc => |ar| {
            var buf: [4]geom.Segment = undefined;
            for (ar.conics(&buf)) |k| try conicData(w, k.conic);
        },
    };
}

fn xmlText(w: *std.Io.Writer, s: []const u8) !void {
    for (s) |ch| switch (ch) {
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '&' => try w.writeAll("&amp;"),
        else => try w.writeByte(ch),
    };
}

/// "#rrggbb", with "rgba(…)" only for a translucent colour.
/// A registration mark, centred at `at`, `size` across.
pub const Mark = struct { at: geom.Point, size: f64 };

/// Marks as printed: a filled disc, a cross cut out of it (`print`); as
/// drawn in a cutter's file: their outlines in `stroke`, a colour the
/// cutter reads as registration, not as a cut.
fn writeMarks(w: *std.Io.Writer, marks: []const Mark, print: bool, stroke: []const u8, width: f64) !void {
    for (marks) |mk| {
        const r = mk.size / 2;
        const c = mk.at;
        if (print) {
            try w.print("<circle cx=\"{d}\" cy=\"{d}\" r=\"{d}\" fill=\"#000\"/>\n", .{ c.x, c.y, r });
            try w.print("<path d=\"M{d} {d}H{d}M{d} {d}V{d}\" stroke=\"#fff\" stroke-width=\"{d}\"/>\n", .{ c.x - r, c.y, c.x + r, c.x, c.y - r, c.y + r, r / 6 });
        } else {
            try w.print("<circle cx=\"{d}\" cy=\"{d}\" r=\"{d}\" fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\"/>\n", .{ c.x, c.y, r, stroke, width });
            try w.print("<path d=\"M{d} {d}H{d}M{d} {d}V{d}\" fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\"/>\n", .{ c.x - r, c.y, c.x + r, c.x, c.y - r, c.y + r, stroke, width });
        }
    }
}

/// The colour a cutter's file draws registration marks in.
pub const mark_stroke = "#0000ff";

/// A cutter's file: runs of points (mm, y up; a closed run's last point
/// joins its first), as hairlines in `stroke`, on page `page` (no margin
/// added), with the sheet's registration marks.
pub fn cutSvg(gpa: std.mem.Allocator, runs: []const []const geom.Point, closed: []const bool, page: geom.Box, marks: []const Mark, stroke: []const u8, width: f64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}mm\" height=\"{d}mm\" viewBox=\"0 0 {d} {d}\">\n", .{ page.width(), page.height(), page.width(), page.height() });
    try w.print("<g transform=\"matrix(1 0 0 -1 {d} {d})\">\n", .{ -page.x0, page.y1 });
    try w.print("<g fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\">\n", .{ stroke, width });
    for (runs, closed) |r, c| {
        if (r.len < 2) continue;
        try w.writeAll("<path d=\"");
        for (r, 0..) |p, i| try w.print("{s}{d} {d}", .{ if (i == 0) "M" else "L", p.x, p.y });
        if (c) try w.writeAll("Z");
        try w.writeAll("\"/>\n");
    }
    try w.writeAll("</g>\n");
    try writeMarks(w, marks, false, mark_stroke, width);
    try w.writeAll("</g>\n</svg>\n");
    return out.toOwnedSlice();
}

/// What a sheet's printer prints of a placed part, on page `page`: its
/// line art's fills and ink in their colours, its image fills each
/// printed its bleed past its edge, and its text, with the sheet's
/// registration marks. Images are laid in two passes, each grown by its
/// bleed first and then each cut exactly to its own area over them all,
/// so a bleed only shows where no other image is (into the web of waste
/// between pieces, or none where pieces share a cut).
pub fn printSvg(gpa: std.mem.Allocator, placed: *const place.Placed, faces: []const *font.Face, page: geom.Box, marks: []const Mark, images: []const *model.ImageFile, ink: []const u8) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}mm\" height=\"{d}mm\" viewBox=\"0 0 {d} {d}\">\n", .{ page.width(), page.height(), page.width(), page.height() });
    try w.print("<g transform=\"matrix(1 0 0 -1 {d} {d})\">\n", .{ -page.x0, page.y1 });
    var shapes: std.ArrayList(art.Shape) = .empty;
    for (placed.art) |pa| if (!pa.cutout) try shapes.appendSlice(a, pa.shapes);
    for (placed.rules) |r| try shapes.appendSlice(a, r.shapes);
    var pics: Pictures = .{ .images = images };
    // The bleeds, under everything.
    for (shapes.items) |s| if (s.paint.fill == .image) {
        const im = s.paint.fill.image;
        if (!(im.bleed > 0)) continue;
        const grown = try geom.grow.grow(a, s.outline, im.bleed, 0.01);
        if (!try pics.paint(w, grown, im)) {
            var b: [16]u8 = undefined;
            try w.print("<path fill=\"{s}\" d=\"", .{try colour(&b, im.tint)});
            try pathData(w, grown);
            try w.writeAll("\"/>\n");
        }
    };
    for (shapes.items) |s| {
        if (s.outline.wires.len == 0) continue;
        var b: [32]u8 = undefined;
        switch (s.paint.fill) {
            .none => {},
            .image => |im| if (!try pics.paint(w, s.outline, im)) {
                try w.print("<path fill=\"{s}\" d=\"", .{try colour(&b, im.tint)});
                try pathData(w, s.outline);
                try w.writeAll("\"/>\n");
            },
            .solid, .linear => {
                const c = s.paint.fill.at(.{ .x = 0, .y = 0 }).?;
                try w.print("<path fill=\"{s}\" d=\"", .{try colour(&b, c)});
                try pathData(w, s.outline);
                try w.writeAll("\"/>\n");
            },
        }
        if (s.paint.edge) |e| {
            try w.print("<path fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\" d=\"", .{ try colour(&b, e), s.paint.edge_width });
            try pathData(w, s.outline);
            try w.writeAll("\"/>\n");
        }
    }
    // Only part of it shown (a panel's tile, plan 8): its text clipped
    // to that (its art comes clipped exactly).
    if (placed.clip) |c| {
        try w.print("<clipPath id=\"shown\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"/></clipPath>\n<g clip-path=\"url(#shown)\">\n", .{ c.x0, c.y0, c.width(), c.height() });
    }
    try w.print("<g fill=\"{s}\" fill-rule=\"nonzero\">\n", .{ink});
    for (placed.labels) |l| {
        if (l.annotation) continue;
        const outlines = try l.render.outlines(a, faces);
        if (l.color) |c| try w.print("<g fill=\"#{x:0>2}{x:0>2}{x:0>2}\">\n", .{ c.r, c.g, c.b });
        for (outlines) |o| try path(w, try o.transformed(a, l.frame()));
        if (l.color != null) try w.writeAll("</g>\n");
    }
    try w.writeAll("</g>\n");
    if (placed.clip != null) try w.writeAll("</g>\n");
    try writeMarks(w, marks, true, "", 0);
    try w.writeAll("</g>\n</svg>\n");
    return out.toOwnedSlice();
}

/// Images written into an SVG: each file once, in a `defs` of its own
/// (base64), then used wherever it paints, each use clipped to its area.
pub const Pictures = struct {
    images: []const *model.ImageFile,
    /// Which files are written (by index), and the clips made so far.
    written: [64]bool = @splat(false),
    clips: usize = 0,

    /// Image fill `ip` painted over area `clip` (mm, the frame drawn in);
    /// false when its file is not to hand (the caller paints its tint).
    pub fn paint(p: *Pictures, w: *std.Io.Writer, clip: geom.Region, ip: art.ImagePaint) !bool {
        const k = for (p.images, 0..) |f, i| {
            if (f.id == ip.image) break i;
        } else return false;
        if (k >= p.written.len) return false;
        const inv = ip.uv.inverse() orelse return false;
        const f = p.images[k];
        if (!p.written[k]) {
            p.written[k] = true;
            const png = f.data.len >= 8 and std.mem.eql(u8, f.data[0..8], "\x89PNG\r\n\x1a\n");
            try w.print("<defs><image id=\"image{d}\" x=\"0\" y=\"0\" width=\"1\" height=\"1\" preserveAspectRatio=\"none\" href=\"data:image/{s};base64,", .{ k, if (png) "png" else "jpeg" });
            const enc = std.base64.standard.Encoder;
            var chunk: [3 * 1024]u8 = undefined;
            var out: [4 * 1024]u8 = undefined;
            var at: usize = 0;
            while (at < f.data.len) {
                const n = @min(chunk.len, f.data.len - at);
                @memcpy(chunk[0..n], f.data[at .. at + n]);
                try w.writeAll(enc.encode(&out, chunk[0..n]));
                at += n;
            }
            try w.writeAll("\"/></defs>\n");
        }
        try w.print("<clipPath id=\"area{d}\"><path d=\"", .{p.clips});
        try pathData(w, clip);
        try w.writeAll("\"/></clipPath>\n");
        try w.print("<g clip-path=\"url(#area{d})\"><use href=\"#image{d}\" transform=\"matrix({d} {d} {d} {d} {d} {d})\"/></g>\n", .{ p.clips, k, inv.a, inv.b, inv.c, inv.d, inv.e, inv.f });
        p.clips += 1;
        return true;
    }
};

fn colour(buf: []u8, c: art.Color) ![]const u8 {
    if (c.a == 255) return std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b });
    return std.fmt.bufPrint(buf, "rgba({d},{d},{d},{d:.3})", .{ c.r, c.g, c.b, @as(f64, @floatFromInt(c.a)) / 255 });
}

/// A conic as SVG path data, exactly: an elliptical arc (A) for one of
/// weight below 1, a quadratic (Q) for weight 1. The arc's radii and
/// rotation come from its conjugate semi-diameters (the singular values of
/// the map from the unit circle); it is never more than half a turn, and
/// its sweep follows the way it turns in the path's own (y-up) frame.
fn conicData(w: *std.Io.Writer, k: geom.Conic) !void {
    const p = k.p;
    if (@abs(k.w - 1) < 1e-12 or k.w >= 1 or k.w <= 0) {
        // Not an ellipse: a parabola is a quadratic; others (never made by
        // Graven) are written as their parabola, flagged by nothing.
        return w.print("Q{d} {d} {d} {d}", .{ p[1].x, p[1].y, p[2].x, p[2].y });
    }
    const e = k.ellipse();
    // M = [a b] (columns); M = U S V^T, with U a rotation by phi.
    const m00 = e.a.x;
    const m01 = e.b.x;
    const m10 = e.a.y;
    const m11 = e.b.y;
    const E = (m00 + m11) / 2;
    const F = (m00 - m11) / 2;
    const G = (m10 + m01) / 2;
    const H = (m10 - m01) / 2;
    const Q = @sqrt(E * E + H * H);
    const R = @sqrt(F * F + G * G);
    const rx = Q + R;
    const ry = @abs(Q - R);
    const phi = (std.math.atan2(H, E) + std.math.atan2(G, F)) / 2;
    const turn = (p[1].x - p[0].x) * (p[2].y - p[1].y) - (p[1].y - p[0].y) * (p[2].x - p[1].x);
    const sweep: u8 = if (turn > 0) 1 else 0;
    try w.print("A{d} {d} {d} 0 {d} {d} {d}", .{ rx, ry, phi * 180 / std.math.pi, sweep, p[2].x, p[2].y });
}

fn path(w: *std.Io.Writer, o: geom.Region) !void {
    if (o.wires.len == 0) return;
    try w.writeAll("<path d=\"");
    try pathData(w, o);
    try w.writeAll("\"/>\n");
}

fn pathData(w: *std.Io.Writer, o: geom.Region) !void {
    for (o.wires) |c| {
        if (c.segments.len == 0) continue;
        try segmentsData(w, c.segments);
        try w.writeAll("Z");
    }
}

test "svg writes native quadratics and closes every contour" {
    const segs = [_]geom.Segment{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 6, .y = 0 } } },
        .{ .quad = .{ .{ .x = 6, .y = 0 }, .{ .x = 3, .y = 6 }, .{ .x = 0, .y = 0 } } },
    };
    const contours = [_]geom.Wire{.{ .segments = &segs }};
    const outlines = [_]geom.Region{.{ .wires = &contours }};
    const text = try svg(std.testing.allocator, &outlines, (geom.Region{ .wires = &contours }).bounds(), .{});
    defer std.testing.allocator.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "M0 0L6 0Q3 6 0 0Z") != null);
}

test "svg writes arcs exactly, as elliptical arcs" {
    const testing = std.testing;
    var buf: [4]geom.Segment = undefined;
    const circle = geom.arc(.{ .x = 0, .y = 0 }, 2, 0, 2 * std.math.pi, &buf);
    const o: geom.Region = .{ .wires = &.{.{ .segments = circle }} };
    const text = try svg(testing.allocator, &.{o}, o.bounds(), .{});
    defer testing.allocator.free(text);
    // Four quarter arcs of radius 2, turning counter-clockwise.
    try testing.expectEqual(@as(usize, 4), std.mem.count(u8, text, "A"));
    var arcs = std.mem.splitScalar(u8, text, 'A');
    _ = arcs.next();
    while (arcs.next()) |rest| {
        var f = std.mem.tokenizeAny(u8, rest, " ");
        try testing.expectApproxEqAbs(@as(f64, 2), try std.fmt.parseFloat(f64, f.next().?), 1e-9);
        try testing.expectApproxEqAbs(@as(f64, 2), try std.fmt.parseFloat(f64, f.next().?), 1e-9);
        _ = f.next();
        try testing.expectEqualStrings("0", f.next().?);
        try testing.expectEqualStrings("1", f.next().?);
    }
    // Stretched to an ellipse 4 by 1 and turned: the radii follow.
    const m: geom.Affine = .{ .a = 2 * @cos(0.3), .b = 2 * @sin(0.3), .c = -0.5 * @sin(0.3), .d = 0.5 * @cos(0.3) };
    var data: std.Io.Writer.Allocating = .init(testing.allocator);
    defer data.deinit();
    try conicData(&data.writer, circle[0].transformed(m).conic);
    var it = std.mem.tokenizeAny(u8, data.written()[1..], " ");
    const rx = try std.fmt.parseFloat(f64, it.next().?);
    const ry = try std.fmt.parseFloat(f64, it.next().?);
    try testing.expectApproxEqAbs(@as(f64, 4), rx, 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 1), ry, 1e-9);
}

test "figureSvg: centrelines carry the pen; outlined, the pen's area" {
    const testing = std.testing;
    const segs = [_]geom.Segment{.{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } } }};
    const subs = [_]figure.Subpath{.{ .segments = &segs }};
    const paths = [_]figure.Path{.{ .subpaths = &subs, .stroke = .{ .color = .{ .r = 255, .g = 0, .b = 0 }, .width = measure.mm(0.5), .cap = .round, .dash = &.{ 2, 1 } } }};
    const f: figure.Figure = .{ .paths = &paths };
    const c = try figureSvg(testing.allocator, f, .{ .title = "a<b" });
    defer testing.allocator.free(c);
    try testing.expect(std.mem.indexOf(u8, c, "stroke=\"#ff0000\" stroke-width=\"0.5\" stroke-linecap=\"round\"") != null);
    try testing.expect(std.mem.indexOf(u8, c, "stroke-dasharray=\"2 1\"") != null);
    try testing.expect(std.mem.indexOf(u8, c, "d=\"M0 0L10 0\"") != null);
    try testing.expect(std.mem.indexOf(u8, c, "<title>a&lt;b</title>") != null);
    const o = try figureSvg(testing.allocator, f, .{ .title = "a<b", .outline_strokes = true });
    defer testing.allocator.free(o);
    try testing.expect(std.mem.indexOf(u8, o, "stroke=") == null);
    // Four dashes, each its own filled outline, in one path.
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, o, "<path fill=\"#ff0000\""));
    try testing.expectEqual(@as(usize, 4), std.mem.count(u8, o, "Z"));
}
