//! Solving a model into placed tiles and labels.
//!
//! A track's flow is poured through its segments (rows or columns) in
//! order: each item packs against the one before it through the gap set
//! before it; an item that does not fit moves to the next segment, and a
//! hard break ends its segment. A tile thicker than its segment reaches
//! into the segments after it and closes the stretch it covers there. Text and
//! equations (runs of markup) flow with the tiles, set on a baseline.
//! Labels are rendered by the engine through `Labels`, a cache keyed by
//! style, markup, box and anchor, so identical legends share one render.

const fonts = @import("fonts.zig");
const std = @import("std");
const measure = @import("measure.zig");
const font = @import("graven_font");
const rendering = @import("render.zig");
const glyphic = @import("graven_glyphic");
const legend = @import("legend.zig");
const model = @import("model.zig");
const refId = model.refId;
const art = @import("art.zig");

const Allocator = std.mem.Allocator;
const geom = @import("graven_geom");
const spring = geom.spring;
const Box = geom.Box;
const Point = geom.Point;
const Model = model.Model;
const StyleRef = @import("space_list.zig").RefOf(model.TextStyle);
const TileId = model.TileId;
const StyleId = model.StyleId;

pub const PlacedTile = struct {
    id: TileId,
    region: usize,
    /// The segment that placed it.
    row: usize,
    /// Its share of the pitch grid, its body and its labelling face, mm in
    /// the panel frame.
    pitch_box: Box,
    body: Box,
    face: Box,
    /// How it looks: its prototype's art stretched onto it, back to front,
    /// mm in the panel frame.
    shapes: []const art.Shape,
    /// A spacer (a blank): no shapes, left out of output and the bounds.
    spacer: bool = false,
    /// What it is made as, when it is bound to a grid (see
    /// `model.Grid`); then `region` and `row` mean nothing. A hole's shapes
    /// are cut through the panel; a legend has none.
    grid: ?model.GridRole = null,
    /// The prototype it is drawn as, when not its own: its back face
    /// (`Placed.backs`).
    face_of: model.PrototypeId = .none,
    /// What it is mapped by whole (with its text), once placed upright in
    /// its boxes: its own turn when it is one of a closed track's pieces
    /// (plan 7), its track's transform, its panel's.
    xf: ?geom.Affine = null,
    /// Its face before `xf` (or its track's transform) mapped it: where its
    /// slots' boxes are laid out, then mapped by the same.
    face_upright: ?Box = null,
    /// Its body then too.
    body_upright: ?Box = null,

    /// Its body's outline as shown: its box, turned with it.
    pub fn bodyOutline(t: PlacedTile, a: Allocator) !geom.Region {
        const b = t.body_upright orelse t.body;
        const r = try art.primitive(a, "body", .{ .rect = .{ .w = b.width(), .h = b.height() } }, .{});
        const at = geom.Affine.translate(b.x0, b.y0);
        return r[0].outline.transformed(a, if (t.xf) |m| at.then(m) else at);
    }

    /// How far it is turned as shown, degrees counter-clockwise: what stands
    /// on it (a keycap) turns with it, though nothing solid is skewed.
    pub fn turned(t: PlacedTile) f64 {
        const m = t.xf orelse return 0;
        return std.math.radiansToDegrees(std.math.atan2(m.b, m.a));
    }
};

pub const PlacedLabel = struct {
    /// The run in a track's flow it sets, if it is one: then `tile` is
    /// null and `slot` is the item's index.
    run: ?struct {
        region: usize,
        /// The parent (workspace or panel) of the track holding the flow.
        parent: model.Parent,
        item: usize,
        /// The piece of the item's markup it sets (words between breaks,
        /// when a run breaks across segments): its start and length
        /// there. Its render keeps the run's source offsets.
        from: u32 = 0,
        len: u32 = 0,
    } = null,
    /// The tile whose track holds it; null for a run in a panel's track.
    tile: ?TileId,
    /// For a tile's text, the run of its track's flow it sets: the item's
    /// index there, and the piece's start and length in its source (as
    /// `run`'s `from` and `len`).
    tile_run: ?struct { item: usize, from: u32 = 0, len: u32 = 0 } = null,
    /// For a tile's text, the index of its track among its prototype's;
    /// for a run, the item's index.
    slot: usize,
    /// Its box, mm in the panel frame.
    box: Box,
    /// Where the label frame's origin sits in the panel frame; the render's
    /// geometry is relative to it.
    origin: Point,
    style: StyleId,
    /// Owned by the `Labels` cache, valid until it next changes.
    render: *const rendering.Render,
    /// Its track's transform's linear part (a turned track's `turn` and
    /// `xf`): the render's geometry is mapped so, then moved to `origin`.
    lin: geom.Affine = .identity,
    /// The track of its parent it lies in (a threaded flow's later track
    /// among them), if it is a track's own text.
    member: ?usize = null,
    /// Its origin as placed before its track was mapped (null: `origin`):
    /// where carets along its track are measured.
    /// Its text's colour, where its track gives one (a tile's: plan 3);
    /// null: the ink.
    color: ?art.Color = null,
    unmapped: ?Point = null,
    /// Text that is not ink (`TileRegion.annotation`): shown where it is
    /// edited, never output.
    annotation: bool = false,

    /// Its origin in its track's own frame (before the track's transform).
    pub fn at(l: PlacedLabel) Point {
        return l.unmapped orelse l.origin;
    }

    /// Whether it is drawn turned, skewed or scaled.
    pub fn mapped(l: PlacedLabel) bool {
        return !std.meta.eql(l.lin, geom.Affine.identity);
    }

    /// Where the render's geometry goes in the panel frame: mapped, then
    /// moved to `origin`.
    pub fn frame(l: PlacedLabel) geom.Affine {
        var f = l.lin;
        f.e = l.origin.x;
        f.f = l.origin.y;
        return f;
    }

    /// Box `b` in the render's frame, as placed (its bounds once turned).
    pub fn placedBox(l: PlacedLabel, b: Box) Box {
        const f = l.frame();
        var out: Box = .empty;
        for ([_]Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x0, .y = b.y1 }, .{ .x = b.x1, .y = b.y1 } }) |q| out = out.addPoint(f.apply(q));
        return out;
    }
};


/// Why a prototype sketch gives no shape for a tile's size and parameters.
pub const SketchFault = union(enum) {
    /// A driving dimension's expression has no value here (the constraint).
    expression: u32,
    /// Its constraints cannot all hold together (the first that conflicts).
    conflicting: u32,
    /// The solver found no solution, with nothing named in conflict.
    not_solved,
    /// Not fully constrained here: this many degrees of freedom left.
    free: usize,
    /// Solved inside out: this geometry turned over against the sketch as
    /// drawn (a corner radius over half a side, say).
    turned_over: u32,
    /// It solved, but its output closes no profile.
    no_profile,
};

/// A prototype sketch solved for one size: its closed profiles in the
/// sketch's frame, or why there are none.
pub const SketchSolved = struct {
    wires: ?[]const geom.Wire = null,
    fault: ?SketchFault = null,
    /// Its pictures, solved: each image through its frame's map, clipped
    /// to its window and frame (sketch coordinates).
    pictures: []const SolvedPicture = &.{},
    /// The sketch as solved for the piece (its drawing is made over it).
    sketch: ?model.sketch_.Sketch = null,
};

pub const SolvedPicture = struct {
    image: model.ObjectId,
    uv: geom.Affine,
    outline: geom.Region,
    tint: art.Color,
};

pub const PictureImage = model.PictureImage;

pub const Issue = struct {
    kind: enum {
        /// A segment's content runs past its end (past the last segment's,
        /// when the flow overflows), or meets a spanning tile.
        row_overflow,
        /// A tile's text does not fit its track.
        label_overflow,
        /// A label has characters no face covers.
        missing_glyph,
        /// A label asks for a weight, slant or math alphabet its style's
        /// font lacks: it is drawn in the regular face (or plain letters).
        variant_missing,
        /// A label's markup does not parse. It is stored as typed and drawn
        /// from a lenient parse, with placeholders and faint text; `syntax`
        /// says what and where.
        markup_error,
        /// A style cannot be used (its face has no cap height, say).
        style_error,
        /// A tile's size is not one its prototype allows.
        tile_size,
        /// A region's tracks reach past its panel's outline; `amount` says
        /// how far, mm.
        region_outside,
        /// A segment lies past the segments its track's space was drawn
        /// out for, across (`row` says which). Along, the path and the
        /// segment length bound the track, so no segment is past it.
        past_soft_area,
        /// A tile reaches back past its row's top into a segment the flow
        /// filled before: that content is not moved.
        tall_item,
        /// A tile's art cannot be stretched exactly (a curve crosses a cut);
        /// it is drawn plain.
        tile_art,
        /// A tile's prototype sketch cannot be solved for its size (or is
        /// not fully constrained there, or solves inside out); the tile is
        /// drawn plain. `sketch_fault` says why.
        tile_sketch,
        /// Two holes on a panel overlap (`tile` and `other`): the panel is
        /// cut by their union, which is seldom what was meant.
        holes_overlap,
        /// A track's direction or its content's rotation is not one of the
        /// axis cases placement sets yet (rows, columns): it is placed as
        /// the nearest of them.
        unsupported_direction,
        /// A closed track's pieces do not share its sides evenly (`amount`
        /// says how many are left over: the first sides take one more).
        ring_uneven,
        /// A closed track holds fewer pieces than it has corners, or its
        /// sides are too short for their pieces.
        ring_short,
        /// Text lies in a fold's hinge gap (plan 8): on a folding board it
        /// falls on the crease between two leaves. `amount` is the fold's
        /// index in its panel's folds.
        fold_gap,
        /// A tile's text and the solid fill under it are too close in
        /// lightness to read easily (APCA, `colour.contrast`): `amount` is
        /// the pair's Lc, `need` the |Lc| its size needs, `colours` the
        /// text's and the fill's, `box` its ink.
        low_contrast,
    },
    tile: ?TileId = null,
    slot: ?usize = null,
    region: ?usize = null,
    row: ?usize = null,
    /// The item in a region's flow, for a run of markup.
    item: ?usize = null,
    /// How far too long, mm, for overflows.
    amount: f64 = 0,
    /// For a markup error, the first problem the parse found.
    syntax: ?rendering.Syntax = null,
    /// For a tile's sketch, why it gives no shape there.
    sketch_fault: ?SketchFault = null,
    /// For holes that overlap, the other tile.
    other: ?TileId = null,
    /// Where it is, when that is only part of what it names (text in a
    /// hinge gap: the stretch of its ink in the gap), mm in the frame.
    box: ?Box = null,
    /// For low contrast: the text's colour and its ground's, and the |Lc|
    /// needed.
    colours: ?[2]art.Color = null,
    need: f64 = 0,
    /// For low contrast: the text's em in CSS pixels (1/96 in).
    px: f64 = 0,
    /// For low contrast: on the tile's back face (`box` is then in the
    /// back's own frame, not where the front is shown).
    back: bool = false,
};

/// A segment as placed: where its band lies.
pub const PlacedTrack = struct {
    /// The track whose flow it holds (the first of its thread, in
    /// `flow_parent`), and its index in that flow's segments.
    region: usize,
    track: usize,
    flow_parent: model.Parent,
    /// The track it lies in (in `parent`, the one placed), and its index
    /// there: the same as `region` and `track` unless the track is
    /// threaded after another.
    parent: model.Parent,
    member: usize = 0,
    local: usize = 0,
    major: model.Major,
    /// The segment's band, mm in the panel frame: its length along, one
    /// pitch across.
    box: Box,
    /// Its origin on the track's path, u from the region's origin.
    origin: model.Segment = .{},
    /// Its track's transform (`TileRegion.matrix`), if any: `box` is then
    /// the mapped band's bounds, and `band` the band as placed before it.
    map: ?geom.Affine = null,
    band: Box = .empty,

    /// The band in its track's own frame (before the track's transform).
    pub fn unmapped(t: PlacedTrack) Box {
        return if (t.map != null) t.band else t.box;
    }
};

/// An item of a track's flow as placed: the segment it landed in, and
/// where it starts and ends along it, mm from the segment's start. A hard
/// break has no length; it sits where its segment's content ends.
pub const PlacedItem = struct {
    /// The track holding the flow (in `flow_parent`).
    region: usize,
    flow_parent: model.Parent,
    /// Its index in the region's flow.
    index: usize,
    segment: usize,
    span: [2]f64,
};

/// Line art as placed: its shapes moved into the panel frame.
pub const PlacedArt = struct {
    index: usize,
    box: Box,
    shapes: []const art.Shape,
    /// A hole cut through the panel: outlined, never filled.
    cutout: bool = false,
};

/// A paragraph's rule as placed (`model.ParagraphRule`): its pen's ink,
/// in the panel frame, with the flow it rules.
pub const PlacedRule = struct {
    region: usize,
    flow_parent: model.Parent,
    /// The paragraph's first piece in the flow (an item index there).
    item: usize,
    above: bool,
    box: Box,
    shapes: []const art.Shape,
};

/// A rule's ink: a line from `x0` to `x1` at height `y`, drawn with its
/// pen (made exact by `geom.stroke`); null with no pen or no length.
fn ruleInk(a: Allocator, m: *const Model, rule: model.ParagraphRule, y: f64, x0: f64, x1: f64) Allocator.Error!?struct { box: Box, shapes: []const art.Shape } {
    const i = m.strokeStyleIndex(refId(rule.pen)) orelse return null;
    const pen = m.stroke_styles.items[i].stroke;
    const width = if (rule.weight) |w| w.resolve(measure.mmOf(pen.width)) orelse measure.mmOf(pen.width) else measure.mmOf(pen.width);
    if (!(x1 > x0) or !(width > 0)) return null;
    const pts = try a.dupe(Point, &.{ .{ .x = x0, .y = y }, .{ .x = x1, .y = y } });
    var lines: std.ArrayList(geom.stroke.Polyline) = .empty;
    const line: geom.stroke.Polyline = .{ .pts = pts, .closed = false };
    if (pen.dash.len == 0) try lines.append(a, line) else try geom.stroke.dashed(a, line, pen.dash, pen.dash_offset, &lines);
    const o = try geom.stroke.stroke(a, lines.items, .{ .width = width, .cap = pen.cap, .join = pen.join, .miter_limit = pen.miter_limit }, model.figure_tolerance);
    if (o.wires.len == 0) return null;
    const shapes = try a.alloc(art.Shape, 1);
    shapes[0] = .{ .name = "rule", .outline = o, .paint = .{ .fill = .{ .solid = pen.color }, .pen = true } };
    return .{ .box = o.bounds(), .shapes = shapes };
}

/// A line from `p0` to `p1` in stroke style `pen`'s ink; null with no
/// pen or no length.
fn penLine(a: Allocator, m: *const Model, pen_id: model.ObjectId, p0: Point, p1: Point) Allocator.Error!?art.Shape {
    const i = m.strokeStyleIndex(pen_id) orelse return null;
    const pen = m.stroke_styles.items[i].stroke;
    if (!(measure.mmOf(pen.width) > 0) or (p0.x == p1.x and p0.y == p1.y)) return null;
    const pts = try a.dupe(Point, &.{ p0, p1 });
    var lines: std.ArrayList(geom.stroke.Polyline) = .empty;
    const line: geom.stroke.Polyline = .{ .pts = pts, .closed = false };
    if (pen.dash.len == 0) try lines.append(a, line) else try geom.stroke.dashed(a, line, pen.dash, pen.dash_offset, &lines);
    const o = try geom.stroke.stroke(a, lines.items, .{ .width = measure.mmOf(pen.width), .cap = pen.cap, .join = pen.join, .miter_limit = pen.miter_limit }, model.figure_tolerance);
    if (o.wires.len == 0) return null;
    return .{ .name = "rule", .outline = o, .paint = .{ .fill = .{ .solid = pen.color }, .pen = true } };
}

/// A table's grid on a tile (plan 4): its column edges left to right and
/// its row edges top to bottom, mm.
pub const TableGrid = struct { xs: []const f64, ys: []const f64 };

/// Tile `tile`'s content in its prototype's track `tt`: its own, else
/// the track's fixed text (a table's row label).
fn trackItems(a: Allocator, m: *const Model, tile: TileId, tt: model.TileTrack) Allocator.Error![]const model.Item {
    if (m.tileFlow(tile, tt.id)) |f| if (f.items.items.len > 0) return f.items.items;
    if (tt.text.len == 0) return &.{};
    return textItems(a, tt.style, tt.text);
}

/// Text as a flow's items: runs in `style`, a hard break at each newline.
fn textItems(al: Allocator, style: StyleRef, text: []const u8) Allocator.Error![]const model.Item {
    var out: std.ArrayList(model.Item) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try out.append(al, .{ .what = .hard_break });
        first = false;
        if (line.len > 0) try out.append(al, .{ .what = .{ .run = .{ .style = style, .content = line } } });
    }
    return out.items;
}

/// How tile `pid` looks drawn as prototype `proto` (its own, or its back
/// face's) in `pitch_box`: its sketch's shapes (its drawing under its
/// pictures and outlines), else its art stretched, else plain; problems
/// into `out_issues` as on region `ri`, row `sg`.
fn faceShapes(a: Allocator, m: *const Model, labels: *Labels, pid: TileId, proto: *const model.TilePrototype, unit: f64, pitch_box: Box, out_issues: *std.ArrayList(Issue), ri: usize, sg: usize) Error![]const art.Shape {
        const from_sketch: ?[]const art.Shape = if (proto.sketch) |ps| blk: {
            const images = try m.pictureImages(a, ps.sketch, pid);
            const got = try labels.sketchShapes(a, ps, m.tileConst(pid).params.items, pitch_box, images);
            if (got == null) try out_issues.append(a, .{ .kind = .tile_sketch, .tile = pid, .region = ri, .row = sg, .sketch_fault = labels.sketchFault(ps, m.tileConst(pid).params.items, pitch_box, images) });
            // Its drawing (fills and ink) under its pictures
            // and outlines, fills in its colour slots'
            // colours for this piece.
            if (got) |shapes| if (labels.sketchSolved(ps, m.tileConst(pid).params.items, pitch_box, images)) |sv| if (sv.sketch) |*solved_sk| {
                const drawn = m.tileFigureShapes(a, solved_sk, refId(ps.from), try m.tileColours(a, pid)) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => null,
                };
                if (drawn) |fs| {
                    const moved = try art.transformShapes(a, fs, Labels.sketchMove(ps, pitch_box));
                    const both = try a.alloc(art.Shape, moved.len + shapes.len);
                    @memcpy(both[0..moved.len], moved);
                    @memcpy(both[moved.len..], shapes);
                    break :blk both;
                }
            };
            break :blk got;
        } else null;
        return if (from_sketch) |fs| fs else if (proto.art) |pa| art.stretch(a, pa, unit, pitch_box) catch |err| switch (err) {
            error.CurveCrossesCut => blk: {
                try out_issues.append(a, .{ .kind = .tile_art, .tile = pid, .region = ri, .row = sg });
                break :blk try art.plainShapes(a, proto.*, unit, pitch_box);
            },
            else => |e| return e,
        } else try art.plainShapes(a, proto.*, unit, pitch_box);
}

/// The ink text is drawn in when its track gives no colour (as SVG draws
/// it: black).
pub const default_ink: art.Color = .{ .r = 0, .g = 0, .b = 0 };

/// The solid colour under point `p` among `shapes` (back to front): the
/// frontmost shape filling an area there, if its fill is one colour; null
/// when nothing is under it or the frontmost is a picture.
pub fn groundAt(shapes: []const art.Shape, p: geom.Point) ?art.Color {
    var k = shapes.len;
    while (k > 0) {
        k -= 1;
        const sh = shapes[k];
        if (sh.paint.pen or sh.paint.fill == .none) continue;
        if (!geom.boolean.contains(sh.outline, p)) continue;
        return switch (sh.paint.fill) {
            .solid => |c| c,
            .linear => |l| l.at(p),
            else => null,
        };
    }
    return null;
}

/// Issues for tiles' text whose colour is too close to the solid fill under
/// it (`Issue.low_contrast`).
fn lowContrast(a: Allocator, m: *const Model, labels: []const PlacedLabel, tiles: []const PlacedTile, back: bool, issues: *std.ArrayList(Issue)) Allocator.Error!void {
    const contrast = @import("graven_colour").contrast;
    for (labels) |l| {
        const tid = l.tile orelse continue;
        const t = for (tiles) |t| {
            if (t.id == tid) break t;
        } else continue;
        // Its ink, else (no outlines known yet) its box.
        const box = if (l.render.ink.isEmpty()) l.box else l.placedBox(l.render.ink);
        if (box.isEmpty()) continue;
        const ground = groundAt(t.shapes, .{ .x = (box.x0 + box.x1) / 2, .y = (box.y0 + box.y1) / 2 }) orelse continue;
        const text = l.color orelse default_ink;
        const si = m.styleIndex(l.style) orelse continue;
        const st = m.styles.items[si].*;
        const em = st.em_size orelse st.cap_height / 0.7;
        const px = contrast.pxOfEm(em);
        const c = contrast.check(text, ground, px, false, .spot);
        if (c.passes()) continue;
        try issues.append(a, .{ .kind = .low_contrast, .tile = tid, .slot = l.slot, .amount = c.lc, .need = c.needed, .px = px, .back = back, .colours = .{ text, ground }, .box = box });
    }
}

/// A table cell's content, for laying out its grid.
const GridCell = struct { row: usize, col: usize, style: StyleRef, items: []const model.Item };

/// A table's grid in `box` (its top edge the table's; it may run past the
/// bottom): `ncols` columns, fixed ones (`columns`) their widths, the rest
/// sharing what is left; `nrows` rows, their fixed heights (`rows`), or
/// as tall as their tallest cell's text needs, its words set greedily in
/// lines of its style's pitch, plus padding.
fn tableGrid(a: Allocator, labels: *Labels, columns: []const model.TableColumn, ncols: usize, rows: []const f64, nrows: usize, padding: f64, box: Box, cells: []const GridCell) Allocator.Error!TableGrid {
    const xs = try a.alloc(f64, ncols + 1);
    var fixed: f64 = 0;
    var shares: f64 = 0;
    for (0..ncols) |k| {
        const c: model.TableColumn = if (k < columns.len) columns[k] else .{};
        if (c.width > 0) fixed += c.width else shares += @max(0, c.share);
    }
    const rest = @max(0, box.width() - fixed);
    xs[0] = box.x0;
    for (0..ncols) |k| {
        const c: model.TableColumn = if (k < columns.len) columns[k] else .{};
        xs[k + 1] = xs[k] + if (c.width > 0) c.width else if (shares > 0) rest * @max(0, c.share) / shares else 0;
    }
    const ys = try a.alloc(f64, nrows + 1);
    ys[0] = box.y1;
    for (0..nrows) |r| {
        var h = if (r < rows.len) rows[r] else 0;
        if (!(h > 0)) {
            h = 0;
            for (cells) |cell| {
                if (cell.row != r or cell.col >= ncols) continue;
                const ctx = labels.context(refId(cell.style));
                const cap = if (ctx) |c| c.cap_height else 2;
                const pitch: f64 = if (ctx) |c| c.line_pitch else 1.4 * cap;
                const inner = @max(1e-3, xs[cell.col + 1] - xs[cell.col] - 2 * padding);
                var lines: f64 = 1;
                var x: f64 = 0;
                const space = 0.3 * cap;
                for (cell.items) |item| switch (item.what) {
                    .run => |run| {
                        if (run.equation) {
                            if (try labels.get(.{ .style = refId(run.style), .anchor = .start, .box = null, .markup = run.content, .math = true })) |rd| x += rd.design.width();
                            continue;
                        }
                        var words = std.mem.tokenizeScalar(u8, run.content, ' ');
                        while (words.next()) |word| {
                            const rd = try labels.get(.{ .style = refId(run.style), .anchor = .start, .box = null, .markup = word, .math = false }) orelse continue;
                            const w = rd.design.width();
                            if (x > 0 and x + space + w > inner) {
                                lines += 1;
                                x = w;
                            } else x += (if (x > 0) space else 0) + w;
                        }
                    },
                    .hard_break, .paragraph => {
                        lines += 1;
                        x = 0;
                    },
                    else => {},
                };
                h = @max(h, lines * pitch + 2 * padding);
            }
            if (!(h > 0)) h = 4;
        }
        ys[r + 1] = ys[r] - h;
    }
    return .{ .xs = xs, .ys = ys };
}

/// Table `t` of tile `tile` (prototype `proto`, face `face`) laid out.
fn tileTableGrid(a: Allocator, m: *const Model, labels: *Labels, tile: TileId, proto: model.TilePrototype, t: model.TileTable, face: Box) Allocator.Error!TableGrid {
    var cells: std.ArrayList(GridCell) = .empty;
    for (proto.tracks.items) |tt| {
        const cell = tt.cell orelse continue;
        if (cell.table != t.id) continue;
        try cells.append(a, .{ .row = cell.row, .col = cell.col, .style = tt.style, .items = try trackItems(a, m, tile, tt.*) });
    }
    return tableGrid(a, labels, t.columns, t.columns.len, t.rows, t.rows.len, measure.mmOf(t.padding), t.place.inset.inset(face), cells.items);
}

/// Table rules over grid `g`, in `t`'s pen and as its rules say.
fn gridRules(a: Allocator, m: *const Model, t: model.TileTable, g: TableGrid, out: *std.ArrayList(art.Shape)) Allocator.Error!void {
    if (t.pen.obj() == null or g.xs.len < 2 or g.ys.len < 2) return;
    const x0 = g.xs[0];
    const x1 = g.xs[g.xs.len - 1];
    const y0 = g.ys[g.ys.len - 1];
    const y1 = g.ys[0];
    const P = struct {
        fn p(x: f64, y: f64) Point {
            return .{ .x = x, .y = y };
        }
    }.p;
    for (g.ys[1 .. g.ys.len - 1], 1..) |y, k| {
        if ((k == 1 and t.rules.header) or (k > 1 and t.rules.rows)) if (try penLine(a, m, refId(t.pen), P(x0, y), P(x1, y))) |sh| try out.append(a, sh);
    }
    if (t.rules.columns) for (g.xs[1 .. g.xs.len - 1]) |x| if (try penLine(a, m, refId(t.pen), P(x, y0), P(x, y1))) |sh| try out.append(a, sh);
    if (t.rules.frame) {
        const corners = [_]Point{ P(x0, y0), P(x1, y0), P(x1, y1), P(x0, y1) };
        for (0..4) |k| if (try penLine(a, m, refId(t.pen), corners[k], corners[(k + 1) % 4])) |sh| try out.append(a, sh);
    }
}

/// A canvas table's cells: their content from its sheet range (a header
/// of the columns' names first, if it has one).
fn canvasTableCells(a: Allocator, m: *const Model, t: model.CanvasTable) Allocator.Error!struct { cells: []const GridCell, cols: usize, rows: usize } {
    const sh = m.sheetToRead(refId(t.source.sheet)) orelse return .{ .cells = &.{}, .cols = 0, .rows = 0 };
    const sp = t.span(sh);
    const head: usize = @intFromBool(t.source.header);
    var cells: std.ArrayList(GridCell) = .empty;
    const run = textItems;
    if (head == 1) for (0..sp.cols) |c| {
        const vc = sp.col0 + c;
        const text = sh.gridCell(t.source.header_row, vc);
        const st = if (t.header_style.obj() != null) t.header_style else t.style;
        try cells.append(a, .{ .row = 0, .col = c, .style = st, .items = try run(a, st, text) });
    };
    for (0..sp.rows) |r| {
        for (0..sp.cols) |c| {
            const vc = sp.col0 + c;
            const text = sh.gridCell(sp.row0 + r, vc);
            try cells.append(a, .{ .row = r + head, .col = c, .style = t.style, .items = try run(a, t.style, text) });
        }
    }
    return .{ .cells = cells.items, .cols = sp.cols, .rows = sp.rows + head };
}

/// A flow table laid out (Mnemopyx, 2026-12-17: tables in flows): its
/// grid, and each word of its cells where it goes.
pub const FlowTableLaid = struct {
    xs: []const f64,
    ys: []const f64,
    words: []const Word,

    pub const Word = struct {
        render: *const rendering.Render,
        style: StyleId,
        /// Its cell (row by row) and its bytes in that cell's markup.
        cell: u32,
        from: u32,
        len: u32,
        /// Its left edge along and the band of its line, mm.
        x: f64,
        band: Box,
    };
};

/// Flow table `t` laid out between `x0` and `x1`, its top at `top`: its
/// columns shared out, each cell's words (markup in `syntax`, in `style`;
/// the header row's in `header_style`) set greedily in lines of the
/// style's pitch, aligned as its column says, each row as tall as its
/// tallest cell, plus padding.
pub fn layFlowTable(a: Allocator, labels: *Labels, t: model.FlowTable, style: StyleId, header_style: StyleId, syntax: model.Markup, x0: f64, x1: f64, top: f64) Allocator.Error!FlowTableLaid {
    const ncols: usize = t.cols;
    const nrows = t.rows();
    const grid = try tableGrid(a, labels, t.columns, ncols, &.{}, 0, measure.mmOf(t.padding), .{ .x0 = x0, .x1 = x1, .y0 = top - 1e6, .y1 = top }, &.{});
    const xs = grid.xs;
    const ys = try a.alloc(f64, nrows + 1);
    ys[0] = top;
    var words: std.ArrayList(FlowTableLaid.Word) = .empty;
    const pad = t.padding;
    for (0..nrows) |r| {
        const st = if (r == 0 and t.header and header_style != .none) header_style else style;
        const ctx = labels.context(st);
        const cap = if (ctx) |c| c.cap_height else 2;
        const pitch: f64 = if (ctx) |c| c.line_pitch else 1.4 * cap;
        const space = 0.3 * cap;
        var row_lines: usize = 1;
        const row_first = words.items.len;
        for (0..ncols) |c| {
            const text = t.cell(r, c);
            const inner = @max(1e-3, xs[c + 1] - xs[c] - 2 * measure.mmOf(pad));
            const cell_first = words.items.len;
            var line: usize = 0;
            var x: f64 = 0;
            var line_first = words.items.len;
            const alignment: model.Align = if (c < t.alignments.len) t.alignments[c] else .start;
            const CellLine = struct {
                fn finish(ws: []FlowTableLaid.Word, used: f64, room: f64, al_: model.Align) void {
                    const shift = switch (al_) {
                        .start => 0,
                        .centre => @max(0, room - used) / 2,
                        .end => @max(0, room - used),
                    };
                    for (ws) |*w| w.x += shift;
                }
            };
            var i: usize = 0;
            while (i < text.len) {
                while (i < text.len and text[i] == ' ') i += 1;
                if (i >= text.len) break;
                const from = i;
                while (i < text.len and text[i] != ' ') i += 1;
                const word = text[from..i];
                const rd = try labels.get(.{ .style = st, .anchor = .start, .box = null, .markup = word, .syntax = syntax }) orelse continue;
                const w = rd.design.width();
                if (x > 0 and x + space + w > inner) {
                    CellLine.finish(words.items[line_first..], x, inner, alignment);
                    line += 1;
                    x = 0;
                    line_first = words.items.len;
                }
                if (x > 0) x += space;
                try words.append(a, .{ .render = rd, .style = st, .cell = @intCast(r * ncols + c), .from = @intCast(from), .len = @intCast(word.len), .x = xs[c] + measure.mmOf(pad) + x, .band = .{ .x0 = 0, .x1 = 0, .y0 = @floatFromInt(line), .y1 = 0 } });
                x += w;
            }
            CellLine.finish(words.items[line_first..], x, inner, alignment);
            if (words.items.len > cell_first) row_lines = @max(row_lines, line + 1);
        }
        const h = @as(f64, @floatFromInt(row_lines)) * pitch + 2 * measure.mmOf(pad);
        ys[r + 1] = ys[r] - h;
        // Each word's line as a band of the pitch, from the row's top.
        for (words.items[row_first..]) |*w| {
            const ln: f64 = w.band.y0;
            const y1 = ys[r] - measure.mmOf(pad) - ln * pitch;
            w.band = .{ .x0 = xs[0], .x1 = xs[ncols], .y0 = y1 - pitch, .y1 = y1 };
        }
    }
    return .{ .xs = xs, .ys = ys, .words = words.items };
}

/// Flow table `t`'s rules over its grid: in its pen, or with none a
/// hairline (0.2 mm) in the ink.
fn flowTableRules(a: Allocator, m: *const Model, t: model.FlowTable, g: FlowTableLaid) Allocator.Error![]const art.Shape {
    var out: std.ArrayList(art.Shape) = .empty;
    if (g.xs.len < 2 or g.ys.len < 2) return out.items;
    const x0 = g.xs[0];
    const x1 = g.xs[g.xs.len - 1];
    const y0 = g.ys[g.ys.len - 1];
    const y1 = g.ys[0];
    const RuleLine = struct {
        fn add(al: Allocator, mm: *const Model, pen: model.ObjectId, o: *std.ArrayList(art.Shape), p0: Point, p1: Point) Allocator.Error!void {
            if (pen != .none) {
                if (try penLine(al, mm, pen, p0, p1)) |sh| try o.append(al, sh);
                return;
            }
            const pts = try al.dupe(Point, &.{ p0, p1 });
            const ol = try geom.stroke.stroke(al, &.{.{ .pts = pts, .closed = false }}, .{ .width = 0.2, .cap = .butt, .join = .miter, .miter_limit = 4 }, model.figure_tolerance);
            if (ol.wires.len > 0) try o.append(al, .{ .name = "rule", .outline = ol, .paint = .{ .fill = .{ .solid = .{ .r = 0, .g = 0, .b = 0 } }, .pen = true } });
        }
    }.add;
    for (g.ys[1 .. g.ys.len - 1], 1..) |y, k| {
        if ((k == 1 and t.header and t.rules.header) or ((k > 1 or !t.header) and t.rules.rows)) try RuleLine(a, m, refId(t.pen), &out, .{ .x = x0, .y = y }, .{ .x = x1, .y = y });
    }
    if (t.rules.columns) for (g.xs[1 .. g.xs.len - 1]) |x| try RuleLine(a, m, refId(t.pen), &out, .{ .x = x, .y = y0 }, .{ .x = x, .y = y1 });
    if (t.rules.frame) {
        const cs = [_]Point{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
        for (0..4) |k| try RuleLine(a, m, refId(t.pen), &out, cs[k], cs[(k + 1) % 4]);
    }
    return out.items;
}

/// The text style of flow table item `index` of `items`: its own, else
/// the nearest run's before it (after it, for one first), else `fallback`.
fn flowTableStyle(items: []const model.Item, index: usize, fallback: StyleId) StyleId {
    const t = items[index].what.table;
    if (t.style.obj() != null) return refId(t.style);
    var k = index;
    while (k > 0) {
        k -= 1;
        if (items[k].what == .run and items[k].what.run.style.obj() != null) return refId(items[k].what.run.style);
    }
    for (items[index..]) |it| if (it.what == .run and it.what.run.style.obj() != null) return refId(it.what.run.style);
    return fallback;
}

/// Canvas table `t`'s grid.
fn canvasTableGrid(a: Allocator, labels: *Labels, t: model.CanvasTable, origin: geom.Point, cells: []const GridCell, cols: usize, rows: usize) Allocator.Error!TableGrid {
    const box: Box = .{ .x0 = origin.x, .x1 = origin.x + measure.mmOf(t.width), .y0 = origin.y - 1e6, .y1 = origin.y };
    return tableGrid(a, labels, t.table.columns, cols, t.table.rows, rows, measure.mmOf(t.table.padding), box, cells);
}

/// Tile `tile`'s tables' rules, in their pens.
fn tileTableRules(a: Allocator, m: *const Model, labels: *Labels, tile: TileId, proto: model.TilePrototype, face: Box) Allocator.Error![]const art.Shape {
    var out: std.ArrayList(art.Shape) = .empty;
    for (proto.tables) |t| {
        if (t.pen.obj() == null) continue;
        try gridRules(a, m, t, try tileTableGrid(a, m, labels, tile, proto, t, face), &out);
    }
    return out.items;
}

/// What a region's flow needs: the length, u, that would set its longest
/// paragraph (the items between hard breaks) in one segment.
pub const PlacedFlow = struct {
    /// The track holding the flow (in `flow_parent`): a thread's flow has
    /// one of these in each parent it runs through.
    region: usize,
    flow_parent: model.Parent,
    /// Laid out on a panel downstream, before where the flow enters it is
    /// known (see `Handoff`): nothing is placed in it yet.
    waiting: bool = false,
    natural: f64,
    /// How many segments the flow reached: kept origins past these are no
    /// longer needed (see `Model.trimSegments`).
    segments: usize = 0,
};

/// Where a thread's flow goes on into a panel downstream: the track it
/// enters (the first of its tracks there), the first piece of the flow
/// still to place (pieces as the pass cuts the flow), the number its next
/// segment takes, the paragraph style in force and whether the next line
/// starts the paragraph, and whether a wrap (not a break) ended the line
/// before. One panel's solve gives these for the next (`Placed.exits`).
pub const Handoff = struct {
    track: model.ObjectId,
    piece: usize,
    segment: usize,
    paragraph: ?model.ParaId,
    first_line: bool,
    soft: bool,
};

/// Where a word too long for its line was cut to wrap (no break
/// opportunity fitted): the end of that line, `along` mm into segment
/// `segment` of the flow of track `region` in `flow_parent`. Shown
/// while editing; not an issue.
pub const PlacedWrap = struct {
    region: usize,
    flow_parent: model.Parent,
    segment: usize,
    along: f64,
};

pub const Placed = struct {
    arena: std.heap.ArenaAllocator,
    /// Forced wraps in the panel's flows.
    wraps: []const PlacedWrap = &.{},
    /// Where the panel's threads go on into other panels.
    exits: []const Handoff = &.{},
    tiles: []const PlacedTile,
    /// Back faces (plan 5): a tile's back, drawn as its prototype's back
    /// face in its box, and their text; shown only on a print's reverse.
    backs: []const PlacedTile = &.{},
    back_labels: []const PlacedLabel = &.{},
    tracks: []const PlacedTrack = &.{},
    items: []const PlacedItem = &.{},
    /// The panel's line art, in the panel frame.
    art: []const PlacedArt = &.{},
    /// Paragraph rules, in the panel frame (drawn with the text).
    rules: []const PlacedRule = &.{},
    flows: []const PlacedFlow = &.{},
    labels: []const PlacedLabel,
    issues: []const Issue,
    /// The union of the tiles' pitch boxes, line art, and the ink of
    /// labels outside tiles.
    bounds: Box,
    /// The panel's outline, in the panel frame, when it is more than a
    /// plain rectangle: its edge path (Make panel), or its rectangle when
    /// it has cutouts. Null for a plain rectangle and for a workspace.
    edge: ?geom.Region = null,
    /// The panel's body: its edge with its cutouts and hole tiles cut out
    /// exactly (a hole across the edge leaves a notch; overlapping holes
    /// cut their union). Null when it has no edge. Should the cut not join
    /// up, the edge and the cutters together, filled even-odd.
    body: ?geom.Region = null,
    /// What turned the panel, last of all (`Model.faceMap`): everything
    /// here is as mapped by it already. For what is laid out by the
    /// panel's own box besides (folds, holes a feature drills).
    map: ?geom.Affine = null,
    /// What a print of it shows, when it shows only part (a panel's tile
    /// on a sheet, plan 8): text and art outside it are left out.
    clip: ?Box = null,

    pub fn deinit(p: *Placed) void {
        p.arena.deinit();
        p.* = undefined;
    }

    /// Region `region`'s segment origins as placed, in order, into `out`.
    pub fn origins(p: *const Placed, region: usize, out: []model.Segment) []model.Segment {
        var n: usize = 0;
        for (p.tracks) |t| if (t.region == region and t.track < out.len) {
            out[t.track] = t.origin;
            n = @max(n, t.track + 1);
        };
        return out[0..n];
    }

    /// What moving segment `seg` of region `region` must not land on, into
    /// `out`: every other segment on the panel, except the ones after it
    /// that only continue the path (past the `kept` origins), which follow.
    pub fn obstacles(p: *const Placed, region: usize, seg: usize, kept: usize, out: []Box) []Box {
        var n: usize = 0;
        for (p.tracks) |t| {
            if (t.region == region and (t.track == seg or (t.track > seg and t.track >= kept))) continue;
            if (n == out.len) break;
            out[n] = t.box;
            n += 1;
        }
        return out[0..n];
    }

    pub fn findTile(p: *const Placed, id: TileId) ?*const PlacedTile {
        for (p.tiles) |*t| if (t.id == id) return t;
        return null;
    }
};

/// Whether a render asked for a weight, slant or alphabet it did not get.
fn lacksVariant(diagnostics: []const rendering.Diagnostic) bool {
    for (diagnostics) |d| switch (d.kind) {
        .no_italic, .no_bold, .no_alphabet => return true,
        else => {},
    };
    return false;
}

/// Renders labels for one face table, caching each render.
pub const Labels = struct {
    /// Counts renders freed: a paragraph's setting kept (`ParaMemo`) is
    /// good while it stays the same, for this cache (`serial`) only.
    epoch: u64 = 0,
    serial: u64 = 0,
    gpa: Allocator,
    faces: []const *font.Face,
    /// The resolved fonts last given to `syncResolved`, which `sync` then
    /// keeps to; the caller resolves again when the model changes.
    resolved: ?*const fonts.Resolved = null,
    contexts: std.ArrayList(?Ctx) = .empty,
    /// Legends in no style of their own (`plain_style`): math as KaTeX
    /// sets it, in `fonts.plain_math`, text in the default face.
    plain: ?legend.Style = null,
    /// The glyphic contexts the styles became, remade when one changes.
    g: ?glyphic.Engine = null,
    /// The style each of `contexts` is for, in the model's order.
    ids: std.ArrayList(StyleId) = .empty,
    cache: std.HashMapUnmanaged(Key, Entry, KeyContext, 80) = .empty,
    /// Prototype sketches solved for a tile's size and parameters: their
    /// closed profiles in the sketch's frame (null: it did not solve), by
    /// a hash of the copy's ID, the size and the parameters.
    sketches: std.AutoHashMapUnmanaged(u64, SketchSolved) = .empty,
    sketch_arena: ?std.heap.ArenaAllocator = null,
    /// Renders of the cache drawn with a pen of their own (`penned`), by
    /// the render and the pen's width; dropped with it.
    pens: std.AutoHashMapUnmanaged(PenKey, *rendering.Render) = .empty,
    pen_arena: ?std.heap.ArenaAllocator = null,
    /// Whether to go on, asked as it lays out.
    stop: ?Stop = null,
    /// Renders dropped are kept until `bury`: what was laid out before may
    /// still be read, by another thread too. Each with the `turn` it was
    /// dropped in, which whoever lays out counts.
    keep: bool = false,
    turn: u64 = 0,
    dropped: std.ArrayList(Dropped) = .empty,

    const Dropped = struct { render: *rendering.Render, turn: u64 };

    const PenKey = struct { render: usize, width: u64 };

    /// Render `r` (the cache's) with its stroke fonts' glyphs drawn by a
    /// pen `width` mm wide; `r` itself when it has none.
    pub fn penned(l: *Labels, r: *const rendering.Render, width: f64) Allocator.Error!*const rendering.Render {
        const any = for (r.items) |it| {
            if (it == .glyph and l.faces[it.glyph.face].pen != null) break true;
        } else false;
        if (!any or !(width > 0)) return r;
        const key: PenKey = .{ .render = @intFromPtr(r), .width = @bitCast(width) };
        if (l.pens.get(key)) |p| return p;
        if (l.pen_arena == null) l.pen_arena = .init(l.gpa);
        const a = l.pen_arena.?.allocator();
        const out = try a.create(rendering.Render);
        out.* = r.*;
        const items = try a.dupe(rendering.Item, r.items);
        var more: f64 = 0;
        for (items) |*it| switch (it.*) {
            .glyph => |*g| if (l.faces[g.face].pen) |p| {
                const t = g.transform;
                const k = @sqrt(@abs(t.a * t.d - t.b * t.c));
                const grow = @max(0, (width - p.hair * k) / 2);
                more = @max(more, grow - g.grow);
                g.grow = grow;
            },
            .path => {},
        };
        out.items = items;
        if (!out.ink.isEmpty()) out.ink = .{ .x0 = out.ink.x0 - more, .y0 = out.ink.y0 - more, .x1 = out.ink.x1 + more, .y1 = out.ink.y1 + more };
        try l.pens.put(l.gpa, key, out);
        return out;
    }

    /// A style as last synced: a hash of all that sets its legends (size,
    /// rules, faces, its base's), and what glyphic made of it.
    const Ctx = struct { hash: u64, style: ?legend.Style };

    const Key = struct {
        style: StyleId,
        anchor: model.Align,
        /// The hard box relative to the anchor point; null for none.
        box: ?[4]f64,
        markup: []const u8,
        /// All math (an equation run), rather than a legend (text with
        /// math between dollars).
        math: bool = false,
        /// The markup language (a flow's).
        syntax: model.Markup = .latex,
        /// A Native run's marks.
        marks: glyphic.Marks = .{},
        /// Each line's open span, where art over the label closes the rest
        /// (each line's open stretch); empty for none.
        spans: []const ?[2]f64 = &.{},
    };

    const Entry = struct {
        render: ?*rendering.Render,
    };

    const KeyContext = struct {
        pub fn hash(_: KeyContext, k: Key) u64 {
            var h: std.hash.Wyhash = .init(0);
            h.update(std.mem.asBytes(&k.style));
            h.update(std.mem.asBytes(&k.anchor));
            h.update(std.mem.asBytes(&(k.box orelse [4]f64{ 0, 0, 0, 0 })));
            h.update(&.{@intFromBool(k.box != null)});
            h.update(k.markup);
            h.update(&.{@intFromBool(k.math)});
            h.update(&.{@intFromEnum(k.syntax)});
            h.update(&.{k.marks.bits()});
            for (k.spans) |sp| h.update(std.mem.asBytes(&(sp orelse [2]f64{ -1, -1 })));
            return h.final();
        }
        pub fn eql(_: KeyContext, x: Key, y: Key) bool {
            const boxes = if (x.box) |xb| (if (y.box) |yb| std.mem.eql(f64, &xb, &yb) else false) else y.box == null;
            if (x.spans.len != y.spans.len) return false;
            for (x.spans, y.spans) |p, q| {
                if ((p == null) != (q == null)) return false;
                if (p != null and !std.mem.eql(f64, &p.?, &q.?)) return false;
            }
            return x.style == y.style and x.anchor == y.anchor and x.math == y.math and x.syntax == y.syntax and x.marks.eql(y.marks) and boxes and std.mem.eql(u8, x.markup, y.markup);
        }
    };

    /// `faces` must outlive the cache.
    pub fn init(gpa: Allocator, faces: []const *font.Face) Labels {
        return .{ .gpa = gpa, .faces = faces, .serial = labels_made.fetchAdd(1, .monotonic) + 1 };
    }

    /// Why prototype sketch `ps` gave no shapes for `box` and `params`
    /// (null: it did, or it was never asked for there).
    /// The cached solve `sketchShapes` made for these arguments.
    pub fn sketchSolved(l: *const Labels, ps: model.PrototypeSketch, params: []const model.TileParam, box: Box, images: []const PictureImage) ?*const SketchSolved {
        return l.sketches.getPtr(sketchKey(ps, params, box, images));
    }

    /// Where a tile's sketch is placed: at its pitch box's corner (or
    /// centre), plus its offset.
    pub fn sketchMove(ps: model.PrototypeSketch, box: Box) geom.Affine {
        const at: geom.Point = if (ps.centred) .{ .x = (box.x0 + box.x1) / 2, .y = (box.y0 + box.y1) / 2 } else .{ .x = box.x0, .y = box.y0 };
        return geom.Affine.translate(at.x + ps.offset.x, at.y + ps.offset.y);
    }

    pub fn sketchFault(l: *const Labels, ps: model.PrototypeSketch, params: []const model.TileParam, box: Box, images: []const PictureImage) ?SketchFault {
        const got = l.sketches.get(sketchKey(ps, params, box, images)) orelse return null;
        return got.fault;
    }

    fn sketchKey(ps: model.PrototypeSketch, params: []const model.TileParam, box: Box, images: []const PictureImage) u64 {
        var h: std.hash.Wyhash = .init(1);
        for (images) |im| {
            h.update(im.name);
            h.update(std.mem.asBytes(&im.image));
            h.update(std.mem.asBytes(&im.aspect));
        }
        h.update(std.mem.asBytes(&ps.id));
        h.update(std.mem.asBytes(&ps.version));
        h.update(std.mem.asBytes(&box.width()));
        h.update(std.mem.asBytes(&box.height()));
        for (params) |p| {
            h.update(p.name);
            h.update(std.mem.asBytes(&p.value));
        }
        return h.final();
    }

    /// A tile's shapes from its prototype's sketch: the sketch solved with
    /// its size parameters set to the pitch box's size (mm) and the tile's
    /// own parameters, its closed profiles placed at the pitch box's corner
    /// (or centre, `centred`) plus the offset, each drawn as an outline. Null when it does not
    /// solve to full constraint, or solves inside out (`sketchFault` says
    /// why). Solutions are cached.
    pub fn sketchShapes(l: *Labels, a: Allocator, ps: model.PrototypeSketch, params: []const model.TileParam, box: Box, images: []const PictureImage) Allocator.Error!?[]const art.Shape {
        const key = sketchKey(ps, params, box, images);
        const got = if (l.sketches.get(key)) |hit| hit else blk: {
            if (l.sketch_arena == null) l.sketch_arena = .init(l.gpa);
            const got = solveTileSketch(l.gpa, l.sketch_arena.?.allocator(), ps, params, box, images) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                // Anything else: it does not solve here.
                else => SketchSolved{ .fault = .not_solved },
            };
            try l.sketches.put(l.gpa, key, got);
            break :blk got;
        };
        const cs = got.wires orelse return null;
        const at: geom.Point = if (ps.centred) .{ .x = (box.x0 + box.x1) / 2, .y = (box.y0 + box.y1) / 2 } else .{ .x = box.x0, .y = box.y0 };
        const move = geom.Affine.translate(at.x + ps.offset.x, at.y + ps.offset.y);
        const shapes = try a.alloc(art.Shape, got.pictures.len + cs.len);
        // Pictures under the outlines.
        for (got.pictures, shapes[0..got.pictures.len]) |pic, *sh| {
            const ip: art.ImagePaint = .{ .image = pic.image, .uv = pic.uv, .tint = pic.tint };
            sh.* = .{
                .name = "picture",
                .outline = try pic.outline.transformed(a, move),
                .paint = .{ .fill = .{ .image = ip.transformed(move) } },
            };
        }
        for (cs, shapes[got.pictures.len..]) |c, *sh| {
            const one = try a.alloc(geom.Wire, 1);
            one[0] = c;
            sh.* = .{
                .name = "sketch",
                .outline = try (geom.Region{ .wires = one }).transformed(a, move),
                .paint = .{ .edge = .hex("#1d1d1b"), .edge_width = 0.15 },
            };
        }
        return shapes;
    }

    fn solveTileSketch(gpa: Allocator, keep: Allocator, ps: model.PrototypeSketch, params: []const model.TileParam, box: Box, images: []const PictureImage) !SketchSolved {
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();
        var sk = try ps.sketch.clone(sa);
        var buf: [64]u8 = undefined;
        // No size parameter: a sketch of one size (external geometry, say).
        if (ps.width_param.len > 0) try sk.setParam(sa, ps.width_param, try std.fmt.bufPrint(&buf, "{d}", .{box.width()}));
        if (ps.height_param.len > 0) try sk.setParam(sa, ps.height_param, try std.fmt.bufPrint(&buf, "{d}", .{box.height()}));
        for (params) |p| for (sk.params.items) |sp| if (std.mem.eql(u8, sp.name, p.name)) {
            try sk.setParam(sa, p.name, try std.fmt.bufPrint(&buf, "{d}", .{p.value}));
        };
        // An expression with no value at this size would leave the value
        // from the size it was drawn at: it does not solve here.
        for (sk.constraints.items, 0..) |c, ci| {
            if (c.driving and sk.exprError(@intCast(ci)) != null) return .{ .fault = .{ .expression = @intCast(ci) } };
        }
        // Each picture's proportions its image's; then, once its window is
        // known, cover or contain set to meet it the right way.
        const lib = model.sketch_.library;
        const pics = try lib.pictures(&sk, sa);
        const pic_images = try sa.alloc(?PictureImage, pics.len);
        for (pics, pic_images) |g, *pi| {
            pi.* = null;
            const link = sk.pictureLink(g) orelse continue;
            for (images) |im| if (std.mem.eql(u8, im.name, link.name)) {
                pi.* = im;
                break;
            };
            if (pi.* == null and link.image != 0) pi.* = .{ .name = link.name, .image = @enumFromInt(link.image), .aspect = (sk.groups.get(g) catch unreachable).prop("aspect") orelse 1 };
            if (pi.*) |im| _ = lib.refitPicture(&sk, g, im.aspect, (sk.groups.get(g) catch unreachable).prop("aspect") orelse 1);
        }
        var res = try sk.solve(gpa);
        var again = false;
        for (pics, pic_images) |g, pi| {
            const im = pi orelse continue;
            const shp = lib.pictureShape(&sk, g) orelse continue;
            const ww = std.math.hypot(shp.window[1].x - shp.window[0].x, shp.window[1].y - shp.window[0].y);
            const wh = std.math.hypot(shp.window[3].x - shp.window[0].x, shp.window[3].y - shp.window[0].y);
            if (wh > 0 and lib.refitPicture(&sk, g, im.aspect, ww / wh)) again = true;
        }
        if (again) res = try sk.solve(gpa);
        const an = try sk.analyse(gpa, sa);
        if (!res.solved or an.conflicting.len > 0) return .{ .fault = if (an.conflicting.len > 0) .{ .conflicting = an.conflicting[0] } else .not_solved };
        if (!an.fully_constrained) return .{ .fault = .{ .free = an.dof } };
        // Solved, but inside out: not the shape drawn.
        if (sk.turnedOver(&ps.sketch)) |g| return .{ .fault = .{ .turned_over = g } };
        const prof = try sk.profiles(sa);
        if (prof.wires.len == 0) return .{ .fault = .no_profile };
        const out = try keep.alloc(geom.Wire, prof.wires.len);
        for (prof.wires, out) |c, *o| o.* = .{ .segments = try keep.dupe(geom.Segment, c.segments) };
        var solved: std.ArrayList(SolvedPicture) = .empty;
        for (pics, pic_images) |g, pi| {
            const im = pi orelse continue;
            const shp = lib.pictureShape(&sk, g) orelse continue;
            const uv = shp.uv() orelse continue;
            // Clipped to its window, and to its frame.
            const quad = [4]Point{ shp.bl, shp.br, Point{ .x = shp.br.x + shp.tl.x - shp.bl.x, .y = shp.br.y + shp.tl.y - shp.bl.y }, shp.tl };
            const R = struct {
                fn loop(al: Allocator, p: []const Point) !geom.Region {
                    const segs = try al.alloc(geom.Segment, p.len);
                    for (segs, 0..) |*sg, i| sg.* = .{ .line = .{ p[i], p[(i + 1) % p.len] } };
                    const cs = try al.alloc(geom.Wire, 1);
                    cs[0] = .{ .segments = segs };
                    return .{ .wires = cs };
                }
            };
            const clipped = try geom.boolean.clip(keep, &.{try R.loop(keep, &shp.window)}, try R.loop(keep, &quad));
            if (clipped.len == 0) continue;
            try solved.append(keep, .{ .image = im.image, .uv = uv, .outline = clipped[0], .tint = im.tint });
        }
        return .{ .wires = out, .pictures = solved.items, .sketch = try sk.clone(keep) };
    }

    pub fn deinit(l: *Labels) void {
        l.sketches.deinit(l.gpa);
        if (l.sketch_arena) |*ar| ar.deinit();
        l.clear();
        l.bury(std.math.maxInt(u64));
        l.dropped.deinit(l.gpa);
        l.pens.deinit(l.gpa);
        if (l.pen_arena) |*ar| ar.deinit();
        l.cache.deinit(l.gpa);
        l.contexts.deinit(l.gpa);
        l.ids.deinit(l.gpa);
        if (l.g) |*g| g.deinit();
        l.* = undefined;
    }

    /// Drops every cached render.
    pub fn clear(l: *Labels) void {
        var it = l.cache.iterator();
        while (it.next()) |e| l.free(e.key_ptr.*, e.value_ptr.*);
        l.cache.clearRetainingCapacity();
    }

    fn free(l: *Labels, k: Key, e: Entry) void {
        // A render freed: what was kept that may point into it goes (the
        // penned copies stay in their arena: a placement may hold one).
        l.epoch +%= 1;
        l.pens.clearRetainingCapacity();
        l.gpa.free(k.markup);
        l.gpa.free(k.spans);
        if (e.render) |r| {
            // (Without room to remember it, better lost than freed while read.)
            if (l.keep) return l.dropped.append(l.gpa, .{ .render = r, .turn = l.turn }) catch {};
            r.deinit();
            l.gpa.destroy(r);
        }
    }

    /// Frees the renders dropped that nothing reads any more, turn `shown`
    /// being the oldest still read.
    pub fn bury(l: *Labels, shown: u64) void {
        var n: usize = 0;
        for (l.dropped.items) |d| {
            if (d.turn > shown) {
                l.dropped.items[n] = d;
                n += 1;
                continue;
            }
            d.render.deinit();
            l.gpa.destroy(d.render);
        }
        l.dropped.shrinkRetainingCapacity(n);
    }

    /// Brings the style contexts up to date with the model, dropping renders
    /// of any style that changed. Without resolved fonts (see
    /// `syncResolved`), every style is set in face 0.
    pub fn sync(l: *Labels, m: *const Model) Allocator.Error!void {
        const faces = if (l.resolved) |r| r.faces.items else l.faces;
        var changed = l.g == null;
        if (faces.ptr != l.faces.ptr or faces.len != l.faces.len) {
            l.faces = faces;
            for (l.contexts.items) |*c| c.* = null;
            l.clear();
            changed = true;
        }
        const n = m.styles.items.len;
        while (l.contexts.items.len < n) try l.contexts.append(l.gpa, null);
        while (l.ids.items.len < n) try l.ids.append(l.gpa, .none);
        for (m.styles.items, 0..) |st, i| {
            const cur = &l.contexts.items[i];
            // A style now in another style's place: its context is new.
            if (l.ids.items[i] != st.id) {
                if (l.ids.items[i] != .none) l.dropStyle(l.ids.items[i]);
                l.ids.items[i] = st.id;
                cur.* = null;
            }
            const h = l.styleHash(m, st.id, 0);
            if (cur.*) |c| if (c.hash == h) continue;
            cur.* = .{ .hash = h, .style = null };
            changed = true;
            l.dropStyle(st.id);
            // Renders cached under `.none` (the first style) too.
            if (i == 0) l.dropStyle(.none);
        }
        if (!changed) return;
        // The glyphic contexts, made again for every style: renders keep
        // nothing of them, so those of unchanged styles stay.
        if (l.g) |*g| g.deinit();
        l.g = glyphic.Engine.init(l.gpa);
        const g = &l.g.?;
        l.plain = null;
        if (l.faces.len > 0) {
            const plain_st: model.TextStyle = .{ .cap_height = 1 };
            const plain_roles: []const fonts.RoleFace = if (l.resolved) |r| r.plain.items else &.{};
            // Its words (\mathrm) in the math face too, as KaTeX sets them
            // in its own roman, else the default face.
            const text_face = for (plain_roles) |rf| {
                if (rf.face < l.faces.len) break l.faces[rf.face];
            } else l.faces[0];
            l.plain = legend.contextOf(g, l.faces, plain_st, plain_roles, text_face, "plain") catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            // Variables in italic, as TeX sets them.
            if (l.plain) |p| g.setFor(p.id, .{ .kind = .variable }, .shape, .{ .choice = @intFromEnum(glyphic.param.Shape.italic) }) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
        }
        var buf: [32]u8 = undefined;
        for (m.styles.items, 0..) |st, i| {
            // No faces at all: nothing can be set.
            if (l.faces.len == 0) break;
            const name = std.fmt.bufPrint(&buf, "style{d}", .{i}) catch unreachable;
            l.contexts.items[i].?.style = legend.contextOf(g, l.faces, st.*, l.roles(st.id), l.textFace(m, st.id), name) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
        }
        // Bases, now every style has its context.
        for (m.styles.items, 0..) |st, i| {
            const own = l.contexts.items[i].?.style orelse continue;
            const bi = m.styleIndex(refId(st.base)) orelse continue;
            if (st.base.obj() == null) continue;
            if (l.contexts.items[bi].?.style) |b| g.style(own.id).base = b.id;
        }
    }

    /// As `sync`, with the face table and the styles' faces that resolving
    /// the model's fonts gave (see `fonts.resolve`). A changed face table
    /// drops every render.
    pub fn syncResolved(l: *Labels, r: *const fonts.Resolved) Allocator.Error!void {
        l.resolved = r;
        l.faces = r.faces.items;
        for (l.contexts.items) |*c| c.* = null;
        l.clear();
        if (l.g) |*g| g.deinit();
        l.g = null;
    }

    fn roles(l: *const Labels, id: StyleId) []const fonts.RoleFace {
        return if (l.resolved) |r| r.of(id) else &.{};
    }

    /// The face style `id` sets text in: its own, else its base's, else
    /// face 0.
    fn textFace(l: *const Labels, m: *const Model, id: StyleId) *font.Face {
        var at = id;
        var n: usize = 0;
        while (at != .none and n <= m.styles.items.len) : (n += 1) {
            for (l.roles(at)) |rf| if (std.mem.eql(u8, rf.role, "text") and rf.face < l.faces.len) return l.faces[rf.face];
            at = if (m.styleIndex(at)) |i| refId(m.styles.items[i].base) else .none;
        }
        return l.faces[0];
    }

    /// A hash of all that sets style `id`'s legends, its base's included.
    fn styleHash(l: *const Labels, m: *const Model, id: StyleId, depth: usize) u64 {
        const i = m.styleIndex(id) orelse return 0;
        const st = m.styles.items[i].*;
        var h: std.hash.Wyhash = .init(0x5713);
        h.update(std.mem.asBytes(&st.cap_height));
        h.update(std.mem.asBytes(&(st.em_size orelse @as(f64, -1))));
        h.update(std.mem.asBytes(&(st.line_pitch orelse @as(f64, -1))));
        for (st.rules.items) |r| {
            h.update(&.{if (r.kind) |k| @as(u8, @backingInt(k)) else 255});
            h.update(std.mem.asBytes(&r.param));
            switch (r.value) {
                .number => |x| h.update(std.mem.asBytes(&x)),
                .choice => |c| h.update(&.{c}),
                .flag => |f| h.update(&.{@intFromBool(f)}),
                .name => |t| h.update(t),
            }
        }
        for (l.roles(id)) |rf| {
            h.update(rf.role);
            h.update(std.mem.asBytes(&rf.face));
        }
        if (st.base.obj() != null and depth < 16) {
            const bh = l.styleHash(m, refId(st.base), depth + 1);
            h.update(std.mem.asBytes(&bh));
        }
        return h.final();
    }

    fn dropStyle(l: *Labels, style: StyleId) void {
        var it = l.cache.iterator();
        while (it.next()) |e| {
            if (e.key_ptr.style != style) continue;
            const k = e.key_ptr.*;
            const v = e.value_ptr.*;
            l.cache.removeByPtr(e.key_ptr);
            l.free(k, v);
            it = l.cache.iterator();
        }
    }

    fn index(l: *const Labels, style: StyleId) ?usize {
        const i: usize = if (style == .none) 0 else for (l.ids.items, 0..) |id, k| {
            if (id == style) break k;
        } else return null;
        return if (i < l.contexts.items.len and l.contexts.items[i] != null) i else null;
    }

    /// Legends in no style of the document's: ordinary math, as KaTeX sets
    /// it (a sheet's cells; the owner, 2026-12-12).
    pub const plain_style: StyleId = @enumFromInt(std.math.maxInt(u32));

    /// Text style `style` as legends are set in it (`.none`: the first
    /// style); null when it cannot be used.
    pub fn context(l: *const Labels, style: StyleId) ?*const legend.Style {
        if (style == plain_style) return if (l.plain) |*p| p else null;
        const i = l.index(style) orelse return null;
        if (l.contexts.items[i].?.style) |*st| return st;
        return null;
    }

    /// `markup` (a legend: text with math between dollars) set on one line
    /// in style `style` (`.none`: the first style), as a label is: from the
    /// cache or made now; null when the style cannot be used or the markup
    /// does not set. Its geometry is mm, its origin on the baseline at the
    /// start; owned by the cache, valid until it next changes.
    pub fn line(l: *Labels, style: StyleId, markup: []const u8) Allocator.Error!?*const rendering.Render {
        return l.get(.{ .style = style, .anchor = .start, .box = null, .markup = markup });
    }

    /// `line` in a flow's markup language, all math when `math` (an
    /// equation run's source, without dollars).
    pub fn lineIn(l: *Labels, style: StyleId, markup: []const u8, syntax: model.Markup, math: bool) Allocator.Error!?*const rendering.Render {
        return l.get(.{ .style = style, .anchor = .start, .box = null, .markup = markup, .math = math, .syntax = syntax });
    }

    /// The render for a label, from the cache or made now; null when the
    /// style cannot be used.
    fn get(l: *Labels, k: Key) Allocator.Error!?*const rendering.Render {
        if (l.cache.get(k)) |e| return e.render;
        const st = l.context(k.style) orelse return null;
        const render: ?*rendering.Render = blk: {
            const r = legend.renderIn(l.gpa, &l.g.?, l.faces, st.*, k.markup, if (k.math) .math else .legend, k.syntax, k.marks) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => break :blk null,
            };
            const p = try l.gpa.create(rendering.Render);
            p.* = r;
            break :blk p;
        };
        var owned = k;
        owned.markup = try l.gpa.dupe(u8, k.markup);
        owned.spans = try l.gpa.dupe(?[2]f64, k.spans);
        try l.cache.put(l.gpa, owned, .{ .render = render });
        return render;
    }
};

/// (`Canceled` only when `Labels.stop` says so.)
pub const Error = Allocator.Error || spring.Error || error{Canceled};

/// A tile placed so far that reaches past its segment's band.
const Tall = struct { box: Box, seg: usize };

/// Pieces of the flow pass for one track.
const Flow = struct {
    m: *const Model,
    region: *const model.TileRegion,
    rows: bool,
    length: f64,
    ri: usize,
    items: []const model.Item,
    segs_of: []const usize,
    spans: []const [2]f64,
    dropped: []const bool,
    dup: []const bool,
    keepouts: []const KeepOut = &.{},
    /// Which pieces are spaces between words (stretched when justified).
    stretch: []const bool = &.{},
    /// Each piece's further shift along, where a justified line stretches
    /// its spaces; set when the flow leaves its segment.
    extra: []f64 = &.{},
    /// The cap height of the track's style, as its font resolves it; 0
    /// for a track with no style.
    cap: f64 = 0,

    /// Where a row's text baseline sits (see `baselineIn`).
    fn baseline(f: Flow, band: Box) f64 {
        return baselineIn(band, f.cap);
    }

    /// Tile `id`'s pitch box at `start` mm along a segment with band
    /// `band`: from the band's top (a row) or start edge (a column), or, in
    /// a row, set on its baseline when its prototype has one.
    fn tileBox(f: Flow, id: TileId, band: Box, start: f64) Box {
        const t = f.m.tileConst(id);
        const proto = f.m.proto(t.protoId()).*;
        const unit = proto.unitIn(f.region.pitchMm());
        const w = t.w * unit;
        const h = t.h * unit;
        if (!f.rows) {
            const y1 = band.y1 - start;
            return .{ .x0 = band.x0, .x1 = band.x0 + w, .y1 = y1, .y0 = y1 - h };
        }
        const x0 = band.x0 + start;
        if (proto.baseline) |b| {
            const y0 = f.baseline(band) - b * unit;
            return .{ .x0 = x0, .x1 = x0 + w, .y0 = y0, .y1 = y0 + h };
        }
        return .{ .x0 = x0, .x1 = x0 + w, .y1 = band.y1, .y0 = band.y1 - h };
    }

    /// The first start at or after `start` where `size` along misses every
    /// closed stretch.
    fn clear(closed: []const [2]f64, start: f64, size: f64) f64 {
        var at = start;
        var moved = true;
        while (moved) {
            moved = false;
            for (closed) |c| if (at < c[1] - 1e-9 and at + size > c[0] + 1e-9) {
                at = c[1];
                moved = true;
            };
        }
        return at;
    }

    /// Finishes segment `seg` (items `first` up to `stop`): sets its
    /// alignment shift (none where tiles from before close stretches of
    /// it, so its content stays clear of them), and records its tiles that
    /// reach past its band. One reaching back into the segments before is
    /// flagged: their content is not moved.
    fn leave(f: Flow, a: Allocator, path: *Path, shifts: *std.ArrayList(f64), tall: *std.ArrayList(Tall), issues: *std.ArrayList(Issue), seg: usize, first: usize, stop: usize, has_closed: bool, line: Line) Allocator.Error!void {
        // Where its content ends: its last piece but a space left at the
        // end by a wrap.
        var content_end: f64 = line.lo;
        for (first..stop) |k| {
            if (f.dropped[k] or f.dup[k] or f.segs_of[k] != seg) continue;
            if (k < f.stretch.len and f.stretch[k]) continue;
            content_end = @max(content_end, f.spans[k][1]);
        }
        const free = @max(0, line.hi - content_end);
        const alignment: model.ParagraphAlign = line.alignment orelse switch (path.regionOf(seg).alignment) {
            .start => .start,
            .centre => .centre,
            .end => .end,
        };
        const sh: f64 = if (has_closed) 0 else switch (alignment) {
            .start, .justify => 0,
            .centre => free / 2,
            .end => free,
        };
        try shifts.append(a, sh);
        // Justified, and ended by a wrap (not the paragraph's last line):
        // the spaces between its words share what is left.
        if (alignment == .justify and line.soft and !has_closed and free > 0 and f.extra.len > 0) {
            var n: usize = 0;
            for (first..stop) |k| {
                if (f.dropped[k] or f.segs_of[k] != seg or !f.stretch[k]) continue;
                if (f.spans[k][1] > content_end + 1e-9) continue;
                n += 1;
            }
            if (n > 0) {
                const each = free / @as(f64, @floatFromInt(n));
                var acc: f64 = 0;
                for (first..stop) |k| {
                    if (f.dropped[k] or f.segs_of[k] != seg) continue;
                    f.extra[k] = acc;
                    if (f.stretch[k] and f.spans[k][1] <= content_end + 1e-9) {
                        acc += each;
                        f.extra[k] = acc - each;
                    }
                }
            }
        }
        const band = path.boxes.items[seg];
        const tol = 1e-9;
        for (first..stop) |k| {
            if (f.dropped[k] or f.dup[k] or f.segs_of[k] != seg) continue;
            const id = f.items[k].tileOf() orelse continue;
            const b = f.tileBox(id, band, f.spans[k][0] + sh + (if (k < f.extra.len) f.extra[k] else 0));
            const beyond = if (f.rows) b.y0 < band.y0 - tol else b.x1 > band.x1 + tol;
            const behind = if (f.rows) b.y1 > band.y1 + tol else b.x0 < band.x0 - tol;
            if (beyond) try tall.append(a, .{ .box = b, .seg = seg });
            if (behind and seg > 0) try issues.append(a, .{ .kind = .tall_item, .tile = id, .region = f.ri, .row = seg });
        }
    }

    /// Starts segment `seg`: makes it, and works out the stretches of it
    /// that tiles from earlier segments close.
    fn enter(f: Flow, a: Allocator, path: *Path, seg: usize, tall: []const Tall, up: []const UpKeep, closed: *std.ArrayList([2]f64)) Allocator.Error!void {
        try path.ensure(a, seg);
        const band = path.boxes.items[seg];
        closed.clearRetainingCapacity();
        for (tall) |t| {
            if (t.seg >= seg or !model.overlaps(t.box, band)) continue;
            const c: [2]f64 = if (f.rows)
                .{ @max(t.box.x0, band.x0) - band.x0, @min(t.box.x1, band.x1) - band.x0 }
            else
                .{ band.y1 - @min(t.box.y1, band.y1), band.y1 - @max(t.box.y0, band.y0) };
            try closed.append(a, c);
        }
        for (up) |u| if (u.seg == seg) try closed.append(a, u.stretch);
        for (f.keepouts) |k| try k.closes(a, f.rows, band, closed);
    }
};

/// Where a row's text baseline sits in a segment's band `band`: capitals
/// of cap height `cap` centred across it (the band's middle for 0). The
/// ground (ground.zig) puts v2's baselines where v1's are by it.
pub fn baselineIn(band: Box, cap: f64) f64 {
    return (band.y0 + band.y1 - cap) / 2;
}

/// How one segment's content is set: between `lo` and `hi` along it (its
/// paragraph's indents), aligned as its paragraph says (null: as its
/// track says), and whether a wrap ended it (so a justified one fills).
pub const Line = struct {
    lo: f64,
    hi: f64,
    alignment: ?model.ParagraphAlign = null,
    soft: bool = false,
};

/// Line art the tracks flow around: its bounds, and for ink its outline
/// flattened to polygons, mm in the panel frame.
pub const KeepOut = struct {
    box: Box,
    /// Empty to wrap by the bounds.
    polys: []const []const Point,
    clearance: f64,
    /// Kept inside rather than out (a shaped container's ink area, which
    /// its own tracks fit: the owner, 2026-12-02): closes what lies
    /// outside its polygons.
    inside: bool = false,
    /// Lines may run along its edge (a track's own outline, as wide as the
    /// track): measured a hair inside each band.
    flush: bool = false,
    /// Kept inside: how far down it holds rows (a panel's bottom edge, below
    /// its ink area; a track's outline's lowest).
    ends_at: f64 = 0,

    /// Outline `o` (shifted by `d`) as a keep-out, its curves flattened.
    pub fn ofOutline(a: Allocator, o: geom.Region, d: Point, clearance: f64, inside: bool) Allocator.Error!KeepOut {
        var polys: std.ArrayList([]const Point) = .empty;
        var wb: Box = .empty;
        for (o.wires) |c| {
            var pts: std.ArrayList(Point) = .empty;
            for (c.segments) |sg| {
                if (pts.items.len == 0) try pts.append(a, sg.start());
                const n: usize = if (sg == .line) 1 else 16;
                for (1..n + 1) |i| try pts.append(a, pointOn(sg, @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
            }
            for (pts.items) |*q| {
                q.* = .{ .x = q.x + d.x, .y = q.y + d.y };
                wb = wb.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
            }
            try polys.append(a, pts.items);
        }
        return .{ .box = wb, .polys = polys.items, .clearance = clearance, .inside = inside };
    }

    /// Line art `pa` as a keep-out: `mx` its own frame to the panel's, `b`
    /// its bounds there.
    pub fn of(a: Allocator, pa: model.PanelArt, mx: geom.Affine, b: Box) Allocator.Error!KeepOut {
        // A figure's placement with a wrap: its tracks flow round the wrap,
        // which holds the clearance already.
        if (pa.figure.obj() != null and pa.wrap != .none) if (pa.border.fractions() != null) {
            const o = try pa.borderOutline(a, mx);
            var polys: std.ArrayList([]const Point) = .empty;
            var wb: Box = .empty;
            for (o.wires) |c| {
                var pts: std.ArrayList(Point) = .empty;
                for (c.segments) |sg| {
                    if (pts.items.len == 0) try pts.append(a, sg.start());
                    const n: usize = if (sg == .line) 1 else 16;
                    for (1..n + 1) |i| try pts.append(a, pointOn(sg, @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
                }
                for (pts.items) |q| wb = wb.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
                try polys.append(a, pts.items);
            }
            return .{ .box = wb, .polys = polys.items, .clearance = 0 };
        };
        if (pa.wrap != .ink) return .{ .box = b, .polys = &.{}, .clearance = pa.clearance };
        var polys: std.ArrayList([]const Point) = .empty;
        for (pa.shapes) |sh| for (sh.outline.wires) |c| {
            var pts: std.ArrayList(Point) = .empty;
            for (c.segments) |sg| {
                if (pts.items.len == 0) try pts.append(a, sg.start());
                const n: usize = switch (sg) {
                    .line => 1,
                    else => 16,
                };
                for (1..n + 1) |i| try pts.append(a, pointOn(sg, @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
            }
            for (pts.items) |*q| q.* = mx.apply(q.*);
            try polys.append(a, pts.items);
        };
        return .{ .box = b, .polys = polys.items, .clearance = pa.clearance };
    }

    /// The stretches it closes along a segment with band `band`, added to
    /// `out`: where its ink (or its box), grown by the clearance, crosses
    /// the band. Ink is measured on lines across the band, as contact
    /// profiles measure glyphs, so a gap in the art leaves an open span.
    pub fn closes(k: KeepOut, a: Allocator, rows: bool, band: Box, out: *std.ArrayList([2]f64)) Allocator.Error!void {
        if (k.inside) return k.closesOutside(a, rows, band, out);
        const c = k.clearance;
        const grown: Box = .{ .x0 = k.box.x0 - c, .x1 = k.box.x1 + c, .y0 = k.box.y0 - c, .y1 = k.box.y1 + c };
        if (k.box.isEmpty() or !model.overlaps(grown, band)) return;
        // Spans along the band's length axis (x for rows, y for columns).
        var spans: std.ArrayList([2]f64) = .empty;
        if (k.polys.len == 0) {
            try spans.append(a, if (rows) .{ grown.x0, grown.x1 } else .{ grown.y0, grown.y1 });
        } else {
            const lo = (if (rows) band.y0 else band.x0) - c;
            const hi = (if (rows) band.y1 else band.x1) + c;
            const lines = 12;
            var cross: std.ArrayList(struct { at: f64, dir: i32 }) = .empty;
            for (0..lines + 1) |i| {
                const v = lo + (hi - lo) * @as(f64, @floatFromInt(i)) / lines;
                cross.clearRetainingCapacity();
                for (k.polys) |poly| for (poly, 0..) |p, j| {
                    const q = poly[(j + 1) % poly.len];
                    const pa = if (rows) p.y else p.x;
                    const qa = if (rows) q.y else q.x;
                    const pb = if (rows) p.x else p.y;
                    const qb = if (rows) q.x else q.y;
                    const up = pa <= v and v < qa;
                    const down = qa <= v and v < pa;
                    if (!up and !down) continue;
                    const t = (v - pa) / (qa - pa);
                    try cross.append(a, .{ .at = pb + (qb - pb) * t, .dir = if (up) 1 else -1 });
                };
                std.mem.sort(@TypeOf(cross.items[0]), cross.items, {}, struct {
                    fn lt(_: void, x: @TypeOf(cross.items[0]), y: @TypeOf(cross.items[0])) bool {
                        return x.at < y.at;
                    }
                }.lt);
                // Nonzero: inside wherever the winding is not zero.
                var wind: i32 = 0;
                var from: f64 = 0;
                for (cross.items) |x| {
                    const was = wind;
                    wind += x.dir;
                    if (was == 0 and wind != 0) from = x.at;
                    if (was != 0 and wind == 0) try spans.append(a, .{ from - c, x.at + c });
                }
            }
        }
        if (spans.items.len == 0) return;
        std.mem.sort([2]f64, spans.items, {}, struct {
            fn lt(_: void, x: [2]f64, y: [2]f64) bool {
                return x[0] < y[0];
            }
        }.lt);
        // Merged, clipped to the band, and measured along it from its start.
        const b0 = if (rows) band.x0 else band.y0;
        const b1 = if (rows) band.x1 else band.y1;
        var cur = spans.items[0];
        for (spans.items[1..]) |sp| {
            if (sp[0] <= cur[1]) {
                cur[1] = @max(cur[1], sp[1]);
                continue;
            }
            try addSpan(a, out, rows, band, cur, b0, b1);
            cur = sp;
        }
        try addSpan(a, out, rows, band, cur, b0, b1);
    }

    /// Kept inside: the stretches of the band not inside its polygons
    /// (nonzero) on every one of the lines across it, so what is set
    /// there lies wholly inside.
    fn closesOutside(k: KeepOut, a: Allocator, rows: bool, band: Box, out: *std.ArrayList([2]f64)) Allocator.Error!void {
        const b0 = if (rows) band.x0 else band.y0;
        const b1 = if (rows) band.x1 else band.y1;
        // Past the end of the outline text goes on, flagged as past it (it
        // was put thousands of rows down, where the search gave up).
        if (rows and band.y1 <= k.ends_at + 1e-6) return;
        if (k.flush and (if (rows) band.y1 <= k.box.y0 + 1e-6 or band.y0 >= k.box.y1 - 1e-6 else band.x0 >= k.box.x1 - 1e-6 or band.x1 <= k.box.x0 + 1e-6)) return;
        var open: std.ArrayList([2]f64) = .empty;
        try open.append(a, .{ b0, b1 });
        const hair: f64 = if (k.flush) 1e-6 else 0;
        const lo = (if (rows) band.y0 else band.x0) + hair;
        const hi = (if (rows) band.y1 else band.x1) - hair;
        const lines = 12;
        const Cross = struct { at: f64, dir: i32 };
        var cross: std.ArrayList(Cross) = .empty;
        var ins: std.ArrayList([2]f64) = .empty;
        var next: std.ArrayList([2]f64) = .empty;
        for (0..lines + 1) |i| {
            const v = lo + (hi - lo) * @as(f64, @floatFromInt(i)) / lines;
            cross.clearRetainingCapacity();
            for (k.polys) |poly| for (poly, 0..) |p, j| {
                const q = poly[(j + 1) % poly.len];
                const pa = if (rows) p.y else p.x;
                const qa = if (rows) q.y else q.x;
                const pb = if (rows) p.x else p.y;
                const qb = if (rows) q.x else q.y;
                const up = pa <= v and v < qa;
                const down = qa <= v and v < pa;
                if (!up and !down) continue;
                const t = (v - pa) / (qa - pa);
                try cross.append(a, .{ .at = pb + (qb - pb) * t, .dir = if (up) 1 else -1 });
            };
            std.mem.sort(Cross, cross.items, {}, struct {
                fn lt(_: void, x: Cross, y: Cross) bool {
                    return x.at < y.at;
                }
            }.lt);
            ins.clearRetainingCapacity();
            var wind: i32 = 0;
            var from: f64 = 0;
            for (cross.items) |x| {
                const was = wind;
                wind += x.dir;
                if (was == 0 and wind != 0) from = x.at;
                if (was != 0 and wind == 0) try ins.append(a, .{ from, x.at });
            }
            // What is open stays open only where this line is inside too.
            next.clearRetainingCapacity();
            for (open.items) |o| for (ins.items) |n| {
                const l = @max(o[0], n[0]);
                const h = @min(o[1], n[1]);
                if (h > l) try next.append(a, .{ l, h });
            };
            std.mem.swap(std.ArrayList([2]f64), &open, &next);
        }
        var at = b0;
        for (open.items) |o| {
            if (o[0] > at) try addSpan(a, out, rows, band, .{ at, o[0] }, b0, b1);
            at = @max(at, o[1]);
        }
        if (at < b1) try addSpan(a, out, rows, band, .{ at, b1 }, b0, b1);
    }

    fn addSpan(a: Allocator, out: *std.ArrayList([2]f64), rows: bool, band: Box, sp: [2]f64, b0: f64, b1: f64) Allocator.Error!void {
        const lo = @max(sp[0], b0);
        const hi = @min(sp[1], b1);
        if (hi <= lo) return;
        try out.append(a, if (rows) .{ lo - band.x0, hi - band.x0 } else .{ band.y1 - hi, band.y1 - lo });
    }
};

/// Segment `seg`'s length along, mm: a whole segment's, wherever the path
/// puts it.
pub fn segLength(path: *const Path, rows: bool, seg: usize) f64 {
    const b = path.boxes.items[seg];
    return if (rows) b.width() else b.height();
}

/// The cap height of `region`'s style: as its context resolves it (a
/// style sized by its em gets its font's), else as the model gives it.
pub fn trackCap(m: *const Model, labels: *const Labels, region: model.TileRegion) f64 {
    if (region.style.obj() == null) return 0;
    const sid = refId(region.style);
    if (labels.context(sid)) |ctx| return ctx.cap_height;
    return if (m.styleIndex(sid) != null) m.textStyle(sid).cap_height else 0;
}

/// The bounds and alignment of a segment of a paragraph in `style` (null:
/// none, the whole segment as its track sets it); `first` for its first
/// line. Indents larger than the segment leave it no room, not less.
pub fn lineIn(style: ?model.ParagraphStyle, first: bool, length: f64) Line {
    const st = style orelse return .{ .lo = 0, .hi = length };
    const lo = std.math.clamp(st.indent_start + (if (first) st.first else 0), 0, length);
    const hi = std.math.clamp(length - st.indent_end, lo, length);
    return .{ .lo = lo, .hi = hi, .alignment = st.alignment };
}

/// A piece of a run cut from its one-line render: the words between two
/// break opportunities, or (`space`) the space of one.
/// A piece of a run that breaks: the words (or part of a word) between two
/// cuts of its render, or the space at a break opportunity.
const Cut = struct {
    render: *const rendering.Render,
    from: ?rendering.Render.Cut = null,
    to: ?rendering.Render.Cut = null,
    /// The space of break opportunity `space`, alone.
    space: ?u32 = null,
    /// What ends it: a break between words, a soft hyphen (where a line
    /// break draws a hyphen), or a cut inside a word (taken only when the
    /// word does not fit a line, a forced wrap).
    /// `glyph`: between two characters of a column track's text, each
    /// set on its own down the column.
    end: enum { none, space, hyphen, forced, glyph } = .none,

    /// Its length along the line.
    fn size(c: Cut) f64 {
        if (c.space) |k| {
            const o = c.render.opportunities[k];
            return o.x1 - o.x0;
        }
        const x0 = if (c.from) |f| f.x1 else c.render.design.x0;
        const x1 = if (c.to) |t| t.x0 else c.render.design.x1;
        return x1 - x0;
    }
};

/// A run's pieces as a flow cuts it (see the pass's pieces), and the parts
/// drawn for them, worked out once per render and kept in its arena
/// (`Render.flow_memo`): an edit re-sets only what it changed.
const FlowMemo = struct {
    rows: bool,
    /// The width over which a word in a row is cut between its letters
    /// (see `piecesOf`), mm.
    split_over: f64,
    pieces: []const Piece,
    /// Parts between two cuts (by the cuts' items and elements), and a
    /// space's own part (by its break opportunity), as drawn.
    parts: std.AutoHashMapUnmanaged([4]u32, *const rendering.Render) = .empty,

    const Piece = struct { cut: Cut, src_off: u32, src_len: u32, bind: bool, gap: bool };
    /// A last piece's length: to its run's end.
    const last_piece = std.math.maxInt(u32);

    fn alloc(r: *const rendering.Render) Allocator {
        return @constCast(&r.arena).allocator();
    }

    /// `full`'s memo for a flow in rows (`rows`) or columns, made if it has
    /// none (or one for the other direction).
    /// `split_over`: a row's words wider than this are cut between their
    /// letters, where a line needs it (a third of the track's length: a
    /// word narrower fits any line but a very short one); a memo made for
    /// another is made again, its parts kept.
    fn of(full: *const rendering.Render, rows: bool, split_over: f64) Allocator.Error!*FlowMemo {
        if (full.flow_memo) |p| {
            const fm: *FlowMemo = @ptrCast(@alignCast(p));
            if (fm.rows == rows and fm.split_over == split_over) return fm;
            fm.* = .{ .rows = rows, .split_over = split_over, .pieces = try piecesOf(alloc(full), full, rows, split_over), .parts = fm.parts };
            return fm;
        }
        const a = alloc(full);
        const fm = try a.create(FlowMemo);
        fm.* = .{ .rows = rows, .split_over = split_over, .pieces = try piecesOf(a, full, rows, split_over) };
        @constCast(full).flow_memo = fm;
        return fm;
    }

    /// Its cuts: each break opportunity (a space, \allowbreak, or a soft
    /// hyphen) and, inside words, between glyphs (taken only for a word
    /// longer than its line). The pieces between them inside a word are
    /// bound, so the word breaks as one. Empty: the run stays whole.
    fn piecesOf(a: Allocator, full: *const rendering.Render, rows: bool, split_over: f64) Allocator.Error![]const Piece {
        const Bound = struct { cut: rendering.Render.Cut, end: @TypeOf(@as(Cut, undefined).end), opp: ?u32 };
        var cut_at: std.ArrayList(Bound) = .empty;
        defer cut_at.deinit(a);
        for (full.opportunities, 0..) |o, k| try cut_at.append(a, .{ .cut = .at(full, @intCast(k)), .end = if (o.hyphen) .hyphen else .space, .opp = @intCast(k) });
        // In a column, text is set a character at a time, upright: a cut
        // between each two, any of them a place to go on.
        // In a row, only a word wider than `split_over` can need cutting
        // (one wider than its line): the others stay whole, a piece each.
        const forced = try full.forcedCuts(a);
        defer a.free(forced);
        var oi: usize = 0;
        for (forced) |c| {
            if (rows) {
                while (oi < full.opportunities.len and full.opportunities[oi].start < c.src0) oi += 1;
                const x0 = if (oi > 0) full.opportunities[oi - 1].x1 else full.design.x0;
                const x1 = if (oi < full.opportunities.len) full.opportunities[oi].x0 else full.design.x1;
                if (!(x1 - x0 > split_over)) continue;
            }
            try cut_at.append(a, .{ .cut = c, .end = if (rows) .forced else .glyph, .opp = null });
        }
        if (cut_at.items.len == 0) return &.{};
        std.mem.sort(Bound, cut_at.items, {}, struct {
            fn lt(_: void, x: Bound, y: Bound) bool {
                return x.cut.src0 < y.cut.src0;
            }
        }.lt);
        var out: std.ArrayList(Piece) = .empty;
        var prev: ?rendering.Render.Cut = null;
        for (0..cut_at.items.len + 1) |k| {
            const next: ?Bound = if (k < cut_at.items.len) cut_at.items[k] else null;
            const from: u32 = if (prev) |p_| p_.src1 else 0;
            const to: u32 = if (next) |n_| n_.cut.src0 else std.math.maxInt(u32);
            const bound_on = if (next) |n_| n_.end == .forced else false;
            // A run starting with a space (a Native run after a mark
            // changed): no empty word before it, so a line that starts
            // there drops the space as at any break.
            const lead = k == 0 and to <= from and next != null and next.?.end == .space;
            if (!lead) try out.append(a, .{
                .cut = .{ .render = full, .from = prev, .to = if (next) |n_| n_.cut else null, .end = if (next) |n_| n_.end else .none },
                .src_off = from,
                .src_len = if (next == null) last_piece else to -| from,
                .bind = bound_on,
                .gap = k == 0,
            });
            if (next) |n_| if (n_.end == .space) {
                const o = full.opportunities[n_.opp.?];
                try out.append(a, .{ .cut = .{ .render = full, .space = n_.opp.?, .end = .space }, .src_off = o.start, .src_len = o.end - o.start, .bind = false, .gap = lead });
            };
            prev = if (next) |n_| n_.cut else null;
        }
        return out.toOwnedSlice(a);
    }

    /// `full`'s memo, whatever its pieces were cut for (for its parts).
    fn ofAny(full: *const rendering.Render, rows: bool) Allocator.Error!*FlowMemo {
        if (full.flow_memo) |p| return @ptrCast(@alignCast(p));
        return of(full, rows, 0);
    }

    /// The part of `full` between cuts `from` and `to`, as drawn: made once.
    fn between(full: *const rendering.Render, rows: bool, from: ?rendering.Render.Cut, to: ?rendering.Render.Cut) Allocator.Error!*const rendering.Render {
        const none = std.math.maxInt(u32);
        const key: [4]u32 = .{ if (from) |c| c.item1 else none, if (from) |c| c.elem1 else none, if (to) |c| c.item0 else none, if (to) |c| c.elem0 else none };
        const fm = try ofAny(full, rows);
        const a = alloc(full);
        const got = try fm.parts.getOrPut(a, key);
        if (!got.found_existing) {
            const r = try a.create(rendering.Render);
            r.* = try full.between(a, from, to);
            got.value_ptr.* = r;
        }
        return got.value_ptr.*;
    }

    /// The space of break opportunity `k` alone, as drawn: made once.
    fn space(full: *const rendering.Render, rows: bool, k: u32) Allocator.Error!*const rendering.Render {
        const none = std.math.maxInt(u32) - 1;
        const fm = try ofAny(full, rows);
        const a = alloc(full);
        const got = try fm.parts.getOrPut(a, .{ none, k, none, k });
        if (!got.found_existing) {
            const r = try a.create(rendering.Render);
            r.* = try full.spacePiece(a, k);
            got.value_ptr.* = r;
        }
        return got.value_ptr.*;
    }
};

/// Label caches made, each given its number.
var labels_made: std.atomic.Value(u64) = .init(0);

/// A paragraph's setting, kept (Mnemopyx, 2026-12-17: editing a paragraph
/// re-wraps only within it; the paragraphs after move on by whole lines,
/// never wrapped again): its lines, and what was placed on each, relative
/// to the line's band. An unchanged paragraph met again (by `key`, its
/// content and everything its wrapping depends on) is laid line by line on
/// the segments the path gives it, its pieces neither cut nor set again.
/// Kept only for a plain leg: rows, one track, nothing to flow around.
const ParaMemo = struct {
    arena: std.heap.ArenaAllocator,
    lines: usize,
    /// Each line's alignment shift, how far its content reaches, and its
    /// text's span (for rules).
    shifts: []const f64,
    reach: []const f64,
    text_span: []const [2]f64,
    /// Where the last line's content ends, and the paragraph's natural
    /// length along.
    end_pos: f64,
    natural: f64,
    labels: []const PlacedLabel,
    label_line: []const usize,
    /// Its items' places: `index` from its first item, `segment` its line.
    items: []const PlacedItem,
    wraps: []const PlacedWrap,
    /// Problems found setting it: `row` its line, `item` from its first.
    issues: []const Issue,
    used: u64 = 0,

    threadlocal var kept: std.AutoHashMapUnmanaged(u64, *ParaMemo) = .empty;
    threadlocal var kept_for: struct { labels: u64 = 0, epoch: u64 = 0 } = .{};
    threadlocal var clock: u64 = 0;
    const gpa = std.heap.page_allocator;

    /// The paragraphs kept for `labels` as it is now (all dropped when a
    /// render they may point into has gone).
    fn begin(labels: *const Labels) void {
        clock += 1;
        if (labels.serial != 0 and kept_for.labels == labels.serial and kept_for.epoch == labels.epoch and kept.count() < 40000) return;
        var it = kept.valueIterator();
        while (it.next()) |v| v.*.arena.deinit();
        kept.clearAndFree(gpa);
        kept_for = .{ .labels = labels.serial, .epoch = labels.epoch };
    }

    fn get(key: u64) ?*ParaMemo {
        const pm = kept.get(key) orelse return null;
        pm.used = clock;
        return pm;
    }

    /// Drops those not met for a while.
    fn sweep() void {
        if (kept.count() < 4000) return;
        var it = kept.iterator();
        while (it.next()) |e| if (clock - e.value_ptr.*.used > 64) {
            const v = e.value_ptr.*;
            kept.removeByPtr(e.key_ptr);
            v.arena.deinit();
            it = kept.iterator();
        };
    }

    /// The key of a paragraph's content `items` set in style `style`
    /// (its first line `first`), in lines of length `length` of a track
    /// of pitch `pitch` and alignment `alignment`, its text of cap `cap`.
    fn keyOf(items: []const model.Item, style: ?model.ParagraphStyle, first: bool, length: f64, pitch: f64, alignment: anytype, cap: f64, syntax: model.Markup) u64 {
        var h = std.hash.Wyhash.init(0x9a7a);
        for (items) |it| {
            h.update(std.mem.asBytes(&it.gap));
            h.update(std.mem.asBytes(&it.bind));
            switch (it.what) {
                .run => |r| {
                    h.update("r");
                    h.update(r.content);
                    h.update(std.mem.asBytes(&r.style));
                    h.update(std.mem.asBytes(&r.equation));
                    h.update(std.mem.asBytes(&r.marks));
                    h.update(std.mem.asBytes(&r.content.len));
                },
                .hard_break => h.update("b"),
                .tile, .paragraph, .table => h.update("x"),
            }
        }
        if (style) |st| {
            var c = st;
            c.id = .none;
            c.next = .{};
            h.update(std.mem.asBytes(&c));
        } else h.update("none");
        h.update(std.mem.asBytes(&first));
        h.update(std.mem.asBytes(&length));
        h.update(std.mem.asBytes(&pitch));
        h.update(std.mem.asBytes(&alignment));
        h.update(std.mem.asBytes(&cap));
        h.update(std.mem.asBytes(&syntax));
        return h.final();
    }
};

/// A paragraph set in full in a plain leg: its first piece and item, its
/// key, style and whether its first line is a first line.
const ParaStart = struct { piece: usize, item: usize, key: u64, style: ?model.ParagraphStyle, first: bool };

/// What a paragraph set in full placed, on lines `boxes` (from segment
/// `s_0`, its outputs' segments from `seg_base`): kept as a `ParaMemo`.
const ParaSet = struct {
    lines: usize,
    boxes: []const Box,
    shifts: []const f64,
    reach: []const f64,
    text_span: []const [2]f64,
    end_pos: f64,
    natural: f64,
    labels: []const PlacedLabel,
    items: []const PlacedItem,
    wraps: []const PlacedWrap,
    issues: []const Issue,
    seg_base: usize,
    s_0: usize,
};

fn keepPara(ps: ParaStart, set: ParaSet) Allocator.Error!void {
    var arena: std.heap.ArenaAllocator = .init(ParaMemo.gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const labels = try a.alloc(PlacedLabel, set.labels.len);
    const label_line = try a.alloc(usize, set.labels.len);
    for (set.labels, labels, label_line) |l, *out, *ln| {
        // Its line: the band whose top it shares.
        var at: usize = 0;
        for (set.boxes, 0..) |b, k| if (b.y0 == l.box.y0 and b.y1 == l.box.y1) {
            at = k;
            break;
        };
        const band = set.boxes[at];
        out.* = l;
        out.box = .{ .x0 = l.box.x0 - band.x0, .x1 = l.box.x1 - band.x0, .y0 = l.box.y0 - band.y0, .y1 = l.box.y1 - band.y0 };
        out.origin = .{ .x = l.origin.x - band.x0, .y = l.origin.y - band.y0 };
        if (out.run) |*r| r.item -= ps.item;
        out.slot = l.slot - ps.item;
        ln.* = at;
    }
    const items = try a.alloc(PlacedItem, set.items.len);
    for (set.items, items) |it, *out| {
        out.* = it;
        out.index = it.index - ps.item;
        out.segment = it.segment - set.seg_base;
    }
    const wraps = try a.alloc(PlacedWrap, set.wraps.len);
    for (set.wraps, wraps) |w, *out| {
        out.* = w;
        out.segment = w.segment - set.seg_base;
    }
    const issues = try a.alloc(Issue, set.issues.len);
    for (set.issues, issues) |is, *out| {
        out.* = is;
        if (is.row) |r| out.row = r -| set.s_0;
        if (is.item) |it| out.item = it -| ps.item;
    }
    const pm = try a.create(ParaMemo);
    pm.* = .{
        .arena = undefined,
        .lines = set.lines,
        .shifts = try a.dupe(f64, set.shifts),
        .reach = try a.dupe(f64, set.reach),
        .text_span = try a.dupe([2]f64, set.text_span),
        .end_pos = set.end_pos,
        .natural = set.natural,
        .labels = labels,
        .label_line = label_line,
        .items = items,
        .wraps = wraps,
        .issues = issues,
        .used = ParaMemo.clock,
    };
    pm.arena = arena;
    const got = try ParaMemo.kept.getOrPut(ParaMemo.gpa, ps.key);
    if (got.found_existing) got.value_ptr.*.arena.deinit();
    got.value_ptr.* = pm;
}

/// How far a line's text reaches above and below its baseline, mm: its
/// ink (`asc`, `desc`, never less than its fonts' own) and its fonts' own
/// ascender and descender (`fasc`, `fdesc`).
const LineInk = struct { asc: f64 = 0, desc: f64 = 0, fasc: f64 = 0, fdesc: f64 = 0 };

/// The ink of segment `seg`'s runs, pieces `first` to `stop`. A piece is
/// measured on its own only when the whole run it was cut from reaches
/// past its font's extent.
fn lineInk(a: Allocator, labels: *Labels, items: []const model.Item, cuts: []const ?Cut, renders: []const ?*const rendering.Render, f: Flow, seg: usize, first: usize, stop: usize) Allocator.Error!LineInk {
    var ink: LineInk = .{};
    for (first..stop) |k| {
        if (f.dropped[k] or f.dup[k] or f.segs_of[k] != seg) continue;
        const run = switch (items[k].what) {
            .run => |r| r,
            else => continue,
        };
        const ctx = labels.context(refId(run.style)) orelse continue;
        const ext = ctx.text.extents();
        const ku = ctx.cap_height / legend.capUnits(ctx.text);
        const fa = ext.ascender * ku;
        const fd = -ext.descender * ku;
        ink.fasc = @max(ink.fasc, fa);
        ink.fdesc = @max(ink.fdesc, fd);
        ink.asc = @max(ink.asc, fa);
        ink.desc = @max(ink.desc, fd);
        const d = if (cuts[k]) |c| blk: {
            if (c.space != null) continue;
            const whole = c.render.ink;
            if (whole.y1 <= fa and -whole.y0 <= fd) continue;
            const piece = try c.render.between(a, c.from, c.to);
            break :blk piece.ink;
        } else if (renders[k]) |r| r.ink else continue;
        if (d.isEmpty()) continue;
        ink.asc = @max(ink.asc, d.y1);
        ink.desc = @max(ink.desc, -d.y0);
    }
    return ink;
}

/// A row's lines growing to fit what they hold (`ParagraphStyle.tall`
/// `.move`):
/// the ink of the line before.
const Grow = struct {
    prev: ?LineInk = null,

    /// Before the flow leaves segment `seg`: moves it on across by however
    /// far its ink and the line before's would overlap past their fonts'
    /// own extents (or past the leading, where that is wider).
    fn line(g: *Grow, a: Allocator, labels: *Labels, items: []const model.Item, cuts: []const ?Cut, renders: []const ?*const rendering.Render, f: Flow, path: *Path, style: ?model.ParagraphStyle, seg: usize, first: usize, stop: usize) Allocator.Error!void {
        const ink = try lineInk(a, labels, items, cuts, renders, f, seg, first, stop);
        defer g.prev = ink;
        const mode: model.TallContent = if (style) |st| st.tall else .around;
        if (mode != .move or seg == 0 or path.member.items[seg] != path.member.items[seg - 1]) return;
        const pv = g.prev orelse return;
        if (ink.asc == 0 or pv.desc == 0) return;
        const r = path.regionOf(seg);
        const dist = (path.origins.items[seg].across - path.origins.items[seg - 1].across) * r.pitchMm();
        const allowed = @max(dist, ink.fasc + pv.fdesc);
        const deficit = ink.asc + pv.desc - allowed;
        if (deficit > 1e-6) path.shift(seg, deficit / r.pitchMm());
    }
};

/// A stretch of segment `seg` closed (from `stretch[0]` to `stretch[1]`
/// along it) by something reaching up into it from a later line.
const UpKeep = struct { seg: usize, stretch: [2]f64 };

/// Lines breaking around what reaches past a line's font extents
/// (`ParagraphStyle.tall` `.around`): reaching down, it closes its stretch
/// of the lines after (as a tile thicker than its row does); reaching up,
/// of the lines before, found as the flow is set and set again with them.
const Around = struct {
    found: std.ArrayList(UpKeep) = .empty,

    /// After the flow leaves segment `seg` (its alignment shift known).
    fn line(g: *Around, a: Allocator, labels: *Labels, items: []const model.Item, cuts: []const ?Cut, renders: []const ?*const rendering.Render, f: Flow, path: *Path, style: ?model.ParagraphStyle, seg: usize, first: usize, stop: usize, sh: f64, tall: *std.ArrayList(Tall)) Allocator.Error!void {
        const mode: model.TallContent = if (style) |st| st.tall else .around;
        if (mode != .around) return;
        const band = path.boxes.items[seg];
        const r = path.regionOf(seg);
        // Its baseline, and where a line's text reaches from one: the
        // band's half less half a cap above and below it.
        const half = (r.pitchMm() + f.cap) / 2;
        const base = band.y1 - half;
        for (first..stop) |k| {
            if (f.dropped[k] or f.dup[k] or f.segs_of[k] != seg) continue;
            const run = switch (items[k].what) {
                .run => |rn| rn,
                else => continue,
            };
            const ctx = labels.context(refId(run.style)) orelse continue;
            const ext = ctx.text.extents();
            const ku = ctx.cap_height / legend.capUnits(ctx.text);
            const fa = ext.ascender * ku;
            const fd = -ext.descender * ku;
            var design: Box = undefined;
            var ink: Box = undefined;
            if (cuts[k]) |c| {
                if (c.space != null) continue;
                if (c.render.ink.y1 <= fa and -c.render.ink.y0 <= fd) continue;
                const piece = try c.render.between(a, c.from, c.to);
                design = piece.design;
                ink = piece.ink;
            } else if (renders[k]) |rr| {
                design = rr.design;
                ink = rr.ink;
            } else continue;
            if (ink.isEmpty() or (ink.y1 <= fa and -ink.y0 <= fd)) continue;
            // Along the line, with a little room either side.
            const start = f.spans[k][0] + sh + (if (k < f.extra.len) f.extra[k] else 0);
            const room = 0.15 * f.cap;
            const x0 = band.x0 + start - design.x0 + ink.x0 - room;
            const x1 = band.x0 + start - design.x0 + ink.x1 + room;
            // Down: into the lines after, where it reaches their text.
            if (-ink.y0 > fd) {
                const bottom = base + ink.y0;
                try tall.append(a, .{ .box = .{ .x0 = x0, .x1 = x1, .y0 = bottom + half - fa, .y1 = band.y1 }, .seg = seg });
            }
            // Up: into the lines before, where it reaches their text.
            if (ink.y1 > fa) {
                const top = base + ink.y1;
                var j = seg;
                while (j > 0) {
                    j -= 1;
                    const bj = path.boxes.items[j];
                    if (top <= bj.y1 - half - fd) break;
                    if (x1 <= bj.x0 or x0 >= bj.x1) continue;
                    try g.found.append(a, .{ .seg = j, .stretch = .{ @max(x0, bj.x0) - bj.x0, @min(x1, bj.x1) - bj.x0 } });
                }
            }
        }
    }

    /// Whether `found` holds a stretch `known` lacks.
    fn anyNew(found: []const UpKeep, known: []const UpKeep) bool {
        outer: for (found) |u| {
            for (known) |k| if (k.seg == u.seg and u.stretch[0] >= k.stretch[0] - 1e-6 and u.stretch[1] <= k.stretch[1] + 1e-6) continue :outer;
            return true;
        }
        return false;
    }
};

/// Whether flow piece `index` is the space between two words of a run.
fn isSpace(cuts: []const ?Cut, index: usize) bool {
    return if (cuts[index]) |c| c.space != null else false;
}

/// What a line broken at a soft hyphen ends with.
const hyphen_markup = "-";

/// The length of the hyphen a line broken at a soft hyphen ends with, in
/// style `style`.
fn hyphenSize(labels: anytype, style: model.StyleId) f64 {
    const r = (labels.get(.{ .style = style, .anchor = .start, .box = null, .markup = hyphen_markup }) catch return 0) orelse return 0;
    return r.design.x1 - r.design.x0;
}

/// Whether flow piece `index` ends in a cut of kind `end`.
fn endsIn(cuts: []const ?Cut, index: usize, end: @TypeOf(@as(Cut, undefined).end)) bool {
    return if (cuts[index]) |c| c.end == end else false;
}

/// The point at `t` on segment `s`.
fn pointOn(s: geom.Segment, t: f64) Point {
    return s.at(t);
}

/// How far down a column one piece of text reaches: a character, a cap
/// height and a half; a space between words, half a cap.
fn columnStep(labels: *Labels, style: StyleId, c: Cut) f64 {
    const cap = if (labels.context(style)) |st| st.cap_height else 2;
    return if (c.space != null) 0.5 * cap else 1.5 * cap;
}

/// The tracks of the placed tiles `tiles` with content in them, as
/// tracks in the panel frame: each its prototype track's box in the
/// tile's face, one line (a row) or one character (a column) thick, with
/// the tile's content. With them, the tile each is for and its index
/// among its prototype's tracks.
fn tileRegions(a: Allocator, m: *const Model, labels: *Labels, tiles: []const PlacedTile, out: *std.ArrayList(model.TileRegion), out_at: *std.ArrayList(Point), contents: *std.ArrayList([]const model.Item), owner: *std.ArrayList(?TileId), which: *std.ArrayList(usize)) Allocator.Error!void {
    for (tiles) |pt| {
        // A hole shows nothing of its prototype's text.
        if (pt.spacer or pt.grid == .hole) continue;
        const proto = if (pt.face_of != .none) m.proto(pt.face_of) else m.prototypeOf(pt.id);
        // Its tables' grids, for their cells' boxes.
        const grids = try a.alloc(TableGrid, proto.tables.len);
        for (proto.tables, grids) |t, *g| g.* = try tileTableGrid(a, m, labels, pt.id, proto.*, t, pt.face);
        for (proto.tracks.items, 0..) |tt, k| {
            const items = try trackItems(a, m, pt.id, tt.*);
            if (items.len == 0) continue;
            const box = if (tt.cell) |cell| cb: {
                const ti = for (proto.tables, 0..) |t, i| {
                    if (t.id == cell.table) break i;
                } else continue;
                const g = grids[ti];
                if (cell.col + 1 >= g.xs.len or cell.row + 1 >= g.ys.len) continue;
                const pad = proto.tables[ti].padding;
                break :cb Box{ .x0 = g.xs[cell.col] + measure.mmOf(pad), .x1 = g.xs[cell.col + 1] - measure.mmOf(pad), .y0 = g.ys[cell.row + 1] + measure.mmOf(pad), .y1 = g.ys[cell.row] - measure.mmOf(pad) };
            } else tt.place.inset.inset(pt.face);
            if (!(box.width() > 0 and box.height() > 0)) continue;
            const ctx = labels.context(refId(tt.style));
            const cap = if (ctx) |c| c.cap_height else 2;
            const pitch: f64 = if (tt.line) |l| measure.mmOf(l) else if (tt.major == .row) (if (ctx) |c| c.line_pitch else 1.4 * cap) else 1.5 * cap;
            const along = (if (tt.major == .row) box.width() else box.height()) / pitch;
            const across = (if (tt.major == .row) box.height() else box.width()) / pitch;
            try out_at.append(a, .{ .x = box.x0, .y = box.y1 });
            try out.append(a, .{
                .id = tt.id,
                .length = model.measure.mm((if (tt.major == .row) along else across) * pitch),
                .depth = model.measure.mm((if (tt.major == .row) across else along) * pitch),
                .u = model.measure.mm(pitch),
                .direction = model.TileRegion.oriented(tt.major).direction,
                .rotation = model.TileRegion.oriented(tt.major).rotation,
                .stack = model.TileRegion.oriented(tt.major).stack,
                .style = tt.style,
                .alignment = tt.alignment,
            });
            try contents.append(a, items);
            try owner.append(a, pt.id);
            try which.append(a, k);
        }
    }
}

/// A table cell's content layout: one track (rows of text) in `box`.
fn cellRegion(labels: *Labels, id: model.ObjectId, box: Box, style: StyleRef, alignment: model.Align) model.TileRegion {
    const ctx = labels.context(refId(style));
    const cap = if (ctx) |c| c.cap_height else 2;
    const pitch: f64 = if (ctx) |c| c.line_pitch else 1.4 * cap;
    const o = model.TileRegion.oriented(.row);
    return .{
        .id = id,
        .length = model.measure.mm(box.width()),
        .depth = model.measure.mm(box.height()),
        .u = model.measure.mm(pitch),
        .direction = o.direction,
        .rotation = o.rotation,
        .stack = o.stack,
        .style = style,
        .alignment = alignment,
    };
}

/// The tracks of `parent`'s tables' cells (plan 4), their content their
/// sheet ranges' cells, and their rules.
fn canvasTableRegions(a: Allocator, m: *const Model, labels: *Labels, parent: model.Parent, out: *std.ArrayList(model.TileRegion), out_at: *std.ArrayList(Point), contents: *std.ArrayList([]const model.Item), owner: *std.ArrayList(?TileId), which: *std.ArrayList(usize), rules: *std.ArrayList(PlacedRule)) Allocator.Error!void {
    for (m.tablesIn(parent)) |t| {
        const got = try canvasTableCells(a, m, t.*);
        if (got.cols == 0) continue;
        const g = try canvasTableGrid(a, labels, t.*, m.posOf(t), got.cells, got.cols, got.rows);
        const pad = t.table.padding;
        for (got.cells, 0..) |cell, k| {
            if (cell.items.len == 0) continue;
            const box: Box = .{ .x0 = g.xs[cell.col] + measure.mmOf(pad), .x1 = g.xs[cell.col + 1] - measure.mmOf(pad), .y0 = g.ys[cell.row + 1] + measure.mmOf(pad), .y1 = g.ys[cell.row] - measure.mmOf(pad) };
            if (!(box.width() > 0 and box.height() > 0)) continue;
            const alignment: model.Align = if (cell.col < t.alignments.len) t.alignments[cell.col] else if (cell.col == 0) .start else .end;
            try out_at.append(a, .{ .x = box.x0, .y = box.y1 });
            try out.append(a, cellRegion(labels, t.id, box, cell.style, alignment));
            try contents.append(a, cell.items);
            try owner.append(a, null);
            try which.append(a, k);
        }
        var shapes: std.ArrayList(art.Shape) = .empty;
        try gridRules(a, m, t.table, g, &shapes);
        if (shapes.items.len > 0) try rules.append(a, .{
            .region = std.math.maxInt(usize),
            .flow_parent = parent,
            .item = 0,
            .above = false,
            .box = .{ .x0 = g.xs[0], .x1 = g.xs[g.xs.len - 1], .y0 = g.ys[g.ys.len - 1], .y1 = g.ys[0] },
            .shapes = shapes.items,
        });
    }
}

/// The most segments one track's flow may reach.
const max_segments = 4096;

/// A track's segments as its flow reaches them, each one step on across
/// from the one before and where the track's path is along, skipping on
/// past places already taken (by earlier segments here, or `avoid`).
pub const Path = struct {
    /// The panel's tracks, and the thread's, in order: the flow goes on
    /// into the next once one is full across.
    regions: []const *const model.TileRegion,
    thread: []const usize,
    /// Each segment's place in the thread.
    member: std.ArrayList(usize) = .empty,
    /// Whether the thread goes on past these tracks, on another panel.
    more: bool = false,
    avoid: []const PlacedTrack,
    /// Where each of `regions` is (its origin), mm.
    at: []const Point = &.{},
    origins: std.ArrayList(model.Segment) = .empty,
    boxes: std.ArrayList(Box) = .empty,
    reach: std.ArrayList(f64) = .empty,
    /// The bounds of each thread member's segments so far (never smaller
    /// than they are): a box missing a member's bounds misses all its
    /// segments, so only members it meets are searched.
    bounds: std.ArrayList(Box) = .empty,
    /// Further space, mm, before the next segment made (a paragraph's
    /// space before and after, or its lines' gap).
    lead: f64 = 0,

    pub fn ensure(p: *Path, a: Allocator, k: usize) Allocator.Error!void {
        while (p.origins.items.len <= k) {
            const n = p.origins.items.len;
            var at: usize = if (n == 0) 0 else p.member.items[n - 1];
            var r = p.regions[p.thread[at]];
            // One thickness (and the gap, and any paragraph spacing) on
            // across from the one before; along, wherever the path is
            // there. Past a place already taken, on across.
            var across: f64 = if (n == 0) 0 else p.origins.items[n - 1].across + 1 + r.gapU() + p.lead / r.pitchMm();
            // Full across: on into the next track of the thread, at its
            // start (a paragraph's spacing does not carry over).
            if (n > 0 and across + 1 > r.crossLength() + 1e-9 and at + 1 < p.thread.len) {
                at += 1;
                r = p.regions[p.thread[at]];
                across = 0;
            }
            const first_here = n == 0 or at != p.member.items[n - 1];
            var o: model.Segment = .{ .along = r.pathAt(across), .across = across };
            if (!first_here) {
                var tries: usize = 0;
                while (tries < 400 and p.blocked(r.boxAt(p.at[p.thread[at]], o))) : (tries += 1) {
                    across += 0.25;
                    o = .{ .along = r.pathAt(across), .across = across };
                }
            }
            try p.origins.append(a, o);
            const b = r.boxAt(p.at[p.thread[at]], o);
            try p.boxes.append(a, b);
            try p.reach.append(a, 0);
            try p.member.append(a, at);
            while (p.bounds.items.len <= at) try p.bounds.append(a, .empty);
            p.bounds.items[at] = p.bounds.items[at].join(b);
        }
        p.lead = 0;
    }

    /// Moves segment `k` on across by `by`, u (a line grown to clear the
    /// one before); the segments after it are made from it.
    pub fn shift(p: *Path, k: usize, by: f64) void {
        const r = p.regionOf(k);
        const across = p.origins.items[k].across + by;
        const o: model.Segment = .{ .along = r.pathAt(across), .across = across };
        p.origins.items[k] = o;
        p.boxes.items[k] = r.boxAt(p.atOf(k), o);
        const at = p.member.items[k];
        p.bounds.items[at] = p.bounds.items[at].join(p.boxes.items[k]);
    }

    /// Whether segment `n` (the next) would take the flow past the last of
    /// these tracks, while the thread goes on elsewhere.
    pub fn leaves(p: *const Path, n: usize) bool {
        if (!p.more or n == 0 or n < p.origins.items.len) return false;
        const at = p.member.items[n - 1];
        if (at + 1 < p.thread.len) return false;
        const r = p.regions[p.thread[at]];
        const across = p.origins.items[n - 1].across + 1 + r.gapU() + p.lead / r.pitchMm();
        return across + 1 > r.crossLength() + 1e-9;
    }

    /// The track segment `seg` lies in.
    pub fn regionOf(p: *const Path, seg: usize) *const model.TileRegion {
        return p.regions[p.thread[p.member.items[seg]]];
    }

    /// Where segment `seg`'s track is (its origin), mm.
    pub fn atOf(p: *const Path, seg: usize) Point {
        return p.at[p.thread[p.member.items[seg]]];
    }

    fn blocked(p: *const Path, b: Box) bool {
        for (p.avoid) |t| if (model.overlaps(b, t.box)) return true;
        for (p.bounds.items, 0..) |bound, at| {
            if (!model.overlaps(b, bound)) continue;
            for (p.boxes.items, p.member.items) |o, mem| if (mem == at and model.overlaps(b, o)) return true;
        }
        return false;
    }
};

/// `shapes` clipped to `area`: each shape's outline cut to it, those
/// left with nothing dropped.
/// Where a closed track's pieces go (plan 7): each one's centre, size
/// along (across, its ring's depth), turn (degrees anticlockwise) and
/// whether it sits on a corner.
pub const RingSlot = struct { c: Point, w: f64, turn: f64, corner: bool };

/// Closed track `r`'s middle line, mm in the panel frame, in the order its
/// flow runs (its direction applied), from its first point.
pub fn ringPath(a: Allocator, r: model.TileRegion, origin: Point) Allocator.Error![]Point {
    const g = r.ring orelse return &.{};
    const b = r.softArea(origin);
    const h = g.depth / 2;
    var pts: std.ArrayList(Point) = .empty;
    switch (g.shape) {
        // Clockwise as seen (y up), from the bottom right.
        .rect => try pts.appendSlice(a, &.{
            .{ .x = b.x1 - h, .y = b.y0 + h },
            .{ .x = b.x0 + h, .y = b.y0 + h },
            .{ .x = b.x0 + h, .y = b.y1 - h },
            .{ .x = b.x1 - h, .y = b.y1 - h },
        }),
        // Clockwise from the bottom.
        .ellipse => {
            const n = 96;
            const cx = (b.x0 + b.x1) / 2;
            const cy = (b.y0 + b.y1) / 2;
            const rx = b.width() / 2 - h;
            const ry = b.height() / 2 - h;
            for (0..n) |k| {
                const t = -std.math.pi / 2.0 - 2 * std.math.pi * @as(f64, @floatFromInt(k)) / n;
                try pts.append(a, .{ .x = cx + rx * @cos(t), .y = cy + ry * @sin(t) });
            }
        },
        .path => for (g.points) |p| try pts.append(a, .{ .x = origin.x + p.x, .y = origin.y + p.y }),
    }
    // Which way round it is drawn (its signed area: negative clockwise).
    var area: f64 = 0;
    for (pts.items, 0..) |p, i| {
        const q = pts.items[(i + 1) % pts.items.len];
        area += p.x * q.y - q.x * p.y;
    }
    const cw = area < 0;
    if (cw != g.clockwise and pts.items.len > 2) std.mem.reverse(Point, pts.items[1..]);
    return pts.items;
}

/// Closed track `r`'s slots for `count` pieces (see `RingSlot`), and how
/// many are left over after sharing its sides evenly (or short: fewer
/// pieces than corners, or sides too short).
pub fn ringSlots(a: Allocator, r: model.TileRegion, origin: Point, count: usize) Allocator.Error!struct { slots: []RingSlot, left: usize, short: bool } {
    const g = r.ring orelse return .{ .slots = &.{}, .left = 0, .short = false };
    const pts = try ringPath(a, r, origin);
    const n = pts.len;
    if (n < 3 or count == 0) return .{ .slots = &.{}, .left = 0, .short = n < 3 };
    // Its outer side: left of the way it runs when that is clockwise.
    var area: f64 = 0;
    for (pts, 0..) |p, i| {
        const q = pts[(i + 1) % n];
        area += p.x * q.y - q.x * p.y;
    }
    const left_out = area < 0;
    const S = struct {
        fn dir(p: Point, q: Point) Point {
            const dx = q.x - p.x;
            const dy = q.y - p.y;
            const l = @sqrt(dx * dx + dy * dy);
            return if (l > 0) .{ .x = dx / l, .y = dy / l } else .{ .x = 1, .y = 0 };
        }
        fn dist(p: Point, q: Point) f64 {
            return @sqrt((q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y));
        }
    };
    const turnOf = struct {
        fn f(d: Point, left: bool, facing: model.Ring.Facing) f64 {
            // The outward normal; a piece's bottom faces it.
            const nx: f64 = if (left) -d.y else d.y;
            const ny: f64 = if (left) d.x else -d.x;
            var t = std.math.radiansToDegrees(std.math.atan2(ny, nx)) + 90;
            if (facing == .inner) t += 180;
            return @mod(t + 180, 360) - 180;
        }
    }.f;
    // Corners: where the path turns more than 30°.
    var corners: std.ArrayList(usize) = .empty;
    for (0..n) |i| {
        const d0 = S.dir(pts[(i + n - 1) % n], pts[i]);
        const d1 = S.dir(pts[i], pts[(i + 1) % n]);
        const cos = d0.x * d1.x + d0.y * d1.y;
        if (cos < @cos(std.math.degreesToRadians(30.0))) try corners.append(a, i);
    }
    var out: std.ArrayList(RingSlot) = .empty;
    // A point and its direction `at` mm along the path from point `from`
    // (going on round), at most to `to`.
    const Walk = struct {
        pts: []const Point,
        fn at(w: @This(), from: usize, s: f64) struct { p: Point, d: Point } {
            const m = w.pts.len;
            var left = s;
            var i = from;
            var k: usize = 0;
            while (k < m) : (k += 1) {
                const p = w.pts[i];
                const q = w.pts[(i + 1) % m];
                const l = S.dist(p, q);
                if (left <= l or k + 1 == m) {
                    const t = if (l > 0) left / l else 0;
                    return .{ .p = .{ .x = p.x + (q.x - p.x) * t, .y = p.y + (q.y - p.y) * t }, .d = S.dir(p, q) };
                }
                left -= l;
                i = (i + 1) % m;
            }
            return .{ .p = w.pts[from], .d = S.dir(w.pts[from], w.pts[(from + 1) % m]) };
        }
    };
    const walk: Walk = .{ .pts = pts };
    if (corners.items.len == 0) {
        // Smooth: evenly round it, the first at its start.
        var total: f64 = 0;
        for (pts, 0..) |p, i| total += S.dist(p, pts[(i + 1) % n]);
        const w = total / @as(f64, @floatFromInt(count));
        const eps = @min(0.5, total / 1000);
        for (0..count) |k| {
            const sk = w * @as(f64, @floatFromInt(k));
            const at = walk.at(0, sk);
            // Its tangent: across the point, not the chord after it.
            const d = S.dir(walk.at(0, @mod(sk - eps + total, total)).p, walk.at(0, sk + eps).p);
            try out.append(a, .{ .c = at.p, .w = w, .turn = turnOf(d, left_out, g.facing), .corner = false });
        }
        return .{ .slots = out.items, .left = 0, .short = false };
    }
    const k = corners.items.len;
    const first = @as(usize, g.start) % k;
    const short = count < k;
    const on_sides = if (short) 0 else count - k;
    const per = on_sides / k;
    const left = on_sides % k;
    var placed: usize = 0;
    var too_short = short;
    for (0..k) |j| {
        if (placed >= count) break;
        const ci = corners.items[(first + j) % k];
        const next = corners.items[(first + j + 1) % k];
        const d_out = S.dir(pts[ci], pts[(ci + 1) % n]);
        // The corner piece: square, turned to the side it starts.
        try out.append(a, .{ .c = pts[ci], .w = g.depth, .turn = turnOf(d_out, left_out, g.facing), .corner = true });
        placed += 1;
        // The side to the next corner: its length less the corners'
        // halves, shared evenly.
        var len: f64 = 0;
        var i = ci;
        while (true) {
            len += S.dist(pts[i], pts[(i + 1) % n]);
            i = (i + 1) % n;
            if (i == next) break;
        }
        const m_here = per + @intFromBool(j < left);
        if (m_here == 0) continue;
        const room = len - g.depth;
        if (room <= 1e-6) {
            too_short = true;
            continue;
        }
        const w = room / @as(f64, @floatFromInt(m_here));
        for (0..m_here) |q| {
            if (placed >= count) break;
            const at = walk.at(ci, g.depth / 2 + w * (@as(f64, @floatFromInt(q)) + 0.5));
            try out.append(a, .{ .c = at.p, .w = w, .turn = turnOf(at.d, left_out, g.facing), .corner = false });
            placed += 1;
        }
    }
    return .{ .slots = out.items, .left = left, .short = too_short };
}

pub fn clipShapes(a: Allocator, shapes: []const art.Shape, area: geom.Region) Allocator.Error![]const art.Shape {
    var out: std.ArrayList(art.Shape) = .empty;
    for (shapes) |sh| {
        const b = sh.outline.bounds();
        const ab = area.bounds();
        if (b.x1 < ab.x0 or b.x0 > ab.x1 or b.y1 < ab.y0 or b.y0 > ab.y1) continue;
        const parts = geom.boolean.clip(a, &.{sh.outline}, area) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                try out.append(a, sh);
                continue;
            },
        };
        for (parts) |o| {
            if (o.wires.len == 0) continue;
            var c = sh;
            c.outline = o;
            try out.append(a, c);
        }
    }
    return out.items;
}

/// Places every tile and label of one panel.
/// See `Placed.body`.
fn panelBody(a: Allocator, edge: geom.Region, arts: []const PlacedArt, tiles: []const PlacedTile) Allocator.Error!geom.Region {
    var cutters: std.ArrayList(geom.Region) = .empty;
    for (arts) |pa| if (pa.cutout) for (pa.shapes) |sh| try cutters.append(a, sh.outline);
    for (tiles) |t| if (t.grid == .hole) for (t.shapes) |sh| try cutters.append(a, sh.outline);
    if (cutters.items.len == 0) return edge;
    return geom.boolean.cut(a, edge, cutters.items) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unjoined => {
            var all: std.ArrayList(geom.Wire) = .empty;
            try all.appendSlice(a, edge.wires);
            for (cutters.items) |c| try all.appendSlice(a, c.wires);
            return .{ .wires = all.items };
        },
    };
}

pub fn solve(gpa: Allocator, m: *const Model, parent: model.Parent, labels: *Labels) Error!Placed {
    return solveWith(gpa, m, parent, labels, &.{});
}

/// The content track `region` of `parent` sets: its flow's. A reading
/// placement (a flow workspace's galley, `Model.isReading`) sets it in
/// its own style, the editor's face, not the runs' (the owner,
/// 2026-12-05: content at the flow level is semantic markup; the face is
/// the editor's comfort); the items keep their places, so positions in
/// it are the flow's.
fn readingItems(a: Allocator, m: *const model.Model, parent: model.Parent, region: usize) Allocator.Error![]const model.Item {
    const items = m.flowItems(parent, region);
    if (!m.isReading(parent, region)) return headingItems(a, m, parent, region, items);
    const style_ref = m.regionsIn(parent)[region].style;
    if (style_ref.obj() == null) return items;
    const style = refId(style_ref);
    const out = try a.dupe(model.Item, items);
    for (out) |*it| switch (it.what) {
        .run => |*r| r.style = m.refFor(model.TextStyle, style),
        else => {},
    };
    return out;
}

/// Time spent in the flow pass's stages, ns (pieces, sizes, setting,
/// emitting), summed over this thread's solves since last cleared: for
/// profiling.
pub threadlocal var stage_ns: [5]i128 = .{ 0, 0, 0, 0, 0 };
/// Paragraphs laid from their kept setting (counted for the tests and GRAVEN_SOLVE_LOG).
pub threadlocal var para_kept_hits: usize = 0;

const nowNs = @import("graven_platform").monotonicNs;

/// A flow's items with its headings set in the styles its flow style
/// assigns their level: a separator naming no paragraph style takes the
/// assignment's, and a run in the flow's own text style takes the
/// assignment's text style (one given a style of its own keeps it).
fn headingItems(a: Allocator, m: *const model.Model, parent: model.Parent, region: usize, items: []const model.Item) Allocator.Error![]const model.Item {
    const f = m.trackFlow(parent, region) orelse return items;
    const t = m.styleTemplate(refId(f.template)) orelse return items;
    if (t.heading_1.obj() == null and t.heading_2.obj() == null and t.heading_3.obj() == null) return items;
    const out = try a.dupe(model.Item, items);
    var h = m.headingTemplate(f, f.first_kind);
    for (out) |*it| switch (it.what) {
        .paragraph => |*pb| {
            h = m.headingTemplate(f, pb.kind);
            if (pb.style.obj() == null) if (h) |ht| {
                pb.style = ht.paragraph;
            };
        },
        .run => |*r| if (h) |ht| if (r.style.obj() == null or r.style.eql(f.style) or r.style.eql(t.text)) {
            r.style = ht.text;
        },
        else => {},
    };
    return out;
}

/// The paragraph style flow `f`'s first paragraph is set in.
fn firstParagraph(m: *const model.Model, f: *const model.Flow) ?model.ParaId {
    if (model.optId(f.paragraph)) |p| return p;
    if (m.headingTemplate(f, f.first_kind)) |ht| if (model.optId(ht.paragraph)) |p| return p;
    return model.optId(f.paragraph_default);
}

/// Places every tile and label in one parent (a workspace's content
/// layouts and grids, or a panel's), given where threads from other
/// parents enter it (`entries`; see `Handoff`). A thread entering with no
/// entry given is left waiting (`PlacedFlow.waiting`).
pub fn solveWith(gpa: Allocator, m: *const Model, parent: model.Parent, labels: *Labels, entries: []const Handoff) Error!Placed {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    try Stop.check(labels.stop);
    try labels.sync(m);

    var tiles: std.ArrayList(PlacedTile) = .empty;
    var tracks: std.ArrayList(PlacedTrack) = .empty;
    var issues: std.ArrayList(Issue) = .empty;
    var bounds: Box = .empty;

    var placed_items: std.ArrayList(PlacedItem) = .empty;
    var flows: std.ArrayList(PlacedFlow) = .empty;
    var exits: std.ArrayList(Handoff) = .empty;
    var placed_labels: std.ArrayList(PlacedLabel) = .empty;
    // Back faces' text (plan 5): kept apart, drawn only on a sheet's
    // reverse.
    var back_labels: std.ArrayList(PlacedLabel) = .empty;
    var back_tiles: std.ArrayList(PlacedTile) = .empty;
    var back_start: usize = std.math.maxInt(usize);
    var wraps: std.ArrayList(PlacedWrap) = .empty;
    // A panel's outline; a workspace has none to keep to.
    const outline: ?Box = if (parent.panelIndex()) |pi| .{ .x0 = 0, .y0 = 0, .x1 = m.panels.items[pi].wMm(), .y1 = m.panels.items[pi].hMm() } else null;
    // Line art on the panel: drawn over the tracks, and what wraps is
    // something their flow goes around.
    var keepouts: std.ArrayList(KeepOut) = .empty;
    var label_keepouts: std.ArrayList(KeepOut) = .empty;
    var placed_art: std.ArrayList(PlacedArt) = .empty;
    var placed_rules: std.ArrayList(PlacedRule) = .empty;
    for (m.artIn(parent), 0..) |pa, ai| {
        // Its own transform and its groups' (what turns the panel itself
        // comes last: `mapPlaced`).
        const mx = if (parent.panelIndex()) |pi| m.artMapWithin(pi, ai) else pa.matrix();
        const box = if (std.meta.eql(mx, pa.matrix())) pa.box() else pa.boxBy(mx);
        try placed_art.append(a, .{ .index = ai, .box = box, .shapes = (try m.figureInkMapped(a, pa.*, mx)) orelse try art.transformShapes(a, pa.shapes, mx), .cutout = pa.cutout });
        bounds = bounds.join(box);
        if (pa.wrap == .none) continue;
        const k = try KeepOut.of(a, pa.*, mx, box);
        try label_keepouts.append(a, k);
        if (pa.wrap_tracks) try keepouts.append(a, k);
    }
    // A shaped container's tracks fit inside its ink area: its outline
    // moved in by its margins (the owner, 2026-12-02). A box's ink area
    // is not imposed, as it never was.
    if (parent.panelIndex()) |pi| if (m.panels.items[pi].edge != null) {
        const ink = try m.inkRegion(a, pi, 0.05);
        if (ink.wires.len > 0) {
            const k = try KeepOut.ofOutline(a, .{ .wires = ink.wires[0..1] }, .{ .x = 0, .y = 0 }, 0, true);
            try keepouts.append(a, k);
            try label_keepouts.append(a, k);
        }
    };
    // Shapes drawn here (on this space, or on this panel) that wrap: the
    // text and tiles of the tracks here flow round them.
    {
        const here_id: model.ObjectId = switch (parent) {
            .space => |si| if (si < m.spaces.items.len) m.spaces.items[si].id else .none,
            .panel => |pi| m.panels.items[pi].id,
        };
        const po: Point = if (parent.panelIndex()) |pi| m.posOf(m.panels.items[pi]) else .{ .x = 0, .y = 0 };
        for (m.panels.items, 0..) |q, qi| {
            if (q.wrap == .none) continue;
            if (parent.panelIndex()) |pi| if (pi == qi) continue;
            const on_here = switch (parent) {
                .space => model.refId(q.space) == here_id and q.holder.obj() == null,
                .panel => model.refId(q.holder) == here_id,
            };
            if (!on_here) continue;
            const d: Point = .{ .x = m.posOf(q).x - po.x, .y = m.posOf(q).y - po.y };
            // Turned: round its outline as it is shown, or that one's box.
            if (m.shapeMapOn(qi)) |mx| {
                const o = (try m.panelOutline(a, qi)).transformed(a, mx) catch return error.OutOfMemory;
                var k = try KeepOut.ofOutline(a, o, .{ .x = 0, .y = 0 }, q.clearanceMm(), false);
                if (q.wrap == .bounds) k.polys = &.{};
                try keepouts.append(a, k);
                try label_keepouts.append(a, k);
                continue;
            }
            const k: KeepOut = if (q.wrap == .bounds)
                .{ .box = .{ .x0 = d.x, .y0 = d.y, .x1 = d.x + q.wMm(), .y1 = d.y + q.hMm() }, .polys = &.{}, .clearance = q.clearanceMm() }
            else
                try KeepOut.ofOutline(a, try m.panelOutline(a, qi), d, q.clearanceMm(), false);
            try keepouts.append(a, k);
            try label_keepouts.append(a, k);
        }
    }
    // Grids' instances: tiles at their points.
    for (m.gridsIn(parent), 0..) |g, gi| {
    // A grid fill's instances are clipped to its area less its margin
    // (the owner, 2026-11-29: a hexagon cutout on each corner, cut where
    // the area ends).
    const fill_clip: ?geom.Region = if (m.fillFrame(parent, gi)) |ff| try ff.clip(a) else null;
    for (g.instances.items, 0..) |inst, ii| {
        try Stop.check(labels.stop);
        const box = m.instanceBox(parent, gi, ii) orelse continue;
        const st = g.stamps.items[m.stampIndex(parent, gi, refId(inst.stamp)).?];
        const t = m.tileConst(model.refId(inst.tile));
        const proto = m.proto(t.protoId());
        const body = proto.body_inset.inset(box);
        const unit = proto.unitIn(box.height());
        const shapes: []const art.Shape = switch (st.role) {
            .legend => &.{},
            else => blk: {
                // The stamp's sketch, live: solved for the instance's box,
                // centred on it, with the stamp's parameters and then the
                // tile's.
                const stamp_sketch: ?model.PrototypeSketch = if (st.sketch.obj() != null) if (m.sketchIndex(refId(st.sketch))) |ski| s: {
                    const item = m.sketches.items[ski].*;
                    break :s .{ .id = item.id, .from = m.refFor(model.SketchItem, item.id), .sketch = item.accepted orelse item.sketch, .width_param = "w", .height_param = "h", .offset = .{ .x = box.width() / 2, .y = box.height() / 2 }, .version = item.version };
                } else null else null;
                const params: []const model.TileParam = if (stamp_sketch != null and st.params.len > 0) p: {
                    const both = try a.alloc(model.TileParam, st.params.len + t.params.items.len);
                    @memcpy(both[0..st.params.len], st.params);
                    @memcpy(both[st.params.len..], t.params.items);
                    break :p both;
                } else t.params.items;
                const from_sketch: ?[]const art.Shape = if (stamp_sketch orelse proto.sketch) |ps| s: {
                    const images = try m.pictureImages(a, ps.sketch, model.refId(inst.tile));
                    const got = try labels.sketchShapes(a, ps, params, box, images);
                    if (got == null) try issues.append(a, .{ .kind = .tile_sketch, .tile = model.refId(inst.tile), .sketch_fault = labels.sketchFault(ps, params, box, images) });
                    break :s got;
                } else null;
                const all = if (from_sketch) |fs| fs else if (proto.art) |pa| art.stretch(a, pa, unit, box) catch |err| switch (err) {
                    error.CurveCrossesCut => s: {
                        try issues.append(a, .{ .kind = .tile_art, .tile = model.refId(inst.tile) });
                        break :s try art.plainShapes(a, proto.*, unit, box);
                    },
                    else => |e| return e,
                } else try art.plainShapes(a, proto.*, unit, box);
                if (st.role == .part) break :blk all;
                // A hole is cut by its prototype's outline: the largest of
                // its shapes.
                var best: ?art.Shape = null;
                var best_area: f64 = -1;
                for (all) |sh| {
                    const b = sh.outline.bounds();
                    const area = b.width() * b.height();
                    if (area > best_area) {
                        best_area = area;
                        best = sh;
                    }
                }
                const one = try a.alloc(art.Shape, if (best != null) 1 else 0);
                if (best) |b| one[0] = b;
                break :blk one;
            },
        };
        // Turned with its grid and by its stamp's own transform, from the
        // shape as made.
        const xm = m.instanceMatrix(parent, gi, ii);
        const turned = if (xm) |mx| try art.transformShapes(a, shapes, mx) else shapes;
        const kept = if (fill_clip) |fc| try clipShapes(a, turned, fc) else turned;
        if (fill_clip != null and kept.len == 0 and shapes.len > 0) continue;
        try tiles.append(a, .{ .id = model.refId(inst.tile), .region = 0, .row = 0, .pitch_box = box, .body = body, .face = proto.face_inset.inset(body), .shapes = kept, .grid = st.role });
        if (st.role != .legend) bounds = bounds.join(if (xm) |mx| mappedBox(box, mx) else box);
    }
    }
    // Tiles placed on a panel by themselves (`model.OnPanel`): their
    // drawing is the panel's art (`PanelArt.tile`), so here only their
    // faces, for their tracks, as a legend's.
    if (parent.panelIndex()) |pi| for (m.panels.items[pi].content.tiles.items) |pt| {
        const op = m.prototypeOf(model.refId(pt.tile)).on_panel orelse continue;
        const box: Box = .{ .x0 = pt.at.x + op.box.x0, .x1 = pt.at.x + op.box.x1, .y0 = pt.at.y + op.box.y0, .y1 = pt.at.y + op.box.y1 };
        try tiles.append(a, .{ .id = model.refId(pt.tile), .region = 0, .row = 0, .pitch_box = box, .body = box, .face = box, .shapes = &.{}, .grid = .legend, .xf = pt.map() });
    };
    // Holes that overlap: the panel is cut by their union, seldom what was
    // meant. Each pair once, the first hole's tile named first.
    for (tiles.items, 0..) |t, i| {
        if (t.grid != .hole or t.shapes.len == 0) continue;
        for (tiles.items[i + 1 ..]) |u| {
            if (u.grid != .hole or u.shapes.len == 0) continue;
            const shared = geom.boolean.overlapArea(a, t.shapes[0].outline, u.shapes[0].outline) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => 0,
            };
            if (shared > 1e-6) try issues.append(a, .{ .kind = .holes_overlap, .tile = t.id, .other = u.id, .amount = shared });
        }
    }

    // Tracks: the panel's own, then (once the tiles are placed) the
    // tracks of each tile on it, laid out by the same pass. A tile's track
    // is its own, in its face; what its pass gives other than labels (its
    // segments, items, flows) is not the panel's, and its issues are the
    // tile's.
    var synth: std.ArrayList(model.TileRegion) = .empty;
    var synth_at: std.ArrayList(Point) = .empty;
    var synth_items: std.ArrayList([]const model.Item) = .empty;
    var synth_owner: std.ArrayList(?TileId) = .empty;
    var synth_which: std.ArrayList(usize) = .empty;
    var junk_tracks: std.ArrayList(PlacedTrack) = .empty;
    var junk_items: std.ArrayList(PlacedItem) = .empty;
    var junk_flows: std.ArrayList(PlacedFlow) = .empty;
    var junk_exits: std.ArrayList(Handoff) = .empty;
    var junk_wraps: std.ArrayList(PlacedWrap) = .empty;
    var junk_issues: std.ArrayList(Issue) = .empty;
    for (0..2) |pass| {
        const own = pass == 0;
        if (!own) {
            try tileRegions(a, m, labels, tiles.items, &synth, &synth_at, &synth_items, &synth_owner, &synth_which);
            try canvasTableRegions(a, m, labels, parent, &synth, &synth_at, &synth_items, &synth_owner, &synth_which, &placed_rules);
            // Back faces: each tile whose prototype has one, drawn as it
            // in the same box, its text set by the same pass.
            for (tiles.items) |pt| {
                if (pt.spacer or pt.grid != null) continue;
                const front = m.prototypeOf(pt.id);
                const b = m.backOf(pt.id) orelse continue;
                const unit = b.unitIn(front.unitIn(pt.pitch_box.height()));
                const body = b.body_inset.inset(pt.pitch_box);
                try back_tiles.append(a, .{
                    .id = pt.id,
                    .region = pt.region,
                    .row = pt.row,
                    .pitch_box = pt.pitch_box,
                    .body = body,
                    .face = b.face_inset.inset(body),
                    .shapes = try faceShapes(a, m, labels, pt.id, b, unit, pt.pitch_box, &junk_issues, pt.region, pt.row),
                    .face_of = refId(front.back),
                    .xf = pt.xf,
                });
            }
            back_start = synth.items.len;
            try tileRegions(a, m, labels, back_tiles.items, &synth, &synth_at, &synth_items, &synth_owner, &synth_which);
        }
        const regs: []const *const model.TileRegion = if (own) m.regionsIn(parent) else blk: {
            const ps = try a.alloc(*const model.TileRegion, synth.items.len);
            for (synth.items, ps) |*x, *p| p.* = x;
            break :blk ps;
        };
        // Where each is: a track of the document's on core, one made here
        // for a tile's slot or a table's cell beside it.
        const regs_at: []const Point = if (own) ra: {
            const got = try a.alloc(Point, regs.len);
            for (regs, got) |r, *o| o.* = m.posOf(r);
            break :ra got;
        } else synth_at.items;
        for (regs, 0..) |region, ri| {
            try Stop.check(labels.stop);
            const region_at = regs_at[ri];
            const out_tracks = if (own) &tracks else &junk_tracks;
            const out_placed_items = if (own) &placed_items else &junk_items;
            const out_flows = if (own) &flows else &junk_flows;
            const out_exits = if (own) &exits else &junk_exits;
            const out_wraps = if (own) &wraps else &junk_wraps;
            const out_issues = if (own) &issues else &junk_issues;
            // A closed track (plan 7): its flow's pieces round its path,
            // each upright in its box, then turned to its side.
            if (own and region.ring != null) {
                const ring = region.ring.?;
                var pieces: std.ArrayList(TileId) = .empty;
                if (m.trackFlow(parent, ri)) |fl| for (fl.items.items) |it| if (it.tileOf()) |pid| try pieces.append(a, pid);
                const got = try ringSlots(a, region.*, region_at, pieces.items.len);
                if (got.left > 0) try issues.append(a, .{ .kind = .ring_uneven, .region = ri, .amount = @floatFromInt(got.left) });
                if (got.short) try issues.append(a, .{ .kind = .ring_short, .region = ri });
                var all: Box = .empty;
                for (got.slots, pieces.items[0..got.slots.len], 0..) |sl, pid, k| {
                    const t = m.tileConst(pid);
                    const proto = m.proto(t.protoId());
                    const pitch_box: Box = .{ .x0 = sl.c.x - sl.w / 2, .x1 = sl.c.x + sl.w / 2, .y0 = sl.c.y - ring.depth / 2, .y1 = sl.c.y + ring.depth / 2 };
                    const xf: ?geom.Affine = if (sl.turn == 0) null else (geom.Transform{ .rotate = std.math.degreesToRadians(sl.turn) }).about(sl.c);
                    const shown = if (xf) |mx| mappedBox(pitch_box, mx) else pitch_box;
                    all = all.join(shown);
                    if (proto.spacer) {
                        try tiles.append(a, .{ .id = pid, .region = ri, .row = k, .pitch_box = pitch_box, .body = pitch_box, .face = pitch_box, .shapes = &.{}, .spacer = true, .xf = xf });
                        continue;
                    }
                    const unit = proto.unitIn(ring.depth);
                    const body = proto.body_inset.inset(pitch_box);
                    const face = proto.face_inset.inset(body);
                    const shapes = try faceShapes(a, m, labels, pid, proto, unit, pitch_box, &issues, ri, k);
                    const rules = try tileTableRules(a, m, labels, pid, proto.*, face);
                    const all_shapes = if (rules.len == 0) shapes else ab: {
                        const both = try a.alloc(art.Shape, shapes.len + rules.len);
                        @memcpy(both[0..shapes.len], shapes);
                        @memcpy(both[shapes.len..], rules);
                        break :ab both;
                    };
                    try tiles.append(a, .{ .id = pid, .region = ri, .row = k, .pitch_box = pitch_box, .body = body, .face = face, .shapes = all_shapes, .xf = xf });
                }
                const soft = region.softArea(region_at);
                const band = if (all.isEmpty()) soft else all.join(soft);
                bounds = bounds.join(band);
                try tracks.append(a, .{ .region = ri, .track = 0, .flow_parent = parent, .parent = parent, .member = ri, .major = .row, .box = band });
                continue;
            }
            // A thread is laid out a leg at a time: the run of its tracks on
            // one panel. A track threaded after another here is in its leg.
            const before = if (own) m.threadBefore(parent, ri) else null;
            if (before) |b| if (b.parent.eql(parent)) continue;
            const head: model.TrackRef = if (own) m.threadHead(parent, ri) else .{ .parent = parent, .region = ri };
            var all_buf: [256]model.TrackRef = undefined;
            const thread_all = if (own) m.thread(head, &all_buf) else all_buf[0..0];
            var thread_buf: [256]usize = undefined;
            var leg_n: usize = 0;
            var at_k: usize = 0;
            while (at_k < thread_all.len and !(thread_all[at_k].parent.eql(parent) and thread_all[at_k].region == ri)) at_k += 1;
            while (at_k < thread_all.len and thread_all[at_k].parent.eql(parent) and leg_n < thread_buf.len) : (at_k += 1) {
                thread_buf[leg_n] = thread_all[at_k].region;
                leg_n += 1;
            }
            if (leg_n == 0) {
                thread_buf[0] = ri;
                leg_n = 1;
            }
            const thread = thread_buf[0..leg_n];
            // The thread's next track, on another panel, if it goes on.
            const more: ?model.TrackRef = if (at_k < thread_all.len) thread_all[at_k] else null;
            // The flow is the thread's first track's; where it enters this
            // leg is the start, or what the panel before handed on.
            const flow_r: *const model.TileRegion = if (own) m.regionsIn(head.parent)[head.region] else regs[ri];
            // Its content and first paragraph's style: the flow's (a tile's
            // face track: the tile's content there).
            const flow_items: []const model.Item = if (own) try readingItems(a, m, head.parent, head.region) else synth_items.items[ri];
            // A paragraph in no style of its own takes the flow style's
            // paragraph settings (decided 2026-11-23: a flow's style).
            // The markup its runs are in (the flow's).
            const flow_syntax: model.Markup = if (own) (if (m.trackFlow(head.parent, head.region)) |fl| fl.markup else .latex) else .latex;
            const flow_default: ?model.ParaId = if (own) (if (m.trackFlow(head.parent, head.region)) |fl| model.optId(fl.paragraph_default) else null) else null;
            const flow_para: ?model.ParaId = if (own) (if (m.trackFlow(head.parent, head.region)) |fl| firstParagraph(m, fl) else null) else null;
            const fri = head.region;
            const fpi = head.parent;
            const entry: ?Handoff = if (before == null) Handoff{ .track = region.id, .piece = 0, .segment = 0, .paragraph = flow_para, .first_line = true, .soft = false } else for (entries) |e| {
                if (e.track == region.id) break e;
            } else null;
            // Rows run right and stack down; columns run down and set to the
            // right. An item's size along is its width in a row and its height
            // in a column.
            const rows = region.major() == .row;
            const length = region.segmentLength() * region.pitchMm();
            const tol = 1e-9;
            // The flow as the pass sees it. A run in a row is set once on one
            // line, then cut where it may break (between words, see
            // `rendering.Render.opportunities`): a piece per word or stretch of
            // words, with a space piece between (dropped where a wrap leaves it
            // at a segment's start). A formula has no breaks and stays whole.
            // Each piece remembers its item, and its source bytes there.
            var t_stage = nowNs();
            // A plain leg (rows, one track, nothing to flow around): its
            // unchanged paragraphs come from their setting kept
            // (`ParaMemo`), each a block piece laid line by line.
            const plain = own and rows and thread.len == 1 and more == null and keepouts.items.len == 0 and region.outline == null and entry != null and !entry.?.soft and entry.?.segment == 0 and entry.?.piece == 0;
            if (plain) ParaMemo.begin(labels);
            const leg_cap = trackCap(m, labels, region.*);
            var block_at: std.ArrayList(struct { piece: usize, pm: *ParaMemo }) = .empty;
            var paras: std.ArrayList(ParaStart) = .empty;
            var skip_to: usize = 0;
            var pieces: std.ArrayList(model.Item) = .empty;
            var cuts: std.ArrayList(?Cut) = .empty;
            var item_of: std.ArrayList(usize) = .empty;
            var src_off: std.ArrayList(u32) = .empty;
            var src_len: std.ArrayList(u32) = .empty;
            for (flow_items, 0..) |item, mi| {
                if (mi < skip_to) continue;
                if (plain and (mi == 0 or flow_items[mi - 1].what == .paragraph)) para: {
                    var end = mi;
                    while (end < flow_items.len and flow_items[end].what != .paragraph) : (end += 1) {
                        if (flow_items[end].what == .tile or flow_items[end].what == .table) break :para;
                    }
                    if (end == mi) break :para;
                    const sid: ?model.ParaId = if (mi == 0) entry.?.paragraph else model.optId(flow_items[mi - 1].what.paragraph.style) orelse flow_default;
                    const pst: ?model.ParagraphStyle = if (sid) |id| (if (m.paraStyle(id)) |ps| ps.* else null) else null;
                    if (pst) |st| if (st.tall == .move) break :para;
                    const first = if (mi == 0) entry.?.first_line else true;
                    const key = ParaMemo.keyOf(flow_items[mi..end], pst, first, length, region.pitchMm(), region.alignment, leg_cap, flow_syntax);
                    if (ParaMemo.get(key)) |pm| {
                        _ = @atomicRmw(usize, &para_kept_hits, .Add, 1, .monotonic);
                        try block_at.append(a, .{ .piece = pieces.items.len, .pm = pm });
                        try pieces.append(a, .{ .what = .{ .run = .{ .content = "" } } });
                        try cuts.append(a, null);
                        try item_of.append(a, mi);
                        try src_off.append(a, 0);
                        try src_len.append(a, 0);
                        skip_to = end;
                        continue;
                    }
                    try paras.append(a, .{ .piece = pieces.items.len, .item = mi, .key = key, .style = pst, .first = first });
                }
                const whole = struct {
                    fn add(al: Allocator, ps: *std.ArrayList(model.Item), cs: *std.ArrayList(?Cut), io: *std.ArrayList(usize), so: *std.ArrayList(u32), sl: *std.ArrayList(u32), it: model.Item, index: usize) Allocator.Error!void {
                        try ps.append(al, it);
                        try cs.append(al, null);
                        try io.append(al, index);
                        try so.append(al, 0);
                        try sl.append(al, if (it.what == .run) @intCast(it.what.run.content.len) else 0);
                    }
                }.add;
                const run = switch (item.what) {
                    .run => |run| run,
                    else => null,
                };
                if (run == null or run.?.content.len == 0 or labels.context(refId(run.?.style)) == null) {
                    try whole(a, &pieces, &cuts, &item_of, &src_off, &src_len, item, mi);
                    continue;
                }
                const full = (try labels.get(.{ .style = refId(run.?.style), .anchor = .start, .box = null, .markup = run.?.content, .math = run.?.equation, .syntax = flow_syntax, .marks = run.?.marks })) orelse {
                    try whole(a, &pieces, &cuts, &item_of, &src_off, &src_len, item, mi);
                    continue;
                };
                // Its pieces (see `FlowMemo.piecesOf`), worked out once for
                // its render.
                const memo = try FlowMemo.of(full, rows, if (rows) length / 3 else 0);
                if (memo.pieces.len == 0) {
                    try whole(a, &pieces, &cuts, &item_of, &src_off, &src_len, item, mi);
                    continue;
                }
                const content_len: u32 = @intCast(run.?.content.len);
                try pieces.ensureUnusedCapacity(a, memo.pieces.len);
                try cuts.ensureUnusedCapacity(a, memo.pieces.len);
                try item_of.ensureUnusedCapacity(a, memo.pieces.len);
                try src_off.ensureUnusedCapacity(a, memo.pieces.len);
                try src_len.ensureUnusedCapacity(a, memo.pieces.len);
                for (memo.pieces) |pt| {
                    pieces.appendAssumeCapacity(.{ .gap = if (pt.gap) item.gap else 0, .bind = pt.bind, .what = .{ .run = run.? } });
                    cuts.appendAssumeCapacity(pt.cut);
                    item_of.appendAssumeCapacity(mi);
                    src_off.appendAssumeCapacity(pt.src_off);
                    src_len.appendAssumeCapacity(if (pt.src_len == FlowMemo.last_piece) content_len -| pt.src_off else pt.src_len);
                }
                // The item's own binding holds after its last piece.
                pieces.items[pieces.items.len - 1].bind = item.bind;
            }
            const items = pieces.items;
            // Each piece's kept paragraph, for a block; and the line a
            // block starts on.
            const blocks = try a.alloc(?*ParaMemo, items.len);
            @memset(blocks, null);
            for (block_at.items) |b| blocks[b.piece] = b.pm;
            const block_first = try a.alloc(usize, items.len);
            // Each table piece laid out (its grid and words), where it lands.
            const tables_laid = try a.alloc(?FlowTableLaid, items.len);
            @memset(tables_laid, null);

            stage_ns[0] += nowNs() - t_stage;
            t_stage = nowNs();
            // First, every item's size along, and for a run its render.
            const sizes = try a.alloc(f64, items.len);
            const renders = try a.alloc(?*const rendering.Render, items.len);
            for (items, sizes, renders, 0..) |item, *size, *rr, index| {
                rr.* = null;
                if (blocks[index] != null) {
                    size.* = 0;
                    continue;
                }
                size.* = switch (item.what) {
                    // In its prototype's unit, so a key keeps its size in a
                    // track of another pitch.
                    .tile => |id| blk: {
                        const t = m.tileConst(model.refId(id));
                        const unit = m.proto(t.protoId()).unitIn(flow_r.pitchMm());
                        break :blk (if (rows) t.w else t.h) * unit;
                    },
                    .run => |run| blk: {
                        if (cuts.items[index]) |c| break :blk if (rows) c.size() else columnStep(labels, refId(run.style), c);
                        if (run.content.len == 0) break :blk 0.5 * region.pitchMm();
                        _ = labels.context(refId(run.style)) orelse {
                            try out_issues.append(a, .{ .kind = .style_error, .region = ri, .item = item_of.items[index] });
                            break :blk 0.5 * region.pitchMm();
                        };
                        const render = (try labels.get(.{ .style = refId(run.style), .anchor = .start, .box = null, .markup = run.content, .math = run.equation, .syntax = flow_syntax, .marks = run.marks })) orelse break :blk 0.5 * region.pitchMm();
                        rr.* = render;
                        const d = render.design;
                        break :blk if (d.isEmpty()) 0 else if (rows) d.x1 - d.x0 else d.y1 - d.y0;
                    },
                    .hard_break, .paragraph, .table => 0,
                };
            }

            // Then the flow: each item's segment and span. A group (items
            // bound to the next, see `Model.bound`) breaks as one: when it does
            // not fit, the whole of it moves on. A tile thicker than its segment
            // reaches into the segments that follow, closing the stretch it
            // covers there, so their content flows around it.
            const segs_of = try a.alloc(usize, items.len);
            const spans = try a.alloc([2]f64, items.len);
            const dropped = try a.alloc(bool, items.len);
            @memset(dropped, false);
            // A tile listed again is placed once, at its first entry.
            const dup = try a.alloc(bool, items.len);
            @memset(dup, false);
            var seen: std.AutoHashMapUnmanaged(TileId, void) = .empty;
            const stretch = try a.alloc(bool, items.len);
            for (stretch, 0..) |*st, k| st.* = isSpace(cuts.items, k);
            const extra = try a.alloc(f64, items.len);
            // Its own outline, drawn by hand: its content is set inside.
            const kept_out = if (region.isSketchText()) &[_]KeepOut{} else if (own) keepouts.items else label_keepouts.items;
            const kept_in: []const KeepOut = if (region.outline) |ol| blk: {
                var k = try KeepOut.ofOutline(a, ol.path, m.posOf(region.*), 0, true);
                k.flush = true;
                k.ends_at = k.box.y0;
                break :blk try std.mem.concat(a, KeepOut, &.{ kept_out, &.{k} });
            } else kept_out;
            const flow: Flow = .{ .m = m, .region = flow_r, .rows = rows, .length = length, .ri = ri, .items = items, .segs_of = segs_of, .spans = spans, .dropped = dropped, .dup = dup, .keepouts = kept_in, .stretch = stretch, .extra = extra, .cap = trackCap(m, labels, region.*) };
            const seg0: usize = if (entry) |e| e.segment else 0;
            // The pieces this leg places: from where the flow enters, to where
            // it leaves for the next panel (or its end). Waiting, none.
            stage_ns[1] += nowNs() - t_stage;
            t_stage = nowNs();
            const leg_lo: usize = if (entry) |e| @min(e.piece, items.len) else items.len;
            var leg_hi: usize = items.len;
            var exited = false;
            var natural: f64 = 0;
            var path: Path = undefined;
            // Each segment's alignment shift, set when the flow leaves it.
            var shifts: std.ArrayList(f64) = .empty;
            // Stretches of earlier lines closed by what reaches up into them
            // from later ones (see `Around`): the flow is set again with them
            // until it finds none new (three times at most).
            var up_keep: std.ArrayList(UpKeep) = .empty;
            const exits_mark = out_exits.items.len;
            const issues_mark = out_issues.items.len;
            var attempt: usize = 0;
            while (true) : (attempt += 1) {
                @memset(dropped, false);
                @memset(dup, false);
                @memset(extra, 0);
                seen.clearRetainingCapacity();
                shifts.clearRetainingCapacity();
                out_exits.shrinkRetainingCapacity(exits_mark);
                out_issues.shrinkRetainingCapacity(issues_mark);
                leg_hi = items.len;
                exited = false;
                natural = 0;
                var around: Around = .{};
                // The segments, made as the flow reaches them: their origins along
                // the path, their bands, and how far each one's content reaches.
                // The paragraph being set.
                var style_id: ?model.ParaId = if (entry) |e| e.paragraph else null;
                var style: ?model.ParagraphStyle = if (style_id) |id| (if (m.paraStyle(id)) |ps| ps.* else null) else null;
                path = .{ .regions = regs, .at = regs_at, .thread = thread, .avoid = if (own) tracks.items else &.{}, .more = more != null };
                var drop_first = if (entry) |e| e.soft else false;
                // Set while a word longer than its line is cut to fit (a forced
                // wrap): up to its last piece.
                var forcing: ?usize = null;
                try path.ensure(a, 0);
                // Tiles placed so far that reach past their segment's band, with
                // the segment that placed them; and the stretches they close in
                // the segment being filled.
                var tall: std.ArrayList(Tall) = .empty;
                var closed: std.ArrayList([2]f64) = .empty;
                var first_in_seg: usize = leg_lo;
                var seg: usize = 0;
                var in_seg: usize = 0;
                var para: f64 = 0;
                // The bounds of the segment being filled: its first line takes the
                // first-line indent. The first segment too: line art may close stretches of it.
                try flow.enter(a, &path, 0, tall.items, up_keep.items, &closed);
                var line: Line = lineIn(style, if (entry) |e| e.first_line else true, segLength(&path, rows, 0));
                // Lines that grow to clear what the line before holds (unless
                // their paragraph's spacing is fixed): each line's ink, and the
                // line before's.
                var grow: Grow = .{};
                var pos: f64 = line.lo;
                // The segment being filled holds a block's last line: its
                // shift is the block's, not worked out again.
                var block_line = false;
                items: for (items[leg_lo..], leg_lo..) |item, index| {
                    // Entering after a wrap upstream: what a wrap drops at a
                    // line's start is dropped here too.
                    if (drop_first) {
                        drop_first = false;
                        const drops = if (item.tileOf()) |id| m.proto(m.tileConst(id).protoId()).at_soft_break == .drop else isSpace(cuts.items, index);
                        if (drops) {
                            segs_of[index] = seg;
                            spans[index] = .{ pos, pos };
                            dropped[index] = true;
                            continue;
                        }
                    }
                    // A paragraph kept: its lines laid on the segments the
                    // path gives, nothing in it set again.
                    if (blocks[index]) |pm| {
                        block_first[index] = seg;
                        for (0..pm.lines) |ln| {
                            if (ln > 0 and seg + 1 < max_segments) {
                                seg += 1;
                                path.lead = if (style) |st| st.line_gap else 0;
                                try flow.enter(a, &path, seg, tall.items, up_keep.items, &closed);
                            }
                            if (shifts.items.len <= seg) try shifts.append(a, pm.shifts[ln]);
                            path.reach.items[seg] = @max(path.reach.items[seg], pm.reach[ln]);
                        }
                        segs_of[index] = seg;
                        spans[index] = .{ pm.end_pos, pm.end_pos };
                        pos = pm.end_pos;
                        para = pm.natural;
                        in_seg = 1;
                        first_in_seg = index + 1;
                        block_line = true;
                        grow.prev = null;
                        line = lineIn(style, false, segLength(&path, rows, seg));
                        continue;
                    }
                    // A table: a paragraph of its own, set across the
                    // line's width from a fresh line, taking as many whole
                    // lines as it is tall.
                    if (item.what == .table and rows) {
                        if (in_seg > 0 and seg + 1 < max_segments) {
                            try grow.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, index);
                            try flow.leave(a, &path, &shifts, &tall, out_issues, seg, first_in_seg, index, closed.items.len > 0, line);
                            seg += 1;
                            path.lead = if (style) |st| st.line_gap else 0;
                            try flow.enter(a, &path, seg, tall.items, up_keep.items, &closed);
                            line = lineIn(style, false, segLength(&path, rows, seg));
                            pos = line.lo;
                        }
                        const t = item.what.table;
                        const band = path.boxes.items[seg];
                        const st = flowTableStyle(items, index, refId(region.style));
                        const laid = try layFlowTable(a, labels, t, st, refId(t.header_style), flow_syntax, band.x0 + line.lo, band.x0 + line.hi, band.y1);
                        tables_laid[index] = laid;
                        const height = laid.ys[0] - laid.ys[laid.ys.len - 1];
                        const gap_mm = if (style) |ps| ps.line_gap else 0;
                        const step = band.height() + gap_mm;
                        const more_lines: usize = if (height > band.height() and step > 0) @intFromFloat(@ceil((height - band.height()) / step - 1e-9)) else 0;
                        block_first[index] = seg;
                        for (0..more_lines + 1) |ln| {
                            if (ln > 0 and seg + 1 < max_segments) {
                                seg += 1;
                                path.lead = gap_mm;
                                try flow.enter(a, &path, seg, tall.items, up_keep.items, &closed);
                            }
                            if (shifts.items.len <= seg) try shifts.append(a, 0);
                            path.reach.items[seg] = @max(path.reach.items[seg], line.hi);
                        }
                        segs_of[index] = block_first[index];
                        spans[index] = .{ line.lo, line.hi };
                        pos = line.hi;
                        in_seg = 1;
                        first_in_seg = index + 1;
                        block_line = true;
                        grow.prev = null;
                        line = lineIn(style, false, segLength(&path, rows, seg));
                        continue;
                    }
                    if (item.breaks()) {
                        segs_of[index] = seg;
                        spans[index] = .{ pos, pos };
                        natural = @max(natural, para);
                        para = 0;
                        if (seg + 1 < max_segments) {
                            if (block_line) {
                                block_line = false;
                            } else {
                                if (rows) try grow.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, index);
                                try flow.leave(a, &path, &shifts, &tall, out_issues, seg, first_in_seg, index, closed.items.len > 0, line);
                                if (rows) try around.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, index, shifts.items[seg], &tall);
                            }
                            seg += 1;
                            first_in_seg = index + 1;
                            // A line break: the paragraph's next line. A separator:
                            // the next paragraph, after both paragraphs' spacing.
                            var first_line = false;
                            if (item.what == .paragraph) {
                                const next_id = model.optId(item.what.paragraph.style) orelse flow_default;
                                const next: ?model.ParagraphStyle = if (next_id) |id| (if (m.paraStyle(id)) |ps| ps.* else null) else null;
                                path.lead = (if (style) |st| st.space_after else 0) + (if (next) |st| st.space_before else 0);
                                style = next;
                                style_id = next_id;
                                first_line = true;
                            } else path.lead = if (style) |st| st.line_gap else 0;
                            // Past this leg's last track: the rest goes on into
                            // the thread's next panel.
                            if (path.leaves(seg)) {
                                try out_exits.append(a, .{ .track = m.regionsIn(more.?.parent)[more.?.region].id, .piece = index + 1, .segment = seg0 + seg, .paragraph = style_id, .first_line = first_line, .soft = false });
                                leg_hi = index + 1;
                                exited = true;
                                break;
                            }
                            try flow.enter(a, &path, seg, tall.items, up_keep.items, &closed);
                            line = lineIn(style, first_line, segLength(&path, rows, seg));
                            pos = line.lo;
                            in_seg = 0;
                        }
                        continue;
                    }
                    if (item.tileOf()) |id| {
                        if (seen.contains(id)) {
                            dup[index] = true;
                            segs_of[index] = seg;
                            spans[index] = .{ pos, pos };
                            continue;
                        }
                        try seen.put(a, id, {});
                    }
                    const gap = item.gap * region.pitchMm();
                    const size = sizes[index];
                    // Inside a group (bound to the item before), no break.
                    const in_group = index > 0 and m.bound(items, index - 1);
                    var start = Flow.clear(closed.items, pos + gap, size);
                    para += gap + size;
                    // What must fit here: this item, or its whole group.
                    var need = size;
                    var group_end = index;
                    if (!in_group) {
                        while (group_end + 1 < items.len and m.bound(items, group_end)) : (group_end += 1) need += items[group_end + 1].gap * region.pitchMm() + sizes[group_end + 1];
                        // A word set in pieces goes where the whole of it is
                        // clear of what closes the line, not just its first.
                        if (need > size) start = Flow.clear(closed.items, pos + gap, need);
                        // Ending at a soft hyphen: unless the rest of the word fits
                        // too, the line would end here, with a hyphen.
                        if (endsIn(cuts.items, group_end, .hyphen)) {
                            var rest = need;
                            var k = group_end;
                            while (k + 1 < items.len and item_of.items[k + 1] == item_of.items[k] and (endsIn(cuts.items, k, .hyphen) or endsIn(cuts.items, k, .forced))) : (k += 1) rest += sizes[k + 1];
                            if (start + rest > line.hi + tol) need += hyphenSize(labels, refId(items[index].what.run.style));
                        }
                    }
                    if (forcing) |f| if (index > f) {
                        forcing = null;
                    };
                    // Cutting a word to fit: a piece of it that does not fit goes
                    // on to the next line.
                    const forced_break = forcing != null and in_group and start + size > line.hi + tol and in_seg > 0;
                    // It does not fit: on to the next segment, made as needed, if
                    // this one holds something already.
                    // A line closed from here to its end (art across all of
                    // it) is passed over, even before anything is on it.
                    var shut = !in_group and start >= line.hi - tol;
                    var breaking = ((!in_group and start + need > line.hi + tol and (in_seg > 0 or shut)) or forced_break) and seg + 1 < max_segments;
                    while (breaking) {
                        line.soft = true;
                        if (rows) try grow.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, index);
                        try flow.leave(a, &path, &shifts, &tall, out_issues, seg, first_in_seg, index, closed.items.len > 0, line);
                        if (rows) try around.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, index, shifts.items[seg], &tall);
                        seg += 1;
                        first_in_seg = index;
                        path.lead = if (style) |st| st.line_gap else 0;
                        if (path.leaves(seg)) {
                            try out_exits.append(a, .{ .track = m.regionsIn(more.?.parent)[more.?.region].id, .piece = index, .segment = seg0 + seg, .paragraph = style_id, .first_line = false, .soft = true });
                            leg_hi = index;
                            exited = true;
                            break :items;
                        }
                        try flow.enter(a, &path, seg, tall.items, up_keep.items, &closed);
                        line = lineIn(style, false, segLength(&path, rows, seg));
                        pos = line.lo;
                        in_seg = 0;
                        start = Flow.clear(closed.items, pos + gap, if (in_group) size else need);
                        // Landing at the start after a soft break, a tile whose
                        // prototype says so, or a space between words, is dropped.
                        const drops = if (item.tileOf()) |id| m.proto(m.tileConst(id).protoId()).at_soft_break == .drop else isSpace(cuts.items, index);
                        if (drops) {
                            para -= gap + size;
                            segs_of[index] = seg;
                            spans[index] = .{ pos, pos };
                            dropped[index] = true;
                            continue :items;
                        }
                        // Landing on a line art closes to its end: on again.
                        shut = !in_group and start >= line.hi - tol;
                        breaking = shut and start + need > line.hi + tol and seg + 1 < max_segments;
                    }
                    // A word that does not fit even a line of its own is cut
                    // between its glyphs, where it must.
                    if (!in_group and forcing == null and in_seg == 0 and start + need > line.hi + tol and endsIn(cuts.items, index, .forced)) forcing = group_end;
                    const end = start + size;
                    pos = @max(pos, end);
                    in_seg += 1;
                    path.reach.items[seg] = @max(path.reach.items[seg], end);
                    segs_of[index] = seg;
                    spans[index] = .{ start, end };
                }
                if (!exited and !block_line) {
                    if (rows) try grow.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, items.len);
                    try flow.leave(a, &path, &shifts, &tall, out_issues, seg, first_in_seg, items.len, closed.items.len > 0, line);
                    if (rows) try around.line(a, labels, items, cuts.items, renders, flow, &path, style, seg, first_in_seg, items.len, shifts.items[seg], &tall);
                }
                natural = @max(natural, para);
                if (attempt >= 4 or (!Around.anyNew(around.found.items, up_keep.items) and !Around.anyNew(up_keep.items, around.found.items))) break;
            // Set again with what this setting found (not what it was
            // set with: what reaches up may have moved).
            up_keep.clearRetainingCapacity();
            try up_keep.appendSlice(a, around.found.items);
            }

            stage_ns[2] += nowNs() - t_stage;
            t_stage = nowNs();
            defer stage_ns[3] += nowNs() - t_stage;
            // Last, each item where it landed. The pieces of a word that were
            // not wrapped between are set as one.
            // Each segment's text, from where it starts to where it ends
            // along (for rules as long as their line's text).
            const text_span = try a.alloc([2]f64, path.boxes.items.len);
            @memset(text_span, .{ std.math.inf(f64), -std.math.inf(f64) });
            var chain: ?usize = null;
            // Where each piece's outputs start, for keeping paragraphs'.
            const Marks = struct { labels: usize, items: usize, wraps: usize, issues: usize };
            const marks = try a.alloc(Marks, if (plain) items.len + 1 else 0);
            // Room for what kept paragraphs bring, made once (not grown
            // and copied as they are laid).
            {
                var more_labels: usize = leg_hi - leg_lo;
                var more_items: usize = leg_hi - leg_lo;
                for (blocks[leg_lo..leg_hi]) |b| if (b) |pm| {
                    more_labels += pm.labels.len;
                    more_items += pm.items.len;
                };
                try placed_labels.ensureUnusedCapacity(a, more_labels);
                try out_placed_items.ensureUnusedCapacity(a, more_items);
            }
            for (items[leg_lo..leg_hi], leg_lo..) |item, index| {
                if (plain) marks[index] = .{ .labels = placed_labels.items.len, .items = out_placed_items.items.len, .wraps = out_wraps.items.len, .issues = out_issues.items.len };
                // A paragraph kept: what was placed on each of its lines,
                // moved to the line's band.
                if (blocks[index]) |pm| {
                    chain = null;
                    const s_0 = block_first[index];
                    const base = item_of.items[index];
                    const last = path.boxes.items.len - 1;
                    for (pm.labels, pm.label_line) |l0, ln| {
                        const sg = @min(s_0 + ln, last);
                        const band = path.boxes.items[sg];
                        var l = l0;
                        l.box = .{ .x0 = l0.box.x0 + band.x0, .x1 = l0.box.x1 + band.x0, .y0 = l0.box.y0 + band.y0, .y1 = l0.box.y1 + band.y0 };
                        l.origin = .{ .x = l0.origin.x + band.x0, .y = l0.origin.y + band.y0 };
                        l.member = thread[path.member.items[sg]];
                        if (l.run) |*r| {
                            r.item += base;
                            r.region = fri;
                            r.parent = fpi;
                        }
                        l.slot = l0.slot + base;
                        try placed_labels.append(a, l);
                    }
                    for (pm.items) |p0| {
                        var p_ = p0;
                        p_.index += base;
                        p_.segment = seg0 + @min(s_0 + p0.segment, last);
                        p_.region = fri;
                        p_.flow_parent = fpi;
                        try out_placed_items.append(a, p_);
                    }
                    for (pm.wraps) |w0| {
                        var w = w0;
                        w.segment = seg0 + @min(s_0 + w0.segment, last);
                        w.region = fri;
                        w.flow_parent = fpi;
                        try out_wraps.append(a, w);
                    }
                    for (pm.issues) |is0| {
                        var is = is0;
                        if (is.row) |r| is.row = @min(s_0 + r, last);
                        if (is.item) |it| is.item = it + base;
                        is.region = ri;
                        try out_issues.append(a, is);
                    }
                    for (pm.text_span, 0..) |ts, ln| if (s_0 + ln < text_span.len) {
                        text_span[s_0 + ln] = ts;
                    };
                    continue;
                }
                const sg = segs_of[index];
                if (endsIn(cuts.items, index, .forced) and !dropped[index] and index + 1 < leg_hi and segs_of[index + 1] == sg and !dropped[index + 1]) {
                    if (chain == null) chain = index;
                    continue;
                }
                const first = chain orelse index;
                chain = null;
                const sh = if (dropped[index] or dup[index]) 0 else shifts.items[sg] + extra[index];
                const start = spans[first][0] + (if (first == index) sh else shifts.items[sg] + extra[first]);
                const end = spans[index][1] + sh;
                try out_placed_items.append(a, .{ .region = fri, .flow_parent = fpi, .index = item_of.items[index], .segment = seg0 + sg, .span = .{ start, end } });
                if (dropped[index] or dup[index]) continue;
                if (item.what != .paragraph and item.what != .hard_break and !isSpace(cuts.items, index) and end > start and sg < text_span.len) {
                    text_span[sg] = .{ @min(text_span[sg][0], start), @max(text_span[sg][1], end) };
                }
                const band = path.boxes.items[sg];
                // A line ending inside a word: at a soft hyphen, a hyphen is
                // drawn; at a cut, the wrap is recorded.
                const line_ends = (index + 1 < leg_hi and segs_of[index + 1] != sg) or (index + 1 == leg_hi and exited);
                if (line_ends and endsIn(cuts.items, index, .forced)) try out_wraps.append(a, .{ .region = fri, .flow_parent = fpi, .segment = seg0 + sg, .along = end });
                if (line_ends and endsIn(cuts.items, index, .hyphen)) if (try labels.get(.{ .style = refId(item.what.run.style), .anchor = .start, .box = null, .markup = hyphen_markup })) |hr| {
                    const cap = labels.context(refId(item.what.run.style)).?.cap_height;
                    const hd = hr.design;
                    try (if (!own and ri >= back_start) &back_labels else &placed_labels).append(a, .{
                        .member = if (own) thread[path.member.items[sg]] else null,
                        .tile = if (own) null else synth_owner.items[ri],
                        .slot = if (own) item_of.items[index] else synth_which.items[ri],
                        .box = .{ .x0 = band.x0 + end, .x1 = band.x0 + end + (hd.x1 - hd.x0), .y0 = band.y0, .y1 = band.y1 },
                        .origin = .{ .x = band.x0 + end - hd.x0, .y = (band.y0 + band.y1 - cap) / 2 },
                        .style = refId(item.what.run.style),
                        .render = hr,
                    });
                };
                switch (item.what) {
                    .tile => |pid| {
                        const t = m.tileConst(model.refId(pid));
                        const unit = m.proto(t.protoId()).unitIn(region.pitchMm());
                        const pitch_box = flow.tileBox(model.refId(pid), band, start);
                        const proto = m.proto(t.protoId());
                        const body = proto.body_inset.inset(pitch_box);
                        // A spacer is drawn by nothing and bounds nothing.
                        if (proto.spacer) {
                            try tiles.append(a, .{ .id = model.refId(pid), .region = ri, .row = sg, .pitch_box = pitch_box, .body = pitch_box, .face = pitch_box, .shapes = &.{}, .spacer = true });
                            continue;
                        }
                        const shapes = try faceShapes(a, m, labels, model.refId(pid), proto, unit, pitch_box, out_issues, ri, sg);
                        const face = proto.face_inset.inset(body);
                        const rules = try tileTableRules(a, m, labels, model.refId(pid), proto.*, face);
                        const all_shapes = if (rules.len == 0) shapes else ab: {
                            const both = try a.alloc(art.Shape, shapes.len + rules.len);
                            @memcpy(both[0..shapes.len], shapes);
                            @memcpy(both[shapes.len..], rules);
                            break :ab both;
                        };
                        try tiles.append(a, .{
                            .id = model.refId(pid),
                            .region = ri,
                            .row = sg,
                            .pitch_box = pitch_box,
                            .body = body,
                            .face = face,
                            .shapes = all_shapes,
                        });
                        if (!proto.allows(t.w, t.h)) try out_issues.append(a, .{ .kind = .tile_size, .tile = model.refId(pid), .region = ri, .row = sg });
                        bounds = bounds.join(pitch_box);
                    },
                    .run => |run| {
                        const render = if (cuts.items[index]) |c| blk: {
                            if (c.space) |k| {
                                // A space is drawn only where a decoration
                                // runs under it, never at a line's end.
                                if (line_ends) continue;
                                const drawn = for (c.render.items[c.render.opportunities[k].item0..c.render.opportunities[k].item1]) |it| {
                                    if (it == .path) break true;
                                } else false;
                                if (!drawn) continue;
                                break :blk try FlowMemo.space(c.render, rows, k);
                            }
                            break :blk try FlowMemo.between(c.render, rows, cuts.items[first].?.from, c.to);
                        } else renders[index] orelse continue;
                        if (render.syntax.len > 0) try out_issues.append(a, .{ .kind = .markup_error, .region = ri, .row = sg, .item = item_of.items[index], .syntax = render.syntax[0] });
                        const d = render.design;
                        const cap = labels.context(refId(run.style)).?.cap_height;
                        // On a baseline that centres its capitals across a
                        // row; centred across a column, one line below another.
                        // In a column, a character's capitals sit a quarter cap
                        // below where its step starts.
                        const origin: Point = if (rows)
                            .{ .x = band.x0 + start - d.x0, .y = (band.y0 + band.y1 - cap) / 2 }
                        else if (cuts.items[index] != null)
                            .{ .x = (band.x0 + band.x1 - (d.x1 - d.x0)) / 2 - d.x0, .y = band.y1 - start - 1.25 * cap }
                        else
                            .{ .x = (band.x0 + band.x1 - (d.x1 - d.x0)) / 2 - d.x0, .y = band.y1 - start - d.y1 };
                        const box: Box = if (rows)
                            .{ .x0 = band.x0 + start, .x1 = band.x0 + end, .y0 = band.y0, .y1 = band.y1 }
                        else
                            .{ .x0 = band.x0, .x1 = band.x1, .y1 = band.y1 - start, .y0 = band.y1 - end };
                        try (if (!own and ri >= back_start) &back_labels else &placed_labels).append(a, .{
                            .member = if (own) thread[path.member.items[sg]] else null,
                            .run = if (own) .{ .region = fri, .parent = fpi, .item = item_of.items[index], .from = src_off.items[first], .len = src_off.items[index] + src_len.items[index] - src_off.items[first] } else null,
                            .tile_run = if (own) null else .{ .item = item_of.items[index], .from = src_off.items[first], .len = src_off.items[index] + src_len.items[index] - src_off.items[first] },
                            .tile = if (own) null else synth_owner.items[ri],
                            .slot = if (own) item_of.items[index] else synth_which.items[ri],
                            .box = box,
                            .origin = origin,
                            .style = refId(run.style),
                            .render = render,
                        });
                        for (render.diagnostics) |dg| if (dg.kind == .missing_glyph) {
                            try out_issues.append(a, .{ .kind = .missing_glyph, .region = ri, .row = sg, .item = item_of.items[index] });
                            break;
                        };
                        if (lacksVariant(render.diagnostics)) try out_issues.append(a, .{ .kind = .variant_missing, .region = ri, .row = sg, .item = item_of.items[index] });
                    },
                    .hard_break, .paragraph => {},
                    // A table: its words where its layout put them (moved
                    // with its first line, should that have moved), and its
                    // rules.
                    .table => |t| if (tables_laid[index]) |laid| {
                        const first_band = path.boxes.items[block_first[index]];
                        const dy = first_band.y1 - laid.ys[0];
                        for (laid.words) |w| {
                            const cap = if (labels.context(w.style)) |c| c.cap_height else 2;
                            const d = w.render.design;
                            const y0 = w.band.y0 + dy;
                            const y1 = w.band.y1 + dy;
                            try placed_labels.append(a, .{
                                .member = thread[path.member.items[sg]],
                                .tile = null,
                                .slot = item_of.items[index],
                                .box = .{ .x0 = w.x, .x1 = w.x + d.width(), .y0 = y0, .y1 = y1 },
                                .origin = .{ .x = w.x - d.x0, .y = (y0 + y1 - cap) / 2 },
                                .style = w.style,
                                .render = w.render,
                            });
                        }
                        var moved = laid;
                        const ys = try a.alloc(f64, laid.ys.len);
                        for (ys, laid.ys) |*o, y| o.* = y + dy;
                        moved.ys = ys;
                        const shapes = try flowTableRules(a, m, t, moved);
                        if (shapes.len > 0) {
                            const box: Box = .{ .x0 = laid.xs[0], .x1 = laid.xs[laid.xs.len - 1], .y0 = ys[ys.len - 1], .y1 = ys[0] };
                            try placed_rules.append(a, .{ .region = fri, .flow_parent = fpi, .item = item_of.items[index], .above = false, .box = box, .shapes = shapes });
                            bounds = bounds.join(box);
                        }
                    },
                }
            }
            // Each paragraph set in full here, kept for the next setting
            // (only where nothing reached up into lines before: set once).
            if (plain and attempt == 0 and !exited) {
                marks[leg_hi] = .{ .labels = placed_labels.items.len, .items = out_placed_items.items.len, .wraps = out_wraps.items.len, .issues = out_issues.items.len };
                for (paras.items) |ps| {
                    const pa = ps.piece;
                    if (pa >= leg_hi) continue;
                    var pb = pa;
                    while (pb < leg_hi and items[pb].what != .paragraph) pb += 1;
                    const s_0 = segs_of[pa];
                    var s_1 = s_0;
                    for (pa..pb) |k| s_1 = @max(s_1, segs_of[k]);
                    if (s_1 >= path.boxes.items.len or s_1 >= shifts.items.len) continue;
                    try keepPara(ps, .{
                        .lines = s_1 - s_0 + 1,
                        .boxes = path.boxes.items[s_0 .. s_1 + 1],
                        .shifts = shifts.items[s_0 .. s_1 + 1],
                        .reach = path.reach.items[s_0 .. s_1 + 1],
                        .text_span = text_span[s_0 .. s_1 + 1],
                        .end_pos = blk: {
                            var e = lineIn(ps.style, s_1 == s_0 and ps.first, segLength(&path, rows, s_1)).lo;
                            for (pa..pb) |k| if (segs_of[k] == s_1 and !dropped[k] and !dup[k]) {
                                e = @max(e, spans[k][1]);
                            };
                            break :blk e;
                        },
                        .natural = blk: {
                            var n: f64 = 0;
                            for (pa..pb) |k| if (!dropped[k]) {
                                n += items[k].gap * region.pitchMm() + sizes[k];
                            };
                            break :blk n;
                        },
                        .labels = placed_labels.items[marks[pa].labels..marks[pb].labels],
                        .items = out_placed_items.items[marks[pa].items..marks[pb].items],
                        .wraps = out_wraps.items[marks[pa].wraps..marks[pb].wraps],
                        .issues = out_issues.items[marks[pa].issues..marks[pb].issues],
                        .seg_base = seg0 + s_0,
                        .s_0 = s_0,
                    });
                }
                ParaMemo.sweep();
            }
            // Its paragraphs' rules: above a paragraph that starts in this
            // leg, over its first line; below one that ends in it, under
            // its last.
            if (rows and leg_hi > leg_lo) {
                var ps_id: ?model.ParaId = if (entry) |e| e.paragraph else null;
                var starts = if (entry) |e| e.first_line else true;
                var p_first: usize = leg_lo;
                var k: usize = leg_lo;
                while (k <= leg_hi) : (k += 1) {
                    if (k < leg_hi and items[k].what != .paragraph) continue;
                    const segs: ?[2]usize = if (p_first < leg_hi)
                        .{ if (blocks[p_first] != null) block_first[p_first] else segs_of[p_first], segs_of[if (k < leg_hi) k else leg_hi - 1] }
                    else if (!exited and p_first > leg_lo and segs_of[leg_hi - 1] + 1 < path.boxes.items.len)
                        .{ segs_of[leg_hi - 1] + 1, segs_of[leg_hi - 1] + 1 }
                    else
                        null;
                    const ends = k < leg_hi or !exited;
                    if (segs) |sp| if (ps_id) |pid| if (m.paraStyle(pid)) |ps| {
                        const which = [2]struct { model.ParagraphRule, bool, usize }{ .{ ps.rule_above, starts, sp[0] }, .{ ps.rule_below, ends, sp[1] } };
                        for (which, 0..) |w, side| {
                            if (!w[0].on() or !w[1] or w[2] >= path.boxes.items.len) continue;
                            const band = path.boxes.items[w[2]];
                            const along: [2]f64 = switch (w[0].length) {
                                .column => .{ band.x0, band.x1 },
                                .indents => .{ band.x0 + ps.indent_start, band.x1 - ps.indent_end },
                                .text => if (text_span[w[2]][0] <= text_span[w[2]][1]) .{ band.x0 + text_span[w[2]][0], band.x0 + text_span[w[2]][1] } else .{ band.x0 + ps.indent_start, band.x1 - ps.indent_end },
                            };
                            const off = w[0].offset.resolve(region.pitchMm()) orelse 0;
                            const y = if (side == 0) band.y1 + off else band.y0 - off;
                            if (try ruleInk(a, m, w[0], y, along[0], along[1])) |r| {
                                try placed_rules.append(a, .{ .region = fri, .flow_parent = fpi, .item = item_of.items[@min(p_first, items.len - 1)], .above = side == 0, .box = r.box, .shapes = r.shapes });
                                bounds = bounds.join(r.box);
                            }
                        }
                    };
                    if (k < leg_hi) {
                        ps_id = model.optId(items[k].what.paragraph.style) orelse flow_default;
                        starts = true;
                        p_first = k + 1;
                    }
                }
            }
            try out_flows.append(a, .{ .region = fri, .flow_parent = fpi, .natural = natural / region.pitchMm(), .segments = seg0 + path.origins.items.len, .waiting = entry == null });
            for (path.reach.items, 0..) |r_, t| {
                const len_t = segLength(&path, rows, t);
                if (r_ > len_t + tol) try out_issues.append(a, .{ .kind = .row_overflow, .region = ri, .row = t, .amount = r_ - len_t });
            }
            // Its segments: past the soft area each is flagged; past the panel,
            // the region is (to be fitted, or the panel resized).
            var all: Box = .empty;
            var local: usize = 0;
            for (path.origins.items, path.boxes.items, 0..) |o, b, t| {
                if (t > 0 and path.member.items[t] != path.member.items[t - 1]) local = 0;
                const member = thread[path.member.items[t]];
                const soft = path.regionOf(t).softArea(path.atOf(t));
                try out_tracks.append(a, .{ .region = fri, .track = seg0 + t, .flow_parent = fpi, .parent = parent, .member = member, .local = local, .major = region.major(), .box = b, .origin = o });
                local += 1;
                all = all.join(b);
                // Along, the path and the segment length are the boundary: a
                // segment is always within it. Across, past the segments the
                // space was drawn out for is flagged.
                const past = if (rows) b.y0 < soft.y0 - tol or b.y1 > soft.y1 + tol else b.x0 < soft.x0 - tol or b.x1 > soft.x1 + tol;
                // A sketch's text has no space set aside for it: its rows
                // are what it needs.
                if (past and !region.isSketchText()) try out_issues.append(a, .{ .kind = .past_soft_area, .region = ri, .row = t });
            }
            // A workspace has no outline to keep to.
            if (outline) |ol| {
                const past = @max(@max(ol.x0 - all.x0, all.x1 - ol.x1), @max(ol.y0 - all.y0, all.y1 - ol.y1));
                if (past > 1e-9) try out_issues.append(a, .{ .kind = .region_outside, .region = ri, .amount = past });
            }
            for (thread) |member| if (!regs[member].supported())
                try out_issues.append(a, .{ .kind = .unsupported_direction, .region = member });
        }
    }
    // A tile track's problems are its tile's.
    for (junk_issues.items) |i| {
        const r = i.region orelse continue;
        if (r >= synth_owner.items.len or r >= back_start) continue;
        // A canvas table's cell: its problems are dropped for now.
        const owner = synth_owner.items[r] orelse continue;
        const kind: @TypeOf(i.kind) = switch (i.kind) {
            .row_overflow, .past_soft_area, .region_outside => .label_overflow,
            .missing_glyph, .markup_error, .style_error, .variant_missing => i.kind,
            else => continue,
        };
        try issues.append(a, .{ .kind = kind, .tile = owner, .slot = synth_which.items[r], .syntax = i.syntax });
    }

    // Turned tracks (a track's `turn` and its transform): placed as
    // unturned, then mapped whole, their text, their tiles and their bands
    // (as bounds).
    {
        const regs_here = m.regionsIn(parent);
        const mats = try a.alloc(?geom.Affine, regs_here.len);
        var any = false;
        for (mats, 0..) |*mx, ri| {
            mx.* = m.regionMapWithin(parent, ri);
            if (mx.* != null) any = true;
        }
        for (tiles.items) |t| if (t.xf != null) {
            any = true;
        };
        if (any) {
            for (tiles.items) |*t| {
                if (t.xf == null and (t.grid != null or t.region >= mats.len)) continue;
                const mx = t.xf orelse mats[t.region] orelse continue;
                t.shapes = try art.transformShapes(a, t.shapes, mx);
                t.pitch_box = mappedBox(t.pitch_box, mx);
                t.body_upright = t.body;
                t.body = mappedBox(t.body, mx);
                t.face_upright = t.face;
                t.face = mappedBox(t.face, mx);
                t.xf = mx;
            }
            for (placed_labels.items) |*l| {
                const mx: geom.Affine = if (l.member) |k| blk: {
                    if (k >= mats.len) continue;
                    break :blk mats[k] orelse continue;
                } else if (l.tile) |tid| blk: {
                    const t = for (tiles.items) |t| {
                        if (t.id == tid) break t;
                    } else continue;
                    if (t.xf == null and (t.grid != null or t.region >= mats.len)) continue;
                    break :blk t.xf orelse mats[t.region] orelse continue;
                } else continue;
                l.unmapped = l.origin;
                l.origin = mx.apply(l.origin);
                l.box = mappedBox(l.box, mx);
                var lin = mx;
                lin.e = 0;
                lin.f = 0;
                l.lin = l.lin.then(lin);
            }
            // Back faces turn with their fronts.
            for (back_tiles.items) |*t| {
                if (t.region >= mats.len) continue;
                const mx = t.xf orelse mats[t.region] orelse continue;
                t.shapes = try art.transformShapes(a, t.shapes, mx);
                t.pitch_box = mappedBox(t.pitch_box, mx);
                t.body_upright = t.body;
                t.body = mappedBox(t.body, mx);
                t.face_upright = t.face;
                t.face = mappedBox(t.face, mx);
                t.xf = mx;
            }
            for (back_labels.items) |*l| {
                const tid = l.tile orelse continue;
                const t = for (tiles.items) |t| {
                    if (t.id == tid) break t;
                } else continue;
                if (t.xf == null and (t.grid != null or t.region >= mats.len)) continue;
                const mx = t.xf orelse mats[t.region] orelse continue;
                l.unmapped = l.origin;
                l.origin = mx.apply(l.origin);
                l.box = mappedBox(l.box, mx);
                var lin = mx;
                lin.e = 0;
                lin.f = 0;
                l.lin = l.lin.then(lin);
            }
            for (tracks.items) |*tr| {
                if (!tr.parent.eql(parent) or tr.member >= mats.len) continue;
                const mx = mats[tr.member] orelse continue;
                tr.band = tr.box;
                tr.map = mx;
                tr.box = mappedBox(tr.box, mx);
            }
        }
    }

    // Text in its track's pen, or not ink at all.
    for (placed_labels.items) |*l| {
        const run = l.run orelse continue;
        const regs_l = m.regionsIn(parent);
        const r = regs_l[l.member orelse if (run.parent.eql(parent)) run.region else continue];
        l.annotation = r.annotation;
        const i = m.strokeStyleIndex(refId(r.pen)) orelse continue;
        const pen = m.stroke_styles.items[i].stroke;
        l.color = pen.color;
        l.render = try labels.penned(l.render, measure.mmOf(pen.width));
    }

    // A tile's text in its track's colour (its colour slot's, per piece).
    for (placed_labels.items) |*l| if (l.tile) |tid| {
        l.color = try m.tileTextColour(a, tid, l.slot);
    };
    for (back_labels.items) |*l| if (l.tile) |tid| {
        l.color = try m.faceTextColour(a, tid, true, l.slot);
    };

    // Text on a solid fill that is too close to it in lightness to read
    // (Mnemopyx, 2026-12-15: a perceptual check on every glyph colour set
    // against a solid ground).
    try lowContrast(a, m, placed_labels.items, tiles.items, false, &issues);
    try lowContrast(a, m, back_labels.items, back_tiles.items, true, &issues);

    // Text in a fold's hinge gap (plan 8): on the crease of a folding
    // board. Each label once, for the first fold it meets.
    if (parent.panelIndex()) |pi| {
        const pn = m.panels.items[pi].*;
        for (placed_labels.items) |l| for (pn.part.folds, 0..) |f, fi| {
            if (!(f.gap > 0)) continue;
            const band = f.band(pn.wMm(), pn.hMm());
            const ink = l.placedBox(l.render.ink);
            if (ink.isEmpty() or !model.overlaps(ink, band)) continue;
            const at: Box = .{ .x0 = @max(ink.x0, band.x0), .y0 = @max(ink.y0, band.y0), .x1 = @min(ink.x1, band.x1), .y1 = @min(ink.y1, band.y1) };
            try issues.append(a, .{ .kind = .fold_gap, .tile = l.tile, .slot = l.slot, .region = if (l.run) |r| r.region else null, .amount = @floatFromInt(fi), .box = at });
            break;
        };
    }

    // Runs of text in tracks reach past the tiles' boxes: the bounds hold
    // their ink too, so a canvas with only text still has extents.
    for (placed_labels.items) |l| {
        if (l.tile != null) continue;
        const ink = l.render.ink;
        if (ink.isEmpty()) continue;
        bounds = bounds.join(l.placedBox(ink));
    }

    // A panel's edge; a workspace has none, nor anything to cut through.
    var edge: ?geom.Region = null;
    if (parent.panelIndex()) |pi| {
        const this = m.panels.items[pi].*;
        const has_cutout = for (this.content.art.items) |pa| {
            if (pa.cutout) break true;
        } else for (tiles.items) |t| {
            if (t.grid == .hole) break true;
        } else false;
        if (this.edge) |e| {
            const shapes = try art.dupeShapes(a, e.shapes, e.at);
            if (shapes.len > 0) edge = shapes[0].outline;
        } else if (has_cutout) {
            const shapes = try art.primitive(a, "edge", .{ .rect = .{ .w = this.wMm(), .h = this.hMm() } }, .{});
            edge = shapes[0].outline;
        }
    }
    if (edge) |e| bounds = bounds.join(e.bounds());
    var body: ?geom.Region = if (edge) |e| try panelBody(a, e, placed_art.items, tiles.items) else null;

    // A panel turned, skewed or scaled, or in a group that is: laid out as
    // made, then mapped whole, last of all.
    var face_map: ?geom.Affine = null;
    if (parent.panelIndex()) |pi| if (m.faceMap(pi)) |f| {
        face_map = f;
        if (edge == null) {
            const this = m.panels.items[pi].*;
            const shapes = try art.primitive(a, "edge", .{ .rect = .{ .w = this.wMm(), .h = this.hMm() } }, .{});
            edge = shapes[0].outline;
        }
        edge = edge.?.transformed(a, f) catch return error.OutOfMemory;
        if (body) |b| body = b.transformed(a, f) catch return error.OutOfMemory;
        for (tiles.items) |*t| try mapTile(a, t, f);
        for (back_tiles.items) |*t| try mapTile(a, t, f);
        for (placed_labels.items) |*l| mapLabel(l, f);
        for (back_labels.items) |*l| mapLabel(l, f);
        for (tracks.items) |*tr| {
            if (tr.map == null) tr.band = tr.box;
            tr.map = if (tr.map) |was| was.then(f) else f;
            tr.box = mappedBox(tr.band, tr.map.?);
        }
        for (placed_art.items) |*x| {
            const pa = m.panels.items[pi].content.art.items[x.index].*;
            const mx = m.artMapWithin(pi, x.index).then(f);
            x.shapes = (try m.figureInkMapped(a, pa, mx)) orelse try art.transformShapes(a, x.shapes, f);
            x.box = pa.boxBy(mx);
        }
        for (placed_rules.items) |*x| {
            x.shapes = try art.transformShapes(a, x.shapes, f);
            x.box = mappedBox(x.box, f);
        }
        for (issues.items) |*i| if (!i.back) if (i.box) |b| {
            i.box = mappedBox(b, f);
        };
        const o: Box = outline.?;
        const all = bounds.x0 >= o.x0 - 1e-9 and bounds.y0 >= o.y0 - 1e-9 and bounds.x1 <= o.x1 + 1e-9 and bounds.y1 <= o.y1 + 1e-9;
        bounds = if (all) edge.?.bounds() else edge.?.bounds().join(mappedBox(bounds, f));
    };

    return .{
        .arena = arena,
        .map = face_map,
        .exits = try exits.toOwnedSlice(a),
        .wraps = try wraps.toOwnedSlice(a),
        .edge = edge,
        .body = body,
        .tiles = try tiles.toOwnedSlice(a),
        .backs = try back_tiles.toOwnedSlice(a),
        .back_labels = try back_labels.toOwnedSlice(a),
        .tracks = try tracks.toOwnedSlice(a),
        .items = try placed_items.toOwnedSlice(a),
        .art = try placed_art.toOwnedSlice(a),
        .rules = try placed_rules.toOwnedSlice(a),
        .flows = try flows.toOwnedSlice(a),
        .labels = try placed_labels.toOwnedSlice(a),
        .issues = try issues.toOwnedSlice(a),
        .bounds = bounds,
    };
}

/// A placed tile with its panel mapped by `f`.
fn mapTile(a: Allocator, t: *PlacedTile, f: geom.Affine) Allocator.Error!void {
    t.shapes = try art.transformShapes(a, t.shapes, f);
    t.pitch_box = mappedBox(t.pitch_box, f);
    if (t.body_upright == null) t.body_upright = t.body;
    t.body = mappedBox(t.body, f);
    if (t.face_upright == null) t.face_upright = t.face;
    t.xf = if (t.xf) |was| was.then(f) else f;
    t.face = mappedBox(t.face_upright.?, t.xf.?);
}

/// A placed label with its panel mapped by `f`.
fn mapLabel(l: *PlacedLabel, f: geom.Affine) void {
    if (l.unmapped == null) l.unmapped = l.origin;
    l.origin = f.apply(l.origin);
    l.box = mappedBox(l.box, f);
    var lin = f;
    lin.e = 0;
    lin.f = 0;
    l.lin = l.lin.then(lin);
}

/// Whether two sets of handoffs are the same (in any order).
pub fn sameHandoffs(x: []const Handoff, y: []const Handoff) bool {
    if (x.len != y.len) return false;
    for (x) |h| {
        const found = for (y) |k| {
            if (std.meta.eql(h, k)) break true;
        } else false;
        if (!found) return false;
    }
    return true;
}

/// The parents (by `Model.parentSlot`) a thread crosses into or out of:
/// the only ones whose solving changes where threads enter others.
fn threadParents(gpa: Allocator, m: *const Model) Allocator.Error![]usize {
    var list: std.ArrayList(usize) = .empty;
    errdefer list.deinit(gpa);
    for (0..m.parentCount()) |k| {
        const pi = m.parentAt(k);
        for (m.regionsIn(pi), 0..) |_, ri| {
            const n = m.threadAfter(pi, ri) orelse continue;
            if (n.parent.eql(pi)) continue;
            for ([_]usize{ k, m.parentSlot(n.parent) }) |x| if (std.mem.indexOfScalar(usize, list.items, x) == null) try list.append(gpa, x);
        }
    }
    std.mem.sort(usize, list.items, {}, std.sort.asc(usize));
    return list.toOwnedSlice(gpa);
}

/// Where every thread enters each parent it runs on into, worked out by
/// solving the parents threads cross, each with the handoffs the others
/// gave last time, until those stop changing. `start` is a first guess
/// (the last known handoffs, say); the result is the caller's.
pub fn handoffs(gpa: Allocator, m: *const Model, labels: *Labels, start: []const Handoff) Error![]Handoff {
    const parents = try threadParents(gpa, m);
    defer gpa.free(parents);
    var entries: std.ArrayList(Handoff) = .empty;
    errdefer entries.deinit(gpa);
    try entries.appendSlice(gpa, start);
    if (parents.len == 0) {
        entries.clearRetainingCapacity();
        return entries.toOwnedSlice(gpa);
    }
    // Each pass carries a thread at least one parent further.
    var pass: usize = 0;
    while (pass < m.parentCount() + 2) : (pass += 1) {
        var next: std.ArrayList(Handoff) = .empty;
        defer next.deinit(gpa);
        for (parents) |k| {
            var placed = try solveWith(gpa, m, m.parentAt(k), labels, entries.items);
            defer placed.deinit();
            try next.appendSlice(gpa, placed.exits);
        }
        if (sameHandoffs(next.items, entries.items)) break;
        entries.clearRetainingCapacity();
        try entries.appendSlice(gpa, next.items);
    }
    return entries.toOwnedSlice(gpa);
}

/// Asked whether to go on (zparades').
pub const Stop = @import("zparades_constraint").solve.Stop;

/// Every parent placed (in `Model.parentAt` order: the workspaces, then
/// the panels), threads followed across them (see `handoffs`). The caller
/// deinits each and frees the slice.
pub fn solveAll(gpa: Allocator, m: *const Model, labels: *Labels) Error![]Placed {
    const entries = try handoffs(gpa, m, labels, &.{});
    defer gpa.free(entries);
    var out: std.ArrayList(Placed) = .empty;
    errdefer {
        for (out.items) |*p| p.deinit();
        out.deinit(gpa);
    }
    for (0..m.parentCount()) |k| try out.append(gpa, try solveWith(gpa, m, m.parentAt(k), labels, entries));
    return out.toOwnedSlice(gpa);
}

/// Rounds a cache-key length to 1 nm, so the same box reached by different
/// sums of positions is one key.
fn snap(v: f64) f64 {
    return @round(v * 1e6) / 1e6;
}

// Tests ---------------------------------------------------------------------

const testing = std.testing;
const testdata = @import("graven_testdata");

test "segments pack by gaps, a hard break starts the next, and a tall tile closes its stretch of the next" {
    var m: Model = .init(testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("board", 200, 100);
    const r = try m.addRegion(.{ .panel = p }, "pad", .{ .length = model.measure.mm(5 * 10), .depth = model.measure.mm(2 * 10), .u = model.measure.mm(10) }, .{ .x = 10, .y = 90 });
    const one = try m.addTile(.{ .designator = "1" });
    const two = try m.addTile(.{ .designator = "2" });
    const tall = try m.addTile(.{ .designator = "T", .h = 2 });
    const wide = try m.addTile(.{ .designator = "0", .w = 2 });
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, one) } });
    try m.place(.{ .panel = p }, r, null, .{ .gap = 0.5, .what = .{ .tile = m.refFor(model.Tile, two) } });
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, tall) } });
    try m.place(.{ .panel = p }, r, null, .{ .what = .hard_break });
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, wide) } });
    // The tall key, listed once, closes 25..35 mm of the second row: this
    // key, which would land at 20..30, goes on past it.
    const three = try m.addTile(.{ .designator = "3" });
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, three) } });

    var labels: Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    var s = try solve(testing.allocator, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(5, s.tiles.len);
    try testing.expectEqual(25, s.findTile(two).?.pitch_box.x0);
    try testing.expectEqual(35, s.findTile(tall).?.pitch_box.x0);
    try testing.expectEqual(70, s.findTile(tall).?.pitch_box.y0);
    try testing.expectEqual(80, s.findTile(wide).?.pitch_box.y1);
    try testing.expectEqual(45, s.findTile(three).?.pitch_box.x0);
    try testing.expectEqual(80, s.findTile(three).?.pitch_box.y1);
    try testing.expectEqual(0, s.issues.len);
}

test "a row too long wraps on into a new one, past the soft area, flagged" {
    var m: Model = .init(testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("board", 200, 100);
    const r = try m.addRegion(.{ .panel = p }, "row", .{ .length = model.measure.mm(2 * 10), .depth = model.measure.mm(1 * 10), .u = model.measure.mm(10) }, .{ .x = 0, .y = 100 });
    for ([_][]const u8{ "A", "B", "C" }) |d| try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, try m.addTile(.{ .designator = d })) } });
    var labels: Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    var s = try solve(testing.allocator, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(1, s.issues.len);
    try testing.expectEqual(.past_soft_area, s.issues[0].kind);
    try testing.expectEqual(1, s.issues[0].row.?);
    try testing.expectEqual(1, s.items[2].segment);
}

test "legends render once per identical text and sit on their track's line" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};

    var m: Model = .init(gpa);
    defer m.deinit();
    const style = try m.addStyle("legend", .{ .cap_height = 3 });
    const p = try m.addPanel("board", 100, 50);
    const r = try m.addRegion(.{ .panel = p }, "row", .{ .length = model.measure.mm(3 * 19.05), .depth = model.measure.mm(1 * 19.05), .u = model.measure.mm(19.05) }, .{ .x = 0, .y = 50 });
    const key = try m.addPrototype("key", .{ .body_inset = .all(0.5), .face_inset = .all(2), .tracks = &.{.{ .name = "top", .style = m.refFor(model.TextStyle, style), .place = .{ .inset = .all(1) } }} });
    for ([_][]const u8{ "K1", "K2" }) |d| {
        const t = try m.addTile(.{ .designator = d, .prototype = m.protoRef(key) });
        try m.setTrackText(t, "top", "H");
        try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, t) } });
    }
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(2, s.labels.len);
    try testing.expectEqual(s.labels[0].render, s.labels[1].render);
    try testing.expectEqual(1, labels.cache.count());
    // On the track's first line, from its start: capitals centred across
    // the line.
    const l = s.labels[0];
    try testing.expectApproxEqAbs((l.box.y0 + l.box.y1 - 3) / 2, l.origin.y, 1e-9);
    try testing.expect(l.origin.x + l.render.ink.x0 >= l.box.x0 - 1e-9);

    // A style change drops its renders.
    try m.setCapHeight(style, 2.5);
    var s2 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s2.deinit();
    try testing.expectEqual(1, labels.cache.count());
    try testing.expectApproxEqAbs((s2.labels[0].box.y0 + s2.labels[0].box.y1 - 2.5) / 2, s2.labels[0].origin.y, 1e-9);
}

test "a run being typed is stored as typed, flagged, and still drawn" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const style = try m.addStyle("label", .{ .cap_height = 3 });
    const p = try m.addPanel("board", 100, 50);
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 10, .y = 40 }, .style = style, .count = 1, .length = 10, .pitch = 5 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, style), .content = "$H^" });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqualStrings("$H^", m.flowItems(.{ .panel = p }, r)[0].what.run.content);
    try testing.expectEqual(1, s.labels.len);
    try testing.expectEqual(1, s.issues.len);
    try testing.expectEqual(.markup_error, s.issues[0].kind);
    try testing.expectEqual(.missing_argument, s.issues[0].syntax.?.kind);
    // The H and a placeholder for the superscript still to come.
    var placeholders: usize = 0;
    for (s.labels[0].render.items) |item| switch (item) {
        .path => |pth| if (pth.role == .placeholder) {
            placeholders += 1;
        },
        else => {},
    };
    try testing.expectEqual(1, placeholders);
}

test "a legend with characters no face covers is reported on its tile" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const style = try m.addStyle("legend", .{ .cap_height = 3 });
    const p = try m.addPanel("board", 100, 50);
    const r = try m.addRegion(.{ .panel = p }, "row", .{ .length = model.measure.mm(3 * 19.05), .depth = model.measure.mm(1 * 19.05), .u = model.measure.mm(19.05) }, .{ .x = 0, .y = 50 });
    const key = try m.addPrototype("key", .{ .tracks = &.{.{ .name = "top", .style = m.refFor(model.TextStyle, style) }} });
    const t = try m.addTile(.{ .designator = "K1", .prototype = m.protoRef(key) });
    try m.setTrackText(t, "top", "HQ");
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, t) } });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(1, s.issues.len);
    try testing.expectEqual(.missing_glyph, s.issues[0].kind);
    try testing.expectEqual(t, s.issues[0].tile.?);
}

test "changing a prototype changes every tile made from it" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("board", 100, 50);
    const r = try m.addRegion(.{ .panel = p }, "row", .{ .length = model.measure.mm(4 * 19.05), .depth = model.measure.mm(1 * 19.05), .u = model.measure.mm(19.05) }, .{ .x = 0, .y = 50 });
    const key = try m.addPrototype("key", .{ .body_inset = .all(0.5), .face_inset = .all(2) });
    const flat = try m.addPrototype("flat", .{});
    for ([_][]const u8{ "K1", "K2", "K3" }) |d| try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, try m.addTile(.{ .designator = d, .prototype = m.protoRef(key) })) } });
    try m.setTilePrototype(m.findTile("K3").?, flat);

    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var before = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer before.deinit();
    try testing.expectApproxEqAbs(@as(f64, 2.5), before.tiles[0].face.x0 - before.tiles[0].pitch_box.x0, 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 0), before.tiles[2].face.x0 - before.tiles[2].pitch_box.x0, 1e-9);

    // A wider face inset on the prototype: K1 and K2 follow, K3 does not.
    try m.setPrototype(key, .{ .body_inset = .all(0.5), .face_inset = .all(3) });
    var after = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer after.deinit();
    for (after.tiles[0..2]) |t| try testing.expectApproxEqAbs(@as(f64, 3.5), t.face.x0 - t.pitch_box.x0, 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 0), after.tiles[2].face.x0 - after.tiles[2].pitch_box.x0, 1e-9);
    try testing.expectError(error.NoSuchPrototype, m.setTilePrototype(m.findTile("K1").?, @fromBackingInt(@intCast(9999))));
}

test "changing a prototype's track moves every tile's text in it" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const style = try m.addStyle("legend", .{ .cap_height = 3 });
    const p = try m.addPanel("board", 100, 50);
    const r = try m.addRegion(.{ .panel = p }, "row", .{ .length = model.measure.mm(4 * 19.05), .depth = model.measure.mm(1 * 19.05), .u = model.measure.mm(19.05) }, .{ .x = 0, .y = 50 });
    const key = try m.addPrototype("key", .{ .face_inset = .all(2), .tracks = &.{.{ .name = "top", .style = m.refFor(model.TextStyle, style), .place = .{ .inset = .all(1) } }} });
    for ([_][]const u8{ "K1", "K2", "K3" }) |d| {
        const t = try m.addTile(.{ .designator = d, .prototype = m.protoRef(key) });
        try m.setTrackText(t, "top", "H");
        try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, t) } });
    }
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var before = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer before.deinit();
    var moved = m.proto(key).tracks.items[0].*;
    moved.place.inset = .{ .left = model.measure.mm(3), .right = model.measure.mm(1), .top = model.measure.mm(1), .bottom = model.measure.mm(1) };
    try m.setPrototypeTrack(key, moved.id, moved);
    var after = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer after.deinit();
    try testing.expectEqual(3, after.labels.len);
    for (before.labels, after.labels) |b, a| try testing.expectApproxEqAbs(@as(f64, 2), a.box.x0 - b.box.x0, 1e-9);
}

test "a tile's text wraps around art placed over its track" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const style = try m.addStyle("legend", .{ .cap_height = 8 });
    const p = try m.addPanel("board", 100, 100);
    const key = try m.addPrototype("key", .{ .unit = 40, .tracks = &.{.{ .name = "top", .style = m.refFor(model.TextStyle, style), .place = .{ .inset = .all(1) } }} });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "keys", .origin = .{ .x = 10, .y = 90 }, .prototype = key, .count = 1, .length = 1, .pitch = 40 });
    const t = try m.insertTile(.{ .panel = p }, r, 0, key, 1);
    // "HH HH" is about 20 mm of ink: one line on the 38 mm face.
    try m.setTrackText(t, "top", "HH HH");
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    {
        // One line: both words on it.
        var s = try solve(gpa, &m, .{ .panel = p }, &labels);
        defer s.deinit();
        try testing.expectApproxEqAbs(s.labels[0].origin.y, s.labels[s.labels.len - 1].origin.y, 1e-9);
    }
    // A disc over the face's right half, which the track lies under (so
    // the key stays), leaves about 17 mm open on the left: the legend
    // wraps there, each line in the open span.
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const disc = try art.ellipse(arena.allocator(), "disc", 20, 40, .{});
    _ = try m.addArt(p, .{ .name = "disc", .at = .{ .x = 30, .y = 50 }, .shapes = disc, .clearance = 1, .wrap_tracks = false });
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    // Two lines now, every word's ink left of the disc.
    var lowest: f64 = s.labels[0].origin.y;
    for (s.labels) |l| {
        if (l.render.ink.isEmpty()) continue;
        try testing.expect(l.origin.x + l.render.ink.x1 <= 30 + 1e-6);
        lowest = @min(lowest, l.origin.y);
    }
    try testing.expect(lowest < s.labels[0].origin.y - 1);
}

test "a run of text breaks between its words; a space a wrap leaves at a row's start is dropped" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 100 }, .style = body, .count = 3, .length = 3, .pitch = 10 });
    // Three words in one run; 30 mm rows hold two.
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD HOD" });
    // An equation stays whole, spaces and all.
    try m.insertRun(.{ .panel = p }, r, 1, .{ .style = m.refFor(model.TextStyle, body), .content = "A = \\frac{H}{D}", .equation = true });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    // Five pieces of item 0 (three words, two spaces), one of item 1.
    var words: usize = 0;
    for (s.labels) |l| if (l.run) |run| {
        if (run.item == 0) words += 1;
    };
    try testing.expectEqual(3, words);
    var pieces: [8]PlacedItem = undefined;
    var n: usize = 0;
    for (s.items) |it| if (it.index == 0) {
        pieces[n] = it;
        n += 1;
    };
    try testing.expectEqual(5, n);
    // Words one space apart, the space a third of an em.
    try testing.expect(pieces[1].span[1] - pieces[1].span[0] > 0);
    try testing.expectApproxEqAbs(pieces[0].span[1], pieces[1].span[0], 1e-9);
    try testing.expectApproxEqAbs(pieces[1].span[1], pieces[2].span[0], 1e-9);
    // The third word wraps; the space before it, landing at the start of
    // the second row, is dropped (no length), so the word starts the row.
    try testing.expectEqual(0, pieces[2].segment);
    try testing.expectEqual(1, pieces[4].segment);
    try testing.expectApproxEqAbs(@as(f64, 0), pieces[4].span[0], 1e-9);
    // The word labels know where in the run's markup they start.
    for (s.labels) |l| if (l.run) |run| if (run.item == 0 and run.from == 8) {
        try testing.expectEqual(3, run.len);
    };
}

test "a run with markup breaks between words, inside a bold group too, keeping its faces" {
    const gpa = testing.allocator;
    const regular = try font.Face.init(gpa, testdata.truetype, 0);
    defer regular.deinit();
    const bold = try font.Face.init(gpa, testdata.cff, 0);
    defer bold.deinit();
    const faces = [_]*font.Face{ regular, bold };
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 100 }, .style = body, .count = 3, .length = 3, .pitch = 10 });
    const src = "HOD \\textbf{ADD HOD} HOD";
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = src });
    // Its fonts as resolving them would give: the bold face second.
    var resolved: fonts.Resolved = .{ .gpa = gpa };
    defer resolved.deinit();
    try resolved.faces.appendSlice(gpa, &faces);
    try resolved.roles.append(gpa, .{ .role = "bold", .face = 1 });
    try resolved.styles.append(gpa, .{ .id = body, .faces = resolved.roles.items });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    try labels.syncResolved(&resolved);
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    // Four word pieces: HOD, ADD (bold), HOD (bold), HOD.
    var words: [4]PlacedLabel = undefined;
    var n: usize = 0;
    for (s.labels) |l| if (l.run != null) {
        words[n] = l;
        n += 1;
    };
    try testing.expectEqual(4, n);
    try testing.expectEqual(@as(?rendering.FaceId, 0), words[0].render.elements[0].face);
    try testing.expectEqual(@as(?rendering.FaceId, 1), words[1].render.elements[0].face);
    try testing.expectEqual(@as(?rendering.FaceId, 1), words[2].render.elements[0].face);
    try testing.expectEqual(@as(?rendering.FaceId, 0), words[3].render.elements[0].face);
    // Each knows its source, up to the next break: the second bold word
    // with the group's closing brace.
    try testing.expectEqualStrings("HOD}", src[words[2].run.?.from..][0..words[2].run.?.len]);
    // 30 mm rows hold two words: the group breaks across rows.
    var segs: [4]usize = undefined;
    var k: usize = 0;
    for (s.labels) |l| if (l.run != null) {
        // Which row: rows stack down from y 100, 10 mm each.
        segs[k] = @intFromFloat(@floor((100 - l.box.y1 + 1e-6) / 10));
        k += 1;
    };
    try testing.expectEqual(segs[0], segs[1]);
    try testing.expect(segs[2] > segs[1]);
    // A piece starts where the row starts after a wrap, its ink near x 0.
    try testing.expect(words[2].box.x0 < 1e-6);
    try testing.expect(words[2].render.ink.x0 >= -1e-9);
}

test "paragraphs: indents, a justified paragraph, a centred one, and space between them" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 200);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 200 }, .style = body, .count = 12, .length = 6, .pitch = 10 });
    const just = try m.addParagraphStyle("Body", .{ .alignment = .justify, .indent_start = 4, .first = 6, .indent_end = 2, .space_after = 5 });
    const centred = try m.addParagraphStyle("Centred", .{ .alignment = .centre, .space_before = 3, .line_gap = 2 });
    try m.setParagraphAt(.{ .panel = p }, r, 0, just);
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD HOD ADD HOD ADD HOD" });
    try m.insertParagraph(.{ .panel = p }, r, 1, centred);
    try m.insertRun(.{ .panel = p }, r, 2, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD HOD ADD HOD ADD" });
    try testing.expectEqual(just, m.paragraphStyleAt(.{ .panel = p }, r, 0));
    try testing.expectEqual(centred, m.paragraphStyleAt(.{ .panel = p }, r, 2));

    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(0, s.issues.len);
    // Per segment: where its words start and end along it.
    var lo: [8]f64 = @splat(std.math.inf(f64));
    var hi: [8]f64 = @splat(-std.math.inf(f64));
    var seg_item: [8]usize = undefined;
    for (s.labels) |l| {
        const run = l.run orelse continue;
        const mid = (l.box.y0 + l.box.y1) / 2;
        const t = for (s.tracks, 0..) |tr, k| {
            if (mid > tr.box.y0 and mid < tr.box.y1) break k;
        } else unreachable;
        lo[t] = @min(lo[t], l.box.x0);
        hi[t] = @max(hi[t], l.box.x1);
        seg_item[t] = run.item;
    }
    var nsegs: usize = 0;
    while (nsegs < 8 and lo[nsegs] < std.math.inf(f64)) nsegs += 1;
    try testing.expect(nsegs >= 4);
    // The first line: indented 4 + 6, justified out to 60 - 2.
    try testing.expectApproxEqAbs(@as(f64, 10), lo[0], 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 58), hi[0], 1e-6);
    // The next lines of the paragraph: from 4.
    try testing.expectApproxEqAbs(@as(f64, 4), lo[1], 1e-9);
    // The paragraph's last line is not stretched; the centred paragraph's
    // lines are centred in the whole segment.
    var last: usize = 0;
    while (seg_item[last + 1] == 0) last += 1;
    try testing.expect(hi[last] < 58 - 1);
    const c = last + 1;
    try testing.expectApproxEqAbs(@as(f64, 30), (lo[c] + hi[c]) / 2, 1e-6);
    // Between the paragraphs, 5 + 3 mm more than a line; within the
    // centred one, its 2 mm line gap.
    const step_in = s.tracks[1].origin.across - s.tracks[0].origin.across;
    const step_between = s.tracks[c].origin.across - s.tracks[last].origin.across;
    try testing.expectApproxEqAbs(step_in + 0.8, step_between, 1e-9);
    if (c + 1 < s.tracks.len) {
        const step_centred = s.tracks[c + 1].origin.across - s.tracks[c].origin.across;
        try testing.expectApproxEqAbs(step_in + 0.2, step_centred, 1e-9);
    }
}

test "a table in a flow is set across its track as whole lines, its cells' words in their columns, the paragraph after moved on" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 400);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 400 }, .style = body, .count = 40, .length = 12, .pitch = 8 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD" });
    try m.insertParagraph(.{ .panel = p }, r, 1, null);
    try m.insertRun(.{ .panel = p }, r, 2, .{ .style = m.refFor(model.TextStyle, body), .content = "ADD" });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s0 = try solve(gpa, &m, .{ .panel = p }, &labels);
    const after_y0 = s0.labels[s0.labels.len - 1].box.y1;
    s0.deinit();

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const md = [_][]const u8{ "| A | B |", "| --- | --: |", "| HOD | ADD ADD |", "| ADD | HOD |" };
    const t = (try model.FlowTable.parseMarkdown(arena.allocator(), &md)).?;
    try testing.expectEqual(@as(u32, 2), t.cols);
    try testing.expectEqual(@as(usize, 3), t.rows());
    try testing.expect(t.header);
    try testing.expectEqualStrings("ADD ADD", t.cell(1, 1));
    try testing.expectEqual(model.Align.end, t.alignments[1]);
    const after = try m.insertTable(.{ .panel = p }, r, .{ .index = 0, .offset = 7 }, t);
    try testing.expectEqual(@as(usize, 4), after.index);
    try testing.expectEqual(@as(usize, 5), m.flowItems(.{ .panel = p }, r).len);

    var s1 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s1.deinit();
    // The table's seven words, set between the paragraphs.
    var in_table: usize = 0;
    var last_y: f64 = 0;
    for (s1.labels) |l| {
        if (l.run == null and l.slot == 2) in_table += 1;
        if (l.run) |rr| if (rr.item == 4) {
            last_y = l.box.y1;
        };
    }
    try testing.expectEqual(@as(usize, 7), in_table);
    // Its rules: one shape set (frame, header, rows, columns).
    try testing.expect(s1.rules.len >= 1);
    // The paragraph after it moved down past the table.
    try testing.expect(last_y <= after_y0 - 3 * 8 + 1e-6);
    // As Markdown again.
    const text = try Model.itemsText(arena.allocator(), m.flowItems(.{ .panel = p }, r));
    try testing.expect(std.mem.indexOf(u8, text, "| HOD | ADD ADD |") != null);
    try testing.expect(std.mem.indexOf(u8, text, "| --- | --: |") != null);
}

test "Markdown pipe tables pasted into a flow become tables, the text round them text" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 400);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 400 }, .style = body, .count = 40, .length = 12, .pitch = 8 });
    _ = try m.insertText(.{ .panel = p }, r, .{ .index = 0 }, "Parts:\n| Part | Qty |\n|---|--:|\n| Bolt | 4 |\nThat is all.", body);
    const items = m.flowItems(.{ .panel = p }, r);
    var tables: usize = 0;
    for (items) |it| if (it.what == .table) {
        tables += 1;
        try testing.expectEqualStrings("Qty", it.what.table.cell(0, 1));
        try testing.expectEqualStrings("4", it.what.table.cell(1, 1));
    };
    try testing.expectEqual(@as(usize, 1), tables);
    try testing.expectEqualStrings("Parts:", items[0].what.run.content);
    try testing.expectEqualStrings("That is all.", items[items.len - 1].what.run.content);
}

test "bench: a long flow edited (text from /tmp/graven-bench.txt)" {
    const gpa = std.heap.c_allocator;
    const text = std.Io.Dir.cwd().readFileAlloc(std.testing.io, "/tmp/graven-bench.txt", gpa, .unlimited) catch return error.SkipZigTest;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    const p = try m.addPanel("page", 200, 20000);
    const body = try m.addStyle("Body", .{ .cap_height = 2 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 20000 }, .style = body, .count = 4000, .length = 180, .pitch = 4.5 });
    var n: usize = 0;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |ln| {
        if (ln.len == 0) continue;
        if (n > 0) {
            try m.insertParagraph(.{ .panel = p }, r, n, null);
            n += 1;
        }
        try m.insertRun(.{ .panel = p }, r, n, .{ .style = m.refFor(model.TextStyle, body), .content = ln });
        n += 1;
    }
    var labels: Labels = .init(gpa, &faces);
    var s0 = try solve(gpa, &m, .{ .panel = p }, &labels);
    s0.deinit();
    const content = m.flowItems(.{ .panel = p }, r)[2].what.run.content;
    var buf: std.ArrayList(u8) = .empty;
    for (0..20) |k| {
        buf.clearRetainingCapacity();
        try buf.appendSlice(gpa, content);
        try buf.appendNTimes(gpa, 'x', k + 1);
        try m.setRunContent(.{ .panel = p }, r, 2, buf.items);
        stage_ns = .{ 0, 0, 0, 0, 0 };
        para_kept_hits = 0;
        const t0 = nowNs();
        var s1 = try solve(gpa, &m, .{ .panel = p }, &labels);
        const t1 = nowNs();
        std.debug.print("solve {d:.1} ms: pieces {d:.1} sizes {d:.1} setting {d:.1} emit {d:.1} {d} kept, {d} labels\n", .{ @as(f64, @floatFromInt(t1 - t0)) / 1e6, @as(f64, @floatFromInt(stage_ns[0])) / 1e6, @as(f64, @floatFromInt(stage_ns[1])) / 1e6, @as(f64, @floatFromInt(stage_ns[2])) / 1e6, @as(f64, @floatFromInt(stage_ns[3])) / 1e6, para_kept_hits, s1.labels.len });
        s1.deinit();
    }
}

test "a paragraph edited is set again; those kept are laid on as before, as a full setting lays them" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 400);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 400 }, .style = body, .count = 30, .length = 6, .pitch = 10 });
    const just = try m.addParagraphStyle("Body", .{ .alignment = .justify, .indent_start = 4, .first = 6, .space_after = 5 });
    const centred = try m.addParagraphStyle("Centred", .{ .alignment = .centre, .space_before = 3, .line_gap = 2 });
    try m.setParagraphAt(.{ .panel = p }, r, 0, just);
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD HOD ADD HOD ADD HOD" });
    try m.insertParagraph(.{ .panel = p }, r, 1, centred);
    try m.insertRun(.{ .panel = p }, r, 2, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD HOD ADD HOD ADD" });
    try m.insertParagraph(.{ .panel = p }, r, 3, just);
    try m.insertRun(.{ .panel = p }, r, 4, .{ .style = m.refFor(model.TextStyle, body), .content = "ADD HOD ADD HOD ADD" });
    try m.insertParagraph(.{ .panel = p }, r, 5, null);
    try m.insertRun(.{ .panel = p }, r, 6, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD HOD HOD HOD HOD HOD HOD HOD" });

    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s1 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s1.deinit();
    // The second paragraph grows by a line: the two after move on.
    try m.setRunContent(.{ .panel = p }, r, 2, "HOD ADD HOD ADD HOD ADD HOD ADD HOD ADD HOD ADD");
    para_kept_hits = 0;
    var s2 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s2.deinit();
    // The first, third and fourth paragraphs were laid from what was kept.
    try testing.expectEqual(@as(usize, 3), para_kept_hits);
    // The same, set in full (a new cache keeps nothing).
    var fresh: Labels = .init(gpa, &faces);
    defer fresh.deinit();
    var s3 = try solve(gpa, &m, .{ .panel = p }, &fresh);
    defer s3.deinit();
    try testing.expect(s2.tracks.len > s1.tracks.len);
    try testing.expectEqual(s3.labels.len, s2.labels.len);
    try testing.expectEqual(s3.tracks.len, s2.tracks.len);
    try testing.expectEqual(s3.items.len, s2.items.len);
    try testing.expectEqual(s3.issues.len, s2.issues.len);
    try testing.expectEqual(s3.rules.len, s2.rules.len);
    for (s2.labels, s3.labels) |x, y| {
        try testing.expectApproxEqAbs(y.box.x0, x.box.x0, 1e-9);
        try testing.expectApproxEqAbs(y.box.y0, x.box.y0, 1e-9);
        try testing.expectApproxEqAbs(y.box.x1, x.box.x1, 1e-9);
        try testing.expectApproxEqAbs(y.origin.x, x.origin.x, 1e-9);
        try testing.expectApproxEqAbs(y.origin.y, x.origin.y, 1e-9);
        try testing.expectEqual(y.run.?.item, x.run.?.item);
        try testing.expectEqual(y.run.?.from, x.run.?.from);
        try testing.expectEqual(y.run.?.len, x.run.?.len);
        try testing.expectEqual(y.member, x.member);
    }
    for (s2.tracks, s3.tracks) |x, y| {
        try testing.expectApproxEqAbs(y.box.y0, x.box.y0, 1e-9);
        try testing.expectEqual(y.track, x.track);
    }
    for (s2.items, s3.items) |x, y| {
        try testing.expectEqual(y.index, x.index);
        try testing.expectEqual(y.segment, x.segment);
        try testing.expectApproxEqAbs(y.span[0], x.span[0], 1e-9);
        try testing.expectApproxEqAbs(y.span[1], x.span[1], 1e-9);
    }
}

test "text on a canvas, with no sheet or panel, solves and exports" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    // A track far from the origin, below and left of it: the canvas has
    // no edge.
    const r = try m.addTracks(c, .{ .name = "text", .origin = .{ .x = -40, .y = -20 }, .style = style, .count = 1, .length = 20, .pitch = 5 });
    try m.insertRun(c, r, 0, .{ .style = m.refFor(model.TextStyle, style), .content = "HOD" });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, c, &labels);
    defer s.deinit();
    try testing.expectEqual(0, s.issues.len);
    try testing.expectEqual(1, s.labels.len);
    try testing.expect(!s.bounds.isEmpty());
    try testing.expect(s.bounds.x0 >= -40 - 1e-9 and s.bounds.y0 < -21);
    const intrusions = try @import("drc.zig").marginIntrusions(gpa, &m, &.{s});
    defer gpa.free(intrusions);
    try testing.expectEqual(0, intrusions.len);
    const svg = try @import("graven_format_svg").write.panelSvg(gpa, &s, &faces, .{});
    defer gpa.free(svg);
    try testing.expect(std.mem.indexOf(u8, svg, "<path") != null);
}

test "a panel made from a rounded rectangle exports its outline with the cutouts as holes" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const prim: art.Primitive = .{ .rounded = .{ .w = 80, .h = 50, .r = 5 } };
    const outline: model.PanelArt = .{ .name = "Outline", .at = .{ .x = 0, .y = 0 }, .shapes = try art.primitive(a, "Outline", prim, .{ .edge = .{ .r = 0, .g = 0, .b = 0 } }), .prim = prim };
    const c = try m.placePanel("Panel", .{ .w = model.measure.mm(80), .h = model.measure.mm(50), .edge = outline }, .{ .x = 0, .y = 0 });
    for ([_]f64{ 8, 66 }) |x| {
        const hole: art.Primitive = .{ .circle = 6 };
        const ai = try m.addArt(c, .{ .name = "Hole", .at = .{ .x = x, .y = 22 }, .shapes = try art.primitive(a, "Hole", hole, .{}), .prim = hole });
        try m.setArtCutout(c, ai, true);
    }
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const r = try m.addTracks(.{ .panel = c }, .{ .name = "text", .origin = .{ .x = 30, .y = 30 }, .style = style, .count = 1, .length = 6, .pitch = 5 });
    try m.insertRun(.{ .panel = c }, r, 0, .{ .style = m.refFor(model.TextStyle, style), .content = "HOD" });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = c }, &labels);
    defer s.deinit();
    try testing.expect(s.edge != null);
    try testing.expectEqual(1, s.labels.len);
    const svg = try @import("graven_format_svg").write.panelSvg(gpa, &s, &faces, .{});
    defer gpa.free(svg);
    // One even-odd body path: the outline and two holes (three contours).
    const at = std.mem.indexOf(u8, svg, "fill-rule=\"evenodd\"") orelse return error.TestUnexpectedResult;
    const end = std.mem.indexOfPos(u8, svg, at, "/>").?;
    try testing.expectEqual(3, std.mem.count(u8, svg[at..end], "Z"));
}

test "a word longer than its line is cut to wrap, and the wrap recorded, not flagged" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    try labels.sync(&m);
    const word = "HODDAHODDAHODDA";
    const w = blk: {
        const rr = (try labels.get(.{ .style = body, .anchor = .start, .box = null, .markup = word })).?;
        break :blk rr.design.x1 - rr.design.x0;
    };
    // Rows a little over a third of the word long: it takes three, after
    // a short word that fits the first.
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 100 }, .style = body, .count = 6, .length = w * 0.4 / 10, .pitch = 10 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "H " ++ word });
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    for (s.issues) |i| try testing.expect(i.kind != .row_overflow);
    // The short word stays alone on the first row; the long one goes on to
    // the second, and is cut there and on the third.
    try testing.expectEqual(2, s.wraps.len);
    try testing.expectEqual(1, s.wraps[0].segment);
    try testing.expectEqual(2, s.wraps[1].segment);
    // Its pieces cover it once, each within its row.
    var covered: u32 = 0;
    for (s.labels) |l| if (l.run) |run| if (run.from >= 2) {
        covered += run.len;
        try testing.expect(l.render.design.x1 - l.render.design.x0 <= w * 0.4 + 1e-6);
    };
    try testing.expectEqual(@as(u32, word.len), covered);
}

test "a line breaks at a soft hyphen, with a hyphen drawn, only when the word does not fit" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    try labels.sync(&m);
    const half = (try labels.get(.{ .style = body, .anchor = .start, .box = null, .markup = "HODDA" })).?.design;
    const w = half.x1 - half.x0;
    // Rows that hold "HODDA-" but not the whole word.
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 0, .y = 100 }, .style = body, .count = 3, .length = w * 1.5 / 10, .pitch = 10 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HODDA\\-HODDA" });
    {
        var s = try solve(gpa, &m, .{ .panel = p }, &labels);
        defer s.deinit();
        var runs: usize = 0;
        var hyphens: usize = 0;
        for (s.labels) |l| {
            if (l.run != null) runs += 1 else hyphens += 1;
        }
        try testing.expectEqual(2, runs);
        try testing.expectEqual(1, hyphens);
        try testing.expectEqual(0, s.wraps.len);
        for (s.issues) |i| try testing.expect(i.kind != .row_overflow);
    }
    // Rows long enough for the whole word: no break, no hyphen.
    m.panels.items[p].content.regions.items[r].setWU(w * 3 / 10);
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    for (s.labels) |l| try testing.expect(l.run != null);
    var segs: [2]usize = .{ 9, 9 };
    var n: usize = 0;
    for (s.items) |it| {
        if (n < 2) segs[n] = it.segment;
        n += 1;
    }
    try testing.expectEqual(segs[0], segs[1]);
}

test "tiles drawn from a prototype's sketch, solved for each size; a size that does not solve is flagged" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    // A body 0.5 mm in from the pitch box on every side, from w and h; a
    // homing bump, construction until a tile asks for it; and a slot that
    // needs a tile wider than 25 mm.
    const si = try m.addSketch(0, "Key", .{ .x = 0, .y = 0 });
    const sk = &m.sketches.items[si].sketch;
    const al = m.arena.allocator();
    const P = struct {
        fn f(x: f64, y: f64) geom.Point {
            return .{ .x = x, .y = y };
        }
    }.f;
    try sk.setParam(al, "w", "19.05");
    try sk.setParam(al, "h", "19.05");
    try sk.setParam(al, "homing", "0");
    const b = try sk.addSegment(al, P(0.5, 0.5), P(18.5, 0.5), false);
    const rt = try sk.addSegment(al, P(18.5, 0.5), P(18.5, 18.5), false);
    const t = try sk.addSegment(al, P(18.5, 18.5), P(0.5, 18.5), false);
    const l = try sk.addSegment(al, P(0.5, 18.5), P(0.5, 0.5), false);
    const segs = [_]u32{ b, rt, t, l };
    for (0..4) |i| _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = segs[i], .role = .end }, .{ .geom = segs[(i + 1) % 4], .role = .start } } } });
    _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = b } } });
    _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = t } } });
    _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .geom = l } } });
    _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .geom = rt } } });
    _ = try sk.addConstraint(al, .{ .kind = .{ .fixed = .{ .p = .{ .geom = b, .role = .start }, .at = P(0.5, 0.5) } } });
    const dw = try sk.addConstraint(al, .{ .kind = .{ .distance_x = .{ .a = .{ .geom = b, .role = .start }, .b = .{ .geom = b, .role = .end }, .value = 18 } } });
    const dh = try sk.addConstraint(al, .{ .kind = .{ .distance_y = .{ .a = .{ .geom = rt, .role = .start }, .b = .{ .geom = rt, .role = .end }, .value = 18 } } });
    try sk.setExpr(al, dw, "w - 1");
    try sk.setExpr(al, dh, "h - 1");
    const bump = try sk.addCircle(al, P(9.5, 5), 1, true);
    _ = try sk.addConstraint(al, .{ .kind = .{ .fixed = .{ .p = .{ .geom = bump, .role = .centre }, .at = P(9.5, 5) } } });
    _ = try sk.addConstraint(al, .{ .kind = .{ .radius = .{ .g = bump, .value = 1 } } });
    try sk.setPhysicalWhen(al, bump, "homing");
    _ = try sk.solve(gpa);
    const key = try m.addPrototype("key", .{ .unit = 19.05 });
    // Not the parameters it has: refused.
    try testing.expectError(error.NoSuchParameter, m.applySketch(key, si, "width", "h", .{ .x = 0, .y = 0 }));
    try m.applySketch(key, si, "w", "h", .{ .x = 0, .y = 0 });
    try testing.expect(!m.proto(key).sketch.?.centred);
    const r = try m.addTracks(c, .{ .name = "row", .origin = .{ .x = 0, .y = 100 }, .prototype = key, .count = 1, .length = 6, .pitch = 19.05 });
    _ = try m.insertTile(c, r, 0, key, 1);
    _ = try m.insertTile(c, r, 1, key, 2);
    const third = try m.insertTile(c, r, 2, key, 1);
    try m.setTileParam(third, "homing", 1);
    // The original changes; the prototype's copy does not.
    try sk.setParam(al, "w", "50");
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, c, &labels);
    defer s.deinit();
    try testing.expectEqual(3, s.tiles.len);
    // 1u: one profile, 18.05 wide; 2u: 37.1 wide; the third has its bump.
    try testing.expectEqual(1, s.tiles[0].shapes.len);
    try testing.expectApproxEqAbs(19.05 - 1, s.tiles[0].shapes[0].outline.bounds().width(), 1e-9);
    try testing.expectApproxEqAbs(s.tiles[0].pitch_box.x0 + 0.5, s.tiles[0].shapes[0].outline.bounds().x0, 1e-9);
    try testing.expectApproxEqAbs(38.1 - 1, s.tiles[1].shapes[0].outline.bounds().width(), 1e-9);
    try testing.expectEqual(2, s.tiles[2].shapes.len);
    for (s.issues) |i| try testing.expect(i.kind != .tile_sketch);
    // A size it cannot take: the body's width must be at least 25 mm.
    const psk = &m.proto(key).sketch.?.sketch;
    try psk.setExpr(m.arena.allocator(), dw, "sqrt(w - 25)");
    m.proto(key).sketch.?.id = m.newId();
    var s2 = try solve(gpa, &m, c, &labels);
    defer s2.deinit();
    var flagged: usize = 0;
    for (s2.issues) |i| if (i.kind == .tile_sketch) {
        flagged += 1;
    };
    try testing.expectEqual(2, flagged);
}

test "a tile's tracks: a row wraps between words in the face; a column sets letters upright, one below another" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const style = try m.addStyle("legend", .{ .cap_height = 2 });
    const p = try m.addPanel("board", 100, 60);
    const r = try m.addRegion(.{ .panel = p }, "row", .{ .length = model.measure.mm(3 * 19.05), .depth = model.measure.mm(2 * 19.05), .u = model.measure.mm(19.05) }, .{ .x = 0, .y = 60 });
    // A tall key: a row track across its top, a column track below it.
    const key = try m.addPrototype("key", .{ .unit = 19.05, .face_inset = .all(1), .tracks = &.{
        .{ .name = "words", .style = m.refFor(model.TextStyle, style), .place = .{ .inset = .{ .bottom = model.measure.mm(30) } } },
        .{ .name = "down", .style = m.refFor(model.TextStyle, style), .major = .column, .alignment = .start, .place = .{ .inset = .{ .top = model.measure.mm(8) } } },
    } });
    const t = try m.addTile(.{ .designator = "K1", .prototype = m.protoRef(key), .h = 2 });
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = m.refFor(model.Tile, t) } });
    try m.setTileTrackText(t, m.tileTrackNamed(t, "words").?, "one two three four five");
    try m.setTileTrackText(t, m.tileTrackNamed(t, "down").?, "ENTER");
    try testing.expect(m.tileTrackNamed(t, "side") == null);

    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    const tb = s.findTile(t).?.face;
    var words: usize = 0;
    var letters: std.ArrayList(PlacedLabel) = .empty;
    defer letters.deinit(gpa);
    for (s.labels) |l| {
        if (l.tile == null or l.tile.? != t) continue;
        // Every piece is set inside the tile's face; `slot` names the track.
        try testing.expect(l.origin.x >= tb.x0 - 1e-6 and l.origin.x <= tb.x1);
        if (l.slot == 0) words += 1 else try letters.append(gpa, l);
    }
    // The words wrapped onto more than one line: several pieces.
    try testing.expect(words > 1);
    // Five letters, one below another, each about centred across.
    try testing.expectEqual(@as(usize, 5), letters.items.len);
    for (letters.items[1..], 0..) |l, k| try testing.expect(l.origin.y < letters.items[k].origin.y);
    // The panel's own tracks know nothing of the tile's.
    for (s.tracks) |tr| try testing.expectEqual(@as(usize, 0), tr.region);
    for (s.issues) |i| try testing.expect(i.kind != .row_overflow);
}

test "a grid stamp drawn from a ready-made sketch: each hole is the sketch solved for its box, live" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = model.measure.mm(60), .h = model.measure.mm(30) }, .{ .x = 0, .y = 0 });
    const key = try m.addPrototype("Key", .{});
    const rr = try m.addShapeSketch(.rounded_rectangle);
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 15 }, .{ .cols = 3, .rows = 1, .pitch_x = model.measure.mm(15), .pitch_y = model.measure.mm(12) });
    _ = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Holes", .prototype = m.protoRef(key), .role = .hole, .w = measure.mm(9.5), .h = measure.mm(8.5), .sketch = @import("space_list.zig").refTo(model.SketchItem, m.sketches.items[rr]), .params = &.{.{ .name = "r", .value = 2 }} });
    _ = try m.fillGrid(.{ .panel = plate }, g, 0);
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    {
        var placed = try solve(gpa, &m, .{ .panel = plate }, &labels);
        defer placed.deinit();
        try testing.expectEqual(@as(usize, 0), placed.issues.len);
        var holes: usize = 0;
        for (placed.tiles) |t| {
            if (t.grid != .hole) continue;
            holes += 1;
            try testing.expectEqual(@as(usize, 1), t.shapes.len);
            const b = t.shapes[0].outline.bounds();
            try testing.expectApproxEqAbs(t.pitch_box.width(), b.width(), 1e-6);
            try testing.expectApproxEqAbs(t.pitch_box.height(), b.height(), 1e-6);
            try testing.expectApproxEqAbs((t.pitch_box.x0 + t.pitch_box.x1) / 2, (b.x0 + b.x1) / 2, 1e-6);
            // Rounded: no corner of the box is on the outline.
            const segs = t.shapes[0].outline.wires[0].segments;
            var arcs: usize = 0;
            for (segs) |sg| if (sg != .line) {
                arcs += 1;
            };
            try testing.expectEqual(@as(usize, 4), arcs);
        }
        try testing.expectEqual(@as(usize, 3), holes);
    }
    // Live: an edit to the sketch reaches every hole. With the stamp's own
    // radius gone, the sketch's is used; a bigger one shortens the sides.
    m.panels.items[plate].content.grids.items[g].stamps.items[0].params = &.{};
    var lens: [2]f64 = undefined;
    for ([_][]const u8{ "1", "3" }, &lens) |r, *len| {
        _ = try m.editSketch(rr, .{ .param = .{ .name = "r", .expr = r } });
        var placed = try solve(gpa, &m, .{ .panel = plate }, &labels);
        defer placed.deinit();
        try testing.expectEqual(@as(usize, 0), placed.issues.len);
        var longest: f64 = 0;
        for (placed.tiles[0].shapes[0].outline.wires[0].segments) |sg| if (sg == .line) {
            longest = @max(longest, @abs(sg.line[1].x - sg.line[0].x) + @abs(sg.line[1].y - sg.line[0].y));
        };
        len.* = longest;
    }
    try testing.expectApproxEqAbs(@as(f64, 4), lens[0] - lens[1], 1e-6);
}

test "a hole's sketch solved inside out is flagged, with why; overlapping holes are flagged" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.placePanel("Plate", .{ .space = m.spaceRef(0), .w = model.measure.mm(60), .h = model.measure.mm(30) }, .{ .x = 0, .y = 0 });
    const key = try m.addPrototype("Key", .{});
    const rr = try m.addShapeSketch(.rounded_rectangle);
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 15 }, .{ .cols = 3, .rows = 1, .pitch_x = model.measure.mm(15), .pitch_y = model.measure.mm(12) });
    // A radius over half the height (8.5 / 2): the sides cross.
    _ = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Holes", .prototype = m.protoRef(key), .role = .hole, .w = measure.mm(9.5), .h = measure.mm(8.5), .sketch = @import("space_list.zig").refTo(model.SketchItem, m.sketches.items[rr]), .params = &.{.{ .name = "r", .value = 4.5 }} });
    _ = try m.fillGrid(.{ .panel = plate }, g, 0);
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    {
        var placed = try solve(gpa, &m, .{ .panel = plate }, &labels);
        defer placed.deinit();
        var turned: usize = 0;
        for (placed.issues) |i| {
            try testing.expect(i.kind != .holes_overlap);
            if (i.kind == .tile_sketch and i.sketch_fault != null and i.sketch_fault.? == .turned_over) turned += 1;
        }
        try testing.expectEqual(@as(usize, 3), turned);
    }
    // A radius that fits; then the pitch closed up below the holes' width.
    m.panels.items[plate].content.grids.items[g].stamps.items[0].params = &.{.{ .name = "r", .value = 2 }};
    m.panels.items[plate].content.grids.items[g].shape.pitch_x = model.measure.mm(8);
    m.revision += 1;
    {
        var placed = try solve(gpa, &m, .{ .panel = plate }, &labels);
        defer placed.deinit();
        var overlaps: usize = 0;
        for (placed.issues) |i| {
            try testing.expect(i.kind != .tile_sketch);
            if (i.kind == .holes_overlap) {
                overlaps += 1;
                try testing.expect(i.other != null and i.amount > 0);
            }
        }
        // Neighbours only: 1 with 2, 2 with 3.
        try testing.expectEqual(@as(usize, 2), overlaps);
    }
}

test "text on a sketch's panel flows round the sketch's ink" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const c = try m.startCanvas(.mm);
    const style = try m.addStyle("label", .{ .cap_height = 3 });
    const si = try m.addShapeSketch(.rectangle);
    _ = try m.editSketch(si, .{ .param = .{ .name = "w", .expr = "70" } });
    _ = try m.editSketch(si, .{ .param = .{ .name = "h", .expr = "30" } });
    const ring = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 22, .y = 0 }, .r = 7 } });
    try m.setInk(si, ring, true);
    const hole = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 22, .y = 0 }, .r = 3.5 } });
    try m.setFill(si, &.{hole}, true, true);
    const p = try m.insertSketchPanel(c, si, .{ .x = 0, .y = 0 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 4, .y = 25 }, .style = style, .count = 3, .length = 62.0 / 6.0, .pitch = 6 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, style), .content = "Power, gain and level: text on a panel cut from a sketch, flowing round its ink." });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    // The ring is 50 to 64 mm across the panel (45.5 to 60.5 mm along
    // the track, its stroke and 1 mm clear): no word in it, and the
    // switch's hole in it is cut out of the panel's body.
    var n: usize = 0;
    for (s.items) |it| {
        if (it.span[1] - it.span[0] < 1e-9) continue;
        // (What does not fit goes on below the panel, clear of the ring.)
        if (it.segment * 6 >= 25) continue;
        n += 1;
        try testing.expect(it.span[1] <= 45.6 or it.span[0] >= 60.4);
    }
    try testing.expect(n > 0);
    try testing.expectEqual(@as(usize, 2), s.body.?.wires.len);
    try testing.expectApproxEqAbs(@as(f64, 53.5), s.body.?.wires[1].bounds().x0, 0.01);
}

const mappedBox = model.mappedBox;

test "a turned panel is laid out as made, then mapped whole" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("page", 60, 20);
    const pid = m.panels.items[p].id;
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "a", .origin = .{ .x = 5, .y = 15 }, .style = body, .count = 1, .length = 3, .pitch = 10 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD" });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var was = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer was.deinit();
    try testing.expect(was.map == null and was.edge == null);
    const g = try m.makeGroup(&.{pid}, "One");
    try m.setTransform(g, .{ .rotate = model.measure.deg(90) });
    try m.setTransform(pid, .{ .skew_x = model.measure.deg(20) });
    var now = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer now.deinit();
    const f = now.map.?;
    // Its outline is there, a parallelogram on its side.
    try testing.expectApproxEqAbs(@as(f64, 20), now.edge.?.bounds().width(), 1e-9);
    try testing.expectApproxEqAbs(60 + 20 * @tan(std.math.degreesToRadians(20.0)), now.edge.?.bounds().height(), 1e-9);
    // Its text and its track's band go by the one map.
    const q = f.apply(was.labels[0].origin);
    try testing.expectApproxEqAbs(q.x, now.labels[0].origin.x, 1e-9);
    try testing.expectApproxEqAbs(q.y, now.labels[0].origin.y, 1e-9);
    try testing.expectEqual(was.labels[0].origin.x, now.labels[0].at().x);
    try testing.expectEqual(was.tracks[0].box.x0, now.tracks[0].unmapped().x0);
    // Undone: exactly as it was.
    try m.setTransform(pid, .{});
    try m.setTransform(g, .{});
    var back = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer back.deinit();
    try testing.expect(back.map == null);
    try testing.expectEqual(was.labels[0].origin.x, back.labels[0].origin.x);
}

test "a flow from a turned track into an unturned one: each track maps only its own share" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "a", .origin = .{ .x = 10, .y = 90 }, .style = body, .count = 1, .length = 3, .pitch = 10 });
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "b", .origin = .{ .x = 110, .y = 90 }, .style = body, .count = 1, .length = 3, .pitch = 10 });
    try m.joinTracks(.{ .panel = p }, a, b);
    // Three words; 30 mm rows hold two, so the third goes on into b.
    try m.insertRun(.{ .panel = p }, a, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "HOD ADD HOD" });
    try m.setTransform(m.regionsIn(.{ .panel = p })[a].id, .{ .rotate = model.measure.deg(90) });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    var in_a: usize = 0;
    var in_b: usize = 0;
    for (s.labels) |l| if (l.run != null) {
        if (l.member.? == a) {
            in_a += 1;
            // Turned a quarter: drawn upright, its frame mapped.
            try testing.expect(l.mapped());
            try testing.expectApproxEqAbs(@as(f64, 1), l.lin.b, 1e-9);
            // Still within a's turned band (about its centre, 25 mm by 85).
            try testing.expect(l.origin.x > 10 and l.origin.x < 40);
        } else {
            try testing.expectEqual(b, l.member.?);
            in_b += 1;
            // b's share unmapped, on b's own line.
            try testing.expect(!l.mapped());
            try testing.expect(l.origin.x >= 110 and l.origin.x < 140);
            try testing.expect(l.origin.y > 80 and l.origin.y < 90);
        }
    };
    try testing.expectEqual(2, in_a);
    try testing.expectEqual(1, in_b);
    for (s.tracks) |t| {
        if (t.member == a) try testing.expect(t.map != null) else try testing.expect(t.map == null);
    }
}

test "a picture slot: each piece shows its row's image, covering its window, held to the piece's outline" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 1, .length = 3, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .body_inset = .all(1.5) });
    const wide = try m.addImageFile("Wide", "x", .png, 400, 100, .{ .r = 1, .g = 2, .b = 3 }, "");
    const tall = try m.addImageFile("Tall", "x", .png, 100, 400, .{ .r = 1, .g = 2, .b = 3 }, "");
    try m.addPictureSlot(card, "art", m.image_files.items[wide].id, .{ .left = model.measure.mm(5), .right = model.measure.mm(5), .top = model.measure.mm(22), .bottom = model.measure.mm(22) }, .cover);
    try testing.expect(m.proto(card).sketch != null);
    const id = try m.addBuildSheet("Deck", card, deck);
    try m.addSheetRow(id, null, "Two");
    // The sheet has a column of images for the picture, by its name.
    const si = m.sheetIndex(id).?;
    const col = for (0..m.sheets.items[si].gridCols()) |k| {
        if (std.mem.eql(u8, m.sheets.items[si].colName(k), "art")) break k;
    } else return error.TestUnexpectedResult;
    try testing.expectEqual(model.ColumnKind.reference, m.sheets.items[si].measure(col).kind);
    try m.setSheetCell(id, 1, col, "Wide");
    try m.setSheetCell(id, 2, col, "Tall");
    try m.syncSheets();
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(2, s.tiles.len);
    for (s.tiles, [_]usize{ wide, tall }) |t, want| {
        const pic = for (t.shapes) |sh| {
            if (sh.paint.fill == .image) break sh;
        } else return error.TestUnexpectedResult;
        try testing.expectEqual(m.image_files.items[want].id, pic.paint.fill.image.image);
        // Clipped to its window: the card less 5 mm each side, 22 top and bottom.
        const b = pic.outline.bounds();
        try testing.expectApproxEqAbs(53, b.width(), 1e-6);
        try testing.expectApproxEqAbs(44, b.height(), 1e-6);
        try testing.expectApproxEqAbs(t.pitch_box.x0 + 5, b.x0, 1e-6);
    }
}

test "colour slots: each piece's text in its row's colour, by name, else the slot's default" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 1, .length = 3, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .tracks = &.{.{ .name = "title", .style = m.refFor(model.TextStyle, body), .colour_slot = "band" }} });
    try m.setPrototypeColours(card, &.{.{ .name = "band", .color = .{ .r = 1, .g = 2, .b = 3 } }});
    // A band across its top in the slot's colour.
    try m.addColourArea(card, "band", .{ .left = model.measure.mm(3), .right = model.measure.mm(3), .top = model.measure.mm(3), .bottom = model.measure.mm(70) });
    try testing.expectEqual(1, m.proto(card).colours.len);
    const id = try m.addBuildSheet("Deeds", card, deck);
    try m.addSheetRow(id, null, "Two");
    try m.addSheetRow(id, null, "Three");
    const si = m.sheetIndex(id).?;
    const col = for (0..m.sheets.items[si].gridCols()) |k| {
        if (std.mem.eql(u8, m.sheets.items[si].colName(k), "band")) break k;
    } else return error.TestUnexpectedResult;
    try testing.expectEqual(model.ColumnKind.colour, m.sheets.items[si].measure(col).kind);
    for (1..4) |r| try m.setSheetCell(id, r, 1, "Lot");
    try m.setSheetCell(id, 1, col, "red");
    try m.setSheetCell(id, 2, col, "#00ff00");
    // The third: no colour, the slot's default.
    try m.syncSheets();
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    const want = [_]art.Color{ .{ .r = 255, .g = 0, .b = 0 }, .{ .r = 0, .g = 255, .b = 0 }, .{ .r = 1, .g = 2, .b = 3 } };
    var seen: usize = 0;
    for (s.labels) |l| {
        const tid = l.tile orelse continue;
        const k = for (s.tiles, 0..) |t, i| {
            if (t.id == tid) break i;
        } else continue;
        try testing.expectEqual(want[k].r, l.color.?.r);
        try testing.expectEqual(want[k].g, l.color.?.g);
        seen += 1;
    }
    try testing.expectEqual(3, seen);
    // Each band filled in its row's colour.
    for (s.tiles, want) |t, w| {
        const band = for (t.shapes) |sh| {
            if (sh.paint.fill == .solid) break sh;
        } else return error.TestUnexpectedResult;
        try testing.expectEqual(w.r, band.paint.fill.solid.r);
        try testing.expectEqual(w.g, band.paint.fill.solid.g);
        try testing.expectApproxEqAbs(57, band.outline.bounds().width(), 1e-6);
    }
}

test "a prototype table: its cells take the piece's row by column name, rows as tall as their text" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 1, .length = 2, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .tracks = &.{.{ .name = "title", .style = m.refFor(model.TextStyle, body) }} });
    const pen = try m.addStrokeStyle("Rule", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = measure.mm(0.25) });
    const tid = try m.addPrototypeTable(card, "Rent", .{ .left = model.measure.mm(4), .right = model.measure.mm(4), .top = model.measure.mm(20), .bottom = model.measure.mm(4) }, &.{ .{}, .{ .width = 15 } }, 2, body, &.{ "", "", "label 2", "rent 2" }, pen);
    try testing.expectEqual(1, m.proto(card).tables.len);
    try testing.expectEqual(5, m.proto(card).tracks.items.len);
    try testing.expectEqualStrings("Rent 1.1", m.proto(card).tracks.items[1].name);
    const id = try m.addBuildSheet("Deeds", card, deck);
    try m.addSheetRow(id, null, "Two");
    const si = m.sheetIndex(id).?;
    const colOf = struct {
        fn f(mm: *Model, s: usize, name: []const u8) !usize {
            for (0..mm.sheets.items[s].gridCols()) |k| if (std.mem.eql(u8, mm.sheets.items[s].colName(k), name)) return k;
            return error.TestUnexpectedResult;
        }
    }.f;
    for (0..2) |r| {
        try m.setSheetCell(id, r + 1, try colOf(&m, si, "Rent 1.1"), "Rent");
        try m.setSheetCell(id, r + 1, try colOf(&m, si, "Rent 1.2"), "12");
        try m.setSheetCell(id, r + 1, try colOf(&m, si, "label 2"), "With one dome");
    }
    // The second piece's last cell long: its row grows.
    try m.setSheetCell(id, 1, try colOf(&m, si, "rent 2"), "60");
    try m.setSheetCell(id, 2, try colOf(&m, si, "rent 2"), "sixty credits and then some more besides");
    try m.syncSheets();
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(2, s.tiles.len);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const proto = m.proto(card).*;
    const g0 = try tileTableGrid(arena.allocator(), &m, &labels, s.tiles[0].id, proto, proto.tables[0], s.tiles[0].face);
    const g1 = try tileTableGrid(arena.allocator(), &m, &labels, s.tiles[1].id, proto, proto.tables[0], s.tiles[1].face);
    // The fixed column 15 mm, the other what is left.
    try testing.expectApproxEqAbs(15, g0.xs[2] - g0.xs[1], 1e-9);
    try testing.expectApproxEqAbs(s.tiles[0].face.width() - 8 - 15, g0.xs[1] - g0.xs[0], 1e-9);
    // The second row taller on the second piece.
    try testing.expect((g1.ys[1] - g1.ys[2]) > (g0.ys[1] - g0.ys[2]) + 1);
    _ = tid;
    // Each cell's text inside its cell, and a header rule drawn.
    var cells: usize = 0;
    for (s.labels) |l| {
        if (l.tile == null or l.slot == 0) continue;
        const k = for (s.tiles, 0..) |t, i| {
            if (t.id == l.tile.?) break i;
        } else continue;
        const g = if (k == 0) g0 else g1;
        try testing.expect(l.box.x0 >= g.xs[0] - 1e-6 and l.box.x1 <= g.xs[2] + 1e-6);
        try testing.expect(l.box.y0 >= g.ys[2] - 1e-6 and l.box.y1 <= g.ys[0] + 1e-6);
        cells += 1;
    }
    try testing.expect(cells >= 8);
    var rules: usize = 0;
    for (s.tiles[0].shapes) |sh| if (std.mem.eql(u8, sh.name, "rule")) {
        rules += 1;
    };
    try testing.expectEqual(1, rules);
}

test "a canvas table mirrors a sheet range: a header of column names, rows growing with the sheet" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 1, .length = 2, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .tracks = &.{ .{ .name = "title", .style = m.refFor(model.TextStyle, body) }, .{ .name = "price", .style = m.refFor(model.TextStyle, body) } } });
    const id = try m.addBuildSheet("Deeds", card, deck);
    try m.addSheetRow(id, null, "Two");
    for (0..2) |r| {
        try m.setSheetCell(id, r + 1, 1, "Crater Row");
        try m.setSheetCell(id, r + 1, 2, "60");
    }
    try m.syncSheets();
    const pen = try m.addStrokeStyle("Rule", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = measure.mm(0.25) });
    const pi = p;
    const t = try m.addCanvasTable(.{ .panel = pi }, "Prices", .{ .x = 20, .y = 150 }, 80, id, body, pen);
    var to = m.tablesIn(.{ .panel = pi })[0].*;
    to.source.first_col = 1;
    to.source.cols = 2;
    to.table.rules.frame = true;
    try m.setCanvasTable(.{ .panel = pi }, t, to, m.posOf(to), m.nameOf(to));
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    const count = struct {
        fn f(s: *const Placed) struct { cells: usize, rules: usize, low: f64 } {
            var n: usize = 0;
            var low: f64 = 1e9;
            for (s.labels) |l| if (l.tile == null and l.run == null) {
                n += 1;
                low = @min(low, l.box.y0);
            };
            var r: usize = 0;
            for (s.rules) |rl| r += rl.shapes.len;
            return .{ .cells = n, .rules = r, .low = low };
        }
    }.f;
    var s = try solve(gpa, &m, .{ .panel = pi }, &labels);
    const before = count(&s);
    s.deinit();
    // A header and two rows of two cells; a header rule and a frame.
    try testing.expect(before.cells >= 6);
    try testing.expectEqual(5, before.rules);
    try testing.expect(before.low < 150 and before.low > 120);
    // A third row: the table grows down.
    try m.addSheetRow(id, null, "Three");
    try m.setSheetCell(id, 3, 1, "Dust Basin");
    try m.syncSheets();
    s = try solve(gpa, &m, .{ .panel = pi }, &labels);
    defer s.deinit();
    const after = count(&s);
    try testing.expect(after.cells > before.cells);
    try testing.expect(after.low < before.low - 1);
}

test "a closed track: a corner on each turn, sides shared evenly, each piece turned to its side" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Board", 500, 500);
    const body = try m.addStyle("Body", .{ .cap_height = 4 });
    const lot = try m.addPrototype("Lot", .{ .unit = 60, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{1}, .tracks = &.{.{ .name = "title", .style = m.refFor(model.TextStyle, body) }} });
    const ri = try m.addClosedTrack(.{ .panel = p }, "Ring", .{ .x = 0, .y = 500 }, 500, 500, lot, .{ .depth = 60 });
    const flow = m.trackFlow(.{ .panel = p }, ri).?.id;
    const id = try m.addBuildSheet("Board", lot, flow);
    for (1..32) |k| {
        var buf: [16]u8 = undefined;
        try m.addSheetRow(id, null, try std.fmt.bufPrint(&buf, "Space {d}", .{k + 1}));
    }
    try m.syncSheets();
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try testing.expectEqual(32, s.tiles.len);
    for (s.issues) |i| try testing.expect(i.kind != .ring_uneven and i.kind != .ring_short);
    const near = struct {
        fn f(x: f64, y: f64) !void {
            try testing.expectApproxEqAbs(x, y, 1e-6);
        }
    }.f;
    // The start: the bottom right corner, 60 square, upright.
    const t0 = s.tiles[0];
    try near(440, t0.pitch_box.x0);
    try near(500, t0.pitch_box.x1);
    try near(0, t0.pitch_box.y0);
    try near(60, t0.pitch_box.y1);
    try testing.expect(t0.xf == null);
    // Seven along the bottom, going left, each (440 - 60) / 7 wide.
    const w = 380.0 / 7.0;
    try near(440 - w, s.tiles[1].pitch_box.x0);
    try near(60, s.tiles[7].pitch_box.x0);
    try testing.expect(s.tiles[1].xf == null);
    // The bottom left corner, then up the left side: turned a quarter,
    // bottoms to the outside (the left).
    try near(0, s.tiles[8].pitch_box.x0);
    try near(0, s.tiles[8].pitch_box.y0);
    const left = s.tiles[9];
    try near(0, left.pitch_box.x0);
    try near(60, left.pitch_box.x1);
    try near(60, left.pitch_box.y0);
    try near(60 + w, left.pitch_box.y1);
    // Its upright bottom (0, -1) now points left.
    const d = left.xf.?.apply(.{ .x = 0, .y = -1 });
    const o = left.xf.?.apply(.{ .x = 0, .y = 0 });
    try near(-1, d.x - o.x);
    try near(0, d.y - o.y);
    // The top side upside down (read from above), the right side's
    // bottoms to the right.
    const top = s.tiles[17];
    try near(440, top.pitch_box.y0);
    const dt = top.xf.?.apply(.{ .x = 0, .y = -1 });
    const ot = top.xf.?.apply(.{ .x = 0, .y = 0 });
    try near(1, dt.y - ot.y);
    const right = s.tiles[25];
    try near(440, right.pitch_box.x0);
    const dr = right.xf.?.apply(.{ .x = 0, .y = -1 });
    const or_ = right.xf.?.apply(.{ .x = 0, .y = 0 });
    try near(1, dr.x - or_.x);

    // Facing in: the bottom side upside down.
    var g = m.regionsIn(.{ .panel = p })[ri].ring.?;
    g.facing = .inner;
    try m.setRing(.{ .panel = p }, ri, g);
    var s2 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s2.deinit();
    const db = s2.tiles[1].xf.?.apply(.{ .x = 0, .y = -1 });
    const ob = s2.tiles[1].xf.?.apply(.{ .x = 0, .y = 0 });
    try near(1, db.y - ob.y);

    // Thirty pieces: two left over, flagged; anticlockwise, the second
    // piece goes up the right side.
    try m.removeSheetRow(id, 1);
    try m.removeSheetRow(id, 1);
    try m.syncSheets();
    g.facing = .outer;
    g.clockwise = false;
    try m.setRing(.{ .panel = p }, ri, g);
    var s3 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s3.deinit();
    try testing.expectEqual(30, s3.tiles.len);
    var uneven = false;
    for (s3.issues) |i| if (i.kind == .ring_uneven) {
        uneven = true;
        try near(2, i.amount);
    };
    try testing.expect(uneven);
    try near(440, s3.tiles[1].pitch_box.x0);
    try near(60, s3.tiles[1].pitch_box.y0);
}

test "a closed track round an ellipse: pieces evenly spaced, each turned to follow it" {
    const gpa = testing.allocator;
    var a: std.heap.ArenaAllocator = .init(gpa);
    defer a.deinit();
    const r: model.TileRegion = .{ .length = model.measure.mm(200 * 1), .depth = model.measure.mm(200 * 1), .u = model.measure.mm(1), .ring = .{ .shape = .ellipse, .depth = 20 } };
    const got = try ringSlots(a.allocator(), r, .{ .x = 0, .y = 200 }, 12);
    try testing.expectEqual(12, got.slots.len);
    for (got.slots) |sl| {
        try testing.expect(!sl.corner);
        const dx = sl.c.x - 100;
        const dy = sl.c.y - 100;
        try testing.expectApproxEqAbs(90, @sqrt(dx * dx + dy * dy), 1e-6);
    }
    // The first at the bottom, upright; the fourth (a quarter on,
    // clockwise) at the left, turned a quarter.
    try testing.expectApproxEqAbs(0, got.slots[0].turn, 1e-6);
    try testing.expectApproxEqAbs(10, got.slots[3].c.x, 1e-6);
    try testing.expectApproxEqAbs(-90, got.slots[3].turn, 1e-6);
}

test "text in a fold's hinge gap is flagged; text clear of it is not" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Board", 200, 200);
    const body = try m.addStyle("Body", .{ .cap_height = 8 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "Title", .origin = .{ .x = 20, .y = 110 }, .style = body, .count = 1, .length = 160.0 / 12.0, .pitch = 12 });
    try m.insertRun(.{ .panel = p }, r, 0, .{ .style = m.refFor(model.TextStyle, body), .content = "STARWARD ESTATES" });
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    // A level fold well below the text: nothing.
    try m.setPanelFolds(p, &.{.{ .at = 40, .upright = false, .gap = 4 }});
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    for (s.issues) |i| try testing.expect(i.kind != .fold_gap);
    s.deinit();
    // An upright fold across the ink of the line's second word: flagged.
    try m.setPanelFolds(p, &.{.{ .at = 93, .upright = true, .gap = 4 }});
    var s2 = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s2.deinit();
    var n: usize = 0;
    for (s2.issues) |i| if (i.kind == .fold_gap) {
        n += 1;
    };
    try testing.expect(n >= 1);
}

test "low contrast: grey text on a grey fill is flagged; black on it is not" {
    const gpa = testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 5 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 1, .length = 2, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .tracks = &.{.{ .name = "title", .style = m.refFor(model.TextStyle, body), .colour_slot = "ink" }} });
    try m.setPrototypeColours(card, &.{ .{ .name = "ground", .color = .hex("#aaaaaa") }, .{ .name = "ink", .color = .hex("#999999") } });
    try m.addColourArea(card, "ground", .{ .left = model.measure.mm(1), .right = model.measure.mm(1), .top = model.measure.mm(1), .bottom = model.measure.mm(1) });
    const id = try m.addBuildSheet("Deeds", card, deck);
    try m.addSheetRow(id, null, "One");
    try m.addSheetRow(id, null, "Two");
    const si = m.sheetIndex(id).?;
    const col = for (0..m.sheets.items[si].gridCols()) |k| {
        if (std.mem.eql(u8, m.sheets.items[si].colName(k), "ink")) break k;
    } else return error.TestUnexpectedResult;
    for (1..3) |r| try m.setSheetCell(id, r, 1, "Lot");
    try m.setSheetCell(id, 2, col, "black");
    try m.syncSheets();
    var labels: Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    var flagged: usize = 0;
    for (s.issues) |i| if (i.kind == .low_contrast) {
        flagged += 1;
        try testing.expectEqual(@as(u8, 0x99), i.colours.?[0].r);
        try testing.expectEqual(@as(u8, 0xaa), i.colours.?[1].r);
        try testing.expect(@abs(i.amount) < i.need);
    };
    try testing.expectEqual(1, flagged);
}
