const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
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
const placed_models = @import("placed_models.zig");
const ref_planes = @import("view3d/ref_planes.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const doc = @import("doc.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const SkTool = @import("sketch/tools.zig").SkTool;
const app = @import("main.zig");
const canvas_grids = @import("canvas/grids.zig");
const figure_tol = layout.model.figure_tolerance;

/// The document's figures: how many, and Import SVG.
/// The document's 3D references: how many; a file to add, typed or
/// chosen.
pub fn references3dProperties() void {
    const saved_group = app.pushGroup("references3d");
    defer app.popGroup(saved_group);
    app.propText("3D models", "{d}", .{doc.state.model.references3d.items.len}, 1);
    // A path typed (relative to the document's folder) adds it.
    if (app.textProp("Add from file", "", 3)) |path| addReference3d(path);
    app.keyButton(@src(), "add-a-3d-reference", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// Adds STEP file `path` as a 3D reference, named for the file, kept
/// relative to the document's folder where it is inside it; chosen.
pub fn addReference3d(path: []const u8) void {
    const ext = std.fs.path.extension(path);
    if (!std.ascii.eqlIgnoreCase(ext, ".step") and !std.ascii.eqlIgnoreCase(ext, ".stp") and layout.meshfile.kindOf(path) == null) {
        app.tell("A 3D model is a STEP, STL or 3MF file (.step, .stp, .stl or .3mf). ");
        return;
    }
    var kept = path;
    if (std.fs.path.isAbsolute(path)) if (doc.fonts_from orelse doc.file_path) |doc_path| if (std.fs.path.dirname(doc_path)) |dir| {
        const abs_dir: []const u8 = platform.absolutePath(dvui.io, dvui.currentWindow().arena(), dir) orelse dir;
        if (std.mem.startsWith(u8, path, abs_dir) and path.len > abs_dir.len + 1 and std.fs.path.isSep(path[abs_dir.len])) kept = path[abs_dir.len + 1 ..];
    };
    const base = std.fs.path.basename(path);
    const stem = base[0 .. base.len - ext.len];
    const i = app.act(.addReference3d, .{ stem, kept, layout.model.Up3d.z }) catch {
        app.tell("That 3D model could not be imported. ");
        return;
    };
    doc.state.context = .{ .reference3d = i };
    app.tell("3D model imported, under 3D models in the Browser: Place on canvas puts it on the canvas shown; tiles can carry it too. ");
}

/// A 3D reference's properties: its name, file, up axis and colour; how
/// many tiles carry it; Remove.
pub fn reference3dProperties(index: usize) void {
    const saved_group = app.pushGroup("reference3d");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    if (index >= m.references3d.items.len) return;
    const r = m.references3d.items[index].*;
    var next = r;
    var changed = false;
    if (app.textProp("Name", r.name, 1)) |v| {
        next.name = v;
        changed = true;
    }
    if (app.textProp("File", r.path, 2)) |v| {
        next.path = v;
        changed = true;
    }
    {
        const names = [_][]const u8{ "z", "y", "x" };
        if (app.choiceRow("Up axis", &names, @backingInt(r.up), 3)) |k| {
            next.up = @fromBackingInt(@intCast(k));
            changed = true;
        }
    }
    if (layout.meshfile.kindOf(r.path) != null) {
        // A mesh file doesn't say its unit (STEP does).
        const names = [_][]const u8{ "mm", "cm", "m", "inch" };
        if (app.choiceRow("File unit", &names, @backingInt(r.units), 5)) |k| {
            next.units = @fromBackingInt(@intCast(k));
            changed = true;
        }
    }
    {
        var hb: [8]u8 = undefined;
        const hex = std.fmt.bufPrint(&hb, "#{x:0>2}{x:0>2}{x:0>2}", .{ r.colour.r, r.colour.g, r.colour.b }) catch "";
        if (app.textProp("Color", hex, 4)) |v| {
            const t = std.mem.trimStart(u8, std.mem.trim(u8, v, " "), "#");
            if (t.len == 6) if (std.fmt.parseInt(u24, t, 16)) |x| {
                next.colour = .{ .r = @intCast(x >> 16), .g = @intCast((x >> 8) & 0xff), .b = @intCast(x & 0xff) };
                changed = true;
            } else |_| {};
        }
    }
    if (changed) app.actM(app.mergeKey(.{ "reference3d", r.id }), .setReference3d, .{ r.id, next.own() }) catch app.tell("That name or file cannot be used. ");
    var uses: usize = 0;
    for (m.tiles.items) |t| {
        if (t.removed) continue;
        const pk = m.protoIndex(t.protoId()) orelse continue;
        const so = m.prototypes.items[pk].solidFor(t.w, t.h) orelse continue;
        if (layout.model.refId(so.reference) == r.id) uses += 1;
    }
    app.propText("Tiles carrying it", "{d}", .{uses}, 5);
    app.propText("Placed", "{d}", .{placed_models.placements(r.id)}, 7);
    app.keyButton(@src(), "place-on-canvas", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    // Reference planes on its faces (the owner, 2026-12-09: tracks of the
    // tiles carrying it set on them, projected onto it).
    app.heading("Reference planes", .{}, 6);
    for (r.planes.items) |pl| dvui.labelNoFmt(@src(), pl.name, .{}, .{ .id_extra = @truncate(@backingInt(pl.id)) });
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 4 } });
        tl.addText(i18n.text("Add a plane on the face facing:"), .{});
        tl.deinit();
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        inline for (.{ "plane-top", "plane-front", "plane-back", "plane-left", "plane-right", "plane-bottom" }, 0..) |name, k| app.keyButton(@src(), name, 0, .{ .id_extra = k, .margin = .{ .w = 4 } });
    }
    app.endSection();
    app.keyButton(@src(), "remove", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A prototype's 3D references by tile size: a row for each size its tiles
/// take (and each size given one), the reference its tiles of that size
/// carry and how far it is turned.
pub fn prototypeSolids(id: layout.model.PrototypeId, p: layout.model.TilePrototype) void {
    const m = &doc.state.model;
    // In 3D, a tile with no 3D reference stands this high (0: flat).
    app.heading("In 3D", .{}, 1498);
    if (canvas_grids.measureProp("Height in 3D, mm", p.depth orelse layout.model.measure.mm(0), 0, 1000, 1499)) |v| {
        var np = p.spec(dvui.currentWindow().arena()) catch return;
        np.depth = if (layout.model.measure.mmOf(v) > 0) v else null;
        app.actM(app.mergeKey(.{ "proto depth", id }), .setPrototype, .{ id, np }) catch {};
    }
    app.endSection();
    if (m.references3d.items.len == 0 and p.solids.len == 0) return;
    const ar = dvui.currentWindow().arena();
    var sizes: std.ArrayList([2]f64) = .empty;
    const has = struct {
        fn f(list: []const [2]f64, w: f64, h: f64) bool {
            for (list) |x| if (@abs(x[0] - w) < 1e-6 and @abs(x[1] - h) < 1e-6) return true;
            return false;
        }
    }.f;
    for (m.tiles.items) |t| {
        if (t.removed or t.protoId() != id or has(sizes.items, t.w, t.h)) continue;
        sizes.append(ar, .{ t.w, t.h }) catch return;
    }
    for (p.solids) |so| if (!has(sizes.items, so.w, so.h)) sizes.append(ar, .{ so.w, so.h }) catch return;
    std.mem.sort([2]f64, sizes.items, {}, struct {
        fn lt(_: void, a: [2]f64, b: [2]f64) bool {
            return if (a[1] != b[1]) a[1] < b[1] else a[0] < b[0];
        }
    }.lt);
    app.heading("3D references", .{}, 1500);
    const names = ar.alloc([]const u8, m.references3d.items.len + 1) catch return;
    names[0] = "none";
    for (m.references3d.items, 1..) |r, k| names[k] = r.name;
    for (sizes.items, 0..) |sz, k| {
        const label = std.fmt.allocPrint(ar, "{d} × {d} u", .{ sz[0], sz[1] }) catch return;
        const key = std.fmt.allocPrint(ar, "w{d} h{d}", .{ sz[0], sz[1] }) catch return;
        const cur = p.solidFor(sz[0], sz[1]);
        var choice: usize = 0;
        if (cur) |so| if (m.reference3dIndex(layout.model.refId(so.reference))) |ri| {
            choice = ri + 1;
        };
        var next: ?layout.model.TileSolid = null;
        app.listItem("prototype.solid", key);
        if (app.choiceRow(label, names, choice, 1501 + 2 * k)) |c| {
            next = .{ .w = sz[0], .h = sz[1], .reference = if (c == 0) .{} else doc.state.model.refFor(layout.model.Reference3d, m.references3d.items[c - 1].id), .turn = if (cur) |so| so.turn else 0 };
        }
        if (cur) |so| {
            app.listItem("prototype.solid-turn", key);
            if (canvas_grids.numberProp("Turned, °", so.turn, -360, 360, 1502 + 2 * k)) |v| {
                var n = so;
                n.turn = v;
                next = n;
            }
            // Its tracks on the reference's planes (track slots in 3D).
            if (m.reference3dIndex(layout.model.refId(so.reference))) |ri| if (m.references3d.items[ri].planes.items.len > 0) {
                const planes = m.references3d.items[ri].planes.items;
                const pnames = ar.alloc([]const u8, planes.len + 1) catch return;
                pnames[0] = "none";
                for (planes, 1..) |pl, j| pnames[j] = pl.name;
                for (p.tracks.items, 0..) |t, tk| {
                    var on: usize = 0;
                    var centred = false;
                    for (so.slots) |sl| if (layout.model.refId(sl.track) == t.id) for (planes, 1..) |pl, j| if (pl.id == layout.model.refId(sl.plane)) {
                        on = j;
                        centred = sl.centred;
                    };
                    const item = std.fmt.allocPrint(ar, "{s} {s}", .{ key, t.name }) catch return;
                    const on_label = std.fmt.allocPrint(ar, "{s} on plane", .{t.name}) catch return;
                    app.listItem("prototype.slot-plane", item);
                    var want_plane = on;
                    var want_centred = centred;
                    if (app.choiceRow(on_label, pnames, on, 2000 + 64 * k + tk)) |c| want_plane = c;
                    if (on != 0) {
                        const where = [_][]const u8{ "as on the face", "centred" };
                        const wl = std.fmt.allocPrint(ar, "{s} placed", .{t.name}) catch return;
                        app.listItem("prototype.slot-centred", item);
                        if (app.choiceRow(wl, &where, @intFromBool(centred), 3000 + 64 * k + tk)) |c| want_centred = c == 1;
                    }
                    if (want_plane == on and want_centred == centred) continue;
                    var slots: std.ArrayList(layout.model.PlaneSlot) = .empty;
                    for (so.slots) |sl| if (layout.model.refId(sl.track) != t.id) slots.append(ar, sl) catch return;
                    if (want_plane != 0) slots.append(ar, .{ .track = m.protoTrackRef(t.id), .plane = m.refPlaneRef(planes[want_plane - 1].id), .centred = want_centred }) catch return;
                    var n = so;
                    n.slots = slots.items;
                    next = n;
                }
            };
        }
        const want = next orelse continue;
        var list: std.ArrayList(layout.model.TileSolid) = .empty;
        for (p.solids) |so| if (!(@abs(so.w - sz[0]) < 1e-6 and @abs(so.h - sz[1]) < 1e-6)) list.append(ar, so) catch return;
        if (want.reference.obj() != null) list.append(ar, want) catch return;
        var np = p.spec(dvui.currentWindow().arena()) catch return;
        np.solids = list.items;
        app.actM(app.mergeKey(.{ "proto solid", id, k }), .setPrototype, .{ id, np }) catch {};
        return;
    }
    app.endSection();
}
