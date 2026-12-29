//! What Graven knows of a thing and does not save with it: how big it
//! came out, how many it holds, what uses it, where it came from. Not
//! Properties' (Mnemopyx, 2026-12-29: that holds only what is saved as
//! part of the thing selected); it is the tooltip of the thing's row in
//! the Browser, after its name.
//!
//! A fact is a value of the registry (elements.zig), under its label, so
//! it is translated as the rest is. A new one is a line here. They are
//! worked out only while the pointer rests on the row.

const std = @import("std");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const app = @import("main.zig");
const doc = @import("doc.zig");
const i18n = @import("i18n.zig");
const ui_labels = @import("labels.zig");
const canvas_insets = @import("canvas/insets.zig");
const canvas_select = @import("canvas/select.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const figure_props = @import("figure_props.zig");
const flow_view = @import("flow/root.zig");
const placed_models = @import("placed_models.zig");
const programs = @import("programs.zig");
const sheet_files = @import("sheet/files.zig");
const sheet_view = @import("sheet/root.zig");
const sketch_on_canvas = @import("sketch/on_canvas.zig");
const sketch_session = @import("sketch/session.zig");
const refId = layout.model.refId;
const mmOf = layout.model.measure.mmOf;

pub const Facts = struct {
    a: std.mem.Allocator,
    text: std.ArrayList(u8) = .empty,

    pub fn put(f: *Facts, comptime id: []const u8, comptime fmt: []const u8, args: anytype) void {
        var buf: [600]u8 = undefined;
        const v = i18n.format(&buf, fmt, args);
        if (v.len == 0) return;
        if (f.text.items.len > 0) f.text.append(f.a, '\n') catch return;
        f.text.appendSlice(f.a, ui_labels.get(id)) catch return;
        f.text.appendSlice(f.a, ": ") catch return;
        f.text.appendSlice(f.a, v) catch return;
    }

    fn constrained(f: *Facts, comptime id: []const u8, s: *skl.Sketch) void {
        const x = s.analyse(doc.state.gpa, f.a) catch return;
        if (x.fully_constrained) f.put(id, "fully", .{}) else f.put(id, "not fully", .{});
    }
};

/// The facts of `ctx`, one a line, in `a`; null where there are none.
pub fn of(a: std.mem.Allocator, ctx: app.Context) ?[]const u8 {
    var f: Facts = .{ .a = a };
    collect(&f, ctx);
    return if (f.text.items.len > 0) f.text.items else null;
}

fn collect(f: *Facts, ctx: app.Context) void {
    const m = &doc.state.model;
    switch (ctx) {
        .region => |r| track(f, r.parent, r.region),
        .row => |r| {
            const pt = flow_view.placedTrack(r.parent, r.region, r.row);
            const member = if (pt) |x| x.member else r.region;
            const on = if (pt) |x| x.parent else r.parent;
            if (!m.hasParent(on) or member >= m.regionsIn(on).len) return;
            var wb: [96]u8 = undefined;
            f.put("row.placed", "{s}", .{canvas_tracks.trackWhere(&wb, r.parent, r.region, r.row)});
            var held: usize = 0;
            for (flow_view.flowItems(r.parent, r.region)) |it| {
                if (it.segment == r.row and !flow_view.isBreak(r.parent, it)) held += 1;
            }
            f.put("row.items", "{d}", .{held});
        },
        .tile => |id| tile(f, id),
        .prototype => |id| if (m.protoIndex(id) != null) f.put("prototype.used-by", "{d} tiles", .{m.prototypeUses(id)}),
        .grid => |g| {
            if (!m.hasParent(g.parent) or g.index >= m.gridsIn(g.parent).len) return;
            const grid = m.gridsIn(g.parent)[g.index];
            f.put("grid.on", "{s}", .{m.parentName(g.parent)});
            var followers: usize = 0;
            for (0..m.parentCount()) |k| for (m.gridsIn(m.parentAt(k))) |o| {
                if (refId(o.link) == grid.id) followers += 1;
            };
            if (followers > 0) f.put("grid.followed-by", "{d} grids", .{followers});
            if (m.gridShape(g.parent, g.index).fill) {
                const ns = m.gridNodes(f.a, g.parent, g.index) catch &.{};
                f.put("grid.points", "{d}: its tiles' corners inside the fill", .{ns.len});
            }
        },
        .group => |id| if (m.parentGroup(id)) |p| if (m.group(p)) |pg| f.put("group.in-group", "{s}", .{m.nameOf(pg)}),
        .view => |v| if (canvas_insets.insetAt(v.space, v.index)) |sv| {
            const b = canvas_insets.insetBox(sv);
            f.put("inset.size", "{d:.1} × {d:.1} mm", .{ b.width(), b.height() });
        },
        .image => |x| {
            if (x.space >= m.spaces.items.len or x.index >= m.spaces.items[x.space].images.items.len) return;
            f.put("image.resolution", "{d:.0} dpi at this size", .{m.spaces.items[x.space].images.items[x.index].dpi()});
        },
        .image_file => |i| {
            if (i >= m.image_files.items.len) return;
            const file = m.image_files.items[i];
            f.put("image-file.from", "{s}", .{file.source});
            var uses: usize = 0;
            for (m.fill_styles.items) |st| if (st.pattern == .image and refId(st.pattern.image.image) == file.id) {
                uses += 1;
            };
            f.put("image-file.fill-styles", "{d}", .{uses});
        },
        .figure_def => |i| {
            if (i >= m.figures.items.len) return;
            const g = m.figures.items[i];
            f.put("figure.from", "{s}", .{g.source});
            if (figure_props.figureInk(i)) |ink| {
                const b = layout.figure.inkBounds(ink);
                if (!b.isEmpty()) f.put("figure.size", "{d:.2} × {d:.2} mm", .{ b.width(), b.height() });
            }
            var strokes: usize = 0;
            for (g.paths) |p| {
                if (p.stroke != null) strokes += 1;
            }
            f.put("figure.paths", "{d} ({d} stroked)", .{ g.paths.len, strokes });
            const uses = m.figureUses(i);
            f.put("figure.placed", "{d} {s}", .{ uses, if (uses == 1) "time" else "times" });
        },
        .art => |x| {
            if (x.panel >= m.panels.items.len or x.index >= m.panels.items[x.panel].content.art.items.len) return;
            const b = m.panels.items[x.panel].content.art.items[x.index].box();
            f.put("art.box", "({d:.1}, {d:.1}) to ({d:.1}, {d:.1}) mm", .{ b.x0, b.y0, b.x1, b.y1 });
        },
        .sketch => |v| {
            const it = sketch_session.viewPlace(v.space, v.index) orelse return;
            if (sketch_on_canvas.sketchExtent(it)) |b| f.put("sketch-inset.box", "{d:.2} × {d:.2} {s}", .{ b.width() * app.lenPerMm(), b.height() * app.lenPerMm(), app.lenSymbol() });
            f.constrained("sketch-inset.constrained", it.sketch);
        },
        .sketch_def => |i| {
            const sk = m.sketchAt(i) catch return;
            var insets: usize = 0;
            for (m.spaces.items) |sp| for (sp.sketch_views.items) |v| {
                if (refId(v.sketch) == sk.id) insets += 1;
            };
            var panels: usize = 0;
            for (m.panels.items) |pn| {
                if (refId(pn.sketch) == sk.id) panels += 1;
            }
            f.put("sketch.insets", "{d}", .{insets});
            f.put("sketch.panels", "{d}", .{panels});
            f.constrained("sketch.constrained", &sk.sketch);
        },
        .reference3d => |i| {
            if (i >= m.references3d.items.len) return;
            const r = m.references3d.items[i];
            var uses: usize = 0;
            for (m.tiles.items) |t| {
                if (t.removed) continue;
                const pk = m.protoIndex(t.protoId()) orelse continue;
                const so = m.prototypes.items[pk].solidFor(t.w, t.h) orelse continue;
                if (refId(so.reference) == r.id) uses += 1;
            }
            f.put("reference3d.tiles-carrying-it", "{d}", .{uses});
            f.put("reference3d.placed", "{d}", .{placed_models.placements(r.id)});
        },
        .placed_model => |id| if (placed_models.sizeOf(id)) |s| {
            f.put("placed-model.footprint", "{d:.2} × {d:.2} mm", .{ s[0], s[1] });
            f.put("placed-model.height", "{d:.2} mm", .{s[2]});
        },
        .machine_program => |i| programs.facts(i, f),
        .flow => |id| flow(f, id),
        .flows => {
            var unplaced: usize = 0;
            for (m.flows.items) |x| {
                if (x.trackCount() == 0) unplaced += 1;
            }
            if (unplaced > 0) f.put("flows.unplaced", "{d}", .{unplaced});
        },
        .sheet => |id| sheet(f, id),
        .plans => if (m.activePlan()) |p| f.put("plans.active", "{s}", .{p.name}),
        .plan => |id| {
            const p = m.plans.items[m.planIndex(id) orelse return];
            if (refId(m.active_plan) == id) f.put("plan.active", "{s}", .{"this plan"});
            f.put("plan.folder", "{s}", .{layout.produce.folder(f.a, doc.file_path, p.*) catch ""});
        },
        .material => |id| {
            var n: usize = 0;
            for (m.plans.items) |pl| for (pl.parts) |pt| {
                if (refId(pt.material) == id) n += 1;
            };
            f.put("material.parts", "{d}", .{n});
        },
        .process => |id| {
            var n: usize = 0;
            for (m.panels.items) |pn| {
                if (refId(pn.part.fab.process) == id) n += 1;
            }
            f.put("process.panels", "{d}", .{n});
        },
        else => {},
    }
}

fn track(f: *Facts, parent: layout.model.Parent, ri: usize) void {
    const m = &doc.state.model;
    if (!m.hasParent(parent) or ri >= m.regionsIn(parent).len) return;
    const region = m.regionsIn(parent)[ri];
    if (region.ring == null) {
        if (region.style.obj() != null) f.put("track.size", "{d:.1} × {d:.1} mm", .{ mmOf(region.length), mmOf(region.depth) }) else f.put("track.pitch", "{d:.2} mm", .{region.pitchMm()});
        if (region.kind != .track) f.put("track.rows", "{d}", .{flow_view.tracksIn(parent, ri).len});
    }
    const head = m.threadHead(parent, ri);
    const own = head.parent.eql(parent) and head.region == ri;
    f.put("track.items", "{d}{s}", .{ m.flowItems(head.parent, head.region).len, if (own) "" else " in its flow" });
    if (m.trackFlow(parent, ri)) |x| if (x.trackCount() > 1) {
        const k = x.trackIndex(region.id) orelse 0;
        f.put("track.flow.position", "track {d} of {d}", .{ k + 1, x.trackCount() });
        var buf: [160]u8 = undefined;
        if (m.threadBefore(parent, ri)) |b| f.put("track.flow.before", "{s}", .{canvas_select.trackLabel(&buf, b, parent)});
        if (m.threadAfter(parent, ri)) |b| f.put("track.flow.after", "{s}", .{canvas_select.trackLabel(&buf, b, parent)});
    };
    if (!region.supported()) f.put("track.orientation-issue", "{s}", .{"set as the nearest of rows or columns for now"});
    if (app.placedOf(parent)) |pl| for (pl.issues) |i| {
        if (i.kind == .region_outside and i.region == ri) f.put("track.outside-issue", "{d:.2} mm past the panel", .{i.amount});
    };
}

fn tile(f: *Facts, id: layout.TileId) void {
    const m = &doc.state.model;
    const t = m.tileConst(id);
    if (m.tileSequence(id)) |seq| f.put("tile.number", "{d} in {s}", .{ seq.n, seq.name });
    if (t.made) |md| if (m.sheetIndex(refId(md.sheet))) |si| {
        const sh = m.sheets.items[si];
        for (sh.grid.items, 0..) |r, ri| if (r.id == md.row) {
            f.put("tile.made-from", "{s}, row {s} (copy {d} of {d})", .{ sh.name, sh.rowName(ri), md.copy + 1, m.buildQuantity(sh, ri) });
            break;
        };
    };
    if (m.gridInstanceOf(id)) |at| if (m.instanceBox(at.parent, at.grid, at.index)) |b| f.put("instance.box", "{d:.2} × {d:.2} mm", .{ b.width(), b.height() });
    const found = app.findTile(id) orelse return;
    const pt = found.tile;
    if (m.gridInstanceOf(id) == null) {
        f.put("tile.body", "{d:.2} × {d:.2} mm", .{ pt.body.width(), pt.body.height() });
        if (m.panelTileOf(id) == null) {
            f.put("tile.position", "({d:.2}, {d:.2}) mm in panel", .{ pt.body.x0, pt.body.y0 });
            f.put("tile.row", "{d}", .{pt.row + 1});
        }
    }
    if (app.placedOf(found.parent)) |pl| for (pl.issues) |i| {
        if (i.tile == id and i.slot != null) f.put("tile.slot.*.issue", "{s}", .{@tagName(i.kind)});
    };
    for (doc.state.intrusions) |i| {
        if (i.tile == id) f.put("tile.slot.*.issue", "ink {d:.2} mm into the sheet margin", .{i.amount});
    }
}

fn flow(f: *Facts, id: layout.model.ObjectId) void {
    const m = &doc.state.model;
    const x = m.flows.items[m.flowIndex(id) orelse return];
    var tiles: usize = 0;
    var words: usize = 0;
    for (x.items.items) |item| switch (item.what) {
        .run => |r| {
            var it = std.mem.tokenizeAny(u8, r.content, " \t\n");
            while (it.next()) |_| words += 1;
        },
        .tile => tiles += 1,
        else => {},
    };
    if (tiles > 0) f.put("flow.holds", "{d} words, {d} tiles", .{ words, tiles }) else f.put("flow.holds", "{d} words", .{words});
    for (x.sources.items) |src| {
        var tb: [24]u8 = undefined;
        f.put("flow.source", "{s}, {s}", .{ src.uri, app.stamp(&tb, src.imported, ':') });
    }
}

fn sheet(f: *Facts, id: layout.model.ObjectId) void {
    const m = &doc.state.model;
    const sh = m.sheets.items[m.sheetIndex(id) orelse return];
    var names: std.ArrayList(u8) = .empty;
    for (0..sh.gridCols()) |k| {
        if (k == 12) {
            names.appendSlice(f.a, " …") catch return;
            break;
        }
        if (k > 0) names.appendSlice(f.a, ", ") catch return;
        names.appendSlice(f.a, sh.colName(k)) catch return;
    }
    f.put("sheet.columns", "{d}: {s}", .{ sh.gridCols(), names.items });
    f.put("sheet.rows", "{d}", .{sh.gridRows()});
    if (layout.datasheets.builtin(sh.builtin)) |b| {
        f.put("sheet.standards", "{s}", .{b.standards});
        f.put("sheet.read-only", "a copy of Graven's built-in sheet (version {d})", .{sh.builtin_version});
    }
    if (sheet_files.extSource(sh)) |src| {
        f.put("sheet.from", "{s} {s}, {s}", .{ src.id, src.version, src.path });
        f.put("sheet.source", "{s}", .{sheet_view.properties.sourceWords(sh, src)});
    }
    if (m.buildRows(sh)) |from| {
        var made: usize = 0;
        for (m.tiles.items) |t| if (!t.removed) if (t.made) |md| if (refId(md.sheet) == id) {
            made += 1;
        };
        f.put("sheet.pieces", "{d} made from {d} row{s}", .{ made, from, if (from == 1) "" else "s" });
    }
    const rd = m.readersOf(id);
    var rb: [160]u8 = undefined;
    var w: std.Io.Writer = .fixed(&rb);
    inline for (.{ .{ "bindings", "binding" }, .{ "texts", "text" }, .{ "slots", "slot" } }) |k| {
        const n = @field(rd, k[0]);
        if (n > 0) w.print("{s}{d} {s}{s}", .{ if (w.end > 0) ", " else "", n, k[1], if (n == 1) "" else "s" }) catch {};
    }
    if (rd.builder) w.print("{s}a tile sequence builder", .{if (w.end > 0) ", " else ""}) catch {};
    f.put("sheet.read-by", "{s}", .{if (w.end > 0) w.buffered() else "nothing yet"});
    var rows: std.ArrayList(usize) = .empty;
    var cols: std.ArrayList(usize) = .empty;
    m.sheetProblems(f.a, id, &rows, &cols) catch {};
    if (cols.items.len > 0) {
        const s = if (cols.items.len == 1) "" else "s";
        if (m.buildOf(id) != null) f.put("sheet.unused", "{d} column{s} match no slot", .{ cols.items.len, s }) else f.put("sheet.not-values", "{d} column{s} hold cells that are not measurements", .{ cols.items.len, s });
    }
}
