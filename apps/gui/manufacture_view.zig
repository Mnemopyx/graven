const std = @import("std");
const signals = @import("signals.zig");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const maturity = @import("maturity.zig");
const display = @import("display.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("i18n.zig");
const camera3d = @import("view3d/camera3d.zig");
const draw3d = @import("view3d/draw3d.zig");
const shade3d = @import("view3d/shade3d.zig");
const beds = @import("beds.zig");
const props3d = @import("view3d/props.zig");
const faces3d = @import("view3d/faces.zig");
const programs = @import("programs.zig");
const sequence = @import("sequence.zig");
const beads3d = @import("view3d/beads.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const off_thread = @import("off_thread.zig");
const laying = @import("laying.zig");
const plan_files = @import("plan_files.zig");
const slicing = @import("slicing.zig");
const sheet_view = @import("sheet/root.zig");
const words = @import("words.zig");
const geom = layout.geom;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const process = layout.model.process;
const app = @import("main.zig");
const tabs = @import("tabs.zig");
const canvas_colours = @import("canvas/colours.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const doc = @import("doc.zig");
const title_bar = @import("title_bar.zig");
const finishes = @import("finishes.zig");
const gen_objects = @import("gen_objects.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_run = @import("canvas/run.zig");
const flow_view = @import("flow/root.zig");
const canvas_paint = @import("canvas/paint.zig");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;

// Manufacturing plans and the manufacturing view ---------------------------------
//
// A plan (layout's manufacture.zig) says what a product's parts are made of
// and the operations that make them. Its properties are the plan's editor:
// its parts, each with a material; its operations in order, each a process
// over stackup layers of the parts, with the colour it gives on each (from
// what that process can give on that material); the warnings. A
// manufacturing view shows the parts as the plan makes them, from above,
// each operation a layer shown or hidden; a 3D view through OCCT is to
// follow (blueprint "Manufacturing visualization through OCCT").

/// What of context `ctx` (the context now) manufacturing view `v` shows:
/// its box, when it lies on one of the plan's parts (a part, or what a
/// part holds); else null.
pub fn planShows(v: u8, ctx: app.Context) ?geom.Box {
    const m = &doc.state.model;
    if (app.vl.views[v].kind != .manufacture) return null;
    const pidx = m.planIndex(@fromBackingInt(@intCast(app.vl.views[v].target))) orelse return null;
    const b = app.revealBox() orelse return null;
    const sp = app.spaceOfContext(ctx);
    for (m.plans.items[pidx].parts) |pt| {
        const pi = m.panelIndex(layout.model.refId(pt.panel)) orelse continue;
        if (!std.meta.eql(app.spaceOfContext(.{ .panel = pi }), sp)) continue;
        const pb = app.panelBox(pi);
        const by = beds.of(m.plans.items[pidx].*).by(m.panels.items[pi].id);
        if (b.x0 < pb.x1 and b.x1 > pb.x0 and b.y0 < pb.y1 and b.y1 > pb.y0) return .{ .x0 = b.x0 + by.x, .y0 = b.y0 + by.y, .x1 = b.x1 + by.x, .y1 = b.y1 + by.y };
    }
    return null;
}

/// The plans: how many, the active one, a new one.
pub fn plansProperties() void {
    const saved_group = app.pushGroup("plans");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    app.propText("Plans", "{d}", .{m.plans.items.len}, 1);
    if (m.activePlan()) |p| app.propText("Active", "{s}", .{p.name}, 2);
    app.keyButton(@src(), "add-a-plan", 0, .{ .expand = .horizontal, .id_extra = 3, .margin = .{ .y = 6 } });
}

/// A plan in the Browser: opened in a manufacturing view, and edited.
pub fn planProperties(id: ObjectId) void {
    const saved_group = app.pushGroup("plan");
    defer app.popGroup(saved_group);
    app.keyButton(@src(), "open-in-a-manufacturing-view", 0, .{ .expand = .horizontal, .id_extra = 90 });
    planEditor(id);
}

/// Opens (or shows) a manufacturing view of plan `id`, as a tab.
pub fn showManufactureView(id: ObjectId) void {
    var buf: [docviews.max_views]u8 = undefined;
    const have = app.vl.viewsOf(.manufacture, @backingInt(id), &buf);
    if (have.len > 0) {
        app.activateView(have[0]);
        return;
    }
    const leaf = app.vl.leafOf(app.vl.active) orelse return;
    _ = app.openInWindow(leaf, .{ .kind = .manufacture, .target = @backingInt(id) }, 0, true);
}

/// A copy of plan `p` whose lists can be changed (the frame's arena).
pub fn planCopy(p: manufacture.Plan) manufacture.Plan {
    const ar = dvui.currentWindow().arena();
    var c = p;
    const parts = ar.dupe(manufacture.Part, p.parts) catch return c;
    for (parts) |*pt| pt.finish = pt.finish.dupe(ar) catch pt.finish;
    c.parts = parts;
    const ops = ar.alloc(manufacture.Operation, p.operations.len) catch return c;
    for (p.operations, ops) |op, *d| {
        d.* = op;
        d.targets = ar.dupe(manufacture.Target, op.targets) catch op.targets;
        const objects = ar.dupe(manufacture.PrintedObject, op.objects) catch continue;
        for (objects) |*o| o.finish = o.finish.dupe(ar) catch o.finish;
        d.objects = objects;
    }
    c.operations = ops;
    return c;
}

/// A material choice: none, the document's, then the library's it has not
/// (chosen, one is added to the document). Returns the material's ID, or
/// null when unchanged.
fn materialChoice(label: []const u8, current: ObjectId, key: u64, n: usize) ?ObjectId {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    var names: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(?ObjectId) = .empty;
    var lib: std.ArrayList(?usize) = .empty;
    names.append(ar, "none") catch return null;
    ids.append(ar, .none) catch return null;
    lib.append(ar, null) catch return null;
    for (m.materials.items) |mt| {
        names.append(ar, mt.material.name) catch return null;
        ids.append(ar, mt.id) catch return null;
        lib.append(ar, null) catch return null;
    }
    for (manufacture.library, 0..) |lm, k| {
        const have = for (m.materials.items) |mt| {
            if (std.mem.eql(u8, mt.material.name, lm.name)) break true;
        } else false;
        if (have) continue;
        names.append(ar, std.fmt.allocPrint(ar, "{s} (library)", .{lm.name}) catch return null) catch return null;
        ids.append(ar, null) catch return null;
        lib.append(ar, k) catch return null;
    }
    var cur: usize = 0;
    for (ids.items, 0..) |x, k| if (x != null and x.? == current) {
        cur = k;
    };
    const chosen = app.choiceRow(label, names.items, cur, n) orelse return null;
    if (lib.items[chosen]) |k| return app.actM(key, .addMaterial, .{manufacture.library[k]}) catch null;
    return ids.items[chosen].?;
}

/// A process choice, as `materialChoice`, from the document's profiles and
/// the built-ins.
fn processChoiceRow(current: ObjectId, key: u64, n: usize) ?ObjectId {
    const m = &doc.state.model;
    const prc = layout.model.process;
    const ar = dvui.currentWindow().arena();
    var names: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(?ObjectId) = .empty;
    var adds: std.ArrayList(?usize) = .empty;
    names.append(ar, "none") catch return null;
    ids.append(ar, .none) catch return null;
    adds.append(ar, null) catch return null;
    for (m.processes.items) |pr| {
        names.append(ar, pr.profile.name) catch return null;
        ids.append(ar, pr.id) catch return null;
        adds.append(ar, null) catch return null;
    }
    for (prc.builtins, 0..) |b, k| {
        if (!processOffered(b)) continue;
        const have = for (m.processes.items) |pr| {
            if (std.mem.eql(u8, pr.profile.name, b.name)) break true;
        } else false;
        if (have) continue;
        names.append(ar, std.fmt.allocPrint(ar, "{s} (built in)", .{b.name}) catch return null) catch return null;
        ids.append(ar, null) catch return null;
        adds.append(ar, k) catch return null;
    }
    var cur: usize = 0;
    for (ids.items, 0..) |x, k| if (x != null and x.? == current) {
        cur = k;
    };
    const chosen = app.choiceRow("Process", names.items, cur, n) orelse return null;
    if (adds.items[chosen]) |k| return app.actM(key, .addProcess, .{prc.builtins[k]}) catch null;
    return ids.items[chosen].?;
}

/// Plan `id`'s editor: its name and whether it is the one exported; its
/// parts and their materials; its operations, each with its process,
/// passes, the layers it makes and their colours; the warnings.
pub fn planEditor(id: ObjectId) void {
    const saved_group = app.pushGroup("plan");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const pi = m.planIndex(id) orelse return;
    const p = m.plans.items[pi].*;
    const ar = dvui.currentWindow().arena();
    app.heading("Plan", .{}, 100);
    if (app.textProp("Name", p.name, 101)) |v| {
        var n = planCopy(p);
        n.name = v;
        app.actM(app.mergeKey(.{ "plan name", id }), .setPlan, .{ id, n }) catch {};
    }
    // Its own output: its parts' prints and its cutting and engraving
    // drawings, into its folder.
    app.keyButton(@src(), "write-files-for-this-plan", 0, .{ .expand = .horizontal, .id_extra = 105 });
    if (writingFiles(id)) app.keyButton(@src(), "stop-writing-files", 0, .{ .expand = .horizontal, .id_extra = 107 });
    app.propText("Folder", "{s}", .{layout.produce.folder(ar, doc.file_path, p) catch ""}, 106);
    // The active plan: the one the canvas's colours and a plain 3MF
    // export follow.
    if (layout.model.refId(m.active_plan) == id) {
        app.propText("Active", "{s}", .{"this plan"}, 102);
    } else app.keyButton(@src(), "make-this-plan-active", 0, .{ .expand = .horizontal, .id_extra = 102 });

    if (canvas_grids.measureProp("Max error, mm", p.tolerance, 0.001, 1, 104)) |v| {
        var n = planCopy(p);
        n.tolerance = v;
        app.actM(app.mergeKey(.{ "plan tolerance", id }), .setPlan, .{ id, n }) catch {};
    }
    if (slicing.canSlice(p)) slicing.section(id, p);
    planChecksSection(id);
    overhangsSection(id, p);

    // Parts, each with its material.
    app.heading("Parts", .{}, 110);
    for (p.parts, 0..) |pt, k| {
        const key = app.mergeKey(.{ "part material", id, k, m.materials.items.len });
        app.listItem("plan.part", app.panelNameOf(layout.model.refId(pt.panel)));
        if (materialChoice(app.panelNameOf(layout.model.refId(pt.panel)), layout.model.refId(pt.material), key, 111 + k)) |mid| {
            var n = planCopy(p);
            @constCast(n.parts)[k].material = doc.state.model.refFor(layout.model.manufacture.DocMaterial, mid);
            n.operations = manufacture.followed(ar, m, p, n) catch n.operations;
            app.actM(key, .setPlan, .{ id, n }) catch {};
        }
        // Printed: which side of it is on the bed.
        const printed = if (layout.produce.printing(ar, m, p, layout.model.refId(pt.panel))) |on| on != null else |_| false;
        if (printed) {
            app.listItem("plan.part-bed", app.panelNameOf(layout.model.refId(pt.panel)));
            if (bedSideRow(pt.bed, 2311 + k)) |side| {
                const n = planCopy(p);
                @constCast(n.parts)[k].bed = side;
                app.act(.setPlan, .{ id, n }) catch {};
            }
        }
        // A panel that folds: made as a folding board (plan 8).
        const folds = if (m.panelIndex(layout.model.refId(pt.panel))) |pn| m.panels.items[pn].part.folds.len > 0 else false;
        if (folds) {
            var on = pt.leaves;
            if (app.tcheckbox(@src(), &on, "Folding board: leaves and a wrap", .{ .id_extra = 2111 + k })) {
                const n = planCopy(p);
                @constCast(n.parts)[k].leaves = on;
                app.act(.setPlan, .{ id, n }) catch {};
            }
            if (pt.leaves) if (canvas_grids.measureProp("Wrap round the edge, mm", pt.wrap, 5, 100, 2211 + k)) |v| {
                const n = planCopy(p);
                @constCast(n.parts)[k].wrap = v;
                app.actM(app.mergeKey(.{ "part wrap", id, k }), .setPlan, .{ id, n }) catch {};
            };
        }
    }
    {
        var names: std.ArrayList([]const u8) = .empty;
        var pids: std.ArrayList(ObjectId) = .empty;
        names.append(ar, "choose a panel") catch return;
        pids.append(ar, .none) catch return;
        for (m.panels.items) |pn| {
            // Only panels are parts: a shape not promoted is never made.
            if (pn.id == .none or !pn.part.on or p.part(pn.id) != null) continue;
            names.append(ar, doc.state.model.nameOf(pn)) catch return;
            pids.append(ar, pn.id) catch return;
        }
        if (names.items.len > 1) if (app.choiceRow("Add a part", names.items, 0, 180)) |k| {
            var n = planCopy(p);
            var parts: std.ArrayList(manufacture.Part) = .empty;
            parts.appendSlice(ar, n.parts) catch return;
            parts.append(ar, .{ .panel = doc.state.model.refFor(layout.model.Face, pids.items[k]) }) catch return;
            n.parts = parts.items;
            app.act(.setPlan, .{ id, n }) catch {};
        };
    }

    stockEditor(id, p);

    // Operations, in order (a new one goes last).
    app.heading("Operations", .{}, 189);
    app.keyButton(@src(), "add-an-operation", 0, .{ .expand = .horizontal, .id_extra = 190 });
    for (0..p.operations.len) |k| operationEditor(id, p, k, 200 + 100 * k) catch {};

    // What is worth a second look.
    const ws = std.mem.concat(ar, manufacture.Warning, &.{ beds.findLimits(ar, p) catch &.{}, finishes.findLost(ar, id) catch &.{}, worthSaying(ar, p, manufacture.warnings(ar, m, p) catch &.{}) }) catch return;
    app.headingAs("plan.warnings", "{s}", .{if (ws.len == 0) "No warnings" else "Warnings"}, 95);
    for (ws, 0..) |w, k| {
        var buf: [400]u8 = undefined;
        var tl = dvui.textLayout(@src(), .{}, .{ .id_extra = 96 + 1000 * k, .expand = .horizontal, .background = false, .margin = .{ .y = 2 } });
        tl.addText(app.warningText(&buf, w), .{ .color_text = .{ .color = app.colors.overflow } });
        tl.deinit();
    }
    app.endSection();
    app.keyButton(@src(), "remove-this-plan", 0, .{ .expand = .horizontal, .id_extra = 98, .margin = .{ .y = 10 } });
}

/// How large the sheets of plan `id`'s materials are, those it prints on,
/// cuts or marks: a size by name, then its own.
fn stockEditor(id: ObjectId, p: manufacture.Plan) void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const mats = beds.sheetMaterials(ar, p) catch return;
    if (mats.len == 0) return;
    app.heading("Sheets", .{}, 2400);
    for (mats, 0..) |mat, k| {
        const name = m.materials.items[m.materialIndex(mat) orelse continue].material.name;
        const has = p.stockOf(mat);
        const named = if (has) |s| s.named() else null;
        const own = has != null and named == null;
        var names: std.ArrayList([]const u8) = .empty;
        names.append(ar, i18n.text("Size not set")) catch return;
        for (manufacture.stock_sizes) |s| names.append(ar, s.name) catch return;
        if (own) names.append(ar, i18n.text("Its own size")) catch return;
        const now: usize = if (named) |i| i + 1 else if (own) names.items.len - 1 else 0;
        var next = has;
        var changed = false;
        app.listItem("plan.sheet", name);
        if (app.choiceRow(name, names.items, now, 2401 + 10 * k)) |c| if (!(own and c == now)) {
            changed = true;
            next = if (c == 0) null else .{ .material = m.refFor(manufacture.DocMaterial, mat), .w = manufacture.stock_sizes[c - 1].w, .h = manufacture.stock_sizes[c - 1].h };
        };
        if (has) |s| {
            app.listItem("plan.sheet-width", name);
            if (canvas_grids.measureProp("Sheet width, mm", s.w, 10, 10000, 2402 + 10 * k)) |v| {
                next.?.w = v;
                changed = true;
            }
            app.listItem("plan.sheet-height", name);
            if (canvas_grids.measureProp("Sheet height, mm", s.h, 10, 10000, 2403 + 10 * k)) |v| {
                next.?.h = v;
                changed = true;
            }
        }
        if (!changed) continue;
        var n = planCopy(p);
        var stock: std.ArrayList(manufacture.Stock) = .empty;
        for (p.stock) |s| if (layout.model.refId(s.material) != mat) stock.append(ar, s) catch return;
        if (next) |s| stock.append(ar, s) catch return;
        n.stock = stock.items;
        app.actM(app.mergeKey(.{ "plan sheet", id, mat }), .setPlan, .{ id, n }) catch {};
    }
}

/// `ws` without the layers no operation makes that hold nothing (a panel's
/// Text with no text on it): there is nothing to make.
fn worthSaying(ar: std.mem.Allocator, p: manufacture.Plan, ws: []const manufacture.Warning) []const manufacture.Warning {
    const m = &doc.state.model;
    // As worked out for the view shown (any plan's: what a layer holds is
    // the panel's), or for this one with none shown.
    const viewed = for (0..docviews.max_views) |v| {
        if (app.vl.open[v] and app.vl.views[v].kind == .manufacture) break true;
    } else false;
    const parts = if (viewed) doc.mfg_parts else app.mfgGeometry(p);
    var out: std.ArrayList(manufacture.Warning) = .empty;
    for (ws) |w| {
        const nothing = w.kind == .unmade_layer and for (parts) |pt| {
            if (pt.panel >= m.panels.items.len or m.panels.items[pt.panel].id != w.panel) continue;
            break for (pt.layers) |l| {
                if (std.mem.eql(u8, l.name, w.layer) and l.region.loops.len > 0) break false;
            } else true;
        } else false;
        if (!nothing) out.append(ar, w) catch return ws;
    }
    return out.items;
}

/// A print operation's imposition (plan 5): the build sheets whose pieces
/// it lays out on media, how they are cut, and their backs.
fn imposeEditor(id: ObjectId, p: manufacture.Plan, k: usize, n0: usize) void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const op = p.operations[k];
    var on = op.impose != null;
    if (app.tcheckbox(@src(), &on, "Lay pieces out on sheets", .{ .id_extra = n0 })) {
        const n = planCopy(p);
        @constCast(n.operations)[k].impose = if (on) imp: {
            // Every build sheet to start with.
            var ids: std.ArrayList(layout.space_list.RefOf(layout.model.LegendSheet)) = .empty;
            for (m.sheets.items) |sh| if (m.buildOf(sh.id) != null) ids.append(ar, layout.space_list.refTo(layout.model.LegendSheet, sh)) catch {};
            break :imp manufacture.Imposition{ .sheets = ids.items };
        } else null;
        app.act(.setPlan, .{ id, n }) catch {};
        return;
    }
    const imp = op.impose orelse return;
    var next = imp;
    var changed = false;
    // Its build sheets, each on or off.
    for (m.sheets.items, 0..) |sh, j| {
        if (m.buildOf(sh.id) == null) continue;
        var in = for (imp.sheets) |sid| {
            if (layout.model.refId(sid) == sh.id) break true;
        } else false;
        if (app.tcheckbox(@src(), &in, sh.name, .{ .id_extra = n0 + 1 + j })) {
            var ids: std.ArrayList(layout.space_list.RefOf(layout.model.LegendSheet)) = .empty;
            for (imp.sheets) |sid| if (layout.model.refId(sid) != sh.id) ids.append(ar, sid) catch {};
            if (in) ids.append(ar, layout.space_list.refTo(layout.model.LegendSheet, sh)) catch {};
            next.sheets = ids.items;
            changed = true;
        }
    }
    // Panels printed whole (plan 8), tiled when bigger than the media.
    for (m.panels.items, 0..) |pn, j| {
        if (!pn.part.on) continue;
        var in = for (imp.panels) |pid| {
            if (layout.model.refId(pid) == pn.id) break true;
        } else false;
        const label = std.fmt.allocPrint(ar, "Whole: {s}", .{doc.state.model.nameOf(pn)}) catch continue;
        if (app.tcheckbox(@src(), &in, label, .{ .id_extra = n0 + 3000 + j })) {
            var ids: std.ArrayList(layout.space_list.RefOf(layout.model.Face)) = .empty;
            for (imp.panels) |pid| if (layout.model.refId(pid) != pn.id) ids.append(ar, pid) catch {};
            if (in) ids.append(ar, layout.space_list.refTo(layout.model.Face, pn)) catch {};
            next.panels = ids.items;
            changed = true;
        }
    }
    // An article as a booklet (plan 10).
    if (m.articles.items.len > 0) {
        var names: std.ArrayList([]const u8) = .empty;
        names.append(ar, "None") catch {};
        var current: usize = 0;
        for (m.articles.items, 1..) |article, j| {
            names.append(ar, article.name) catch {};
            if (article.id == layout.model.refId(imp.article)) current = j;
        }
        if (app.choiceRow("Booklet", names.items, current, n0 + 80)) |c| {
            next.article = if (c == 0) .{} else layout.space_list.refTo(layout.model.Article, m.articles.items[c - 1]);
            changed = true;
        }
        if (imp.article.obj() != null) {
            const binds = [_][]const u8{ manufacture.Binding.saddle_stitch.label(), manufacture.Binding.cut_and_stack.label() };
            if (app.choiceRow("Binding", &binds, @backingInt(imp.binding), n0 + 81)) |c| {
                next.binding = @fromBackingInt(@intCast(c));
                changed = true;
            }
            if (imp.binding == .saddle_stitch) if (canvas_grids.measureProp("Paper thickness, mm", imp.paper, 0, 2, n0 + 82)) |v| {
                next.paper = v;
                changed = true;
            };
        }
    }
    if (imp.panels.len > 0) {
        const joins = [_][]const u8{ manufacture.Join.overlap.label(), manufacture.Join.butt.label() };
        if (app.choiceRow("Tiles meet by", &joins, @backingInt(imp.join), n0 + 75)) |c| {
            next.join = @fromBackingInt(@intCast(c));
            changed = true;
        }
        if (imp.join == .overlap) if (canvas_grids.measureProp("Overlap, mm", imp.overlap, 1, 50, n0 + 76)) |v| {
            next.overlap = v;
            changed = true;
        };
    }
    var media_names: [manufacture.media_sizes.len + 1][]const u8 = undefined;
    var current: usize = manufacture.media_sizes.len;
    for (manufacture.media_sizes, 0..) |md, j| {
        media_names[j] = md.name;
        if (std.mem.eql(u8, md.name, imp.media.name)) current = j;
    }
    media_names[manufacture.media_sizes.len] = "Custom";
    if (app.choiceRow("Media", &media_names, current, n0 + 60)) |c| if (c < manufacture.media_sizes.len) {
        next.media = manufacture.media_sizes[c];
        next.media.margin = imp.media.margin;
        changed = true;
    };
    if (current == manufacture.media_sizes.len) {
        if (canvas_grids.measureProp("Media width, mm", imp.media.w, 10, 5000, n0 + 61)) |v| {
            next.media.w = v;
            next.media.name = "Custom";
            changed = true;
        }
        if (canvas_grids.measureProp("Media height, mm", imp.media.h, 10, 5000, n0 + 62)) |v| {
            next.media.h = v;
            next.media.name = "Custom";
            changed = true;
        }
    }
    var land = imp.landscape;
    if (app.tcheckbox(@src(), &land, "Landscape", .{ .id_extra = n0 + 63 })) {
        next.landscape = land;
        changed = true;
    }
    if (canvas_grids.measureProp("Printer margin, mm", imp.media.margin, 0, 100, n0 + 64)) |v| {
        next.media.margin = v;
        changed = true;
    }
    const methods = [_][]const u8{ manufacture.CutMethod.guillotine.label(), manufacture.CutMethod.scissors.label(), manufacture.CutMethod.cutter.label() };
    if (app.choiceRow("Cut with", &methods, @backingInt(imp.method), n0 + 65)) |c| {
        next.method = @fromBackingInt(@intCast(c));
        changed = true;
    }
    if (canvas_grids.measureProp("Bleed, mm", imp.bleed, 0, 20, n0 + 66)) |v| {
        next.bleed = v;
        changed = true;
    }
    if (canvas_grids.measureProp("Gutter, mm", imp.gutterFor(), 0, 100, n0 + 67)) |v| {
        next.gutter = v;
        changed = true;
    }
    var turn = imp.turn;
    if (app.tcheckbox(@src(), &turn, "Turn pieces to fit more", .{ .id_extra = n0 + 68 })) {
        next.turn = turn;
        changed = true;
    }
    const flips = [_][]const u8{ manufacture.BackFlip.none.label(), manufacture.BackFlip.long_edge.label(), manufacture.BackFlip.short_edge.label() };
    if (app.choiceRow("Backs", &flips, @backingInt(imp.backs), n0 + 69)) |c| {
        next.backs = @fromBackingInt(@intCast(c));
        changed = true;
    }
    if (imp.backs != .none) {
        if (canvas_grids.measureProp("Back offset across, mm", imp.back_offset.x, -50, 50, n0 + 70)) |v| {
            next.back_offset.x = v;
            changed = true;
        }
        if (canvas_grids.measureProp("Back offset up, mm", imp.back_offset.y, -50, 50, n0 + 71)) |v| {
            next.back_offset.y = v;
            changed = true;
        }
    }
    if (imposedOf(id, k)) |im| {
        app.propText("Sheets", "{d} for {d} piece{s}", .{ im.sheets.len, im.pieces.len, if (im.pieces.len == 1) "" else "s" }, n0 + 72);
        if (im.sheets.len > 0) app.propText("Per sheet", "{d}", .{im.sheets[0].cells.len}, n0 + 73);
        if (im.skipped.len > 0) app.propText("Too big", "{d} piece{s} fit no sheet", .{ im.skipped.len, if (im.skipped.len == 1) "" else "s" }, n0 + 74);
        if (im.pages_too_big) app.propText("Pages", "two pages don't fit inside the printer's margin", .{}, n0 + 83);
    }
    if (changed) {
        const n = planCopy(p);
        @constCast(n.operations)[k].impose = next;
        app.actM(app.mergeKey(.{ "imposition", id, k }), .setPlan, .{ id, n }) catch {};
    }
}

/// Plan `id`'s operation `k`'s imposition worked out over the document's
/// current placements (this frame's arena); null when it imposes nothing.
fn imposedOf(id: ObjectId, k: usize) ?layout.produce.Imposed {
    const m = &doc.state.model;
    const p = m.plans.items[m.planIndex(id) orelse return null].*;
    return layout.produce.imposedOf(dvui.currentWindow().arena(), m, p, k, doc.state.solved) catch null;
}

/// Operation `k` of plan `p`: shown in the view, moved, removed; its name,
/// process and passes; the stackup layers it makes, each with a colour.
fn operationEditor(id: ObjectId, p: manufacture.Plan, k: usize, n0: usize) !void {
    const saved_group = app.pushGroup("plan.operation");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const op = p.operations[k];
    app.headingAs(app.scopeIdN("plan.operation", k + 1), "{d}. {s}", .{ k + 1, op.name }, n0);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n0 });
        defer row.deinit();
        var shown = app.opShown(id, k);
        if (app.tcheckbox(@src(), &shown, "Shown", .{ .id_extra = n0 })) {
            if (shown) _ = doc.op_hidden.remove(app.opKey(id, k)) else doc.op_hidden.put(doc.state.gpa, app.opKey(id, k), {}) catch {};
        }
        if (k > 0) app.keyButton(@src(), "earlier", @intCast(k), .{ .id_extra = n0 + 1 });
        if (k + 1 < p.operations.len) app.keyButton(@src(), "later", @intCast(k), .{ .id_extra = n0 + 2 });
        app.keyButton(@src(), "remove", @intCast(k), .{ .id_extra = n0 + 3 });
    }
    if (app.textProp("Name", op.name, n0 + 4)) |v| {
        const n = planCopy(p);
        @constCast(n.operations)[k].name = v;
        app.actM(app.mergeKey(.{ "operation name", id, k }), .setPlan, .{ id, n }) catch {};
    }
    const pkey = app.mergeKey(.{ "operation process", id, k, m.processes.items.len });
    if (processChoiceRow(layout.model.refId(op.process), pkey, n0 + 5)) |pid| {
        var n = planCopy(p);
        @constCast(n.operations)[k].process = doc.state.model.refFor(layout.model.Process, pid);
        n.operations = try manufacture.followed(ar, m, p, n);
        app.actM(pkey, .setPlan, .{ id, n }) catch {};
    }
    if (m.profileById(layout.model.refId(op.process))) |pr| if (beds.sizeOf(pr.params)) |s| {
        if (s.high > 0) app.propText("Builds up to", "{d:.0} × {d:.0} × {d:.0} mm", .{ s.w, s.d, s.high }, n0 + 9) else app.propText("Bed", "{d:.0} × {d:.0} mm", .{ s.w, s.d }, n0 + 9);
    };
    if (canvas_grids.numberProp("Passes", @floatFromInt(op.passes), 1, 100, n0 + 6)) |v| {
        const n = planCopy(p);
        @constCast(n.operations)[k].passes = @intFromFloat(@round(v));
        app.actM(app.mergeKey(.{ "operation passes", id, k }), .setPlan, .{ id, n }) catch {};
    }
    if (m.profileById(layout.model.refId(op.process))) |pr| if (pr.kind() == .print) imposeEditor(id, p, k, n0 + 200);
    if (m.profileById(layout.model.refId(op.process))) |pr| if (pr.kind() == .fdm) {
        app.bedEditor(id, p, k, n0 + 200);
        objectsEditor(id, p, k, n0 + 200);
        finishes.editor(id, p, k, 10_000 * (k + 1));
    };
    if (opCheckCounts(id, k)) |cc| {
        app.propText("Checked", "{d} failing, {d} marginal · {d} paths", .{ cc.fails, cc.marginal, cc.paths }, n0 + 7);
        // Check by check, those with findings: what they found.
        for (std.enums.values(layout.check.Kind), 0..) |kind, ki| {
            var fl: usize = 0;
            var mg: usize = 0;
            var worst_value: ?f64 = null;
            for (doc.plan_checks) |oc| if (oc.op == k) for (oc.report.findings) |f| if (f.kind == kind) {
                if (f.verdict == .fail) fl += 1 else mg += 1;
                if (worst_value == null or f.value < worst_value.?) worst_value = f.value;
            };
            if (fl + mg == 0) continue;
            app.listItem("plan.operation.check", kind.label());
            const unit: []const u8 = switch (kind) {
                .corner => "°",
                .radius, .hole, .cap, .depth, .small_drill, .mask_web => " mm",
                .piece => " mm²",
                else => "",
            };
            if (unit.len > 0)
                app.propText(kind.label(), "{d} failing, {d} marginal · least {d:.2}{s}", .{ fl, mg, worst_value.?, unit }, n0 + 80 + ki)
            else
                app.propText(kind.label(), "{d} failing, {d} marginal", .{ fl, mg }, n0 + 80 + ki);
        }
    }
    const prof = m.profileById(layout.model.refId(op.process));
    // Each part's stackup layers: made by it or not, and in what colour.
    var j: usize = 0;
    for (p.parts) |pt| {
        const pidx = m.panelIndex(layout.model.refId(pt.panel)) orelse continue;
        const pn = m.panels.items[pidx].*;
        const mat: ?manufacture.Material = if (m.materialIndex(layout.model.refId(pt.material))) |mi| m.materials.items[mi].material else null;
        const palette: []const manufacture.Finish = if (prof != null and mat != null) try manufacture.results(ar, prof.?.kind(), mat.?) else &.{};
        for (pn.part.fab.layers) |l| {
            defer j += 1;
            const ti: ?usize = for (op.targets, 0..) |t, x| {
                if (t.panel.eql(pt.panel) and std.mem.eql(u8, t.layer, l.name)) break x;
            } else null;
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n0 + 10 + j });
            defer row.deinit();
            var on = ti != null;
            const label = try std.fmt.allocPrint(ar, "{s} · {s}", .{ doc.state.model.nameOf(pn), l.name });
            if (app.tcheckbox(@src(), &on, label, .{ .id_extra = n0 + 10 + j })) {
                const n = planCopy(p);
                var ts: std.ArrayList(manufacture.Target) = .empty;
                for (op.targets) |t| if (!(t.panel.eql(pt.panel) and std.mem.eql(u8, t.layer, l.name))) try ts.append(ar, t);
                if (on) try ts.append(ar, try manufacture.targetOf(ar, if (prof) |x| x.kind() else null, mat, pt.panel, l));
                @constCast(n.operations)[k].targets = ts.items;
                app.act(.setPlan, .{ id, n }) catch {};
                return;
            }
            const x = ti orelse continue;
            // (What is cut away has none.)
            if (l.op == .subtract) continue;
            // Its colour: none, or one the process gives on this material.
            const cur = op.targets[x].colour;
            if (palette.len == 0 and cur == null) continue;
            var names: std.ArrayList([]const u8) = .empty;
            try names.append(ar, i18n.text("no color of its own"));
            for (palette) |f| try names.append(ar, f.name);
            var at: usize = 0;
            if (cur) |c| {
                for (palette, 1..) |f, q| if (std.mem.eql(u8, f.name, c.name)) {
                    at = q;
                };
                if (at == 0) {
                    try names.append(ar, try std.fmt.allocPrint(ar, "{s} (not available)", .{c.name}));
                    at = names.items.len - 1;
                }
            }
            var choice = at;
            if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n0 + 10 + j }) and choice != at and choice <= palette.len) {
                const n = planCopy(p);
                const ts = @constCast(@constCast(n.operations)[k].targets);
                ts[x].colour = if (choice == 0) null else palette[choice - 1];
                app.act(.setPlan, .{ id, n }) catch {};
            }
        }
    }
}

/// The materials: how many, and new ones from the library.
pub fn materialsProperties() void {
    const saved_group = app.pushGroup("materials");
    defer app.popGroup(saved_group);
    app.propText("Materials", "{d}", .{doc.state.model.materials.items.len}, 1);
    app.heading("Add from the library", .{}, 10);
    for (manufacture.library, 0..) |lm, i| {
        app.keyButtonText(@src(), lm.name, @intCast(i), .{ .expand = .horizontal, .id_extra = 11 + i, .tag = app.listTag("materials.library", lm.name) });
    }
}

/// A material: its name; what it is, how it comes, its surface and
/// colours; the plans' parts made of it; its removal while unused.
pub fn materialProperties(id: ObjectId) void {
    const saved_group = app.pushGroup("material");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const i = m.materialIndex(id) orelse return;
    const x = m.materials.items[i].material;
    if (app.textProp("Name", x.name, 1)) |v| {
        var n = x;
        n.name = v;
        app.actM(app.mergeKey(.{ "material name", id }), .setMaterial, .{ id, n }) catch {};
    }
    app.propText("Kind", "{s}", .{x.kind.label()}, 2);
    app.propText("Comes as", "{s}", .{x.form.label()}, 3);
    app.propText("Surface", "{s}", .{x.surface.label()}, 4);
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    for (x.finishes, 0..) |f, k| w.print("{s}{s}", .{ if (k > 0) ", " else "", f.name }) catch break;
    app.propText("Colors", "{s}", .{w.buffered()}, 5);
    if (x.core) |c| app.propText("Under it", "{s}", .{c.name}, 6);
    if (x.thicknesses.len > 0) {
        var tb: [128]u8 = undefined;
        var tw: std.Io.Writer = .fixed(&tb);
        for (x.thicknesses, 0..) |t, k| tw.print("{s}{d}", .{ if (k > 0) ", " else "", t }) catch break;
        app.propText("Thicknesses, mm", "{s}", .{tw.buffered()}, 7);
    }
    app.heading("Used by", .{}, 20);
    var used: usize = 0;
    for (m.plans.items, 0..) |pl, k| for (pl.parts) |pt| if (layout.model.refId(pt.material) == id) {
        var lb: [160]u8 = undefined;
        const text = std.fmt.bufPrint(&lb, "{s}: {s}", .{ pl.name, app.panelNameOf(layout.model.refId(pt.panel)) }) catch pl.name;
        app.keyButtonText(@src(), text, app.idArg(pl.id), .{ .expand = .horizontal, .id_extra = 21 + 50 * k + used, .tag = app.listTag("material.plan", text) });
        used += 1;
    };
    if (used == 0) {
        app.propText("Parts", "none", .{}, 19);
        app.keyButton(@src(), "remove-this-material", 0, .{ .expand = .horizontal, .id_extra = 18, .margin = .{ .y = 8 } });
    }
}

/// A plan's checks, last run (by hand: C in its view, or Check this plan):
/// each operation's, per part it works on, against its own process, with
/// its simulation; drawn in the plan's view under the operation's layer.
pub const OpChecked = struct {
    op: usize,
    panel: usize,
    report: layout.check.Report,
    areas: []const ?geom.fill.Region,
};

var plan_findings_shown = true;

var plan_simulation_shown = true;

pub fn planChecksFor(id: ObjectId) bool {
    return doc.plan_checks_plan == id and doc.plan_checks_gen == doc.doc_generation and doc.plan_checks_arena != null;
}

pub fn clearPlanChecks() void {
    if (doc.plan_checks_arena) |*ar| ar.deinit();
    doc.plan_checks_arena = null;
    doc.plan_checks = &.{};
    doc.plan_checks_plan = .none;
}

/// How part `panel` of `plan` stands on the bed of what prints it.
pub fn standingOf(a: std.mem.Allocator, plan: manufacture.Plan, panel: usize) layout.fab.Standing {
    const m = &doc.state.model;
    const on = (layout.produce.printing(a, m, plan, m.panels.items[panel].id) catch null) orelse return .as_designed;
    const placed = app.placedOf(.{ .panel = panel }) orelse return .as_designed;
    return layout.fab.standing(a, m, plan, on, panel, placed, app.faceTable()) catch .as_designed;
}

/// A check's findings and simulated paths where they are once the part
/// stands as it is printed.
fn standReport(a: std.mem.Allocator, r: *layout.check.Report, stands: layout.fab.Standing) void {
    if (!stands.over) return;
    const m = stands.map();
    const found = a.dupe(layout.check.Finding, r.findings) catch return;
    for (found) |*f| {
        f.box = geom.Box.empty
            .addPoint(m.apply(.{ .x = f.box.x0, .y = f.box.y0 }))
            .addPoint(m.apply(.{ .x = f.box.x1, .y = f.box.y1 }));
        if (f.area) |o| f.area = o.transformed(a, m) catch null;
    }
    const paths = a.dupe(@TypeOf(r.paths[0]), r.paths) catch return;
    for (paths) |*p| {
        const pts = a.alloc(geom.Point, p.points.len) catch return;
        for (p.points, pts) |q, *o| o.* = m.apply(q);
        p.points = pts;
    }
    r.findings = found;
    r.paths = paths;
}

/// Checks plan `id`: every operation, on each part it works on.
pub fn runPlanChecks(id: ObjectId) void {
    const m = &doc.state.model;
    const pi = m.planIndex(id) orelse return;
    const plan = m.plans.items[pi].*;
    if (doc.state.placed_rev != m.revision) {
        app.tell("The panels are still being laid out: check again in a moment. ");
        return;
    }
    if (doc.check_cache != null and doc.check_cache_gen != doc.doc_generation) {
        doc.check_cache.?.deinit();
        doc.check_cache = null;
    }
    if (doc.check_cache == null) {
        doc.check_cache = .init(doc.state.gpa);
        doc.check_cache_gen = doc.doc_generation;
    }
    clearPlanChecks();
    doc.plan_checks_arena = .init(doc.state.gpa);
    const a = doc.plan_checks_arena.?.allocator();
    var list: std.ArrayList(OpChecked) = .empty;
    const t0 = std.Io.Clock.awake.now(dvui.io);
    var fails: usize = 0;
    var marginal: usize = 0;
    for (plan.operations, 0..) |op, k| {
        const prof = m.profileById(layout.model.refId(op.process)) orelse continue;
        for (plan.parts) |pt| {
            const panel = m.panelIndex(layout.model.refId(pt.panel)) orelse continue;
            const placed = app.placedOf(.{ .panel = panel }) orelse continue;
            const any = for (op.targets) |t| {
                if (t.panel.eql(pt.panel)) break true;
            } else false;
            if (!any) continue;
            var report = layout.check.runWith(a, m, panel, placed, app.faceTable(), &doc.check_cache.?, .{ .profile = prof.*, .targets = op.targets, .tolerance = plan.tolerance }) catch continue;
            // A board house's own: drills, mask webs, silkscreen on
            // openings, copper at the edge (`gerber.check`).
            if (prof.params == .pcb) pcb: {
                const pr = prof.params.pcb;
                const board = layout.produce.pcbBoard(a, m, plan, k, panel, placed, app.faceTable(), pr) catch break :pcb;
                const probs = layout.gerber.check(a, board, .{ .min_drill = layout.model.measure.mmOf(pr.min_drill), .min_mask_web = layout.model.measure.mmOf(pr.min_mask_web) }, @min(plan.tolerance, 0.01)) catch break :pcb;
                var all: std.ArrayList(layout.check.Finding) = .empty;
                all.appendSlice(a, report.findings) catch break :pcb;
                for (probs) |pb| {
                    const kind: layout.check.Kind = switch (pb.kind) {
                        .small_drill => .small_drill,
                        .mask_web => .mask_web,
                        .silk_on_opening => .silk_on_opening,
                        .copper_at_edge => .copper_at_edge,
                        .plated_shape => .plated_shape,
                    };
                    const v: layout.check.Verdict = if (pb.fails) .fail else .marginal;
                    all.append(a, .{ .kind = kind, .verdict = v, .box = pb.box, .area = pb.area, .value = pb.value }) catch break :pcb;
                    if (v == .fail or report.worst.get(kind) == .pass) report.worst.set(kind, v);
                }
                report.findings = all.items;
            }
            standReport(a, &report, standingOf(a, plan, panel));
            const areas = a.alloc(?geom.fill.Region, report.findings.len) catch return;
            for (report.findings, areas) |f, *r| {
                r.* = null;
                switch (f.verdict) {
                    .fail => fails += 1,
                    .marginal => marginal += 1,
                    .pass => {},
                }
                const o = f.area orelse continue;
                var loops: std.ArrayList([]const geom.Point) = .empty;
                for (o.wires) |cn| {
                    const pts = geom.grow.flatten(a, cn, report.tolerance) catch continue;
                    loops.append(a, pts) catch continue;
                }
                r.* = geom.fill.nonzero(a, loops.items, report.tolerance * 1e-3) catch null;
            }
            list.append(a, .{ .op = k, .panel = panel, .report = report, .areas = areas }) catch return;
        }
    }
    doc.plan_checks = list.items;
    doc.plan_checks_plan = id;
    doc.plan_checks_rev = signals.turn();
    doc.plan_checks_gen = doc.doc_generation;
    const ms = @as(f64, @floatFromInt(t0.durationTo(std.Io.Clock.awake.now(dvui.io)).nanoseconds)) / 1e6;
    app.tellFmt("Checked {s}'s {d} operation{s} in {d:.0} ms: {d} failing, {d} marginal. ", .{ plan.name, plan.operations.len, if (plan.operations.len == 1) "" else "s", ms, fails, marginal });
    redraw.ask();
}

/// A plan whose checks run once its panels are laid out (Make as a PCB).
pub var checks_pending: ObjectId = .none;

/// Runs the pending plan's checks once the panels are laid out; each frame.
pub fn runPendingChecks() void {
    if (checks_pending == .none) return;
    const m = &doc.state.model;
    if (m.planIndex(checks_pending) == null) {
        checks_pending = .none;
        return;
    }
    if (doc.state.placed_rev != m.revision) {
        redraw.ask();
        return;
    }
    const id = checks_pending;
    checks_pending = .none;
    runPlanChecks(id);
    doc.state.context = .{ .plan = id };
}

/// Panel `pi` made as a PCB (the owner, 2026-12-09): its stack a 1.6 mm
/// board, its fills, ink and text silkscreen on its face, a layer for
/// each fill style giving a finish of its own (exposed copper, bare FR-4,
/// copper under mask: its mask-free areas), its holes through; an FR-4
/// material in `mask` solder mask ("green", "blue", "red", "black",
/// "white" or "yellow"), the generic board house, and the plan "<panel>
/// as a PCB" making it (made again in place when it is there), made
/// active, shown and checked once laid out. Each step undoes on its own.
/// The plan's ID, or null.
pub fn makeAsPcb(pi: usize, mask: []const u8) ?ObjectId {
    const m = &doc.state.model;
    const Mf = layout.model.manufacture;
    const al = std.heap.smp_allocator;
    var nb: [64]u8 = undefined;
    const lib_name = std.fmt.bufPrint(&nb, "FR-4 PCB, {s} solder mask", .{mask}) catch "";
    const mat_lib = Mf.libraryMaterial(lib_name) orelse Mf.libraryMaterial("FR-4 PCB, green solder mask").?;
    const fin = Mf.results(al, .pcb, mat_lib) catch return null;
    const pid = m.panels.items[pi].id;
    var layers: std.ArrayList(layout.model.FabLayer) = .empty;
    var targets: std.ArrayList(Mf.Target) = .empty;
    const silk = fin[0];
    const Add = struct {
        fn one(ls: *std.ArrayList(layout.model.FabLayer), ts: *std.ArrayList(Mf.Target), panel: ObjectId, l: layout.model.FabLayer, colour: ?Mf.Finish) !void {
            try ls.append(std.heap.smp_allocator, l);
            try ts.append(std.heap.smp_allocator, .{ .panel = doc.state.model.refFor(layout.model.Face, panel), .layer = l.name, .colour = colour });
        }
    };
    Add.one(&layers, &targets, pid, .{ .name = "Board", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = layout.model.measure.mm(1.6), .op = .{ .add = mat_lib.finishes[0] } }, null) catch return null;
    Add.one(&layers, &targets, pid, .{ .name = "Fills", .source = .{ .fills = "" }, .depth = layout.model.measure.mm(0.03), .op = .{ .add = silk } }, silk) catch return null;
    // Each fill style giving a finish: its fills, in that finish.
    for (m.fill_styles.items) |st| {
        if (st.cutout or st.finish.len == 0) continue;
        const f = for (fin) |x| {
            if (std.mem.eql(u8, x.name, st.finish)) break x;
        } else continue;
        Add.one(&layers, &targets, pid, .{ .name = al.dupe(u8, doc.state.model.nameOf(st)) catch return null, .source = .{ .fills = al.dupe(u8, doc.state.model.nameOf(st)) catch return null }, .depth = layout.model.measure.mm(0.035), .op = .{ .add = f } }, f) catch return null;
    }
    Add.one(&layers, &targets, pid, .{ .name = "Ink", .source = .{ .ink = "" }, .depth = layout.model.measure.mm(0.03), .op = .{ .add = silk } }, silk) catch return null;
    Add.one(&layers, &targets, pid, .{ .name = "Text", .source = .{ .text = "" }, .depth = layout.model.measure.mm(0.03), .op = .{ .add = silk } }, silk) catch return null;
    // Last, so the holes go through the pads and the ink too.
    Add.one(&layers, &targets, pid, .{ .name = "Holes", .source = .cutouts, .op = .subtract }, null) catch return null;
    app.act(.setPanelFab, .{ pi, layout.model.Fab{ .thickness = layout.model.lengthMm(1.6), .layers = layers.items } }) catch return null;
    // The library's material and the house, reused when the document
    // has them.
    const mat = for (m.materials.items) |dm| {
        if (std.mem.eql(u8, dm.material.name, mat_lib.name)) break dm.id;
    } else app.act(.addMaterial, .{mat_lib}) catch return null;
    const house = for (m.processes.items) |dp| {
        if (dp.profile.params == .pcb) break dp.id;
    } else app.act(.addProcess, .{layout.model.process.builtin("Generic PCB service, 2-layer FR-4").?}) catch return null;
    const name = std.fmt.allocPrint(al, "{s} as a PCB", .{doc.state.model.nameOf(m.panels.items[pi])}) catch return null;
    const p: Mf.Plan = .{
        .name = name,
        .parts = al.dupe(Mf.Part, &.{.{ .panel = doc.state.model.refFor(layout.model.Face, pid), .material = doc.state.model.refFor(layout.model.manufacture.DocMaterial, mat) }}) catch return null,
        .operations = al.dupe(Mf.Operation, &.{.{ .name = "Board house", .process = doc.state.model.refFor(layout.model.Process, house), .targets = targets.items }}) catch return null,
    };
    const existing = for (m.plans.items) |x| {
        if (std.mem.eql(u8, x.name, name)) break x.id;
    } else null;
    const plan = if (existing) |id| blk: {
        app.act(.setPlan, .{ id, p }) catch return null;
        break :blk id;
    } else app.act(.addPlan, .{p}) catch return null;
    app.act(.setActivePlan, .{plan}) catch {};
    checks_pending = plan;
    return plan;
}

/// A plan ready to use (the trial run, 2026-12-27: a plan started empty,
/// and nothing said what to do with it): over panel `only`, or every panel,
/// a panel with no depth yet given its thickness; its process the first
/// panel's own, else 3D printing; a material that suits it; one operation
/// making what that process is for. Made active and shown in 3D.
pub fn newPlan(only: ?usize) void {
    const id = (makePlan(only, .fdm) catch return app.tell("The plan was not made. ")) orelse
        return app.tell("A plan makes panels, and there is none yet: draw a shape and promote it to a panel (P). ");
    const m = &doc.state.model;
    const p = m.plans.items[m.planIndex(id) orelse return];
    doc.state.context = .{ .plan = id };
    showManufactureView(id);
    setSolid(app.vl.active, true);
    const by = if (m.profileById(layout.model.refId(p.operations[0].process))) |x| x.name else "";
    const n = p.parts.len + p.operations[0].objects.len;
    app.sayFmt(.info, "{s} makes {d} part{s} with {s}. Its material, process and layers are in Properties; Write files gives what the machine's software reads. ", .{ p.name, n, if (n == 1) "" else "s", by });
}

/// The plan `newPlan` shows, not shown: made by the first panel's own
/// process, else one of kind `kind`. Null with no panel to make.
pub fn makePlan(only: ?usize, kind: enum { fdm, laser_cut }) !?ObjectId {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    var parts: std.ArrayList(manufacture.Part) = .empty;
    var profile: ?ObjectId = null;
    for (0..m.panels.items.len) |pi| {
        const pn = m.panels.items[pi];
        if (pn.id == .none or !pn.part.on or (only != null and only.? != pi)) continue;
        if (profile == null) if (m.profileById(layout.model.refId(pn.part.fab.process)) != null) {
            profile = layout.model.refId(pn.part.fab.process);
        };
        if (pn.part.fab.layers.len == 0 and !mesh_jobs.panelCarriesSolids(pi)) {
            var fab = pn.part.fab;
            fab.layers = try ar.dupe(layout.model.FabLayer, &layout.fab.padLayers(fab));
            try app.act(.setPanelFab, .{ pi, fab });
        }
        try parts.append(ar, .{ .panel = m.refFor(layout.model.Face, m.panels.items[pi].id) });
    }
    // (An extension's objects are printed.)
    var objects: std.ArrayList(manufacture.PrintedObject) = .empty;
    if (only == null) for (m.spaces.items) |sp| for (sp.generated.items) |g| {
        try objects.append(ar, .{ .object = layout.space_list.refTo(layout.model.Generated, g) });
    };
    if (parts.items.len == 0 and (objects.items.len == 0 or kind != .fdm)) return null;
    const made_with = profile orelse for (m.processes.items) |x| {
        if (std.mem.eql(u8, @tagName(x.profile.kind()), @tagName(kind))) break x.id;
    } else try app.act(.addProcess, .{process.builtin(if (kind == .laser_cut) "Generic CO2 laser cutter" else "Generic FDM, 0.4 mm nozzle").?});
    const prof = m.profileById(made_with).?.*;
    const material = for (m.materials.items) |x| {
        if (suits(prof.kind(), x.material)) break x.id;
    } else for (manufacture.library) |x| {
        if (suits(prof.kind(), x)) break try app.act(.addMaterial, .{x});
    } else ObjectId.none;
    for (parts.items) |*pt| pt.material = m.refFor(manufacture.DocMaterial, material);
    var nb: [32]u8 = undefined;
    var p: manufacture.Plan = .{ .name = try ar.dupe(u8, m.freshName(&nb, .plans, "Plan")), .parts = parts.items };
    p.operations = try ar.dupe(manufacture.Operation, &.{.{
        .name = prof.kind().label(),
        .process = m.refFor(layout.model.Process, made_with),
        .targets = try manufacture.defaultTargets(ar, m, p, prof),
        .objects = if (prof.kind() == .fdm) objects.items else &.{},
    }});
    const id = try app.act(.addPlan, .{p});
    app.act(.setActivePlan, .{id}) catch {};
    return id;
}

/// Whether a new plan offers `x` for process `kind`: printers take
/// filament, the others sheet.
fn suits(kind: process.Kind, x: manufacture.Material) bool {
    return manufacture.fit(kind, x).fit == .good and (kind == .fdm) == (x.form == .filament);
}

/// Plan view `v` in 3D, or from above.
pub fn setSolid(v: u8, solid: bool) void {
    app.vl.views[v].solid = solid;
    if (solid) camera3d.cams[v].set = false;
    redraw.ask();
}

/// A view action (zoom) on the active plan view; false for one it has not.
pub fn viewAction(a: keymap.ActionId) bool {
    const v = app.vl.active;
    const by: f64 = switch (a) {
        kact("view.zoom-fit"), kact("view.zoom-all"), kact("view.centre") => {
            if (app.vl.views[v].solid) camera3d.cams[v].set = false else app.vl.views[v].ppm = 0;
            return true;
        },
        kact("view.zoom-in") => 1.25,
        kact("view.zoom-out") => 0.8,
        else => return false,
    };
    if (app.vl.views[v].solid) camera3d.cams[v].ppm *= by else app.vl.views[v].ppm *= by;
    return true;
}

/// Plans' files are written on it (`plan_files.zig`).
var files_lane: ?plan_files.Lane = null;
/// The plans whose files are being written, in turn.
pub var writing: std.ArrayList(ObjectId) = .empty;
/// Those asked for while the canvas was still being laid out: begun once it
/// is (`takeWritten`).
var asked: std.ArrayList(ObjectId) = .empty;
/// GRAVEN_PLAN_WRITE: what is said of them goes to standard error too.
pub var say_written = false;

/// Writes plan `id`'s files into its folder (`produce.folder`), in the
/// background: each part's print as 3MF and STEP, a drawing for each
/// operation that cuts or engraves it, its sheets and beds. They are the
/// document's as it is now (once it is laid out, when that is under way),
/// whatever is done to it meanwhile.
pub fn writePlanFiles(id: ObjectId) void {
    // Nor what is being tried on the canvas: that is no part of it yet.
    canvas_run.settle();
    if (!laying.current()) {
        if (!laying.behind()) return app.sayFmt(.warning, "The plan's files could not be written: the canvas could not be laid out. ", .{});
        if (std.mem.indexOfScalar(ObjectId, asked.items, id) == null) asked.append(doc.state.gpa, id) catch {};
        return;
    }
    postPlanFiles(id) catch |err| app.sayFmt(.warning, "The plan's files could not be written ({s}). ", .{@errorName(err)});
}

fn postPlanFiles(id: ObjectId) !void {
    const m = &doc.state.model;
    const gpa = doc.state.gpa;
    const plan = m.plans.items[m.planIndex(id) orelse return].*;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const dir = try layout.produce.folder(a, doc.file_path, plan);
    std.Io.Dir.cwd().createDirPath(dvui.io, dir) catch {
        app.sayFmt(.warning, "The folder {s} could not be made. ", .{dir});
        return arena.deinit();
    };
    const lays_out = for (plan.operations) |op| {
        if (op.bed != null) break true;
    } else false;
    const refs = if (lays_out) try bedRefs(a) else &.{};
    // (Their extensions run on this thread: the job has copies.)
    var objects: std.ArrayList(layout.produce.PrintedMesh) = .empty;
    for (plan.operations, 0..) |op, k| {
        if (if (m.profileById(layout.model.refId(op.process))) |pr| pr.kind() != .fdm else true) continue;
        for (op.objects) |o| if (try printedObject(a, k, o)) |x| {
            var its = x;
            its.reads = layout.produce.readsOf(plan);
            try objects.append(a, its);
        };
    }
    try writing.ensureUnusedCapacity(gpa, 1);
    // Asked again while it writes that plan alone: the last asked is meant.
    if (writing.items.len == 1 and writing.items[0] == id) stopWriting();
    if (files_lane == null) files_lane = .init(off_thread.host());
    // (All of it the lane's from here on, whether or not it can be posted.)
    const work: plan_files.Work = .{ .arena = arena, .plan = id, .laid = doc.state.laid.?.hold(), .dir = dir, .refs = refs, .objects = objects.items, .mesh = mesh_jobs.meshOf3mf };
    arena = .init(gpa);
    _ = try files_lane.?.post(work);
    writing.appendAssumeCapacity(id);
    app.sayFmt(.info, "Writing {s}'s files to {s}. ", .{ plan.name, dir });
}

/// Generated object `o`, as operation `k` prints it: a copy in `a`; null
/// when it is gone, or cannot be made (said so).
pub fn printedObject(a: std.mem.Allocator, k: usize, o: manufacture.PrintedObject) !?layout.produce.PrintedMesh {
    const m = &doc.state.model;
    const g = m.generatedPtr(layout.model.refId(o.object)) orelse return null;
    const name = try a.dupe(u8, m.nameOf(g));
    const gc = gen_objects.genCache(g.*) orelse {
        app.sayFmt(.warning, "{s} could not be made: its extension is missing or failed. ", .{name});
        return null;
    };
    const colour = try a.dupe(layout.model.FabColour, gc.mesh.colour);
    for (colour, gc.mesh.colour, 0..) |*d, c, i| d.name = if (i > 0 and gc.mesh.colour[i - 1].name.ptr == c.name.ptr) colour[i - 1].name else try a.dupe(u8, c.name);
    return .{ .name = name, .op = k, .bed = o.bed, .finish = try o.finish.dupe(a), .colour = colour, .mesh = .{ .pos = try a.dupe([3]f32, gc.mesh.pos), .tris = try a.dupe([3]u32, gc.mesh.tris) } };
}

/// Panel `id` written at `path` as 3MF, on the same lane.
pub fn writePanel(id: ObjectId, path: []const u8) !void {
    const gpa = doc.state.gpa;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const own = try arena.allocator().dupe(u8, path);
    try writing.ensureUnusedCapacity(gpa, 1);
    if (files_lane == null) files_lane = .init(off_thread.host());
    const work: plan_files.Work = .{ .arena = arena, .plan = id, .panel_path = own, .laid = doc.state.laid.?.hold(), .dir = std.fs.path.dirname(own) orelse "." };
    arena = .init(gpa);
    _ = try files_lane.?.post(work);
    writing.appendAssumeCapacity(id);
    app.sayFmt(.info, "Writing {s}. ", .{std.fs.path.basename(path)});
}

/// The document's 3D references' files, by index.
pub fn bedRefs(a: std.mem.Allocator) ![]const plan_files.Ref {
    const m = &doc.state.model;
    const out = try a.alloc(plan_files.Ref, m.references3d.items.len);
    for (m.references3d.items, out) |r, *o| o.* = .{ .path = try a.dupe(u8, mesh_jobs.refFile(a, r.*)), .up = r.up, .scale = r.units.mm_per() };
    return out;
}

/// Whether plan `id`'s files are being written, or wait to be.
pub fn writingFiles(id: ObjectId) bool {
    return std.mem.indexOfScalar(ObjectId, writing.items, id) != null or std.mem.indexOfScalar(ObjectId, asked.items, id) != null;
}

/// No more files are written: those that are whole stay.
pub fn stopWriting() void {
    if (files_lane) |*l| l.cancel();
    writing.clearRetainingCapacity();
    asked.clearRetainingCapacity();
}

/// Once a frame: what waited for the canvas begun, and what was written said.
pub fn takeWritten() void {
    if (asked.items.len > 0 and !laying.behind() and !canvas_run.trying()) {
        // (None of them waits again: it is laid out, or cannot be.)
        for (asked.items) |id| writePlanFiles(id);
        asked.clearRetainingCapacity();
    }
    const l = if (files_lane) |*l| l else return;
    while (l.take()) |d| {
        if (writing.items.len > 0) _ = writing.orderedRemove(0);
        var r = d.result catch |err| {
            app.sayFmt(.warning, "The plan's files could not be written ({s}). ", .{@errorName(err)});
            continue;
        };
        defer plan_files.Work.drop(&r);
        const s = if (r.files == 1) "" else "s";
        if (r.panel) {
            if (r.failed != null)
                app.sayFmt(.warning, "{s} could not be written. ", .{r.name})
            else if (r.square != null)
                app.sayFmt(.warning, "Exported {s} ({f}), but its edges are square: they could not be rounded. ", .{ r.name, sizeOf(r.bytes) })
            else
                app.sayFmt(.info, "Exported {s} as 3MF ({f}, {d:.1} s). ", .{ r.name, sizeOf(r.bytes), @as(f64, @floatFromInt(r.ns)) / 1e9 });
        } else if (r.failed) |f|
            app.sayFmt(.warning, "Wrote {d} of {s}'s files to {s}; {s} could not be made. ", .{ r.files, r.name, r.dir, f })
        else if (r.square) |f|
            app.sayFmt(.warning, "Wrote {s}'s files to {s}, but the edges in {s} are square: they could not be rounded. ", .{ r.name, r.dir, f })
        else if (r.files == 0)
            app.sayFmt(.info, "{s} makes nothing yet: give its operations processes and layers. ", .{r.name})
        else
            app.sayFmt(.info, "Wrote {d} file{s} of {s} to {s} ({f}, {d:.1} s). ", .{ r.files, s, r.name, r.dir, sizeOf(r.bytes), @as(f64, @floatFromInt(r.ns)) / 1e9 });
        if (say_written) std.debug.print("GRAVEN_PLAN_WRITE: {s}\n", .{doc.state.status});
        redraw.ask();
    }
}

/// A file's size as people read it.
fn sizeOf(bytes: u64) std.fmt.Alt(u64, writeSize) {
    return .{ .data = bytes };
}

fn writeSize(bytes: u64, w: *std.Io.Writer) std.Io.Writer.Error!void {
    if (bytes < 1 << 20) return w.print("{d} KB", .{bytes / 1024});
    return w.print("{d:.1} MB", .{@as(f64, @floatFromInt(bytes)) / (1 << 20)});
}

/// At the end, before the host it works on: what is being written is not
/// finished.
pub fn deinitJobs() void {
    if (files_lane) |*l| l.deinit();
    files_lane = null;
    asked.deinit(doc.state.gpa);
    asked = .empty;
    writing.deinit(doc.state.gpa);
    writing = .empty;
}

/// Operation `k`'s last results, summed over its parts.
fn opCheckCounts(id: ObjectId, k: usize) ?struct { fails: usize, marginal: usize, paths: usize } {
    if (!planChecksFor(id)) return null;
    var fails: usize = 0;
    var marginal: usize = 0;
    var paths: usize = 0;
    var any = false;
    for (doc.plan_checks) |oc| if (oc.op == k) {
        any = true;
        for (std.enums.values(layout.check.Kind)) |kind| {
            fails += oc.report.count(kind, .fail);
            marginal += oc.report.count(kind, .marginal);
        }
        paths += oc.report.paths.len;
    };
    return if (any) .{ .fails = fails, .marginal = marginal, .paths = paths } else null;
}

/// The plan's checks in its editor: run, and the two result layers shown
/// or hidden.
fn planChecksSection(id: ObjectId) void {
    const saved_group = app.pushGroup("plan.checks");
    defer app.popGroup(saved_group);
    const stale = planChecksFor(id) and signals.changed(id, doc.plan_checks_rev);
    app.headingAs("plan.checks", "{s}", .{if (stale) "Checks (out of date)" else "Checks"}, 140);
    app.keyButton(@src(), "check-this-plan", 0, .{ .expand = .horizontal, .id_extra = 141 });
    if (!planChecksFor(id)) return;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 142 });
        defer row.deinit();
        _ = app.tcheckbox(@src(), &plan_findings_shown, "Findings", .{ .id_extra = 143 });
        _ = app.tcheckbox(@src(), &plan_simulation_shown, "Simulation", .{ .id_extra = 144 });
    }
    app.keyButton(@src(), "clear-results", 0, .{ .expand = .horizontal, .id_extra = 145 });
}

/// A plan's check results over its view: per operation shown, its
/// simulated paths, then its findings.
fn drawPlanChecks(area: dvui.Rect.Physical, id: ObjectId) void {
    if (!planChecksFor(id)) return;
    const px = dvui.windowNaturalScale();
    const marginal = display.fix(dvui.Color{ .r = 0xe0, .g = 0x00, .b = 0xd0 });
    const failing = display.fix(dvui.Color{ .r = 0xe0, .g = 0x20, .b = 0x1b });
    const lifo = dvui.currentWindow().lifo();
    const on = beds.of(doc.state.model.plans.items[doc.state.model.planIndex(id) orelse return].*);
    for (doc.plan_checks) |oc| {
        if (!app.opShown(id, oc.op) or oc.panel >= doc.state.model.panels.items.len) continue;
        const at = beds.origin(on, oc.panel);
        if (plan_simulation_shown) for (oc.report.paths) |path| {
            if (path.points.len < 2) continue;
            const pts = lifo.alloc(dvui.Point.Physical, path.points.len) catch continue;
            defer lifo.free(pts);
            for (path.points, pts) |q, *o| o.* = doc.state.view.toPx(area, .{ .x = q.x + at.x, .y = q.y + at.y });
            const c = path.colour.color;
            const w: f32 = @max(px, @as(f32, @floatCast(path.width * 0.8 * doc.state.view.ppm)) * px);
            dvui.Path.stroke(.{ .points = pts }, .{ .thickness = w, .color = .{ .color = display.fix(dvui.Color{ .r = c.r, .g = c.g, .b = c.b }).opacity(0.75) }, .closed = true });
        };
        if (plan_findings_shown) for (oc.report.findings, oc.areas) |f, region| {
            const colour = if (f.verdict == .fail) failing else marginal;
            if (region) |r| {
                canvas_paint.fillRegion(area, r, at, .{ .flat = colour.opacity(0.8) });
            } else doc.state.view.rect(area, moved(sheet_view.onSheet(.{ .panel = oc.panel }, f.box), on.by(doc.state.model.panels.items[oc.panel].id))).stroke(.square, .{ .thickness = 2 * px, .color = .{ .color = colour } });
        };
    }
}

// The manufacturing view in 3D, through OCCT -------------------------------------
//
// A plan's parts built as solids and meshed by OCCT (bridge/occt/view3d.zig),
// drawn here:
// triangles back to front, shaded by their facing. A drag orbits, Shift and
// a drag pans, the wheel zooms.

/// Manufacturing view `v`: its plan's parts where they sit on the canvas,
/// each operation a layer (shown or hidden in the plan's properties): what
/// it adds in the colour the plan gives (else the part's material's), what
/// it cuts away showing the backdrop, its edge drawn. Cutting is drawn
/// first, as the stock it shapes; the rest in the plan's order.
/// The wheel zooms, a drag pans; it opens fitted to the parts.
pub fn manufactureView(v: u8) void {
    const m = &doc.state.model;
    const id: ObjectId = @fromBackingInt(@intCast(app.vl.views[v].target));
    const pidx = m.planIndex(id) orelse return;
    const plan = m.plans.items[pidx].*;
    const active = v == app.vl.active;
    const backdrop = app.colors.desk;
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .background = true, .color_fill = .{ .color = backdrop }, .id_extra = v });
    defer box.deinit();
    // A program's timeline and lines have their own room, so what it makes
    // is never under them.
    const full = box.data().contentRectScale().r;
    var area = roomIn(v, plan, full);
    const parts = app.mfgGeometry(plan);
    const on = beds.of(plan);
    // Where it looks: kept in the view; fitted when not yet set.
    var look: app.View = .{ .cx = app.vl.views[v].cx, .cy = app.vl.views[v].cy, .ppm = app.vl.views[v].ppm };
    // (Not while it is in 3D, nor before its panels are laid out: then it is
    // still to be fitted.)
    var fitted = true;
    if (!(look.ppm > 0)) {
        var b = geom.Box.empty;
        for (parts) |pt| b = b.join(beds.boxOf(on, pt.panel));
        if (!b.isEmpty()) b = b.join(on.extent());
        if (sequence.reach(plan)) |r| b = b.join(.{ .x0 = r[0][0], .y0 = r[0][1], .x1 = r[1][0], .y1 = r[1][1] });
        for (plan.operations) |op| for (op.objects) |o| {
            const g = m.generatedPtr(layout.model.refId(o.object)) orelse continue;
            const gb = (gen_objects.genCache(g.*) orelse continue).box;
            b = b.join(moved(.{ .x0 = g.at.x + gb.x0, .y0 = g.at.y + gb.y0, .x1 = g.at.x + gb.x1, .y1 = g.at.y + gb.y1 }, on.by(g.id)));
        };
        // Its contact sheets (plan 5) beside them.
        {
            var at = contactOrigin(on, parts);
            for (plan.operations, 0..) |op, k| {
                if (op.impose == null) continue;
                const im = imposedOf(plan.id, k) orelse continue;
                const size = im.imp.size();
                const gap = 0.12 * size.x;
                const n: f64 = @floatFromInt(@max(1, im.sheets.len));
                const backs = im.sheets.len > 0 and im.sheets[0].hasBack();
                b = b.join(.{ .x0 = at.x, .x1 = at.x + n * (size.x + gap) - gap, .y0 = if (backs) at.y - size.y - gap else at.y, .y1 = at.y + size.y + 30 });
                at.y -= 2 * (size.y + gap) + gap;
            }
            // Its beds (plan 9) under them.
            for (plan.operations, 0..) |op, k| {
                if (op.bed == null) continue;
                const bd = app.bedOfOp(plan.id, k) orelse continue;
                const gap = 0.12 * bd.settings.w;
                const n: f64 = @floatFromInt(@max(1, bd.plates.len));
                b = b.join(.{ .x0 = at.x, .x1 = at.x + n * (bd.settings.w + gap) - gap, .y0 = at.y - bd.settings.d, .y1 = at.y });
                at.y -= bd.settings.d + gap;
            }
        }
        fitted = !app.vl.views[v].solid and (plan.parts.len == 0 or !b.isEmpty());
        if (b.isEmpty()) b = .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 100 };
        look.cx = (b.x0 + b.x1) / 2;
        look.cy = (b.y0 + b.y1) / 2;
        look.ppm = 0.9 * @min(area.w / @max(b.width(), 1), area.h / @max(b.height(), 1));
    }
    const cam = &camera3d.cams[v];
    if (app.mfg_reveal) |rv| if (rv.view == v) {
        app.mfg_reveal = null;
        if (!app.vl.views[v].solid) _ = app.revealIn(&look, rv.box, area, app.centralArea(area));
    };
    for (dvui.events()) |*e| {
        if (e.evt == .key and active) {
            // Its keys: 3 from above or 3D, 0 all of it, 4 a cut plane,
            // and a program's playback.
            if (dvui.focusedWidgetId()) |f| if (f != box.data().id) continue;
            const inv = keymap.match1(e, kmode("view")) orelse keymap.match1(e, kmode("plan")) orelse continue;
            e.handle(@src(), box.data());
            // (Playback's are of the view they are pressed in.)
            _ = app.runAction(.{ .action = inv.action, .arg = if (keymap.actionUnder(inv.action, "program")) v else inv.arg });
            continue;
        }
        if (e.evt != .mouse) continue;
        const me = e.evt.mouse;
        // (Its steps take their own.)
        if (!dvui.captured(box.data().id) and sequence.covers(v, me.p)) continue;
        // A press gives it the keyboard.
        if (me.action == .press and active and dvui.eventMatchSimple(e, box.data())) dvui.focusWidget(box.data().id, null, e.num);
        if (app.vl.views[v].solid) {
            // (Its key and timeline take their own.)
            if (!dvui.captured(box.data().id) and !programs.free(v, plan.id, full, me.p)) continue;
            if (finishable(plan, sequence.mesh(v, plan))) |s| finishes.event(e, box.data(), v, area, cam.*, s);
            camera3d.orbitEvent(e, box.data(), area, cam, v, active);
            continue;
        }
        switch (me.action) {
            .press => if (dvui.eventMatchSimple(e, box.data())) {
                e.handle(@src(), box.data());
                if (!active) tabs.choose(v);
                dvui.captureMouse(box.data(), e.num);
                camera3d.mfg_drag = me.p;
            },
            .release => if (dvui.captured(box.data().id)) {
                e.handle(@src(), box.data());
                flow_view.caret.text_drag = false;
                flow_view.caret.eq_drag = false;

                dvui.captureMouse(null, e.num);
            },
            .motion => if (dvui.captured(box.data().id)) {
                e.handle(@src(), box.data());
                look.cx -= (me.p.x - camera3d.mfg_drag.x) / look.ppm;
                look.cy += (me.p.y - camera3d.mfg_drag.y) / look.ppm;
                camera3d.mfg_drag = me.p;
            },
            .wheel_y => |dy| if (dvui.eventMatchSimple(e, box.data())) {
                e.handle(@src(), box.data());
                const z = @exp(@log(1.003) * @as(f64, dy));
                const at = look.toMm(area, me.p);
                look.ppm *= z;
                look.cx = at.x - (at.x - look.cx) / z;
                look.cy = at.y - (at.y - look.cy) / z;
            },
            else => {},
        }
    }
    // (3 pressed: the other loop's room from here on.)
    area = roomIn(v, plan, full);
    app.vl.views[v].cx = look.cx;
    app.vl.views[v].cy = look.cy;
    app.vl.views[v].ppm = if (fitted) look.ppm else 0;
    // Drawn with the canvas's own drawing, its look swapped in, within
    // the view.
    const prev_clip = dvui.clip(area);
    defer dvui.clipSet(prev_clip);
    if (app.vl.views[v].solid) {
        // The parts first: a widget made before them would clip them to
        // itself.
        const slot = sequence.mesh(v, plan);
        const got: ?occt3d.Mesh = if (slot) |sl| (if (sl.failed == null) sl.mesh else null) else null;
        if (got) |ms| {
            if (!cam.set) camera3d.fitCam(cam, area, beds.framed(on, plan, ms));
            if (camera3d.cam_moves[v] != null) camera3d.stepCamMove(v, cam);
        }
        // Its machine program played back over the parts (G-code,
        // programs.zig); with no parts, fitted to what it makes.
        if (programs.programOfPlan(plan.id) != null) {
            if (!cam.set or (got != null and got.?.tris.len == 0 and !programs.fitted[v])) if (programs.bounds(plan.id)) |pb| {
                programs.fitted[v] = true;
                const corners = [_][3]f32{ .{ @floatCast(pb[0][0]), @floatCast(pb[0][1]), @floatCast(pb[0][2]) }, .{ @floatCast(pb[1][0]), @floatCast(pb[1][1]), @floatCast(pb[1][2]) } };
                camera3d.fitCam(cam, area, .{ .pos = &corners });
            };
        }
        drawScene(v, area, cam.*, plan, if (got) |ms| .{ .mesh = ms, .owners = slot.?.owners, .hangs = slot.?.hangs, .plates = slot.?.plates, .piece_hangs = slot.?.piece_hangs, .lifted = slot.?.lifted } else null);
        if (got == null and programs.programOfPlan(plan.id) != null) {
            dvui.clipSet(prev_clip);
            programs.timeline(v, plan.id);
            return;
        }
        dvui.clipSet(prev_clip);
        var cap3 = dvui.textLayout(@src(), .{}, .{ .background = true, .color_fill = .{ .color = backdrop.opacity(0.85) }, .gravity_x = 0, .gravity_y = 0, .margin = .all(8), .padding = .all(4), .id_extra = v + 100 });
        if (got) |ms| {
            if (stillEmpty(plan)) |what|
                cap3.addText(words.fmt("{s}: {s}", .{ plan.name, what }), .{ .color_text = .{ .color = canvas_colours.now.name } })
            else {
                if (hangsText(slot.?.hangs)) |t| cap3.addText(words.fmt("{s} ", .{t}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
                if (beds.describeTrouble(plan)) |t| cap3.addText(words.fmt("{s} ", .{t}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
                if (draw3d.describeUnrounded(ms)) |t| cap3.addText(words.fmt("{s} ", .{t}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
                cap3.addText(words.fmt("{s} as made{s}. Drag turns, Shift-drag moves, wheel zooms; 3: from above.", .{ plan.name, if (ms.skipped > 0) " (faces too thin to show left out)" else "" }), .{ .color_text = .{ .color = canvas_colours.now.name } });
            }
        } else if (mesh_jobs.anyBuilding()) {
            cap3.addText(words.fmt("{s}: building it…", .{plan.name}), .{ .color_text = .{ .color = canvas_colours.now.name } });
        } else cap3.addText(words.fmt("{s}: no 3D view: {s}.", .{ plan.name, (if (slot) |sl| sl.failed else null) orelse "the panels are still being laid out" }), .{ .color_text = .{ .color = canvas_colours.now.problem } });
        cap3.deinit();
        sequence.strip(v, plan, area, full, box.data().id);
        programs.timeline(v, plan.id);
        return;
    }
    const saved = doc.state.view;
    doc.state.view = look;
    defer doc.state.view = saved;
    const px = dvui.windowNaturalScale();
    for (on.beds) |b| {
        drawBed(area, b.box, b.fits);
        if (b.sheet) |sh| doc.state.view.rect(area, sh).stroke(.square, .{ .thickness = px, .color = .{ .color = if (b.in_sheet and beds.sheetOnBed(b)) canvas_colours.now.panel_edge else canvas_colours.now.problem } });
    }
    const its_sheets = sequence.sheetsShown(v, plan);
    for (its_sheets) |x| drawSheet(area, plan, x[0], x[1]);
    for (parts) |pt| {
        const at = beds.origin(on, pt.panel);
        const part = plan.part(m.panels.items[pt.panel].id) orelse continue;
        const mat: ?manufacture.Material = if (m.materialIndex(layout.model.refId(part.material))) |mi| m.materials.items[mi].material else null;
        const mat_colour: ?layout.model.FabColour = if (mat) |x| (if (x.finishes.len > 0) x.finishes[0] else null) else null;
        // What is seen through it: its bed, or the desk.
        const behind = if (on.holding(m.panels.items[pt.panel].id) != null) beds.plate else backdrop;
        // What a blind pocket's floor is seen in: what was last laid there.
        var top = mat_colour;
        // Cutting first, whenever it comes: it shapes the stock without
        // changing its surface; then the rest in the plan's order.
        for ([_]bool{ true, false }) |cutting| for (plan.operations, 0..) |op, k| {
            if (!sequence.shows(v, plan, k)) continue;
            const cuts = if (m.profileById(layout.model.refId(op.process))) |pr| pr.kind().cuts() else false;
            if (cuts != cutting) continue;
            // Within an operation, what it cuts away last: holes go
            // through what it adds (a board's pads and silkscreen).
            for ([_]bool{ false, true }) |cut_pass| for (op.targets) |t| {
                if (layout.model.refId(t.panel) != m.panels.items[pt.panel].id) continue;
                for (pt.layers) |l| {
                    if (!std.mem.eql(u8, l.name, t.layer) or l.cut != cut_pass or l.hidden) continue;
                    if (l.cut) {
                        // Right through: the desk shows; else its floor, in
                        // its own shade.
                        const floor = if (top) |c| app.finishColor(c).lerp(.black, 0.22) else behind;
                        canvas_paint.fillRegion(area, l.region, at, .{ .flat = if (l.through) behind else floor });
                        for (l.region.loops) |loop| app.strokeLoop(area, loop, at, px, canvas_colours.now.name);
                    } else {
                        const c = t.colour orelse mat_colour orelse l.own orelse continue;
                        canvas_paint.fillRegion(area, l.region, at, .{ .flat = app.finishColor(c) });
                        if (l.edge) top = c;
                    }
                }
            };
        };
        // (Not made yet, nor a sheet cut for it.)
        if (!begun(v, plan, m.panels.items[pt.panel].id)) continue;
        // Its edge: its outline where a layer has it, else its box.
        const line = canvas_colours.now.panel_edge.opacity(0.6);
        var outlined = false;
        for (pt.layers) |l| if (l.edge) for (l.region.loops) |loop| {
            app.strokeLoop(area, loop, at, px, line);
            outlined = true;
        };
        if (!outlined) doc.state.view.rect(area, beds.boxOf(on, pt.panel)).stroke(.square, .{ .thickness = px, .color = .{ .color = line } });
    }
    drawObjects(v, area, plan);
    drawContactSheets(v, area, plan, parts);
    drawPlates(v, area, plan, parts);
    const prints = printsFilament(plan);
    if (prints) _ = mesh_jobs.sourceMesh(.{ .plan = id }, plan.tolerance);
    if (plan_findings_shown and sequence.done(v, plan) == null) if (mesh_jobs.planHangs(id)) |hangs| draw3d.paintHangs(hangs, FromAbove{ .area = area });
    drawPlanChecks(area, id);
    // What it is: what is red in it, the plan, and that a 3D view is to come.
    var cap = dvui.textLayout(@src(), .{}, .{ .background = true, .color_fill = .{ .color = backdrop.opacity(0.85) }, .gravity_x = 0, .gravity_y = 0, .margin = .all(8), .padding = .all(4), .id_extra = v });
    if (plan_findings_shown) if (hangsText(mesh_jobs.planHangs(id) orelse &.{})) |t| cap.addText(words.fmt("{s} ", .{t}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
    if (beds.describeTrouble(plan)) |t| cap.addText(words.fmt("{s} ", .{t}), .{ .color_text = .{ .color = canvas_colours.now.problem } });
    cap.addText(words.fmt("{s}: {s}", .{ plan.name, stillEmpty(plan) orelse (if (prints) i18n.text("from above, as it stands on the print bed. 3: in 3D.") else i18n.text("from above, as its operations make it. 3: in 3D.")) }), .{ .color_text = .{ .color = canvas_colours.now.name } });
    cap.deinit();
    dvui.clipSet(prev_clip);
    sequence.strip(v, plan, area, full, box.data().id);
}

/// What of view `v`'s `full` its scene has: its steps' room, and a program's
/// in 3D, left out.
fn roomIn(v: u8, plan: manufacture.Plan, full: dvui.Rect.Physical) dvui.Rect.Physical {
    var r = if (app.vl.views[v].solid) programs.clearOf(plan.id, full) else full;
    if (!sequence.has(plan)) return r;
    // (A program's room leaves out what covers the view's foot already.)
    const under = if (app.vl.views[v].solid and programs.programOfPlan(plan.id) != null) 0 else app.overlayInsets().bottom;
    r.h = @max(1, r.h - (under + sequence.strip_height) * dvui.windowNaturalScale());
    return r;
}

/// Whether anything has been done to part `panel` where view `v` is, or it
/// is a sheet's still.
fn begun(v: u8, plan: manufacture.Plan, panel: ObjectId) bool {
    const n = sequence.done(v, plan) orelse return true;
    for (0..n) |k| if (plan.touches(k, panel)) return true;
    return false;
}

/// The sheet parts are cut from, from above: whole, or what is left of it.
fn drawSheet(area: dvui.Rect.Physical, plan: manufacture.Plan, s: sequence.Sheet, cut: bool) void {
    const m = &doc.state.model;
    const px = dvui.windowNaturalScale();
    const colour: ?layout.model.FabColour = for (s.parts) |id| {
        const mi = m.materialIndex(layout.model.refId((plan.part(id) orelse continue).material)) orelse continue;
        if (m.materials.items[mi].material.finishes.len > 0) break m.materials.items[mi].material.finishes[0];
    } else null;
    const base = app.finishColor(colour orelse layout.fab.stock_colour);
    const r = doc.state.view.rect(area, s.box);
    r.fill(.{}, .{ .color = .{ .color = if (cut) base.lerp(beds.plate, 0.45) else base } });
    r.stroke(.square, .{ .thickness = px, .color = .{ .color = canvas_colours.now.panel_edge.opacity(0.6) } });
}

/// Plan `plan` in 3D view `v`, seen by `cam`: its parts as built (null:
/// not yet), what stands round them, and what its program has made.
/// Plan `plan`'s mesh, for its faces to be chosen; null: not there yet.
fn finishable(plan: manufacture.Plan, slot: anytype) ?finishes.Shown {
    const sl = slot orelse return null;
    return if (sl.failed == null) .{ .plan = plan.id, .faces = .{ .mesh = sl.mesh, .owners = sl.owners }, .hangs = sl.hangs } else null;
}

fn drawScene(v: u8, area: dvui.Rect.Physical, cam: camera3d.Cam3d, plan: manufacture.Plan, built: ?struct { mesh: occt3d.Mesh, owners: []const faces3d.Owned, hangs: []const mesh_jobs.Hangs, plates: []const geom.Box, piece_hangs: []const mesh_jobs.PieceHang, lifted: []const [2]usize }) void {
    if (!cam.set) return;
    const mesh: occt3d.Mesh = if (built) |b| b.mesh else .{};
    var props: props3d.Props = .{ .a = dvui.currentWindow().arena() };
    beds.draw3d(&props, plan, beds.of(plan), cam.pitch > std.math.pi / 2.0);
    if (built) |b| for (b.plates) |pl| beds.stand(&props, pl, 0, true, cam.pitch > std.math.pi / 2.0);
    if (mesh.tris.len == 0) programs.addStock(&props, plan.id);
    const made = programs.made(v, plan.id);
    const ghosts: shade3d.Ghosts = if (built) |b| programs.ghosts(v, plan.id, mesh, b.owners) else .{};
    const differ = programs.differences(v, plan.id, mesh, ghosts);
    if (built) |b| {
        finishes.tint(v, area, .{ .plan = plan.id, .faces = .{ .mesh = mesh, .owners = b.owners }, .hangs = b.hangs });
    }
    defer faces3d.untint();
    var laid: std.ArrayList(beads3d.Shown) = .empty;
    for ([_]?beads3d.Shown{ made, differ }) |x| if (x) |b| laid.append(props.a, b) catch return;
    draw3d.drawMesh(v, area, cam, mesh, if (built) |b| b.owners else &.{}, .{
        // (Not over the print that hides the part they are of.)
        .hangs = if (built != null and plan_findings_shown and !(ghosts.runs.len > 0 and ghosts.alpha == 0)) built.?.hangs else &.{},
        .piece_hangs = if (built) |b| b.piece_hangs else &.{},
        .props = &props,
        .beads = laid.items,
        .box = if (made != null) programs.bounds(plan.id) else null,
        .ghosts = ghosts,
        .lifted = if (built) |b| b.lifted else &.{},
        .lift = if (built) |b| sequence.lift(v, plan, b.lifted) else 0,
    });
    // (Under a print, its own top shows them.)
    if (made == null) if (built) |b| finishes.drawAreas(area, cam, plan, b.hangs);
    if (made != null) programs.drawHead(v, area, cam, plan.id);
}

/// Where a point of a plan's solids is in its view from above; of a piece
/// on a bed, turned `turn` (radians) and moved to `o`.
const FromAbove = struct {
    area: dvui.Rect.Physical,
    o: geom.Point = .{ .x = 0, .y = 0 },
    turn: f64 = 0,

    pub fn px(s: FromAbove, p: [3]f32) dvui.Point.Physical {
        const c = @cos(s.turn);
        const n = @sin(s.turn);
        return doc.state.view.toPx(s.area, .{ .x = s.o.x + c * p[0] - n * p[1], .y = s.o.y + n * p[0] + c * p[1] });
    }
};

/// How many places would be printed on air, in words; null: none.
fn hangsText(hangs: []const mesh_jobs.Hangs) ?[]const u8 {
    var n: usize = 0;
    for (hangs) |h| n += h.count();
    if (n == 0) return null;
    return words.fmt("{d} place{s} would be printed on air, in red.", .{ n, if (n == 1) "" else "s" });
}

/// Whether plan `p` prints anything from filament.
pub fn printsFilament(p: manufacture.Plan) bool {
    const m = &doc.state.model;
    for (p.operations) |op| if (m.profileById(layout.model.refId(op.process))) |pr| {
        if (pr.kind() == .fdm and (op.targets.len > 0 or op.bed != null or op.objects.len > 0)) return true;
    };
    return false;
}

/// What would be printed on air, part by part, worked out again in the
/// background as the document changes.
fn overhangsSection(id: ObjectId, p: manufacture.Plan) void {
    if (!printsFilament(p)) return;
    _ = mesh_jobs.sourceMesh(.{ .plan = id }, p.tolerance);
    app.headingAs("plan.overhangs", "{s}", .{"Overhangs"}, 146);
    const hangs = mesh_jobs.planHangs(id) orelse return app.propText("Printed on air", "{s}", .{i18n.text("working it out…")}, 147);
    for (hangs, 0..) |h, k| {
        const name = if (h.of == .piece) words.fmt("{s} ×{d}", .{ h.of.piece.name, h.of.piece.tiles.len }) else hangsName(h);
        app.listItem("plan.overhangs", name);
        if (h.places.len == 0)
            app.propText(name, "{s}", .{i18n.text("none")}, 4000 + k)
        else
            app.propText(name, "{d} place{s}, {d:.0} mm²", .{ h.places.len, if (h.places.len == 1) "" else "s", h.area() }, 4000 + k);
    }
}

/// What `h` is of, by name: a part, a generated object, or a piece on a
/// bed and how many more like it.
pub fn hangsName(h: mesh_jobs.Hangs) []const u8 {
    const m = &doc.state.model;
    return switch (h.of) {
        .part => |id| app.panelNameOf(id),
        .object => |id| if (m.generatedPtr(id)) |g| m.nameOf(g) else i18n.text("(an object no longer there)"),
        .piece => |p| if (p.tiles.len > 1) words.fmt("{s} and {d} more like it", .{ p.name, p.tiles.len - 1 }) else p.name,
    };
}

/// What would be printed on air of a part, kind by kind.
pub fn hangText(a: std.mem.Allocator, h: mesh_jobs.Hangs) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    for (std.enums.values(layout.overhang.Kind)) |kind| {
        var n: usize = 0;
        var most: f64 = 0;
        for (h.places) |pl| if (pl.kind == kind) {
            n += 1;
            most = @max(most, pl.value);
        };
        if (n == 0) continue;
        if (out.written().len > 0) try out.writer.writeAll("; ");
        const s: []const u8 = if (n == 1) "" else "s";
        switch (kind) {
            .overhang => try out.writer.print("{d} overhang{s}, reaching {d:.1} mm", .{ n, s, most }),
            .bridge => try out.writer.print("{d} bridge{s}, {d:.1} mm long", .{ n, s, most }),
            .floating => try out.writer.print("{d} piece{s} starting in the air, {d:.1} mm up", .{ n, s, most }),
        }
    }
    return out.written();
}

/// The part or generated object a problem is about turned over on the bed.
pub fn fixTurnOver(p: *const app.Problem) void {
    const id = p.plan orelse return;
    const what = p.container orelse return;
    const m = &doc.state.model;
    const k = m.planIndex(id) orelse return;
    const n = planCopy(m.plans.items[k].*);
    for (@constCast(n.parts)) |*pt| if (layout.model.refId(pt.panel) == what) {
        pt.bed = pt.bed.other();
    };
    for (n.operations) |op| for (@constCast(op.objects)) |*o| if (layout.model.refId(o.object) == what) {
        o.bed = o.bed.other();
    };
    app.act(.setPlan, .{ id, n }) catch {};
}

/// Shows a problem's plan in 3D, where it is marked.
pub fn fixShowPlan3d(p: *const app.Problem) void {
    showManufactureView(p.plan orelse return);
    if (app.vl.views[app.vl.active].solid) return;
    app.vl.views[app.vl.active].solid = true;
    camera3d.cams[app.vl.active].set = false;
}

/// Shows a problem's plan from above, where its beds are.
pub fn fixShowPlanTop(p: *const app.Problem) void {
    showManufactureView(p.plan orelse return);
    if (app.vl.views[app.vl.active].solid) setSolid(app.vl.active, false);
}

/// What plan `p` lacks before there is anything to show, or null.
fn stillEmpty(p: manufacture.Plan) ?[]const u8 {
    for (p.operations) |op| if (op.objects.len > 0 or op.bed != null) return null;
    if (p.parts.len == 0) return i18n.text("no parts yet. Add a panel under Parts in Properties.");
    if (p.operations.len == 0) return i18n.text("no operations yet. Add one in Properties: what machine makes it, and which layers.");
    for (p.operations) |op| {
        if (op.targets.len > 0 or op.impose != null) return null;
    }
    return i18n.text("its operations make nothing yet. Tick the layers each one makes in Properties.");
}

/// The generated objects (Gridfinity bins) an FDM operation prints: ticked,
/// and which side of each is on the bed. One another operation prints is
/// not offered.
fn objectsEditor(id: ObjectId, p: manufacture.Plan, k: usize, n0: usize) void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const op = p.operations[k];
    var j: usize = 0;
    for (m.spaces.items) |sp| for (sp.generated.items) |g| {
        defer j += 1;
        const elsewhere = for (p.operations, 0..) |other, i| {
            if (i != k and other.object(g.id) != null) break true;
        } else false;
        if (elsewhere) continue;
        const now = op.object(g.id);
        var on = now != null;
        const name = m.nameOf(g);
        if (app.tcheckbox(@src(), &on, name, .{ .id_extra = title_bar.nameId(name, @intCast(n0)) })) {
            const n = planCopy(p);
            var kept: std.ArrayList(manufacture.PrintedObject) = .empty;
            for (op.objects) |o| if (layout.model.refId(o.object) != g.id) kept.append(ar, o) catch return;
            if (on) kept.append(ar, .{ .object = layout.space_list.refTo(layout.model.Generated, g) }) catch return;
            @constCast(n.operations)[k].objects = kept.items;
            app.act(.setPlan, .{ id, n }) catch {};
            return;
        }
        const printed = now orelse continue;
        app.listItem("plan.object-bed", name);
        if (bedSideRow(printed.bed, n0 + 70 + j)) |side| {
            const n = planCopy(p);
            for (@constCast(n.operations[k].objects)) |*o| if (layout.model.refId(o.object) == g.id) {
                o.bed = side;
            };
            app.act(.setPlan, .{ id, n }) catch {};
        }
    };
}

/// Which side of something printed is on the bed; null: not changed.
fn bedSideRow(now: manufacture.BedSide, n: usize) ?manufacture.BedSide {
    const sides = comptime std.enums.values(manufacture.BedSide);
    var labels: [sides.len][]const u8 = undefined;
    for (sides, &labels) |s, *l| l.* = i18n.text(s.label());
    return sides[app.choiceRow("On the print bed", &labels, @backingInt(now), n) orelse return null];
}

/// The generated objects of plan `plan`, from above, each as it stands on
/// the bed.
fn drawObjects(v: u8, area: dvui.Rect.Physical, plan: manufacture.Plan) void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const on = beds.of(plan);
    for (plan.operations, 0..) |op, k| {
        if (!sequence.shows(v, plan, k)) continue;
        for (op.objects) |o| {
            const g = m.generatedPtr(layout.model.refId(o.object)) orelse continue;
            const gc = gen_objects.genCache(g.*) orelse continue;
            var mesh = gc.top;
            if (o.bed == .top) {
                const stands: layout.fab.Standing = .ofMesh(gc.mesh.pos, o.bed);
                const vs = ar.alloc([3]f64, mesh.vertices.len) catch continue;
                for (vs, mesh.vertices) |*d, w| {
                    const q = stands.map().apply(.{ .x = w[0], .y = w[1] });
                    d.* = .{ q.x, q.y, stands.height(w[2]) };
                }
                mesh.vertices = vs;
            }
            const by = on.by(g.id);
            drawMeshTop(area, mesh, .{ .x = g.at.x + by.x, .y = g.at.y + by.y }, 0, gc.colour.color);
        }
    }
}

/// Where a plan's contact sheets start: to the right of its parts.
fn contactOrigin(on: beds.Beds, parts: anytype) geom.Point {
    var b = geom.Box.empty;
    for (parts) |pt| b = b.join(beds.boxOf(on, pt.panel));
    b = b.join(on.extent());
    return if (b.isEmpty()) .{ .x = 0, .y = 0 } else .{ .x = b.x1 + 40, .y = b.y0 };
}

/// The contact sheets (plan 5): each imposing operation's sheets side by
/// side, fronts in a row and their backs under them, as they print.
fn drawContactSheets(v: u8, area: dvui.Rect.Physical, plan: manufacture.Plan, parts: anytype) void {
    const on = beds.of(plan);
    const px = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    var at = contactOrigin(on, parts);
    for (plan.operations, 0..) |op, k| {
        if (op.impose == null or !sequence.shows(v, plan, k)) continue;
        const im = imposedOf(plan.id, k) orelse continue;
        const size = im.imp.size();
        const gap = 0.12 * size.x;
        for (0..im.sheets.len) |si| {
            const x = at.x + @as(f64, @floatFromInt(si)) * (size.x + gap);
            for ([_]bool{ false, true }) |back| {
                if (back and !im.sheets[si].hasBack()) continue;
                const y = if (back) at.y - size.y - gap else at.y;
                const page: geom.Box = .{ .x0 = x, .y0 = y, .x1 = x + size.x, .y1 = y + size.y };
                const r = doc.state.view.rect(area, page);
                var shadow = r;
                shadow.x += 3 * px;
                shadow.y += 3 * px;
                shadow.fill(.{}, .{ .color = .{ .color = dvui.Color.black.opacity(0.18) } });
                r.fill(.{}, .{ .color = .{ .color = app.areaColor(.{ .r = 255, .g = 255, .b = 255, .a = 255 }) } });
                const side = layout.produce.sheetSide(ar, im, si, back) catch continue;
                drawSheetSide(area, &side, .{ .x = x, .y = y });
                // The printable area, faintly.
                const mg = im.imp.media.margin;
                canvas_tracks.guideBox(area, .{ .x0 = x + layout.model.measure.mmOf(mg), .y0 = y + layout.model.measure.mmOf(mg), .x1 = x + size.x - layout.model.measure.mmOf(mg), .y1 = y + size.y - layout.model.measure.mmOf(mg) }, canvas_colours.now.construction.opacity(0.35), px);
                for (im.sheets[si].marks) |mk| {
                    const c = doc.state.view.toPx(area, .{ .x = x + mk.x, .y = y + mk.y });
                    const rad: f32 = @floatCast(layout.impose.mark_size / 2 * doc.state.view.ppm);
                    const mr: dvui.Rect.Physical = .{ .x = c.x - rad, .y = c.y - rad, .w = 2 * rad, .h = 2 * rad };
                    mr.fill(.all(rad), .{ .color = .{ .color = canvas_colours.now.ink } });
                }
            }
        }
        at.y -= 2 * (size.y + gap) + gap;
    }
}

/// Where a plan's beds (plan 9) are drawn: under its contact sheets.
fn platesOrigin(plan: manufacture.Plan, parts: anytype) geom.Point {
    const on = beds.of(plan);
    var at = contactOrigin(on, parts);
    for (plan.operations, 0..) |op, k| {
        if (op.impose == null) continue;
        const im = imposedOf(plan.id, k) orelse continue;
        const size = im.imp.size();
        at.y -= 2 * (size.y + 0.12 * size.x) + 0.12 * size.x;
    }
    return at;
}

/// A machine's bed from above, its shadow under it; ringed where something
/// does not fit it.
fn drawBed(area: dvui.Rect.Physical, b: geom.Box, fits: bool) void {
    const px = dvui.windowNaturalScale();
    const r = doc.state.view.rect(area, b);
    var shadow = r;
    shadow.x += 3 * px;
    shadow.y += 3 * px;
    shadow.fill(.all(6 * px), .{ .color = .{ .color = dvui.Color.black.opacity(0.18) } });
    r.fill(.all(6 * px), .{ .color = .{ .color = beds.plate } });
    if (!fits) r.stroke(.all(6 * px), .{ .thickness = 2 * px, .color = .{ .color = canvas_colours.now.problem } });
}

fn moved(b: geom.Box, by: geom.Point) geom.Box {
    return .{ .x0 = b.x0 + by.x, .y0 = b.y0 + by.y, .x1 = b.x1 + by.x, .y1 = b.y1 + by.y };
}

/// Where operation `k`'s plates are, the first one's front left corner and
/// how far each is from the one before; null: it lays no pieces out.
pub fn platesAt(plan: manufacture.Plan, k: usize) ?struct { at: geom.Point, step: f64 } {
    if (plan.operations[k].bed == null) return null;
    var at = platesOrigin(plan, app.mfgGeometry(plan));
    for (plan.operations[0 .. k + 1], 0..) |op, i| {
        if (op.bed == null) continue;
        const size = beds.sizeOf((doc.state.model.profileById(layout.model.refId(op.process)) orelse continue).params) orelse continue;
        at.y -= size.d;
        if (i == k) return .{ .at = at, .step = 1.12 * size.w };
        at.y -= 0.12 * size.w;
    }
    return null;
}

/// Each bed-laying operation's plates (plan 9) side by side, as seen from
/// above: the bed, its printable area, and each copy where it goes, lit
/// from above in its colour.
fn drawPlates(v: u8, area: dvui.Rect.Physical, plan: manufacture.Plan, parts: anytype) void {
    const px = dvui.windowNaturalScale();
    const hangs: []const mesh_jobs.Hangs = if (plan_findings_shown) mesh_jobs.planHangs(plan.id) orelse &.{} else &.{};
    var at = platesOrigin(plan, parts);
    for (plan.operations, 0..) |op, k| {
        if (op.bed == null or !sequence.shows(v, plan, k)) continue;
        const b = app.bedOfOp(plan.id, k) orelse continue;
        const st = b.settings;
        const gap = 0.12 * st.w;
        at.y -= st.d;
        for (b.plates, 0..) |pl, n| {
            const x = at.x + @as(f64, @floatFromInt(n)) * (st.w + gap);
            drawBed(area, .{ .x0 = x, .y0 = at.y, .x1 = x + st.w, .y1 = at.y + st.d }, true);
            canvas_tracks.guideBox(area, .{ .x0 = x + st.margin, .y0 = at.y + st.margin, .x1 = x + st.w - st.margin, .y1 = at.y + st.d - st.margin }, dvui.Color.white.opacity(0.25), px);
            for (pl.spots) |sp| {
                const pc = b.pieces[sp.item];
                const dx = x + sp.box.x0 + (if (sp.turn != 0) pc.h else 0);
                const o: geom.Point = .{ .x = dx, .y = at.y + sp.box.y0 };
                for (pc.parts) |part| drawMeshTop(area, part.mesh, o, sp.turn, part.color);
                for (hangs) |h| if (h.of == .piece and h.of.piece.op == k and std.mem.indexOfScalar(layout.model.TileId, h.of.piece.tiles, pc.tile) != null) {
                    draw3d.paintHang(h, FromAbove{ .area = area, .o = o, .turn = std.math.degreesToRadians(sp.turn) });
                };
            }
        }
        at.y -= gap;
    }
}

/// Mesh `mesh` seen from above, turned `turn` degrees and moved to `o`:
/// its upward faces filled in `colour`, lit by how far each faces up,
/// lower faces first.
pub fn drawMeshTop(area: dvui.Rect.Physical, mesh: layout.threemf.Mesh, o: geom.Point, turn: f64, colour: layout.art.Color) void {
    const lifo = dvui.currentWindow().lifo();
    const ar = dvui.currentWindow().arena();
    const rad = turn * std.math.pi / 180;
    const c = @cos(rad);
    const sn = @sin(rad);
    const Face = struct { z: f64, i: u32, lit: f32 };
    var faces: std.ArrayList(Face) = .empty;
    for (mesh.triangles, 0..) |t, i| {
        const p0 = mesh.vertices[t[0]];
        const p1 = mesh.vertices[t[1]];
        const p2 = mesh.vertices[t[2]];
        const n = layout.geom.v3.cross(layout.geom.v3.sub(p1, p0), layout.geom.v3.sub(p2, p0));
        const len = layout.geom.v3.len(n);
        const nx, const ny, const nz = n;
        if (!(len > 0) or @abs(nz) / len < 0.02) continue;
        // Either way round (a mesh file's winding is not to be trusted).
        const sg: f64 = if (nz < 0) -1 else 1;
        // Light from above and a little front left.
        const l = sg * (0.8 * nz + 0.3 * (-nx + ny) / 1.4) / len;
        faces.append(ar, .{ .z = @max(p0[2], @max(p1[2], p2[2])), .i = @intCast(i), .lit = @floatCast(std.math.clamp(0.45 + 0.55 * l, 0.3, 1.0)) }) catch return;
    }
    std.mem.sort(Face, faces.items, {}, struct {
        fn lt(_: void, x: Face, y: Face) bool {
            return x.z < y.z;
        }
    }.lt);
    const batch = 20000;
    var from: usize = 0;
    while (from < faces.items.len) : (from += batch) {
        const fs = faces.items[from..@min(from + batch, faces.items.len)];
        var bld = dvui.Triangles.Builder.init(lifo, 3 * fs.len, 3 * fs.len) catch return;
        defer bld.deinit(lifo);
        for (fs, 0..) |f, k| {
            const t = mesh.triangles[f.i];
            var pts: [3]dvui.Point.Physical = undefined;
            for (t, &pts) |vi, *out| {
                const q = mesh.vertices[vi];
                out.* = doc.state.view.toPx(area, .{ .x = o.x + c * q[0] - sn * q[1], .y = o.y + sn * q[0] + c * q[1] });
            }
            const col = app.areaColor(.{ .r = @intFromFloat(@as(f32, @floatFromInt(colour.r)) * f.lit), .g = @intFromFloat(@as(f32, @floatFromInt(colour.g)) * f.lit), .b = @intFromFloat(@as(f32, @floatFromInt(colour.b)) * f.lit), .a = 255 });
            const pma: dvui.Color.PMA = .fromColor(col);
            for (pts) |pp| bld.appendVertex(.{ .pos = pp, .col = pma });
            const ii: dvui.Vertex.Index = @intCast(3 * k);
            bld.appendTriangles(&canvas_paint.ccw(pts[0], pts[1], pts[2], ii, ii + 1, ii + 2));
        }
        dvui.renderTriangles(bld.build_unowned(), null) catch {};
    }
}

/// One side of a printed sheet (`produce.sheetSide`) drawn with its
/// bottom-left corner at worksheet point `o`.
fn drawSheetSide(area: dvui.Rect.Physical, placed: *const layout.place.Placed, o: geom.Point) void {
    for (placed.art) |pa| {
        const pieces = app.flatTile(&doc.state.flat, pa.shapes) catch &.{};
        for (pieces) |piece| {
            if (piece.shape.paint.fill != .none) canvas_paint.fillRegion(area, piece.region, o, .of(piece.shape.paint));
            const edge = piece.shape.paint.edge orelse continue;
            const width: f32 = @max(dvui.windowNaturalScale(), @as(f32, @floatCast(piece.shape.paint.edge_width * doc.state.view.ppm)));
            for (piece.lines) |line| app.strokeLoop(area, line, o, width, app.lineColor(.{ .r = edge.r, .g = edge.g, .b = edge.b, .a = edge.a }));
        }
    }
    // A panel's tile (plan 8): its text clipped to what it prints.
    const prev_clip = if (placed.clip) |c| dvui.clip(doc.state.view.rect(area, .{ .x0 = c.x0 + o.x, .y0 = c.y0 + o.y, .x1 = c.x1 + o.x, .y1 = c.y1 + o.y })) else null;
    defer if (prev_clip) |pc| dvui.clipSet(pc);
    for (placed.labels) |l| {
        const ink = if (l.color) |c| app.lineColor(.{ .r = c.r, .g = c.g, .b = c.b, .a = c.a }) else canvas_colours.now.ink;
        const at: geom.Point = .{ .x = l.origin.x + o.x, .y = l.origin.y + o.y };
        const fr = canvas_paint.PxFrame.ofView(area, at).mapped(l.lin);
        const from_atlas = !l.mapped() and canvas_paint.drawLabelGlyphs(area, l.render, at, ink);
        const pieces = doc.state.flat.getWith(l.render, app.faceTable(), from_atlas) catch continue;
        for (pieces) |piece| if (piece.kind == .ink) canvas_paint.fillRegionIn(piece.region, fr, .{ .flat = ink });
    }
}

// "Project plane onto surface" (the owner, 2026-12-08) ------------------------
//
// A tool of the 3D view: 5 turns it on; the pointer finds the face of a
// generated object under it, and the sketch (the one chosen, else the
// newest) is shown on the plane touching that face there, its origin at
// the point, its normal the face's, its x level; a click makes it a
// projection through that object (`model.Projection`), the object chosen
// so Properties shows its modes.

/// The plan Properties shows (the one chosen, else the active manufacturing
/// view's), by its id and as a copy to change.
pub fn contextPlan() ?struct { id: ObjectId, plan: manufacture.Plan } {
    const id: ObjectId = switch (doc.state.context) {
        .plan => |id| id,
        .plan_face => |f| f.plan,
        .plans, .materials, .material => return null,
        else => if (app.activeKind() == .manufacture) @fromBackingInt(@intCast(app.vl.views[app.vl.active].target)) else return null,
    };
    const i = doc.state.model.planIndex(id) orelse return null;
    return .{ .id = id, .plan = planCopy(doc.state.model.plans.items[i].*) };
}

/// An operation of the context plan moved by `by` (-1 earlier, +1 later).
pub fn moveOperation(k: usize, later: bool) void {
    const c = contextPlan() orelse return;
    const ops = @constCast(c.plan.operations);
    if (later and k + 1 >= ops.len) return;
    if (!later and (k == 0 or k >= ops.len)) return;
    std.mem.swap(manufacture.Operation, &ops[k], &ops[if (later) k + 1 else k - 1]);
    app.act(.setPlan, .{ c.id, c.plan }) catch {};
}

/// The document's profiles: how many, and new ones from the built-ins.
pub fn processesProperties() void {
    const saved_group = app.pushGroup("processes");
    defer app.popGroup(saved_group);
    app.propText("Profiles", "{d}", .{doc.state.model.processes.items.len}, 1);
    app.heading("Add a profile", .{}, 10);
    for (process.builtins, 0..) |b, i| {
        if (!processOffered(b)) continue;
        app.keyButtonText(@src(), b.name, @intCast(i), .{ .expand = .horizontal, .id_extra = 11 + i, .tag = app.listTag("processes.builtin", b.name) });
    }
}

/// Whether built-in profile `b` is offered: blade cutting is unfinished
/// (maturity.zig).
fn processOffered(b: anytype) bool {
    return !(b.params == .blade_cut and maturity.hidden("process.blade"));
}

/// `name` with a number after it when the document has a profile so named.
pub fn uniqueProcessName(buf: []u8, name: []const u8) []const u8 {
    var n: usize = 1;
    var candidate = name;
    while (for (doc.state.model.processes.items) |pr| {
        if (std.mem.eql(u8, pr.profile.name, candidate)) break true;
    } else false) : (n += 1) candidate = std.fmt.bufPrint(buf, "{s} ({d})", .{ name, n + 1 }) catch return name;
    return candidate;
}

/// A profile: its name, class and process, the process's parameters, its
/// limits (each from the parameters unless overridden), the panels made
/// with it, and its removal.
pub fn processProperties(id: layout.model.ObjectId) void {
    const saved_group = app.pushGroup("process");
    defer app.popGroup(saved_group);
    const i = doc.state.model.processIndex(id) orelse return;
    const p = doc.state.model.processes.items[i].profile;
    var next = p;
    var changed = false;
    var key: u64 = app.mergeKey(.{ "process", id });
    if (app.textProp("Name", p.name, 1)) |v| {
        next.name = v;
        changed = true;
        key = app.mergeKey(.{ "process name", id });
    }
    app.propText("Class", "{s}", .{p.class().label()}, 2);
    app.propText("Process", "{s}", .{p.kind().label()}, 3);
    switch (p.params) {
        .fdm => |f| {
            app.heading("FDM", .{}, 10);
            var fdm = f;
            inline for (.{
                .{ "Nozzle, mm", "nozzle", 0.05, 5.0 },
                .{ "Line width, mm", "line_width", 0.05, 5.0 },
                .{ "Layer height, mm", "layer_height", 0.01, 2.0 },
                .{ "First layer, mm", "first_layer", 0.01, 2.0 },
            }, 0..) |fld, k| {
                if (canvas_grids.measureProp(fld[0], @field(f, fld[1]), fld[2], fld[3], 11 + k)) |v| {
                    @field(fdm, fld[1]) = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, fld[1] });
                }
            }
            // What prints with nothing under it (`layout.overhang`).
            if (canvas_grids.measureProp("Steepest overhang, °", f.steepest_overhang, 0, 89, 22)) |v| {
                fdm.steepest_overhang = v;
                changed = true;
                key = app.mergeKey(.{ "process", id, "steepest_overhang" });
            }
            if (canvas_grids.measureProp("Longest bridge, mm", f.longest_bridge, 0, 1000, 23)) |v| {
                fdm.longest_bridge = v;
                changed = true;
                key = app.mergeKey(.{ "process", id, "longest_bridge" });
            }
            if (canvas_grids.numberProp("Filament slots", @floatFromInt(f.slots), 1, 64, 16)) |v| {
                fdm.slots = @intFromFloat(@round(v));
                changed = true;
                key = app.mergeKey(.{ "process", id, "slots" });
            }
            inline for (.{ "across", "deep", "high" }, 0..) |axis, k| {
                if (canvas_grids.measureProp("Build volume " ++ axis ++ ", mm", f.build[k], 1, 10000, 17 + k)) |v| {
                    fdm.build[k] = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, "build", k });
                }
            }
            next.params = .{ .fdm = fdm };
        },
        inline .laser_cut, .laser_engrave, .waterjet, .print => |x, tag| {
            app.heading("{s}", .{p.kind().label()}, 10);
            var nx = x;
            const fields = switch (tag) {
                .laser_cut => .{ .{ "Kerf, mm", "kerf" }, .{ "Spot, mm", "spot" }, .{ "Thickest sheet, mm", "max_thickness" } },
                .laser_engrave => .{ .{ "Spot, mm", "spot" }, .{ "Depth a pass, mm", "depth_per_pass" } },
                .waterjet => .{ .{ "Kerf, mm", "kerf" }, .{ "Thickest plate, mm", "max_thickness" } },
                .print => .{ .{ "Resolution, dpi", "dpi" }, .{ "Finest line, mm", "min_line" }, .{ "Registration, mm", "registration" } },
                else => unreachable,
            };
            inline for (fields, 0..) |fld, k| {
                if (canvas_grids.measureProp(fld[0], @field(x, fld[1]), 0.001, 1000, 11 + k)) |v| {
                    @field(nx, fld[1]) = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, fld[1] });
                }
            }
            inline for (.{ "across", "deep" }, 0..) |axis, k| {
                if (canvas_grids.measureProp("Bed " ++ axis ++ ", mm", x.bed[k], 1, 10000, 17 + k)) |v| {
                    nx.bed[k] = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, "bed", k });
                }
            }
            next.params = @unionInit(layout.model.process.Params, @tagName(tag), nx);
        },
        .blade_cut => |b| {
            app.heading("{s}", .{p.kind().label()}, 10);
            var nb = b;
            const blades = comptime blk: {
                var names: [std.enums.values(process.Blade).len][]const u8 = undefined;
                for (std.enums.values(process.Blade), 0..) |v, k| names[k] = v.label();
                break :blk names;
            };
            const corners = comptime blk: {
                var names: [std.enums.values(process.Corner).len][]const u8 = undefined;
                for (std.enums.values(process.Corner), 0..) |v, k| names[k] = v.label();
                break :blk names;
            };
            if (app.choiceRow("Blade", &blades, @backingInt(b.blade), 11)) |c| {
                nb.blade = @fromBackingInt(@intCast(c));
                changed = true;
                key = app.mergeKey(.{ "process", id, "blade" });
            }
            if (app.choiceRow("Corners", &corners, @backingInt(b.corner), 12)) |c| {
                nb.corner = @fromBackingInt(@intCast(c));
                changed = true;
                key = app.mergeKey(.{ "process", id, "corner" });
            }
            inline for (.{
                .{ "Tip offset, mm", "tip_offset", 0.0, 5.0 },
                .{ "Corner angle, °", "corner_angle", 0.0, 179.0 },
                .{ "Overcut, mm", "overcut", 0.0, 10.0 },
                .{ "Depth a pass, mm", "depth_per_pass", 0.01, 10.0 },
                .{ "Thickest sheet, mm", "max_thickness", 0.01, 50.0 },
                .{ "Registration, mm", "registration", 0.0, 10.0 },
            }, 0..) |fld, k| {
                if (canvas_grids.measureProp(fld[0], @field(b, fld[1]), fld[2], fld[3], 13 + k)) |v| {
                    @field(nb, fld[1]) = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, fld[1] });
                }
            }
            if (canvas_grids.numberProp("Most passes", @floatFromInt(b.max_passes), 1, 100, 19)) |v| {
                nb.max_passes = @intFromFloat(@round(v));
                changed = true;
                key = app.mergeKey(.{ "process", id, "max_passes" });
            }
            inline for (.{ .{ "Mat", "mat" }, .{ "Print area", "printable" } }, 0..) |area, j| {
                inline for (.{ "across", "deep" }, 0..) |axis, k| {
                    if (canvas_grids.measureProp(area[0] ++ " " ++ axis ++ ", mm", @field(b, area[1])[k], 1, 10000, 20 + 2 * j + k)) |v| {
                        @field(nb, area[1])[k] = v;
                        changed = true;
                        key = app.mergeKey(.{ "process", id, area[1], k });
                    }
                }
            }
            next.params = .{ .blade_cut = nb };
        },
        .pcb => |c| {
            app.heading("{s}", .{p.kind().label()}, 10);
            var nc = c;
            inline for (.{
                .{ "Finest silkscreen line, mm", "min_silk_line", 0.01, 2.0 },
                .{ "Smallest silkscreen text, mm", "min_silk_text", 0.1, 10.0 },
                .{ "Smallest drill, mm", "min_drill", 0.05, 10.0 },
                .{ "Largest drill, mm", "max_drill", 0.1, 20.0 },
                .{ "Copper clearance, mm", "copper_clearance", 0.0, 5.0 },
                .{ "Mask expansion, mm", "mask_expansion", 0.0, 1.0 },
                .{ "Narrowest mask web, mm", "min_mask_web", 0.0, 1.0 },
                .{ "Plated hole ring, mm", "plated_ring", 0.0, 10.0 },
            }, 0..) |fld, k| {
                if (canvas_grids.measureProp(fld[0], @field(c, fld[1]), fld[2], fld[3], 11 + k)) |v| {
                    @field(nc, fld[1]) = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, fld[1] });
                }
            }
            inline for (.{ "across", "deep" }, 0..) |axis, k| {
                if (canvas_grids.measureProp("Largest board " ++ axis ++ ", mm", c.max_board[k], 1, 10000, 20 + k)) |v| {
                    nc.max_board[k] = v;
                    changed = true;
                    key = app.mergeKey(.{ "process", id, "max_board", k });
                }
            }
            next.params = .{ .pcb = nc };
        },
    }
    app.heading("Limits", .{}, 30);
    const own = p.stroke != null or p.gap != null or p.cap != null;
    app.propValue("Set by", !own, "{s}", .{if (own) "this profile, in part" else "the process's settings"}, 31);
    const d = process.derived(p.params);
    inline for (.{ .{ "Stroke", "stroke" }, .{ "Gap", "gap" }, .{ "Cap height", "cap" } }, 0..) |lim, k| {
        if (app.bandProps(lim[0], @field(p, lim[1]), @field(d, lim[1]), 32 + 2 * k)) |b| {
            @field(next, lim[1]) = b;
            changed = true;
            key = app.mergeKey(.{ "process", id, lim[1] });
        }
    }
    const l = p.limits();
    if (l.layer) |lh| app.propText("Depths", "whole layers of {d} mm, {d} at least", .{ lh, l.min_layers }, 40);
    // A cutter's limits on its paths (from its settings, at its nominal
    // thickness; a part's own thickness sets them when checked).
    inline for (.{ .{ "Sharp points", "corner", "°" }, .{ "Tight curves", "radius", " mm" }, .{ "Small holes", "hole", " mm" }, .{ "Small pieces", "piece", " mm²" } }, 0..) |cl, k| {
        if (@field(l, cl[1])) |b| {
            if (b.fail > 0)
                app.propText(cl[0], "pass at {d:.2}" ++ cl[2] ++ ", fail below {d:.2}" ++ cl[2], .{ b.pass, b.fail }, 50 + k)
            else
                app.propText(cl[0], "pass at {d:.2}" ++ cl[2] ++ ", marginal below", .{b.pass}, 50 + k);
        }
    }
    app.propText("Colors", "{d} at most in a part", .{l.colours}, 41);
    if (own) app.keyButton(@src(), "use-the-limits-its-settings-give", 0, .{ .expand = .horizontal, .id_extra = 42 });
    if (changed) {
        const done = if (key != 0) app.actM(key, .setProcess, .{ id, next }) else app.act(.setProcess, .{ id, next });
        done catch {
            app.tell("Those settings cannot be made with (a size not above 0, or a limit failing above where it passes). ");
        };
    }
    app.heading("Used by", .{}, 50);
    var used: usize = 0;
    for (doc.state.model.panels.items, 0..) |pn, pi| if (layout.model.refId(pn.part.fab.process) == id) {
        app.keyButtonText(@src(), doc.state.model.nameOf(pn), @intCast(pi), .{ .expand = .horizontal, .id_extra = 51 + pi, .tag = app.listTag("process.panel", doc.state.model.nameOf(pn)) });
        used += 1;
    };
    if (used == 0) {
        app.propText("Panels", "none", .{}, 49);
        app.keyButton(@src(), "remove-this-profile", 0, .{ .expand = .horizontal, .id_extra = 48, .margin = .{ .y = 8 } });
    }
}

/// A panel's process: the document's profiles, then the built-ins it has
/// not yet (chosen, one is added to the document and used, one step).
pub fn panelProcessChoice(pi: usize) void {
    const ar = dvui.currentWindow().arena();
    var names: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(?layout.model.ObjectId) = .empty;
    var adds: std.ArrayList(?usize) = .empty;
    names.append(ar, "none") catch return;
    ids.append(ar, .none) catch return;
    adds.append(ar, null) catch return;
    for (doc.state.model.processes.items) |pr| {
        names.append(ar, pr.profile.name) catch return;
        ids.append(ar, pr.id) catch return;
        adds.append(ar, null) catch return;
    }
    for (process.builtins, 0..) |b, k| {
        if (!processOffered(b)) continue;
        const have = for (doc.state.model.processes.items) |pr| {
            if (std.mem.eql(u8, pr.profile.name, b.name)) break true;
        } else false;
        if (have) continue;
        names.append(ar, std.fmt.allocPrint(ar, "{s} (built in)", .{b.name}) catch return) catch return;
        ids.append(ar, null) catch return;
        adds.append(ar, k) catch return;
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 398 });
    defer row.deinit();
    app.propName("Process");
    const current = layout.model.refId(doc.state.model.panels.items[pi].part.fab.process);
    var choice: usize = 0;
    for (ids.items, 0..) |x, k| {
        if (x != null and x.? == current) choice = k;
    }
    const before = choice;
    if (!app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) or choice == before) return;
    if (adds.items[choice]) |k| {
        const key = app.mergeKey(.{ "panel process", pi, k, doc.state.model.processes.items.len });
        const id = app.actM(key, .addProcess, .{process.builtins[k]}) catch return;
        app.actM(key, .setPanelProcess, .{ pi, id }) catch {};
    } else app.act(.setPanelProcess, .{ pi, ids.items[choice].? }) catch {};
}

pub fn fixChoosePlan(p: *const app.Problem) void {
    doc.state.context = .{ .plan = p.plan orelse return };
}

/// Manufacturing's buttons: plans, processes, materials, checks.
pub const handlers_manufacture = [_]app.ButtonHandler{
    // A plan and its operations.
    app.handler("plan.make-this-plan-active", struct {
        fn f(_: i32) void {
            const c = contextPlan() orelse return;
            app.act(.setActivePlan, .{c.id}) catch {};
        }
    }.f),
    app.handler("plan.write-files-for-this-plan", struct {
        fn f(_: i32) void {
            const c = contextPlan() orelse return;
            writePlanFiles(c.id);
        }
    }.f),
    app.handler("plan.stop-writing-files", struct {
        fn f(_: i32) void {
            stopWriting();
            app.sayFmt(.info, "Stopped: the files already whole are kept. ", .{});
        }
    }.f),
    app.handler("plan.add-an-operation", struct {
        fn f(_: i32) void {
            var c = contextPlan() orelse return;
            const ar = dvui.currentWindow().arena();
            var ops: std.ArrayList(manufacture.Operation) = .empty;
            ops.appendSlice(ar, c.plan.operations) catch return;
            var ob: [32]u8 = undefined;
            const op_name = ar.dupe(u8, doc.state.model.freshName(&ob, .{ .plan = c.id }, "Operation")) catch return;
            ops.append(ar, .{ .name = op_name, .process = .{} }) catch return;
            c.plan.operations = ops.items;
            app.act(.setPlan, .{ c.id, c.plan }) catch {};
        }
    }.f),
    app.handler("plan.remove-this-plan", struct {
        fn f(_: i32) void {
            const c = contextPlan() orelse return;
            app.act(.removePlan, .{c.id}) catch {};
            doc.state.context = .plans;
        }
    }.f),
    app.handler("plan.operation.*.earlier", struct {
        fn f(arg: i32) void {
            moveOperation(@intCast(arg), false);
        }
    }.f),
    app.handler("plan.operation.*.later", struct {
        fn f(arg: i32) void {
            moveOperation(@intCast(arg), true);
        }
    }.f),
    app.handler("plan.operation.*.remove", struct {
        fn f(arg: i32) void {
            var c = contextPlan() orelse return;
            const k: usize = @intCast(arg);
            if (k >= c.plan.operations.len) return;
            const ar = dvui.currentWindow().arena();
            var ops: std.ArrayList(manufacture.Operation) = .empty;
            ops.appendSlice(ar, c.plan.operations[0..k]) catch return;
            ops.appendSlice(ar, c.plan.operations[k + 1 ..]) catch return;
            c.plan.operations = ops.items;
            app.act(.setPlan, .{ c.id, c.plan }) catch {};
        }
    }.f),
    // A process profile.
    app.handler("process.use-the-limits-its-settings-give", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .process => |id| id,
                else => return,
            };
            const i = doc.state.model.processIndex(id) orelse return;
            var next = doc.state.model.processes.items[i].profile;
            next.stroke = null;
            next.gap = null;
            next.cap = null;
            app.act(.setProcess, .{ id, next }) catch {};
        }
    }.f),
    app.handler("process.panel.*", struct {
        fn f(arg: i32) void {
            doc.state.context = .{ .panel = @intCast(arg) };
        }
    }.f),
    app.handler("process.remove-this-profile", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .process => |id| id,
                else => return,
            };
            app.act(.removeProcess, .{id}) catch {};
            doc.state.context = .processes;
        }
    }.f),
    // Materials.
    app.handler("materials.library.*", struct {
        fn f(arg: i32) void {
            const i: usize = @intCast(arg);
            if (i >= manufacture.library.len) return;
            doc.state.context = .{ .material = app.act(.addMaterial, .{manufacture.library[i]}) catch return };
        }
    }.f),
    app.handler("material.plan.*", struct {
        fn f(arg: i32) void {
            doc.state.context = .{ .plan = app.argId(arg) };
        }
    }.f),
    app.handler("material.remove-this-material", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .material => |id| id,
                else => return,
            };
            app.act(.removeMaterial, .{id}) catch {};
            doc.state.context = .materials;
        }
    }.f),
    // Checks.
    app.handler("plan.checks.check-this-plan", struct {
        fn f(_: i32) void {
            const c = contextPlan() orelse return;
            runPlanChecks(c.id);
        }
    }.f),
    app.handler("plan.checks.clear-results", struct {
        fn f(_: i32) void {
            clearPlanChecks();
        }
    }.f),
    app.handler("checks.results.check-again", struct {
        fn f(_: i32) void {
            const only: ?usize = if (doc.checks.len == 1) doc.checks[0].panel else null;
            app.runChecks(only);
        }
    }.f),
    app.handler("checks.results.clear-results", struct {
        fn f(_: i32) void {
            if (doc.checks_arena) |*ar| ar.deinit();
            doc.checks_arena = null;
            doc.checks = &.{};
        }
    }.f),
    // Plans, checks, images, views.
    app.handler("plans.add-a-plan", struct {
        fn f(_: i32) void {
            const m = &doc.state.model;
            // Over every panel with fabrication layers, or tiles carrying
            // 3D references, of no material yet.
            const ar = dvui.currentWindow().arena();
            var parts: std.ArrayList(manufacture.Part) = .empty;
            for (m.panels.items, 0..) |pn, pi| if ((pn.part.fab.layers.len > 0 or mesh_jobs.panelCarriesSolids(pi)) and pn.id != .none and pn.part.on) {
                parts.append(ar, .{ .panel = doc.state.model.refFor(layout.model.Face, pn.id) }) catch return;
            };
            var pb: [32]u8 = undefined;
            const name = m.freshName(&pb, .plans, "Plan");
            const id = app.act(.addPlan, .{manufacture.Plan{ .name = name, .parts = parts.items }}) catch return;
            doc.state.context = .{ .plan = id };
        }
    }.f),
    app.handler("panel.fab.make-a-manufacturing-plan", struct {
        fn f(_: i32) void {
            newPlan(app.contextPanel() orelse return);
        }
    }.f),
    app.handler("plan.open-in-a-manufacturing-view", struct {
        fn f(_: i32) void {
            const c = contextPlan() orelse return;
            showManufactureView(c.id);
        }
    }.f),
    app.handler("processes.builtin.*", struct {
        fn f(arg: i32) void {
            const i: usize = @intCast(arg);
            if (i >= layout.model.process.builtins.len) return;
            var nb: [160]u8 = undefined;
            var named = layout.model.process.builtins[i];
            named.name = uniqueProcessName(&nb, named.name);
            doc.state.context = .{ .process = app.act(.addProcess, .{named}) catch return };
        }
    }.f),
};
