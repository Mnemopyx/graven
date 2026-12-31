//! What can be done with each kind of thing, in one place (Mnemopyx,
//! 2026-12-29: Properties holds only what is saved as part of the thing
//! selected, so its verbs live elsewhere).
//!
//! `of` lists a thing's verbs, each a button of the registry
//! (elements.zig) whose handler works on the context. The list is drawn by
//! the ribbon's Actions key and by a right-click in the Browser, and
//! command search finds what is on it. A new verb of a thing is a line
//! here: no button in Properties, no menu of its own.

const clipboard = @import("clipboard.zig");
const std = @import("std");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const keymap = @import("keymap.zig");
const ui_labels = @import("labels.zig");
const canvas_groups = @import("canvas/groups.zig");
const canvas_insets = @import("canvas/insets.zig");
const flow_view = @import("flow/root.zig");
const manufacture_view = @import("manufacture_view.zig");
const active_view = @import("control/active_view.zig");
const sheet_view = @import("sheet/root.zig");
const sketch_guides = @import("sketch/guides.zig");
const sketch_paths = @import("sketch/paths.zig");
const sketch_session = @import("sketch/session.zig");
const skl = layout.model.sketch_;
const refId = layout.model.refId;

/// A verb of a thing: the registry button it is and its argument.
pub const Verb = struct {
    id: []const u8,
    arg: i32 = 0,
    /// Its name, where the registry's has something to fill in.
    label: ?[]const u8 = null,
    /// A line above it: what removes the thing, apart from the rest.
    apart: bool = false,

    pub fn name(v: Verb) []const u8 {
        return v.label orelse ui_labels.of(v.id) orelse v.id;
    }
};

const max = 48;

const List = struct {
    items: [max]Verb = undefined,
    n: usize = 0,

    fn put(l: *List, v: Verb) void {
        if (l.n == max or app.hiddenButton(v.id)) return;
        l.items[l.n] = v;
        l.n += 1;
    }

    fn add(l: *List, comptime id: []const u8) void {
        l.put(.{ .id = id });
    }

    fn when(l: *List, on: bool, comptime id: []const u8) void {
        if (on) l.add(id);
    }

    /// What takes the thing away, last and apart.
    fn remove(l: *List, comptime id: []const u8) void {
        l.put(.{ .id = id, .apart = l.n > 0 });
    }

    /// The outline of `obj`, in the group `in`: drawn by hand as a sketch,
    /// or made for it again.
    fn outline(l: *List, comptime in: []const u8, obj: layout.model.ObjectId) void {
        const drawn = doc.state.model.outlineSketch(obj) != null;
        l.when(!drawn, in ++ ".draw-outline");
        l.when(drawn, in ++ ".edit-outline");
        l.when(drawn, in ++ ".remake-outline");
    }
};

/// The verbs of `ctx`, in the order they are offered, in `a`.
pub fn of(a: std.mem.Allocator, ctx: app.Context) []const Verb {
    var l: List = .{};
    collect(a, &l, ctx);
    return a.dupe(Verb, l.items[0..l.n]) catch &.{};
}

fn collect(a: std.mem.Allocator, l: *List, ctx: app.Context) void {
    const m = &doc.state.model;
    switch (ctx) {
        .space => |si| {
            if (si >= m.spaces.items.len) return;
            l.when(!m.isCanvas(si), "frame.fit-frame-to-its-contents");
            for (0..m.spaces.items.len) |host| {
                if (canvas_insets.canStandIn(si, host)) l.put(.{ .id = "inset.place-in.*", .arg = @intCast(host), .label = canvas_insets.placeInLabel(host) });
            }
        },
        .panel => |pi| {
            if (pi >= m.panels.items.len) return;
            const p = m.panels.items[pi];
            l.when(doc.panel_edit == null, "panel.edit");
            l.when(p.sketch.obj() != null, "sketch-panel.edit-its-sketch");
            l.when(p.content.regions.items.len > 0, "panel.name-tiles");
            l.add("panel.add-closed-track");
            l.add("panel.fab.make-a-manufacturing-plan");
            l.add("panel.fab.make-as-a-pcb");
            if (!m.has_sheet) l.remove("panel.release");
        },
        .region => |r| {
            if (!m.hasParent(r.parent) or r.region >= m.regionsIn(r.parent).len or m.isReading(r.parent, r.region)) return;
            const region = m.regionsIn(r.parent)[r.region];
            const ring = region.ring != null;
            l.when(!ring and region.style.obj() == null, "track.name-tiles");
            l.when(!ring and region.kind != .track and flow_view.tracksIn(r.parent, r.region).len > 0, "track.make-tracks");
            if (!ring) l.outline("track", region.id);
            if (m.trackFlow(r.parent, r.region)) |f| {
                l.add("track.flow.show");
                l.add("flow.open");
                l.add("track.flow.join-after");
                l.when(f.trackCount() > 1 or f.items.items.len > 0, "track.flow.take-out");
            }
            l.remove("track.remove");
        },
        .tile => |id| {
            const t = m.tileConst(id);
            if (t.made) |md| l.when(m.sheetIndex(refId(md.sheet)) != null, "tile.show-the-row");
            if (m.gridInstanceOf(id)) |at| {
                l.add("instance.grid");
                l.when(m.gridsIn(at.parent)[at.grid].instances.items[at.index].loose != null, "instance.bind-to-the-nearest-point");
                l.remove("instance.remove-from-the-grid");
            }
            if (m.panelTileOf(id) != null) {
                l.add("tile.place-another");
                l.add("tile.explode");
            }
        },
        .prototype => |id| {
            if (m.protoIndex(id) == null) return;
            const p = m.proto(id);
            l.add("prototype.make-pieces-from-a-sheet");
            l.when(p.back.obj() == null and p.back_of.obj() == null, "prototype.add-a-back-face");
            l.when(p.art == null, "prototype.add-keycap-art");
            l.when(p.art != null and !app.isKeycap(p.art), "prototype.redraw-from-margins");
            if (p.art != null) l.remove("prototype.remove-art");
        },
        .grid => |g| {
            if (!m.hasParent(g.parent) or g.index >= m.gridsIn(g.parent).len) return;
            const grid = m.gridsIn(g.parent)[g.index];
            l.when(grid.sketch.obj() != null, "grid.edit-its-sketch");
            l.when(m.findGrid(refId(grid.link)) != null, "grid.show-the-grid-it-follows");
            l.when(grid.instances.items.len > 0, "grid.make-a-legend-sheet");
            l.remove("grid.remove-grid");
        },
        .group => |id| {
            l.when(canvas_groups.groupPanel(id) != null, "group.make-tile");
            l.add("group.ungroup");
        },
        .selection => {
            // An area drawn inside a panel: what is drawn there may become
            // a tile.
            l.when(canvas_groups.selectedArea() != null, "selection.make-tile");
            const where = canvas_groups.selectionWhere();
            l.when(where != .mixed, "selection.group");
            if (where != .space) return;
            l.add("selection.move-to-a-new-frame");
            l.add("selection.copy-to-a-new-frame");
            for (m.spaces.items, 0..) |sp, si| {
                if (si == doc.shown_space or sp.own()) continue;
                const buf = a.alloc(u8, 160) catch return;
                l.put(if (m.isCanvas(si))
                    .{ .id = "selection.move-to-canvas", .arg = @intCast(si) }
                else
                    .{ .id = "selection.move-to-frame", .arg = @intCast(si), .label = ui_labels.fill(buf, ui_labels.get("selection.move-to-frame"), .{m.nameOf(sp)}) });
            }
        },
        .art => |x| {
            if (x.panel >= m.panels.items.len or x.index >= m.panels.items[x.panel].content.art.items.len) return;
            const pa = m.panels.items[x.panel].content.art.items[x.index];
            if (pa.figure.obj() == null) return;
            l.add("art.show-figure");
            l.outline("art", pa.id);
        },
        .view => {
            l.add("inset.show-its-source");
            l.remove("inset.remove-inset");
        },
        .image => l.remove("image.remove-image"),
        .figure_place => |c| {
            if (c.space >= m.spaces.items.len or c.index >= m.spaces.items[c.space].figure_places.items.len) return;
            l.add("figure-place.show-figure");
            l.outline("figure-place", m.spaces.items[c.space].figure_places.items[c.index].id);
            l.remove("figure-place.remove-figure");
        },
        .guide => l.remove("guide.remove"),
        .table => l.remove("table.remove-table"),
        .sketch => {
            l.add("sketch-inset.edit-sketch");
            l.add("sketch-inset.make-panel");
        },
        .sketches => {
            l.add("sketches.new-sketch");
            for (m.sketches.items) |s| if (s.captions.items.len > 0) {
                l.add("sketches.make-a-text-sheet");
                break;
            };
        },
        .sketch_def => {
            const home = m.isHome(doc.shown_space);
            l.when(!home, "sketch.edit-in-its-own-space");
            l.when(!home, "sketch.place-an-inset-here");
            l.when(!home, "sketch.insert-as-a-panel-here");
            l.when(home and doc.sketch_edit != null, "sketch.make-a-panel");
            l.remove("sketch.delete-sketch");
        },
        .figures => l.add("figures.import-svg"),
        .figure_def => |i| {
            if (i >= m.figures.items.len) return;
            l.when(m.sketchIndex(refId(m.figures.items[i].sketch)) == null, "figure.replace-from-svg");
            l.remove("figure.remove-figure");
        },
        .image_files => l.add("images.import-image"),
        .references3d => l.add("references3d.add-a-3d-reference"),
        .reference3d => {
            l.add("reference3d.place-on-canvas");
            l.remove("reference3d.remove");
        },
        .placed_model => {
            l.add("placed-model.show-model");
            l.remove("placed-model.remove");
        },
        .machine_program => {
            l.add("program.show-in-3d");
            l.add("program.centre-on-the-parts");
            l.remove("program.remove");
        },
        .flows => l.add("flows.new"),
        .flow => |id| {
            const f = m.flows.items[m.flowIndex(id) orelse return];
            l.add("flow.open");
            l.when(f.markup.isPlain(), "flow.export-rtf");
            l.when(!f.first_order, "flow.make-independent");
            l.remove("flow.remove");
        },
        .sheets => {
            l.add("sheets.new-sheet");
            l.add("sheets.add-css-colours");
            l.add("sheets.fastener-sheets");
            l.add("sheets.filaments");
            l.add("sheets.import-colours");
            l.when(app.labelSheetFind(undefined, doc.label_store.sheet) == null, "sheets.make-interface-sheet");
        },
        .sheet => |id| {
            const sh = m.sheets.items[m.sheetIndex(id) orelse return];
            l.add("sheet.open-it-beside-the-canvas");
            l.add("sheet.place-as-a-table");
            l.when(sh.readOnly(), "sheet.make-an-editable-copy");
            l.when(sheet_view.properties.reloads(sh), "sheet.reload-from-extension");
            l.when(m.buildOf(id) != null, "sheet.stop-making-pieces");
            l.remove("sheet.remove-sheet");
        },
        .plans => l.add("plans.add-a-plan"),
        .plan => |id| {
            l.add("plan.open-in-a-manufacturing-view");
            l.when(refId(m.active_plan) != id, "plan.make-this-plan-active");
            l.add("plan.checks.check-this-plan");
            l.add("plan.write-files-for-this-plan");
            l.when(manufacture_view.writingFiles(id), "plan.stop-writing-files");
            l.remove("plan.remove-this-plan");
        },
        .material => |id| {
            // The plans' parts made of it, each a way there; it goes only
            // while nothing is.
            const from = l.n;
            for (m.plans.items) |pl| for (pl.parts) |pt| if (refId(pt.material) == id) {
                const text = std.fmt.allocPrint(a, "{s}: {s}", .{ pl.name, app.panelNameOf(refId(pt.panel)) }) catch pl.name;
                l.put(.{ .id = "material.plan.*", .arg = app.idArg(pl.id), .label = text });
            };
            if (l.n == from) l.remove("material.remove-this-material");
        },
        .process => |id| {
            const from = l.n;
            for (m.panels.items, 0..) |pn, pi| if (refId(pn.part.fab.process) == id) {
                l.put(.{ .id = "process.panel.*", .arg = @intCast(pi), .label = m.nameOf(pn) });
            };
            if (l.n == from) l.remove("process.remove-this-profile");
        },
        else => {},
    }
}

/// What a sketch being edited offers for the geometry selected in it.
fn sketching(l: *List) void {
    if (doc.sketch_edit == null or doc.sk_sel.items.len == 0) return;
    const it = sketch_session.skItem() orelse return;
    const s = it.sketch;
    if (sketch_paths.skSelectedWire(s)) |w| {
        l.add("wire.hold-length");
        l.when(s.wires.items[w].count > 0, "wire.hold-part-length");
        l.remove("wire.remove-marks");
        return;
    }
    l.when(sketch_paths.skSelectionLength(s) != null, "path.hold-length");
    if (sketch_guides.selected(s)) |g| if (skl.guide.ofLine(s, g) == null) {
        const y = skl.guide.ofDrawing(s, g).?;
        for (y.images.items) |im| if (im.g == g) l.add("guide.unlink");
        l.add("guide.choose");
    };
    if (app.skSelectedObject(it)) |o| {
        const g = s.groups.get(o) catch return;
        l.when(g.kind == .offset, "object.other-side");
    }
    l.when(clipboard.canGroup(), "edit.group");
    l.when(clipboard.canExplode(), "edit.explode");
}

/// What the ribbon's Actions key offers, and on what.
pub const Offer = struct { ctx: app.Context, verbs: []const Verb };

/// The verbs of what is `selected`: in a sketch being edited, of the
/// geometry selected; where the thing has none (a sheet's cell), of what
/// the active view shows.
pub fn offer(a: std.mem.Allocator, selected: app.Context) Offer {
    var l: List = .{};
    sketching(&l);
    if (l.n > 0) return .{ .ctx = selected, .verbs = a.dupe(Verb, l.items[0..l.n]) catch &.{} };
    const own = of(a, selected);
    if (own.len > 0) return .{ .ctx = selected, .verbs = own };
    const shown = active_view.ribbonContext();
    return .{ .ctx = shown, .verbs = of(a, shown) };
}

/// Verb `v` of `ctx`, done.
pub fn do(ctx: app.Context, v: Verb) void {
    doc.state.context = ctx;
    app.pushButtonEvent(v.id, v.arg);
}

/// The verb of the thing selected that is button `id` (one with several
/// arguments: the first).
pub fn find(a: std.mem.Allocator, id: []const u8) ?struct { ctx: app.Context, verb: Verb } {
    const o = offer(a, doc.state.context);
    for (o.verbs) |v| if (std.mem.eql(u8, v.id, id)) return .{ .ctx = o.ctx, .verb = v };
    return null;
}

/// The key that does verb `v`, if one does.
pub fn shortcut(buf: []u8, v: Verb) ?[]const u8 {
    const a = app.buttonActionId(v.id) orelse return null;
    return keymap.shortcut(buf, keymap.mode("canvas"), a, v.arg) orelse keymap.shortcut(buf, keymap.mode("global"), a, v.arg);
}
