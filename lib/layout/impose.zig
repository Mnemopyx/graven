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
};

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
    var inset = imp.media.margin + imp.bleed;
    if (imp.method == .cutter) inset = @max(inset, imp.media.margin + mark_clear + mark_size);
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
                .marks = if (imp.method == .cutter) try regMarks(a, grid, imp.bleed) else &.{},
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
            const lo_y = grid.y0 - imp.bleed - gap;
            const hi_y = grid.y1 + imp.bleed + gap;
            for (xs.items) |x| {
                if (lo_y > m) try out.append(a, .{ .p0 = .{ .x = x, .y = m }, .p1 = .{ .x = x, .y = lo_y } });
                if (hi_y < size.y - m) try out.append(a, .{ .p0 = .{ .x = x, .y = hi_y }, .p1 = .{ .x = x, .y = size.y - m } });
            }
            const lo_x = grid.x0 - imp.bleed - gap;
            const hi_x = grid.x1 + imp.bleed + gap;
            for (ys.items) |y| {
                if (lo_x > m) try out.append(a, .{ .p0 = .{ .x = m, .y = y }, .p1 = .{ .x = lo_x, .y = y } });
                if (hi_x < size.x - m) try out.append(a, .{ .p0 = .{ .x = hi_x, .y = y }, .p1 = .{ .x = size.x - m, .y = y } });
            }
        },
        .scissors => {
            // At each corner, each edge's line carried out past the bleed
            // across the lane to the next piece's bleed (or 5 mm out past
            // the grid, within the printable area).
            const lane_end = imp.gutterFor() - imp.bleed - gap;
            for (cells) |c| {
                const b = c.box;
                const d0 = imp.bleed + gap;
                inline for (.{ b.x0, b.x1 }) |x| {
                    const up_len = if (b.y1 >= grid.y1 - 1e-9) @min(5, size.y - m - b.y1) else lane_end;
                    const dn_len = if (b.y0 <= grid.y0 + 1e-9) @min(5, b.y0 - m) else lane_end;
                    if (up_len > d0) try out.append(a, .{ .p0 = .{ .x = x, .y = b.y1 + d0 }, .p1 = .{ .x = x, .y = b.y1 + up_len } });
                    if (dn_len > d0) try out.append(a, .{ .p0 = .{ .x = x, .y = b.y0 - d0 }, .p1 = .{ .x = x, .y = b.y0 - dn_len } });
                }
                inline for (.{ b.y0, b.y1 }) |y| {
                    const rt_len = if (b.x1 >= grid.x1 - 1e-9) @min(5, size.x - m - b.x1) else lane_end;
                    const lf_len = if (b.x0 <= grid.x0 + 1e-9) @min(5, b.x0 - m) else lane_end;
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
