//! Imposition (plan 5, the owner 2026-12-05): pieces laid out on sheets of
//! media for printing, as many to a sheet as fit, in order, turned a
//! quarter where that fits more; the marks to cut them by (cut lines for a
//! guillotine, crop marks for scissors, registration for a cutter); and
//! where each piece's back falls on the sheet's reverse.
//!
//! Sheets are in their own frame: mm, origin bottom left, y up, the media
//! as it is used (landscape turned). Pure geometry: what the pieces are
//! and what is drawn in them is the caller's.

const std = @import("std");
const measure = @import("measure.zig");
const geom = @import("graven_geom");
const manufacture = @import("manufacture.zig");
const model = @import("model.zig");
const Allocator = std.mem.Allocator;
const Box = geom.Box;
const Point = geom.Point;
const Imposition = manufacture.Imposition;

/// A piece to lay out: its tile and its size (its cut outline's box), mm.
pub const Piece = struct { tile: model.TileId, w: f64, h: f64 };

/// A piece on a sheet: its box (the cut, bleed not included), and how far
/// it is turned, degrees (0 or 90, anticlockwise about its box's centre).
pub const Cell = struct {
    tile: model.TileId,
    /// Its index in the pieces given.
    piece: usize,
    box: Box,
    turn: f64 = 0,
};

/// A line to print (a cut line or a crop mark), mm on the sheet.
pub const Line = struct { p0: Point, p1: Point };

pub const Sheet = struct {
    cells: []const Cell,
    /// Its backs, on the reverse as seen from the back, in the same
    /// frame: each front's box mirrored across the sheet's flip edge,
    /// less the back offset, turned so the back's top meets the front's.
    backs: []const Cell = &.{},
    /// Cut lines or crop marks.
    lines: []const Line = &.{},
    /// Registration marks (for a cutter).
    marks: []const Point = &.{},
    /// The box round its cells.
    grid: Box,
    /// A tile of a panel printed whole (plan 8), when it is one.
    tile: ?PanelTile = null,
    /// A booklet's pages (plan 10): front, and back as seen from the back.
    pages: []const PageSlot = &.{},
    back_pages: []const PageSlot = &.{},

    /// Whether it prints a back.
    pub fn hasBack(s: Sheet) bool {
        return s.backs.len > 0 or s.back_pages.len > 0;
    }
};

/// A booklet page's place on a sheet (plan 10): which page (from 0;
/// null: a blank padding the booklet to a multiple of four), and its
/// trim box on the sheet.
pub const PageSlot = struct { page: ?usize, at: Box };

/// An article's `count` pages, each `w` × `h` mm, imposed as a booklet
/// (plan 10): two pages side by side, centred on each side of a sheet,
/// padded with blanks to a multiple of four. Saddle-stitched: sheets
/// nest (the first sheet outermost), front = last and first, back (seen
/// from the back, the sheet turned over on its short edge) = second and
/// second to last; each sheet `paper` mm further in than the one outside
/// it moves its pages that much toward the fold (creep). Cut and stack:
/// the left halves hold the first half of the pages in order, the right
/// halves the rest. Null when two pages don't fit the usable area.
pub fn booklet(a: Allocator, imp: Imposition, w: f64, h: f64, count: usize) Allocator.Error!?[]const Sheet {
    if (count == 0 or !(w > 0 and h > 0)) return &.{};
    const size = imp.size();
    // Pages print to their trim (no bleed): inside the printer's margin.
    const mg = imp.media.margin;
    if (2 * w > size.x - 2 * measure.mmOf(mg) + 1e-9 or h > size.y - 2 * measure.mmOf(mg) + 1e-9) return null;
    const n = (count + 3) / 4 * 4;
    const sheets_n = n / 4;
    const x0 = (size.x - 2 * w) / 2;
    const y0 = (size.y - h) / 2;
    const fold = size.x / 2;
    const out = try a.alloc(Sheet, sheets_n);
    for (out, 0..) |*sh, s| {
        // Pages numbered from 1 here; slots hold them from 0.
        var fl: usize = 0;
        var fr: usize = 0;
        var bl: usize = 0;
        var br: usize = 0;
        var shift: f64 = 0;
        switch (imp.binding) {
            .saddle_stitch => {
                fl = n - 2 * s;
                fr = 2 * s + 1;
                bl = 2 * s + 2;
                br = n - 2 * s - 1;
                shift = @as(f64, @floatFromInt(s)) * measure.mmOf(imp.paper);
            },
            .cut_and_stack => {
                const half = 2 * sheets_n;
                fl = 2 * s + 1;
                fr = half + 2 * s + 1;
                bl = half + 2 * s + 2;
                br = 2 * s + 2;
            },
        }
        const left: Box = .{ .x0 = x0 + shift, .y0 = y0, .x1 = x0 + w + shift, .y1 = y0 + h };
        const right: Box = .{ .x0 = x0 + w - shift, .y0 = y0, .x1 = x0 + 2 * w - shift, .y1 = y0 + h };
        const slot = struct {
            fn of(p: usize, c: usize, b: Box) PageSlot {
                return .{ .page = if (p >= 1 and p <= c) p - 1 else null, .at = b };
            }
        };
        const front = try a.dupe(PageSlot, &.{ slot.of(fl, count, left), slot.of(fr, count, right) });
        const back = try a.dupe(PageSlot, &.{ slot.of(bl, count, left), slot.of(br, count, right) });
        // Marks: the fold (or the cut) above and below the pages, and
        // trim marks at the spread's outer corners.
        var marks: std.ArrayList(Line) = .empty;
        const t = 4.0;
        const c = 2.0;
        try marks.append(a, .{ .p0 = .{ .x = fold, .y = y0 + h + c }, .p1 = .{ .x = fold, .y = y0 + h + c + t } });
        try marks.append(a, .{ .p0 = .{ .x = fold, .y = y0 - c }, .p1 = .{ .x = fold, .y = y0 - c - t } });
        const sx0 = @min(left.x0, x0);
        const sx1 = @max(right.x1, x0 + 2 * w);
        for ([_]f64{ sx0, sx1 }) |x| for ([_]f64{ y0, y0 + h }) |y| {
            const dx: f64 = if (x == sx0) -1 else 1;
            const dy: f64 = if (y == y0) -1 else 1;
            try marks.append(a, .{ .p0 = .{ .x = x + dx * c, .y = y }, .p1 = .{ .x = x + dx * (c + t), .y = y } });
            try marks.append(a, .{ .p0 = .{ .x = x, .y = y + dy * c }, .p1 = .{ .x = x, .y = y + dy * (c + t) } });
        };
        sh.* = .{ .cells = &.{}, .lines = marks.items, .grid = .{ .x0 = sx0, .y0 = y0, .x1 = sx1, .y1 = y0 + h }, .pages = front, .back_pages = back };
    }
    return out;
}


/// A piece of a panel printed over several sheets (plan 8): what of the
/// panel it shows and where that lands on its sheet.
pub const PanelTile = struct {
    /// Which of the imposition's panels.
    panel: usize,
    /// Its share of the panel, panel frame: the tiles of a leaf meet
    /// edge to edge.
    src: Box,
    /// What it prints, panel frame: its share, and for an overlap join
    /// the strip reaching under its neighbour to the right and below.
    print: Box,
    /// Where `print` lands on the sheet, and how it is turned (0 or 90)
    /// about its centre.
    at: Box,
    turn: f64 = 0,
    /// Its place among its leaf's tiles (row 0 the top), and its leaf.
    row: usize,
    col: usize,
    rows: usize,
    cols: usize,
    leaf: usize,
    leaves: usize,

    /// Its name on the sheet: its leaf's row letter and column number
    /// ("B2"), with the leaf when there are several.
    pub fn name(t: PanelTile, buf: []u8) []const u8 {
        const letter: u8 = 'A' + @as(u8, @intCast(@min(t.row, 25)));
        if (t.leaves > 1) return std.fmt.bufPrint(buf, "leaf {d}, {c}{d} of {d} x {d}", .{ t.leaf + 1, letter, t.col + 1, t.rows, t.cols }) catch "";
        return std.fmt.bufPrint(buf, "{c}{d} of {d} x {d}", .{ letter, t.col + 1, t.rows, t.cols }) catch "";
    }
};

/// A panel to tile: its size and its leaves (panel frame; one leaf for
/// a panel that does not fold), and the name printed on its tiles.
pub const PanelPiece = struct { w: f64, h: f64, leaves: []const Box, name: []const u8 = "" };

/// How many tiles a side of `len` takes on media `room` long: one when it
/// fits; for an overlap, each but the last reaches `ov` on.
fn tileCount(len: f64, room: f64, ov: f64, join: manufacture.Join) usize {
    if (len <= room + 1e-9) return 1;
    const step = if (join == .overlap) room - ov else room;
    if (step <= 1e-6) return 0;
    return @intFromFloat(@ceil(len / step - 1e-9));
}

/// Panels printed whole (plan 8), a tile to a sheet: each leaf split
/// evenly into as few tiles as fit the usable area (upright, or turned a
/// quarter when that takes fewer), centred on its sheet, with crop marks
/// at its corners, for an overlap ticks where the next tile's edge goes,
/// and its name (in the stroke font) above it.
pub fn tilePanels(a: Allocator, imp: Imposition, panels: []const PanelPiece) Allocator.Error!struct { sheets: []const Sheet, skipped: []const usize } {
    var sheets: std.ArrayList(Sheet) = .empty;
    var skipped: std.ArrayList(usize) = .empty;
    const area = usable(imp);
    const aw = area.width();
    const ah = area.height();
    const ov = imp.overlap;
    for (panels, 0..) |pp, pk| {
        const leaves = if (pp.leaves.len > 0) pp.leaves else &[_]Box{.{ .x0 = 0, .y0 = 0, .x1 = pp.w, .y1 = pp.h }};
        for (leaves, 0..) |lf, li| {
            const up_c = tileCount(lf.width(), aw, measure.mmOf(ov), imp.join);
            const up_r = tileCount(lf.height(), ah, measure.mmOf(ov), imp.join);
            const tn_c = tileCount(lf.width(), ah, measure.mmOf(ov), imp.join);
            const tn_r = tileCount(lf.height(), aw, measure.mmOf(ov), imp.join);
            const up_n = up_c * up_r;
            const tn_n = tn_c * tn_r;
            if (up_n == 0 and tn_n == 0) {
                try skipped.append(a, pk);
                continue;
            }
            const turn = imp.turn and tn_n > 0 and (up_n == 0 or tn_n < up_n);
            const cols = if (turn) tn_c else up_c;
            const rows = if (turn) tn_r else up_r;
            const sw = lf.width() / @as(f64, @floatFromInt(cols));
            const sh = lf.height() / @as(f64, @floatFromInt(rows));
            for (0..rows) |r| for (0..cols) |c| {
                const src: Box = .{
                    .x0 = lf.x0 + @as(f64, @floatFromInt(c)) * sw,
                    .x1 = lf.x0 + @as(f64, @floatFromInt(c + 1)) * sw,
                    .y1 = lf.y1 - @as(f64, @floatFromInt(r)) * sh,
                    .y0 = lf.y1 - @as(f64, @floatFromInt(r + 1)) * sh,
                };
                var pr = src;
                const right = imp.join == .overlap and c + 1 < cols;
                const below = imp.join == .overlap and r + 1 < rows;
                if (right) pr.x1 += measure.mmOf(ov);
                if (below) pr.y0 -= measure.mmOf(ov);
                const w = if (turn) pr.height() else pr.width();
                const h = if (turn) pr.width() else pr.height();
                const cx = (area.x0 + area.x1) / 2;
                const cy = (area.y0 + area.y1) / 2;
                const at: Box = .{ .x0 = cx - w / 2, .x1 = cx + w / 2, .y0 = cy - h / 2, .y1 = cy + h / 2 };
                const t: PanelTile = .{ .panel = pk, .src = src, .print = pr, .at = at, .turn = if (turn) 90 else 0, .row = r, .col = c, .rows = rows, .cols = cols, .leaf = li, .leaves = leaves.len };
                try sheets.append(a, .{ .cells = &.{}, .grid = at, .tile = t, .lines = try tileLines(a, imp, t, pp.name, right, below) });
            };
        }
    }
    return .{ .sheets = sheets.items, .skipped = skipped.items };
}

/// The point of the panel at `p` on tile `t`'s sheet.
pub fn tileMap(t: PanelTile) geom.Affine {
    const r = std.math.degreesToRadians(t.turn);
    const c = @cos(r);
    const s = @sin(r);
    const fc: Point = .{ .x = (t.print.x0 + t.print.x1) / 2, .y = (t.print.y0 + t.print.y1) / 2 };
    const tc: Point = .{ .x = (t.at.x0 + t.at.x1) / 2, .y = (t.at.y0 + t.at.y1) / 2 };
    return .{ .a = c, .b = s, .c = -s, .d = c, .e = tc.x - (c * fc.x - s * fc.y), .f = tc.y - (s * fc.x + c * fc.y) };
}

/// A tile's marks on its sheet: crop marks at its print's corners, 5 mm
/// long from 1 mm out; for an overlap, the same at each end of the line
/// its neighbour's edge is laid on; its name above it.
fn tileLines(a: Allocator, imp: Imposition, t: PanelTile, name: []const u8, right: bool, below: bool) Allocator.Error![]const Line {
    var out: std.ArrayList(Line) = .empty;
    const mx = tileMap(t);
    const pr = t.print;
    const d0 = 1.0;
    const d1 = 6.0;
    const Add = struct {
        fn tick(o: *std.ArrayList(Line), al: Allocator, m: geom.Affine, p: Point, dx: f64, dy: f64) Allocator.Error!void {
            try o.append(al, .{ .p0 = m.apply(.{ .x = p.x + dx * d0, .y = p.y + dy * d0 }), .p1 = m.apply(.{ .x = p.x + dx * d1, .y = p.y + dy * d1 }) });
        }
    };
    // Each corner: one tick along each of its edges' lines, outward.
    for ([_]f64{ pr.x0, pr.x1 }) |x| for ([_]f64{ pr.y0, pr.y1 }) |y| {
        const sx: f64 = if (x == pr.x0) -1 else 1;
        const sy: f64 = if (y == pr.y0) -1 else 1;
        try Add.tick(&out, a, mx, .{ .x = x, .y = y }, 0, sy);
        try Add.tick(&out, a, mx, .{ .x = x, .y = y }, sx, 0);
    };
    if (right) {
        try Add.tick(&out, a, mx, .{ .x = t.src.x1, .y = pr.y1 }, 0, 1);
        try Add.tick(&out, a, mx, .{ .x = t.src.x1, .y = pr.y0 }, 0, -1);
    }
    if (below) {
        try Add.tick(&out, a, mx, .{ .x = pr.x0, .y = t.src.y0 }, -1, 0);
        try Add.tick(&out, a, mx, .{ .x = pr.x1, .y = t.src.y0 }, 1, 0);
    }
    // Its name, above it in the margin (below, turned, when it was
    // turned), clear of the ticks.
    var nb: [96]u8 = undefined;
    var lb: [160]u8 = undefined;
    const label = std.fmt.bufPrint(&lb, "{s}{s}{s}", .{ name, if (name.len > 0) ": " else "", t.name(&nb) }) catch "";
    const size = 2.5;
    const y = @min(t.at.y1 + d1 + 1.5, imp.size().y - measure.mmOf(imp.media.margin) - size);
    const Ctx = struct { o: *std.ArrayList(Line), al: Allocator, failed: bool = false };
    var ctx: Ctx = .{ .o = &out, .al = a };
    geom.strokefont.strokes(label, .{ .at = .{ .x = t.at.x0, .y = y }, .size = size }, &ctx, struct {
        fn emit(c: *Ctx, pts: []const Point) void {
            for (pts[0 .. pts.len - 1], pts[1..]) |p, q| c.o.append(c.al, .{ .p0 = p, .p1 = q }) catch {
                c.failed = true;
            };
        }
    }.emit);
    if (ctx.failed) return error.OutOfMemory;
    return out.items;
}


/// How many pieces of `w` × `h` (gutter `g`) fit in `area_w` × `area_h`.
fn fits(area_w: f64, area_h: f64, w: f64, h: f64, g: f64) struct { cols: usize, rows: usize } {
    const e = 1e-9;
    const cols: usize = if (w > area_w + e) 0 else @intFromFloat(@floor((area_w + g + e) / (w + g)));
    const rows: usize = if (h > area_h + e) 0 else @intFromFloat(@floor((area_h + g + e) / (h + g)));
    return .{ .cols = cols, .rows = rows };
}

/// The area pieces may take on a sheet: inside the printable margin, less
/// the bleed round the outside, and for a cutter room for its marks.
pub fn usable(imp: Imposition) Box {
    const size = imp.size();
    var inset = measure.mmOf(imp.media.margin) + measure.mmOf(imp.bleed);
    if (imp.method == .cutter) inset = @max(inset, measure.mmOf(imp.media.margin) + mark_clear + mark_size);
    return .{ .x0 = inset, .y0 = inset, .x1 = size.x - inset, .y1 = size.y - inset };
}

pub const mark_size: f64 = 5.0;
pub const mark_clear: f64 = 5.0;

/// `pieces` laid out on sheets by `imp`: a run of pieces of one size fills
/// sheets in rows, top left first; a piece of another size starts a new
/// sheet. A piece too big for the sheet either way is left out (`skipped`).
pub fn layout(a: Allocator, imp: Imposition, pieces: []const Piece) Allocator.Error!struct { sheets: []const Sheet, skipped: []const usize } {
    var sheets: std.ArrayList(Sheet) = .empty;
    var skipped: std.ArrayList(usize) = .empty;
    const area = usable(imp);
    const g = imp.gutterFor();
    var k: usize = 0;
    while (k < pieces.len) {
        const p = pieces[k];
        // The run of pieces this size.
        var end = k + 1;
        while (end < pieces.len and @abs(pieces[end].w - p.w) < 1e-6 and @abs(pieces[end].h - p.h) < 1e-6) end += 1;
        const up = fits(area.width(), area.height(), p.w, p.h, g);
        const turned = fits(area.width(), area.height(), p.h, p.w, g);
        const turn = imp.turn and turned.cols * turned.rows > up.cols * up.rows;
        const f = if (turn) turned else up;
        const per = f.cols * f.rows;
        if (per == 0) {
            for (k..end) |i| try skipped.append(a, i);
            k = end;
            continue;
        }
        const cw = if (turn) p.h else p.w;
        const ch = if (turn) p.w else p.h;
        while (k < end) {
            const n = @min(per, end - k);
            // The grid centred on the usable area.
            const gw = @as(f64, @floatFromInt(f.cols)) * (cw + g) - g;
            const gh = @as(f64, @floatFromInt(f.rows)) * (ch + g) - g;
            const x0 = (area.x0 + area.x1 - gw) / 2;
            const y1 = (area.y0 + area.y1 + gh) / 2;
            const cells = try a.alloc(Cell, n);
            for (cells, 0..) |*c, i| {
                const col = i % f.cols;
                const row = i / f.cols;
                const bx = x0 + @as(f64, @floatFromInt(col)) * (cw + g);
                const by = y1 - @as(f64, @floatFromInt(row)) * (ch + g);
                c.* = .{ .tile = pieces[k + i].tile, .piece = k + i, .box = .{ .x0 = bx, .x1 = bx + cw, .y0 = by - ch, .y1 = by }, .turn = if (turn) 90 else 0 };
            }
            const grid: Box = .{ .x0 = x0, .x1 = x0 + gw, .y0 = y1 - gh, .y1 = y1 };
            try sheets.append(a, .{
                .cells = cells,
                .backs = try backs(a, imp, cells),
                .lines = try lines(a, imp, cells, grid),
                .marks = if (imp.method == .cutter) try regMarks(a, grid, measure.mmOf(imp.bleed)) else &.{},
                .grid = grid,
            });
            k += n;
        }
    }
    return .{ .sheets = sheets.items, .skipped = skipped.items };
}

/// Where each front's back falls on the reverse.
fn backs(a: Allocator, imp: Imposition, cells: []const Cell) Allocator.Error![]const Cell {
    if (imp.backs == .none) return &.{};
    const size = imp.size();
    // The long edge runs up the sheet when it is taller than wide: then a
    // long-edge flip mirrors across x.
    const across_x = (imp.backs == .long_edge) == (size.y >= size.x);
    const out = try a.alloc(Cell, cells.len);
    for (cells, out) |c, *b| {
        var box = c.box;
        if (across_x) {
            box.x0 = size.x - c.box.x1;
            box.x1 = size.x - c.box.x0;
        } else {
            box.y0 = size.y - c.box.y1;
            box.y1 = size.y - c.box.y0;
        }
        box.x0 -= imp.back_offset.x;
        box.x1 -= imp.back_offset.x;
        box.y0 -= imp.back_offset.y;
        box.y1 -= imp.back_offset.y;
        // Mirrored across x, a turn reverses; across y, it reverses and
        // goes half round.
        const turn = if (across_x) -c.turn else 180 - c.turn;
        b.* = .{ .tile = c.tile, .piece = c.piece, .box = box, .turn = @mod(turn, 360) };
    }
    return out;
}

/// The cut lines or crop marks for cells on a sheet.
fn lines(a: Allocator, imp: Imposition, cells: []const Cell, grid: Box) Allocator.Error![]const Line {
    var out: std.ArrayList(Line) = .empty;
    const size = imp.size();
    const m = imp.media.margin;
    const gap = 0.5;
    switch (imp.method) {
        .cutter => {},
        .guillotine => {
            // Each distinct cut, x and y, marked in the margins from past
            // the bleed out to the printable edge.
            var xs: std.ArrayList(f64) = .empty;
            var ys: std.ArrayList(f64) = .empty;
            for (cells) |c| {
                try addUnique(a, &xs, c.box.x0);
                try addUnique(a, &xs, c.box.x1);
                try addUnique(a, &ys, c.box.y0);
                try addUnique(a, &ys, c.box.y1);
            }
            const lo_y = grid.y0 - measure.mmOf(imp.bleed) - gap;
            const hi_y = grid.y1 + measure.mmOf(imp.bleed) + gap;
            for (xs.items) |x| {
                if (lo_y > measure.mmOf(m)) try out.append(a, .{ .p0 = .{ .x = x, .y = measure.mmOf(m) }, .p1 = .{ .x = x, .y = lo_y } });
                if (hi_y < size.y - measure.mmOf(m)) try out.append(a, .{ .p0 = .{ .x = x, .y = hi_y }, .p1 = .{ .x = x, .y = size.y - measure.mmOf(m) } });
            }
            const lo_x = grid.x0 - measure.mmOf(imp.bleed) - gap;
            const hi_x = grid.x1 + measure.mmOf(imp.bleed) + gap;
            for (ys.items) |y| {
                if (lo_x > measure.mmOf(m)) try out.append(a, .{ .p0 = .{ .x = measure.mmOf(m), .y = y }, .p1 = .{ .x = lo_x, .y = y } });
                if (hi_x < size.x - measure.mmOf(m)) try out.append(a, .{ .p0 = .{ .x = hi_x, .y = y }, .p1 = .{ .x = size.x - measure.mmOf(m), .y = y } });
            }
        },
        .scissors => {
            // At each corner, each edge's line carried out past the bleed
            // across the lane to the next piece's bleed (or 5 mm out past
            // the grid, within the printable area).
            const lane_end = imp.gutterFor() - measure.mmOf(imp.bleed) - gap;
            for (cells) |c| {
                const b = c.box;
                const d0 = measure.mmOf(imp.bleed) + gap;
                inline for (.{ b.x0, b.x1 }) |x| {
                    const up_len = if (b.y1 >= grid.y1 - 1e-9) @min(5, size.y - measure.mmOf(m) - b.y1) else lane_end;
                    const dn_len = if (b.y0 <= grid.y0 + 1e-9) @min(5, b.y0 - measure.mmOf(m)) else lane_end;
                    if (up_len > d0) try out.append(a, .{ .p0 = .{ .x = x, .y = b.y1 + d0 }, .p1 = .{ .x = x, .y = b.y1 + up_len } });
                    if (dn_len > d0) try out.append(a, .{ .p0 = .{ .x = x, .y = b.y0 - d0 }, .p1 = .{ .x = x, .y = b.y0 - dn_len } });
                }
                inline for (.{ b.y0, b.y1 }) |y| {
                    const rt_len = if (b.x1 >= grid.x1 - 1e-9) @min(5, size.x - measure.mmOf(m) - b.x1) else lane_end;
                    const lf_len = if (b.x0 <= grid.x0 + 1e-9) @min(5, b.x0 - measure.mmOf(m)) else lane_end;
                    if (rt_len > d0) try out.append(a, .{ .p0 = .{ .x = b.x1 + d0, .y = y }, .p1 = .{ .x = b.x1 + rt_len, .y = y } });
                    if (lf_len > d0) try out.append(a, .{ .p0 = .{ .x = b.x0 - d0, .y = y }, .p1 = .{ .x = b.x0 - lf_len, .y = y } });
                }
            }
        },
    }
    return out.items;
}

fn addUnique(a: Allocator, list: *std.ArrayList(f64), v: f64) Allocator.Error!void {
    for (list.items) |x| if (@abs(x - v) < 1e-6) return;
    try list.append(a, v);
}

/// A cutter's registration marks round the grid (its bleed included):
/// three corners, the fourth left empty so the sheet's way round is plain.
fn regMarks(a: Allocator, grid: Box, bleed: f64) Allocator.Error![]const Point {
    const d = mark_clear + mark_size / 2;
    const b: Box = .{ .x0 = grid.x0 - bleed, .x1 = grid.x1 + bleed, .y0 = grid.y0 - bleed, .y1 = grid.y1 + bleed };
    return a.dupe(Point, &.{ .{ .x = b.x0 - d + mark_size / 2, .y = b.y1 + d - mark_size / 2 }, .{ .x = b.x1 + d - mark_size / 2, .y = b.y1 + d - mark_size / 2 }, .{ .x = b.x0 - d + mark_size / 2, .y = b.y0 - d + mark_size / 2 } });
}

/// Pieces' cells' boxes with their bleed, for clipping what is printed:
/// for a guillotine, bleed only on the grid's outside (inside, pieces
/// meet at the cut).
pub fn printBox(imp: Imposition, c: Box, grid: Box) Box {
    const bl = imp.bleed;
    if (imp.method != .guillotine) return .{ .x0 = c.x0 - bl, .x1 = c.x1 + bl, .y0 = c.y0 - bl, .y1 = c.y1 + bl };
    const e = 1e-6;
    return .{
        .x0 = if (c.x0 <= grid.x0 + e) c.x0 - bl else c.x0,
        .x1 = if (c.x1 >= grid.x1 - e) c.x1 + bl else c.x1,
        .y0 = if (c.y0 <= grid.y0 + e) c.y0 - bl else c.y0,
        .y1 = if (c.y1 >= grid.y1 - e) c.y1 + bl else c.y1,
    };
}

const testing = std.testing;

fn cards(a: Allocator, n: usize, w: f64, h: f64) ![]Piece {
    const out = try a.alloc(Piece, n);
    for (out, 0..) |*p, i| p.* = .{ .tile = @enumFromInt(i + 1), .w = w, .h = h };
    return out;
}

test "imposition: poker cards on Letter, nine to a sheet by guillotine, six with scissors' gutters" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = try cards(a, 20, 63, 88);
    const g = try layout(a, .{ .method = .guillotine }, deck);
    try testing.expectEqual(3, g.sheets.len);
    try testing.expectEqual(9, g.sheets[0].cells.len);
    try testing.expectEqual(2, g.sheets[2].cells.len);
    // Shared cuts: neighbours meet.
    try testing.expectApproxEqAbs(g.sheets[0].cells[0].box.x1, g.sheets[0].cells[1].box.x0, 1e-9);
    // Cut lines only in the printable margins, never over a piece.
    for (g.sheets[0].lines) |l| for (g.sheets[0].cells) |c| {
        const mid: Point = .{ .x = (l.p0.x + l.p1.x) / 2, .y = (l.p0.y + l.p1.y) / 2 };
        try testing.expect(!(mid.x > c.box.x0 and mid.x < c.box.x1 and mid.y > c.box.y0 and mid.y < c.box.y1));
    };
    try testing.expect(g.sheets[0].lines.len > 0);
    const s = try layout(a, .{ .method = .scissors }, deck);
    try testing.expectEqual(6, s.sheets[0].cells.len);
    try testing.expectEqual(0, s.sheets[0].cells[0].turn);
    // Gutters: twice the bleed and a lane.
    try testing.expectApproxEqAbs(6, s.sheets[0].cells[1].box.x0 - s.sheets[0].cells[0].box.x1, 1e-9);
    // Everything inside the printable area.
    for (s.sheets) |sh| for (sh.cells) |c| {
        try testing.expect(c.box.x0 - 1.5 >= 5 - 1e-9 and c.box.y0 - 1.5 >= 5 - 1e-9);
        try testing.expect(c.box.x1 + 1.5 <= 215.9 - 5 + 1e-9 and c.box.y1 + 1.5 <= 279.4 - 5 + 1e-9);
    };
}

test "imposition: turning fits more; a piece too big is skipped; a new size starts a sheet" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 90 × 40 on A4 portrait by guillotine: upright 2 across, 6 down;
    // turned, 4 across, 2 down. Upright fits more.
    var pieces = try cards(a, 3, 90, 40);
    const r = try layout(a, .{ .media = manufacture.media_sizes[4], .method = .guillotine }, pieces);
    try testing.expectEqual(0, r.sheets[0].cells[0].turn);
    pieces = try cards(a, 2, 100, 140);
    // 100 × 140 on A4 portrait: upright 1 across, 2 down; turned the
    // same count: upright kept, one sheet.
    const t = try layout(a, .{ .media = manufacture.media_sizes[4], .method = .guillotine }, pieces);
    try testing.expectEqual(1, t.sheets.len);
    // A piece bigger than any sheet.
    const big = try cards(a, 1, 400, 400);
    const b = try layout(a, .{}, big);
    try testing.expectEqual(0, b.sheets.len);
    try testing.expectEqual(1, b.skipped.len);
    // Two sizes: two sheets.
    var mixed = try cards(a, 4, 63, 88);
    mixed[2].w = 44;
    mixed[2].h = 68;
    mixed[3].w = 44;
    mixed[3].h = 68;
    const mx = try layout(a, .{}, mixed);
    try testing.expectEqual(2, mx.sheets.len);
    // A landscape strip turns to fit.
    const strip = try cards(a, 1, 250, 30);
    const st = try layout(a, .{}, strip);
    try testing.expectEqual(90, st.sheets[0].cells[0].turn);
}

test "imposition: each back lies behind its front, long edge and short edge, with an offset" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = try cards(a, 6, 63, 88);
    const l = try layout(a, .{ .backs = .long_edge }, deck);
    const sh = l.sheets[0];
    // Portrait, long edge: mirrored across x; top-left front's back at
    // top right.
    try testing.expectApproxEqAbs(215.9 - sh.cells[0].box.x1, sh.backs[0].box.x0, 1e-9);
    try testing.expectApproxEqAbs(sh.cells[0].box.y1, sh.backs[0].box.y1, 1e-9);
    try testing.expectEqual(0, sh.backs[0].turn);
    const s = try layout(a, .{ .backs = .short_edge, .back_offset = .{ .x = 0.5, .y = -1 } }, deck);
    const ss = s.sheets[0];
    try testing.expectApproxEqAbs(279.4 - ss.cells[0].box.y1 + 1, ss.backs[0].box.y0, 1e-9);
    try testing.expectApproxEqAbs(ss.cells[0].box.x0 - 0.5, ss.backs[0].box.x0, 1e-9);
    try testing.expectEqual(180, ss.backs[0].turn);
    // A cutter's sheet has three registration marks and no lines.
    const c = try layout(a, .{ .method = .cutter }, deck);
    try testing.expectEqual(3, c.sheets[0].marks.len);
    try testing.expectEqual(0, c.sheets[0].lines.len);
}

test "imposition: a 500 mm board tiled on Letter, split at its folds first" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Whole: 3 across, 2 down (205.9 less 10 overlap: 195.9 a step
    // across; 269.4 less 10 down).
    const whole = try tilePanels(a, .{ .bleed = measure.mm(0), .turn = false }, &.{.{ .w = 500, .h = 500, .leaves = &.{} }});
    try testing.expectEqual(6, whole.sheets.len);
    const t0 = whole.sheets[0].tile.?;
    try testing.expectEqual(3, t0.cols);
    try testing.expectApproxEqAbs(500.0 / 3.0 + 10, t0.print.width(), 1e-9);
    // The last column reaches nothing on; the bottom row nothing down.
    const t8 = whole.sheets[5].tile.?;
    try testing.expectApproxEqAbs(500.0 / 3.0, t8.print.width(), 1e-9);
    try testing.expectApproxEqAbs(0, t8.print.y0, 1e-9);
    // Every tile inside the usable area.
    const area = usable(.{ .bleed = measure.mm(0) });
    for (whole.sheets) |sh| try testing.expect(sh.tile.?.at.x0 >= area.x0 - 1e-9 and sh.tile.?.at.x1 <= area.x1 + 1e-9 and sh.tile.?.at.y0 >= area.y0 - 1e-9 and sh.tile.?.at.y1 <= area.y1 + 1e-9);
    // Quad-folded with a 4 mm gap: four leaves of 248, each 2 x 1 or
    // 1 x 2: two tiles a leaf, eight in all.
    const leaves = try model.leavesOf(a, try model.Fold.preset(a, .quad, 500, 500, 4), 500, 500);
    try testing.expectEqual(4, leaves.len);
    try testing.expectApproxEqAbs(248, leaves[0].width(), 1e-9);
    const quad = try tilePanels(a, .{ .bleed = measure.mm(0) }, &.{.{ .w = 500, .h = 500, .leaves = leaves }});
    try testing.expectEqual(8, quad.sheets.len);
    // A butt join: no overlap, the same count or fewer.
    const butt = try tilePanels(a, .{ .bleed = measure.mm(0), .join = .butt, .turn = false }, &.{.{ .w = 500, .h = 500, .leaves = &.{} }});
    try testing.expectEqual(6, butt.sheets.len);
    try testing.expectApproxEqAbs(500.0 / 3.0, butt.sheets[0].tile.?.print.width(), 1e-9);
}

test "a booklet: saddle-stitched pages paired for the fold, padded, creep toward the fold; cut and stack in reading halves" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var imp: Imposition = .{ .media = .{ .name = "A4", .w = measure.mm(210), .h = measure.mm(297), .margin = measure.mm(0) }, .landscape = true, .paper = measure.mm(0.1) };
    // Ten A5 pages: twelve with two blanks, three sheets.
    const sheets = (try booklet(a, imp, 148, 210, 10)).?;
    try std.testing.expectEqual(3, sheets.len);
    // Outer sheet: 12 (a blank) and 1; back 2 and 11 (a blank).
    try std.testing.expectEqual(null, sheets[0].pages[0].page);
    try std.testing.expectEqual(0, sheets[0].pages[1].page.?);
    try std.testing.expectEqual(1, sheets[0].back_pages[0].page.?);
    try std.testing.expectEqual(null, sheets[0].back_pages[1].page);
    // Centre sheet: 8 and 5, back 6 and 7; moved 0.2 toward the fold.
    try std.testing.expectEqual(7, sheets[2].pages[0].page.?);
    try std.testing.expectEqual(4, sheets[2].pages[1].page.?);
    try std.testing.expectEqual(5, sheets[2].back_pages[0].page.?);
    try std.testing.expectApproxEqAbs(sheets[0].pages[0].at.x0 + 0.2, sheets[2].pages[0].at.x0, 1e-9);
    try std.testing.expectApproxEqAbs(sheets[0].pages[1].at.x0 - 0.2, sheets[2].pages[1].at.x0, 1e-9);
    // Cut and stack, eight pages: fronts 1|5, 3|7; backs 6|2, 8|4.
    imp.binding = .cut_and_stack;
    const cs = (try booklet(a, imp, 148, 210, 8)).?;
    try std.testing.expectEqual(2, cs.len);
    try std.testing.expectEqual(0, cs[0].pages[0].page.?);
    try std.testing.expectEqual(4, cs[0].pages[1].page.?);
    try std.testing.expectEqual(5, cs[0].back_pages[0].page.?);
    try std.testing.expectEqual(3, cs[1].back_pages[1].page.?);
    // Too big for the sheet.
    try std.testing.expect((try booklet(a, imp, 210, 297, 4)) == null);
}
