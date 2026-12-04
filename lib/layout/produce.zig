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
    out.files = files.items;
    return out;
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
