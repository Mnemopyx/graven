//! What a manufacturing plan writes. Each plan writes its own output, part
//! by part, from the same steps its views and checks are made from
//! (`fab.madeBy`), so the files are the plan as shown:
//!
//! - a part's print: what the plan's FDM operations make of it, one 3MF
//!   (one object a colour, in the colours the plan gives, curves within
//!   the plan's tolerance), and the same as slabs for STEP through OCCT;
//! - each operation that cuts or engraves a part: one SVG, the part's
//!   frame to scale (mm), every file of a part on the same page so they
//!   register: a cutter's paths as hairlines, an engraving's areas filled.
//!
//! A panel's content is already clipped to its outline in `fab`'s steps.

const std = @import("std");
const font = @import("graven_font");
const geom = @import("graven_geom");
const model = @import("model.zig");
const place = @import("place.zig");
const fab = @import("fab.zig");
const threemf = @import("threemf.zig");
const output = @import("output.zig");
const manufacture = model.manufacture;
const Allocator = std.mem.Allocator;

pub const File = struct {
    /// Its name in the plan's folder.
    name: []const u8,
    data: []const u8,
    /// The operation it is for (an SVG); null for the part's print.
    op: ?usize = null,
};

pub const PartOutput = struct {
    files: []const File,
    /// What the FDM operations print, as slabs (for STEP through OCCT);
    /// empty when none prints this part.
    printed: []const fab.Slab = &.{},
    /// The print's file name without its extension (".3mf", ".step").
    print_stem: []const u8 = "",
};

/// A cutter's line colour and width (mm): a hairline, as laser software
/// reads a vector cut.
pub const cut_stroke = "#ff0000";
pub const cut_width = 0.01;

/// Part `panel` of plan `mp` as `placed` lays it out (`faces`: the faces
/// its labels were set in): its files. Allocated from `a` (an arena).
pub fn part(a: Allocator, m: *const model.Model, mp: manufacture.Plan, panel: usize, placed: *const place.Placed, faces: []const *font.Face) !PartOutput {
    const pn = m.panels.items[panel];
    if (mp.part(pn.id) == null) return .{ .files = &.{} };
    const name = try safe(a, pn.name);
    var files: std.ArrayList(File) = .empty;
    const n = mp.operations.len;
    var printing = try a.alloc(bool, n);
    var any_print = false;
    for (mp.operations, 0..) |op, k| {
        const kind = if (m.profileById(op.process)) |pr| pr.kind() else null;
        printing[k] = kind == .fdm and mp.touches(k, pn.id);
        if (printing[k]) any_print = true;
    }
    var out: PartOutput = .{ .files = &.{} };
    if (any_print) {
        const steps = try fab.madeBy(a, m, mp, printing, panel, placed, faces);
        const slabs = try fab.slabs(a, steps);
        const ps = try threemf.orient(a, try threemf.parts(a, slabs, mp.tolerance, .colours), .bottom);
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s}.3mf", .{name}), .data = try threemf.package(a, pn.name, ps) });
        out.printed = slabs;
        out.print_stem = name;
    }
    // The page every drawing of the part shares: its outline's box, and
    // round it the marks that register a print to the cutter.
    const box = (try fab.edgeOf(a, m, panel, placed)).bounds();
    const marks = try registrationMarks(a, box, marksFor(m, mp, pn.id));
    var page = box;
    for (marks) |mk| page = page.join(.{ .x0 = mk.at.x - mk.size, .y0 = mk.at.y - mk.size, .x1 = mk.at.x + mk.size, .y1 = mk.at.y + mk.size });
    page = .{ .x0 = page.x0 - 1, .y0 = page.y0 - 1, .x1 = page.x1 + 1, .y1 = page.y1 + 1 };
    const only = try a.alloc(bool, n);
    for (mp.operations, 0..) |op, k| {
        if (printing[k] or !mp.touches(k, pn.id)) continue;
        const kind = (m.profileById(op.process) orelse continue).kind();
        const file_name = try std.fmt.allocPrint(a, "{s} {d} {s}.svg", .{ name, k + 1, try safe(a, op.name) });
        if (kind == .print) {
            const data = try output.printSvg(a, placed, faces, page, marks, m.image_files.items, "#1d1d1b");
            try files.append(a, .{ .name = file_name, .data = data, .op = k });
            continue;
        }
        @memset(only, false);
        only[k] = true;
        const steps = try fab.madeBy(a, m, mp, only, panel, placed, faces);
        // Each layer's pieces once (an inlay is two steps over the same).
        var pieces: std.ArrayList(geom.Outline) = .empty;
        var last: ?usize = null;
        for (steps) |st| {
            if (last == st.layer) continue;
            last = st.layer;
            try pieces.appendSlice(a, st.pieces);
        }
        const data = if (kind.cuts() and (marks.len > 0 or op.tabs.per_piece > 0)) blk: {
            const paths = try cutPaths(a, pieces.items, op.tabs, mp.tolerance);
            var runs: std.ArrayList([]const geom.Point) = .empty;
            var closed: std.ArrayList(bool) = .empty;
            for (paths) |cp| try cp.runs(a, &runs, &closed);
            break :blk try output.cutSvg(a, runs.items, closed.items, page, marks, cut_stroke, cut_width);
        } else if (marks.len > 0)
            try output.svg(a, pieces.items, page, .{ .margin = 0 })
        else
            try output.svg(a, pieces.items, box, if (kind.cuts()) .{ .stroke = cut_stroke, .stroke_width = cut_width } else .{});
        try files.append(a, .{ .name = file_name, .data = data, .op = k });
    }
    // A folding board (plan 8): its leaves to cut from board stock, and
    // its wrap, printed and cut.
    if (mp.part(pn.id).?.leaves and pn.folds.len > 0) {
        const bf = try boardParts(a, pn, mp.part(pn.id).?.wrap);
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s} leaves.svg", .{name}), .data = try output.cutSvg(a, bf.leaves, bf.leaves_closed, bf.page, &.{}, cut_stroke, cut_width) });
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s} wrap cut.svg", .{name}), .data = try output.cutSvg(a, &.{bf.wrap}, &.{true}, bf.page, &.{}, cut_stroke, cut_width) });
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s} wrap print.svg", .{name}), .data = try output.printSvg(a, placed, faces, bf.page, &.{}, m.image_files.items, "#1d1d1b") });
    }
    out.files = files.items;
    return out;
}

/// The board stock's thickness its wrap's corners are mitred for, mm.
pub const board_thickness = 2.0;

/// A folding board's parts (plan 8): its leaves (rectangles between its
/// folds, where they are on the panel), and its wrap's outline (the panel
/// grown by `wrap` mm, the corners mitred so the paper folds over the
/// board's corners), on a page round the wrap, panel frame.
pub fn boardParts(a: Allocator, pn: model.Panel, wrap: f64) Allocator.Error!struct { leaves: []const []const geom.Point, leaves_closed: []const bool, wrap: []const geom.Point, page: geom.Box } {
    const leaves = try model.leavesOf(a, pn.folds, pn.w, pn.h);
    const runs = try a.alloc([]const geom.Point, leaves.len);
    const closed = try a.alloc(bool, leaves.len);
    for (leaves, runs, closed) |b, *r, *c| {
        r.* = try a.dupe(geom.Point, &.{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } });
        c.* = true;
    }
    const w = @max(wrap, 2 * board_thickness + 1);
    const k = w - 2 * board_thickness;
    const x0 = -w;
    const y0 = -w;
    const x1 = pn.w + w;
    const y1 = pn.h + w;
    const outline = try a.dupe(geom.Point, &.{
        .{ .x = x0 + k, .y = y0 },         .{ .x = x1 - k, .y = y0 },
        .{ .x = x1, .y = y0 + k },         .{ .x = x1, .y = y1 - k },
        .{ .x = x1 - k, .y = y1 },         .{ .x = x0 + k, .y = y1 },
        .{ .x = x0, .y = y1 - k },         .{ .x = x0, .y = y0 + k },
    });
    return .{ .leaves = runs, .leaves_closed = closed, .wrap = outline, .page = .{ .x0 = x0 - 2, .y0 = y0 - 2, .x1 = x1 + 2, .y1 = y1 + 2 } };
}

test "a folding board's parts: four leaves less the hinges, the wrap round them mitred" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const folds = try model.Fold.preset(a, .quad, 500, 500, 4);
    const bp = try boardParts(a, .{ .name = "Board", .w = 500, .h = 500, .folds = folds }, 18);
    try std.testing.expectEqual(4, bp.leaves.len);
    // The top-left leaf: 248 square, at the top left.
    try std.testing.expectApproxEqAbs(0, bp.leaves[0][0].x, 1e-9);
    try std.testing.expectApproxEqAbs(252, bp.leaves[0][0].y, 1e-9);
    try std.testing.expectApproxEqAbs(248, bp.leaves[0][1].x, 1e-9);
    try std.testing.expectEqual(8, bp.wrap.len);
    try std.testing.expectApproxEqAbs(-18, bp.wrap[0].y, 1e-9);
    try std.testing.expectApproxEqAbs(-18 + 14, bp.wrap[0].x, 1e-9);
}

/// The marks plan `mp` registers part `panel`'s print to its cutter by:
/// corner marks when the plan prints the part and then cuts it, else none.
/// (A cutter's profile may give its own scheme later.)
pub fn marksFor(m: *const model.Model, mp: manufacture.Plan, panel: model.ObjectId) manufacture.MarkScheme {
    var prints = false;
    var cuts = false;
    for (mp.operations, 0..) |op, k| {
        if (!mp.touches(k, panel)) continue;
        const kind = (m.profileById(op.process) orelse continue).kind();
        if (kind == .print) prints = true;
        if (kind.cuts()) cuts = true;
    }
    return if (prints and cuts) .{} else .{ .kind = .none };
}

/// Marks round box `box` by `scheme`: for corner marks, three corners
/// (top left, top right, bottom left) `clear` outside it, the fourth left
/// empty so the sheet's way round cannot be mistaken.
pub fn registrationMarks(a: Allocator, box: geom.Box, scheme: manufacture.MarkScheme) ![]const output.Mark {
    if (scheme.kind == .none or box.isEmpty()) return &.{};
    const d = scheme.clear + scheme.size / 2;
    const ms = try a.alloc(output.Mark, 3);
    ms[0] = .{ .at = .{ .x = box.x0 - d, .y = box.y1 + d }, .size = scheme.size };
    ms[1] = .{ .at = .{ .x = box.x1 + d, .y = box.y1 + d }, .size = scheme.size };
    ms[2] = .{ .at = .{ .x = box.x0 - d, .y = box.y0 - d }, .size = scheme.size };
    return ms;
}

/// A tab on a cut path: where it is (its middle), how far along the path
/// from its start, mm, and how wide.
pub const Tab = struct { at: geom.Point, along: f64, width: f64 };

/// A path a cutter follows: its points (mm), closed or not, and the tabs
/// left uncut on it (data for a toolpath stage, as well as breaks in the
/// cut's file: `runs`).
pub const CutPath = struct {
    pts: []const geom.Point,
    closed: bool,
    tabs: []const Tab = &.{},

    /// The runs actually cut: the path broken at its tabs (closed runs
    /// marked so), into `runs` and `closed`.
    pub fn runs(cp: CutPath, a: Allocator, out: *std.ArrayList([]const geom.Point), closed: *std.ArrayList(bool)) !void {
        if (cp.tabs.len == 0 or !cp.closed) {
            try out.append(a, cp.pts);
            try closed.append(a, cp.closed);
            return;
        }
        const total = length(cp.pts, true);
        // From the end of each tab to the start of the next.
        for (cp.tabs, 0..) |t, i| {
            const nx = cp.tabs[(i + 1) % cp.tabs.len];
            const from = t.along + t.width / 2;
            var to = nx.along - nx.width / 2;
            if (to <= from) to += total;
            try out.append(a, try between(a, cp.pts, total, from, to));
            try closed.append(a, false);
        }
    }
};

fn length(pts: []const geom.Point, closed: bool) f64 {
    var l: f64 = 0;
    const n = pts.len;
    if (n < 2) return 0;
    const segs = if (closed) n else n - 1;
    for (0..segs) |i| {
        const p = pts[i];
        const q = pts[(i + 1) % n];
        l += std.math.hypot(q.x - p.x, q.y - p.y);
    }
    return l;
}

/// The point `s` mm along closed polyline `pts` (wrapping round).
fn pointAlong(pts: []const geom.Point, total: f64, s0: f64) geom.Point {
    var s = @mod(s0, total);
    const n = pts.len;
    for (0..n) |i| {
        const p = pts[i];
        const q = pts[(i + 1) % n];
        const l = std.math.hypot(q.x - p.x, q.y - p.y);
        if (s <= l and l > 0) return .{ .x = p.x + (q.x - p.x) * s / l, .y = p.y + (q.y - p.y) * s / l };
        s -= l;
    }
    return pts[0];
}

/// The run of closed polyline `pts` from `from` to `to` mm along it
/// (`to` may pass its start once).
fn between(a: Allocator, pts: []const geom.Point, total: f64, from: f64, to: f64) ![]const geom.Point {
    var out: std.ArrayList(geom.Point) = .empty;
    try out.append(a, pointAlong(pts, total, from));
    // Every corner strictly between, in order, over two laps.
    for (0..2) |lap| {
        var d: f64 = @as(f64, @floatFromInt(lap)) * total;
        for (pts, 0..) |p, i| {
            if (d > from and d < to) try out.append(a, p);
            const q = pts[(i + 1) % pts.len];
            d += std.math.hypot(q.x - p.x, q.y - p.y);
        }
    }
    try out.append(a, pointAlong(pts, total, to));
    return out.items;
}

/// The paths cutting `pieces` (each contour one path, curves within
/// `tol`), with `tabs` tabs spaced evenly round each closed one, the
/// first half its first side along (on a polygon, tabs at sides' middles
/// rather than at corners).
pub fn cutPaths(a: Allocator, pieces: []const geom.Outline, tabs: manufacture.Tabs, tol: f64) ![]const CutPath {
    var out: std.ArrayList(CutPath) = .empty;
    for (pieces) |o| for (o.contours) |c| {
        if (c.segments.len == 0) continue;
        const pts = try geom.grow.flatten(a, c, tol);
        if (pts.len < 2) continue;
        var cp: CutPath = .{ .pts = pts, .closed = true };
        const total = length(pts, true);
        if (tabs.per_piece > 0 and tabs.width > 0 and total > 2 * tabs.width * @as(f64, @floatFromInt(tabs.per_piece))) {
            const ts = try a.alloc(Tab, tabs.per_piece);
            const first = std.math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y) / 2;
            for (ts, 0..) |*t, k| {
                const along = @mod(first + @as(f64, @floatFromInt(k)) * total / @as(f64, @floatFromInt(tabs.per_piece)), total);
                t.* = .{ .at = pointAlong(pts, total, along), .along = along, .width = tabs.width };
            }
            std.mem.sort(Tab, ts, {}, struct {
                fn lt(_: void, x: Tab, y: Tab) bool {
                    return x.along < y.along;
                }
            }.lt);
            cp.tabs = ts;
        }
        try out.append(a, cp);
    };
    return out.items;
}

/// `s` fit for a file name: path separators and the characters Windows
/// refuses made dashes.
pub fn safe(a: Allocator, s: []const u8) ![]const u8 {
    const c = try a.dupe(u8, s);
    for (c) |*ch| switch (ch.*) {
        '/', '\\', ':', '*', '?', '"', '<', '>', '|' => ch.* = '-',
        else => {},
    };
    return if (c.len == 0) "part" else c;
}

/// The folder a project's exports go to, in the project's folder.
pub const exports_dir = "exports";

/// The folder plan `mp` of a document at `doc_path` writes to, named for
/// it and the plan ("hp15c Plan1"): in `project_dir`'s exports/ folder when
/// the document is in a project, else beside the document; for an
/// untitled document, the plan's name there or in the working folder.
pub fn folder(a: Allocator, doc_path: ?[]const u8, project_dir: ?[]const u8, mp: manufacture.Plan) ![]const u8 {
    const plan_name = try safe(a, mp.name);
    const fp = doc_path orelse return if (project_dir) |p| try std.fs.path.join(a, &.{ p, exports_dir, plan_name }) else plan_name;
    // In a project, its exports/ folder (the owner, 2026-12-04); else
    // beside the document.
    const dir = if (project_dir) |p| try std.fs.path.join(a, &.{ p, exports_dir }) else std.fs.path.dirname(fp) orelse "";
    const base = std.fs.path.basename(fp);
    const stem = base[0 .. base.len - std.fs.path.extension(base).len];
    const leaf = try std.fmt.allocPrint(a, "{s} {s}", .{ stem, plan_name });
    return if (dir.len > 0) try std.fs.path.join(a, &.{ dir, leaf }) else leaf;
}

// Imposition (plan 5) ---------------------------------------------------------

const impose = @import("impose.zig");

/// A print operation's imposition worked out: its pieces (the tiles its
/// build sheets made, in their rows' order) where they are placed, and
/// its sheets.
pub const Imposed = struct {
    imp: manufacture.Imposition,
    pieces: []const impose.Piece,
    /// Each piece's placement: the solve it is in, and its tile and back
    /// there (indices into `tiles` and `backs`).
    from: []const struct { placed: *const place.Placed, tile: usize, back: ?usize },
    sheets: []const impose.Sheet,
    skipped: []const usize,
    /// Each of `imp.panels`'s solve (plan 8), when it has one, and its
    /// panel's index; those too big for any sheet (`imp.panels` indices).
    panel_placed: []const ?*const place.Placed = &.{},
    skipped_panels: []const usize = &.{},
};

/// The pieces `imp` lays out, found in `placeds` (every workspace's and
/// panel's solve), and its sheets.
pub fn imposed(a: Allocator, m: *const model.Model, imp: manufacture.Imposition, placeds: []const *const place.Placed, panel_placeds: []const ?*const place.Placed) Allocator.Error!Imposed {
    const From = @typeInfo(@FieldType(Imposed, "from")).pointer.child;
    const Found = struct { sheet: usize, row: usize, copy: u32, piece: impose.Piece, from: From };
    var found: std.ArrayList(Found) = .empty;
    for (placeds) |pl| for (pl.tiles, 0..) |pt, ti| {
        if (pt.spacer or pt.grid != null) continue;
        const made = m.tileConst(pt.id).made orelse continue;
        const sk = for (imp.sheets, 0..) |sid, k| {
            if (sid == made.sheet) break k;
        } else continue;
        const si = m.sheetIndex(made.sheet) orelse continue;
        const row = for (m.sheets.items[si].rows.items, 0..) |r, k| {
            if (r.id == made.row) break k;
        } else continue;
        const back: ?usize = for (pl.backs, 0..) |b, k| {
            if (b.id == pt.id) break k;
        } else null;
        try found.append(a, .{ .sheet = sk, .row = row, .copy = made.copy, .piece = .{ .tile = pt.id, .w = pt.body.width(), .h = pt.body.height() }, .from = .{ .placed = pl, .tile = ti, .back = back } });
    };
    std.mem.sort(Found, found.items, {}, struct {
        fn lt(_: void, x: Found, y: Found) bool {
            if (x.sheet != y.sheet) return x.sheet < y.sheet;
            if (x.row != y.row) return x.row < y.row;
            return x.copy < y.copy;
        }
    }.lt);
    const pieces = try a.alloc(impose.Piece, found.items.len);
    const from = try a.alloc(From, found.items.len);
    for (found.items, pieces, from) |f, *p, *fr| {
        p.* = f.piece;
        fr.* = f.from;
    }
    const got = try impose.layout(a, imp, pieces);
    // Panels printed whole (plan 8): tiled, split at their folds first.
    const pp = try a.alloc(?*const place.Placed, imp.panels.len);
    var whole: std.ArrayList(impose.PanelPiece) = .empty;
    for (imp.panels, pp) |id, *slot| {
        slot.* = null;
        const pi = m.panelIndex(id) orelse {
            try whole.append(a, .{ .w = 0, .h = 0, .leaves = &.{} });
            continue;
        };
        if (pi < panel_placeds.len) slot.* = panel_placeds[pi];
        const p = m.panels.items[pi];
        try whole.append(a, .{ .w = p.w, .h = p.h, .leaves = try model.leavesOf(a, p.folds, p.w, p.h), .name = p.name });
    }
    const tiled = try impose.tilePanels(a, imp, whole.items);
    const all = try a.alloc(impose.Sheet, got.sheets.len + tiled.sheets.len);
    @memcpy(all[0..got.sheets.len], got.sheets);
    @memcpy(all[got.sheets.len..], tiled.sheets);
    return .{ .imp = imp, .pieces = pieces, .from = from, .sheets = all, .skipped = got.skipped, .panel_placed = pp, .skipped_panels = tiled.skipped };
}

/// Tile `t` of a panel as printed on its sheet: the panel's pieces, art
/// and rules clipped exactly to what the tile prints, and its text, moved
/// onto the sheet; the text is clipped as it is printed (`Placed.clip`).
fn tileSide(a: Allocator, pl: *const place.Placed, t: impose.PanelTile, arts: *std.ArrayList(place.PlacedArt), labels: *std.ArrayList(place.PlacedLabel)) Allocator.Error!void {
    const art_ = @import("art.zig");
    const map = impose.tileMap(t);
    const area = try @import("workarea.zig").boxOutline(a, t.print);
    var shapes: std.ArrayList(art_.Shape) = .empty;
    for (pl.tiles) |pt| {
        if (pt.spacer or pt.grid == .hole) continue;
        try shapes.appendSlice(a, pt.shapes);
    }
    for (pl.art) |pa| if (!pa.cutout) try shapes.appendSlice(a, pa.shapes);
    for (pl.rules) |r| try shapes.appendSlice(a, r.shapes);
    const kept = try place.clipShapes(a, shapes.items, area);
    try arts.append(a, .{ .index = 0, .box = t.at, .shapes = try art_.transformShapes(a, kept, map) });
    for (pl.labels) |l| {
        if (l.box.x1 < t.print.x0 or l.box.x0 > t.print.x1 or l.box.y1 < t.print.y0 or l.box.y0 > t.print.y1) continue;
        try labels.append(a, mapLabel(l, map));
    }
}

/// Label `l` moved by `map`.
fn mapLabel(l: place.PlacedLabel, map: geom.Affine) place.PlacedLabel {
    var n = l;
    const lin = l.lin;
    n.lin = .{ .a = map.a * lin.a + map.c * lin.b, .b = map.b * lin.a + map.d * lin.b, .c = map.a * lin.c + map.c * lin.d, .d = map.b * lin.c + map.d * lin.d, .e = 0, .f = 0 };
    n.origin = map.apply(l.origin);
    n.unmapped = null;
    var bx: geom.Box = .empty;
    for ([_]geom.Point{ .{ .x = l.box.x0, .y = l.box.y0 }, .{ .x = l.box.x1, .y = l.box.y0 }, .{ .x = l.box.x0, .y = l.box.y1 }, .{ .x = l.box.x1, .y = l.box.y1 } }) |q| bx = bx.addPoint(map.apply(q));
    n.box = bx;
    return n;
}

/// The map taking box `from` (a piece in its design) onto `to` (its cell
/// on a sheet), turned `turn` degrees about its centre.
pub fn cellMap(from: geom.Box, to: geom.Box, turn: f64) geom.Affine {
    const t = std.math.degreesToRadians(turn);
    const c = @cos(t);
    const s = @sin(t);
    const fc: geom.Point = .{ .x = (from.x0 + from.x1) / 2, .y = (from.y0 + from.y1) / 2 };
    const tc: geom.Point = .{ .x = (to.x0 + to.x1) / 2, .y = (to.y0 + to.y1) / 2 };
    // p ↦ R (p − fc) + tc.
    return .{ .a = c, .b = s, .c = -s, .d = c, .e = tc.x - (c * fc.x - s * fc.y), .f = tc.y - (s * fc.x + c * fc.y) };
}

/// What one side of sheet `k` prints, as a placement (`printSvg` and the
/// canvas draw it): each piece's (or back's) shapes and text moved onto
/// its cell, and the sheet's cut lines or crop marks as hairline ink.
pub fn sheetSide(a: Allocator, im: Imposed, k: usize, back: bool) Allocator.Error!place.Placed {
    const sh = im.sheets[k];
    var arts: std.ArrayList(place.PlacedArt) = .empty;
    var labels: std.ArrayList(place.PlacedLabel) = .empty;
    if (sh.tile) |t| if (!back) if (t.panel < im.panel_placed.len) if (im.panel_placed[t.panel]) |pl| {
        try tileSide(a, pl, t, &arts, &labels);
    };
    const cells = if (back) sh.backs else sh.cells;
    for (cells) |c| {
        const fr = im.from[c.piece];
        const pt = if (back) (if (fr.back) |bi| fr.placed.backs[bi] else continue) else fr.placed.tiles[fr.tile];
        const front_body = fr.placed.tiles[fr.tile].body;
        const map = cellMap(front_body, c.box, c.turn);
        try arts.append(a, .{ .index = c.piece, .box = c.box, .shapes = try @import("art.zig").transformShapes(a, pt.shapes, map) });
        const src = if (back) fr.placed.back_labels else fr.placed.labels;
        for (src) |l| {
            if (l.tile != pt.id) continue;
            try labels.append(a, mapLabel(l, map));
        }
    }
    // Cut lines and crop marks on the front only.
    if (!back and sh.lines.len > 0) {
        var polys: std.ArrayList(geom.stroke.Polyline) = .empty;
        for (sh.lines) |ln| try polys.append(a, .{ .pts = try a.dupe(geom.Point, &.{ ln.p0, ln.p1 }) });
        const o = try geom.stroke.stroke(a, polys.items, .{ .width = 0.2, .cap = .butt, .join = .miter, .miter_limit = 4 }, 0.01);
        const shapes = try a.alloc(@import("art.zig").Shape, 1);
        shapes[0] = .{ .name = "marks", .outline = o, .paint = .{ .fill = .{ .solid = .{ .r = 0x1d, .g = 0x1d, .b = 0x1b } } } };
        try arts.append(a, .{ .index = std.math.maxInt(usize), .box = o.bounds(), .shapes = shapes });
    }
    const size = im.imp.size();
    return .{
        .arena = .init(std.heap.page_allocator),
        .tiles = &.{},
        .art = arts.items,
        .labels = labels.items,
        .issues = &.{},
        .bounds = .{ .x0 = 0, .y0 = 0, .x1 = size.x, .y1 = size.y },
        .clip = if (sh.tile != null and !back) sh.tile.?.at else null,
    };
}

/// A print operation's files when it imposes: each sheet's front (and
/// back, when it has backs) as a print SVG on the media's page, and for a
/// cutter each sheet's cut, its pieces' outlines registered by marks.
pub fn imposedFiles(a: Allocator, m: *const model.Model, im: Imposed, op_name: []const u8, k_op: usize, faces: []const *font.Face) ![]const File {
    var files: std.ArrayList(File) = .empty;
    const size = im.imp.size();
    const page: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = size.x, .y1 = size.y };
    const name = try safe(a, op_name);
    for (im.sheets, 0..) |sh, k| {
        var marks: std.ArrayList(output.Mark) = .empty;
        for (sh.marks) |p| try marks.append(a, .{ .at = p, .size = impose.mark_size });
        const front = try sheetSide(a, im, k, false);
        try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} sheet {d} front.svg", .{ k_op + 1, name, k + 1 }), .data = try output.printSvg(a, &front, faces, page, marks.items, m.image_files.items, "#1d1d1b"), .op = k_op });
        if (sh.backs.len > 0) {
            const back = try sheetSide(a, im, k, true);
            if (back.art.len > 0 or back.labels.len > 0)
                try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} sheet {d} back.svg", .{ k_op + 1, name, k + 1 }), .data = try output.printSvg(a, &back, faces, page, &.{}, m.image_files.items, "#1d1d1b"), .op = k_op });
        }
        if (im.imp.method == .cutter) {
            var runs: std.ArrayList([]const geom.Point) = .empty;
            var closed: std.ArrayList(bool) = .empty;
            for (sh.cells) |c| {
                const b = c.box;
                try runs.append(a, try a.dupe(geom.Point, &.{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } }));
                try closed.append(a, true);
            }
            try files.append(a, .{ .name = try std.fmt.allocPrint(a, "{d} {s} sheet {d} cut.svg", .{ k_op + 1, name, k + 1 }), .data = try output.cutSvg(a, runs.items, closed.items, page, marks.items, cut_stroke, cut_width), .op = k_op });
        }
    }
    return files.items;
}

test "an imposed deck: each piece's text moved onto its cell, backs behind fronts" {
    const testdata = @import("graven_testdata");
    const gpa = std.testing.allocator;
    const face = try font.Face.init(gpa, testdata.truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 400, 400);
    const body = try m.addStyle("Body", .{ .cap_height = 3 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 380 }, .style = body, .count = 1, .length = 4, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype(.{ .name = "Card", .unit = 63, .expand = .{ .horizontal = true, .vertical = true }, .widths = &.{1}, .heights = &.{88.0 / 63.0}, .tracks = &.{.{ .name = "title", .style = body }} });
    const back = try m.addBackFace(card);
    _ = try m.addPrototypeTrack(back, .{ .name = "back title", .style = body });
    const id = try m.addBuildSheet("Cards", card, deck);
    try m.addSheetRow(id, null, "Two");
    try m.setSheetCell(id, 0, 1, "One");
    try m.setSheetCell(id, 1, 1, "Two");
    const si = m.sheetIndex(id).?;
    const bc = for (m.sheets.items[si].columns.items, 0..) |c, k| {
        if (std.mem.eql(u8, c, "back title")) break k;
    } else return error.TestUnexpectedResult;
    try m.setSheetCell(id, 0, bc + 1, "Starward");
    try m.setSheetCell(id, 1, bc + 1, "Starward");
    try m.syncSheets();
    var labels: place.Labels = .init(gpa, &faces);
    defer labels.deinit();
    var s = try place.solve(gpa, &m, .{ .panel = p }, &labels);
    defer s.deinit();
    try std.testing.expectEqual(2, s.backs.len);
    try std.testing.expect(s.back_labels.len >= 2);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const im = try imposed(a, &m, .{ .sheets = &.{id} }, &.{&s}, &.{});
    try std.testing.expectEqual(2, im.pieces.len);
    try std.testing.expectEqual(1, im.sheets.len);
    const front = try sheetSide(a, im, 0, false);
    const rear = try sheetSide(a, im, 0, true);
    // Each piece's text inside its cell, front and back.
    for ([_]struct { pl: place.Placed, cells: []const impose.Cell }{ .{ .pl = front, .cells = im.sheets[0].cells }, .{ .pl = rear, .cells = im.sheets[0].backs } }) |side| {
        var n: usize = 0;
        for (side.pl.labels) |l| {
            const c = for (side.cells) |c| {
                if (c.tile == l.tile.?) break c;
            } else return error.TestUnexpectedResult;
            try std.testing.expect(l.box.x0 >= c.box.x0 - 1e-6 and l.box.x1 <= c.box.x1 + 1e-6);
            try std.testing.expect(l.box.y0 >= c.box.y0 - 1e-6 and l.box.y1 <= c.box.y1 + 1e-6);
            n += 1;
        }
        try std.testing.expect(n >= 2);
    }
    const files = try imposedFiles(a, &m, im, "Print", 0, &faces);
    try std.testing.expectEqual(2, files.len);
}
