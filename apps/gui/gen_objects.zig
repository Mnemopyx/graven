const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const icons = @import("icons.zig");
const ext_icon = @import("ext_icon.zig");
const wasm_widgets = @import("wasm_widgets.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const shade3d = @import("view3d/shade3d.zig");
const geom = layout.geom;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const app = @import("main.zig");
const doc = @import("doc.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_pick = @import("canvas/pick.zig");

/// Generated object `g`'s box seen from above, where it stands.
pub fn genBox(g: layout.model.Generated, gc: *const GenCache) geom.Box {
    return .{ .x0 = g.at.x + gc.box.x0, .y0 = g.at.y + gc.box.y0, .x1 = g.at.x + gc.box.x1, .y1 = g.at.y + gc.box.y1 };
}

/// The generated object in the shown space whose box (seen from above)
/// holds worksheet point `p`: the last drawn, on top, first.
pub fn generatedAt(p: geom.Point) ?ObjectId {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[doc.shown_space].generated.items;
    var k = list.len;
    while (k > 0) {
        k -= 1;
        const gc = genCache(list[k]) orelse continue;
        if (canvas_pick.contains(genBox(list[k], gc), p)) return list[k].id;
    }
    return null;
}

/// A generated object being dragged: where the drag began and where the
/// object stood then; one undo step for the whole drag.
pub var gen_drag: ?struct { id: ObjectId, start: geom.Point, at0: geom.Point, key: u64 } = null;

/// The dragged generated object moved with the pointer, its box snapped
/// onto other objects' edges and centres, lines and the grid.
pub fn genDragTo(p: geom.Point) void {
    const d = gen_drag orelse return;
    const g = doc.state.model.generatedPtr(d.id) orelse return;
    const gc = genCache(g.*) orelse return;
    var dx = p.x - d.start.x;
    var dy = p.y - d.start.y;
    canvas_snap.snap_guide = .{};
    const b0: geom.Box = .{ .x0 = d.at0.x + gc.box.x0, .y0 = d.at0.y + gc.box.y0, .x1 = d.at0.x + gc.box.x1, .y1 = d.at0.y + gc.box.y1 };
    const sh = canvas_snap.snapMove(b0, dx, dy, 0, 2, &.{});
    dx = sh.x;
    dy = sh.y;
    _ = app.actM(d.key, .moveGenerated, .{ d.id, geom.Point{ .x = d.at0.x + dx, .y = d.at0.y + dy } }) catch {};
}

/// What Properties last loaded into the extension's parameters: the
/// object and its arguments (hashed), so an undo shows again.
var gen_props_loaded: u64 = 0;

/// A generated object's properties: its parameters, from its operation's
/// declared schema; a change remakes it (once the pointer lets go of a
/// slider, so a drag is one remake). Then where it stands, Export as STEP.
pub fn generatedProperties(id: ObjectId) void {
    const saved_group = app.pushGroup("generated");
    defer app.popGroup(saved_group);
    const g = doc.state.model.generatedPtr(id) orelse return;
    const muted = dvui.themeGet().color(.window, .text).opacity(0.6);
    const index = wasm_widgets.indexOf(g.extension) orelse {
        dvui.labelNoFmt(@src(), "Its extension is not available.", .{}, .{});
        return;
    };
    const oi = for (wasm_widgets.exts[index].ops, 0..) |o, i| {
        if (std.mem.eql(u8, o.name, g.operation)) break i;
    } else blk: {
        _ = wasm_widgets.ready(index);
        break :blk for (wasm_widgets.exts[index].ops, 0..) |o, i| {
            if (std.mem.eql(u8, o.name, g.operation)) break i;
        } else {
            dvui.labelNoFmt(@src(), "Its extension has no such operation.", .{}, .{});
            return;
        };
    };
    const op = wasm_widgets.operation(index, oi) orelse return;
    const h = std.hash.Wyhash.hash(@truncate(@backingInt(id) ^ (@backingInt(id) >> 64)), g.args);
    if (gen_props_loaded != h) {
        wasm_widgets.loadArgs(index, oi, g.args);
        gen_props_loaded = h;
    }
    dvui.labelNoFmt(@src(), doc.state.model.nameOf(g), .{}, .{ .font = dvui.Font.theme(.heading) });
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 6 } });
        tl.addText(op.description, .{ .color_text = .{ .color = muted } });
        tl.deinit();
    }
    _ = wasm_widgets.paramRows(index, op);
    var buf: [2048]u8 = undefined;
    if (wasm_widgets.currentArgs(&buf, index, oi)) |args| {
        if (!std.mem.eql(u8, args, g.args) and dvui.captureMouseGet(null) == null) {
            _ = app.act(.setGeneratedArgs, .{ id, args }) catch app.tell("It could not be changed. ");
            if (doc.state.model.generatedPtr(id)) |ng| gen_props_loaded = std.hash.Wyhash.hash(@truncate(@backingInt(id) ^ (@backingInt(id) >> 64)), ng.args);
        }
    }
    const gnow = doc.state.model.generatedPtr(id) orelse return;
    const gc = genCache(gnow.*);
    var lb: [160]u8 = undefined;
    const x = wasm_widgets.exts[index];
    const line = if (gc) |c|
        std.fmt.bufPrint(&lb, "{d:.1} x {d:.1} mm, at ({d:.1}, {d:.1}) · made by the {s} extension (Wasm)", .{ c.box.width(), c.box.height(), gnow.at.x, gnow.at.y, x.name }) catch ""
    else
        std.fmt.bufPrint(&lb, "Its extension could not make it · {s}", .{x.name}) catch "";
    dvui.labelNoFmt(@src(), line, .{}, .{ .margin = .{ .y = 6 }, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = muted } });
    if (gc) |c| if (dvui.button(@src(), "Export as STEP", .{}, .{ .margin = .{ .y = 4 } })) extExport(gnow.*, c);
    if (gc) |c| projectionRows(id, c);
}

/// A face of a 3D object's box a sketch is projected onto (its plane's
/// normal outward, the sketch's y up the face, or away from the front
/// on top and bottom; the origin the object's own, carried onto it).
const ProjectionFace = enum {
    top,
    bottom,
    front,
    back,
    left,
    right,
    const names = [_][]const u8{ "Top", "Bottom", "Front", "Back", "Left", "Right" };

    /// Its plane on the box `lo`..`hi` (the object's own frame).
    fn plane(f: ProjectionFace, lo: [3]f64, hi: [3]f64) struct { o: [3]f64, x: [3]f64, n: [3]f64 } {
        return switch (f) {
            .top => .{ .o = .{ 0, 0, hi[2] }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } },
            .bottom => .{ .o = .{ 0, 0, lo[2] }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, -1 } },
            .front => .{ .o = .{ 0, lo[1], 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, -1, 0 } },
            .back => .{ .o = .{ 0, hi[1], 0 }, .x = .{ -1, 0, 0 }, .n = .{ 0, 1, 0 } },
            .left => .{ .o = .{ lo[0], 0, 0 }, .x = .{ 0, -1, 0 }, .n = .{ -1, 0, 0 } },
            .right => .{ .o = .{ hi[0], 0, 0 }, .x = .{ 0, 1, 0 }, .n = .{ 1, 0, 0 } },
        };
    }

    /// The face a plane's normal points out of, if it is one of these.
    pub fn of(n: [3]f64) ?ProjectionFace {
        for (0..names.len) |k| {
            const f: ProjectionFace = @fromBackingInt(@intCast(k));
            const q = f.plane(@splat(0), @splat(0)).n;
            if (shade3d.vdot(q, n) > 1 - 1e-9) return f;
        }
        return null;
    }
};

/// The box of generated object `gc`'s mesh, in its own frame.
pub fn genBox3(gc: *const GenCache) struct { lo: [3]f64, hi: [3]f64 } {
    var lo: [3]f64 = @splat(std.math.inf(f64));
    var hi: [3]f64 = @splat(-std.math.inf(f64));
    for (gc.mesh.pos) |p| for (0..3) |k| {
        lo[k] = @min(lo[k], p[k]);
        hi[k] = @max(hi[k], p[k]);
    };
    return .{ .lo = lo, .hi = hi };
}

/// A projection of `sketch` from face `f` of generated object `g` (its
/// box as made, `gc`), in the space's frame, as `mode`.
pub fn projectionOn(sketch: ObjectId, f: ProjectionFace, g: layout.model.Generated, gc: *const GenCache, mode: layout.model.ProjectionMode) layout.model.Projection {
    const b = genBox3(gc);
    const pl = f.plane(b.lo, b.hi);
    return .{
        .sketch = doc.state.model.refFor(layout.model.SketchItem, sketch),
        .origin = .{ pl.o[0] + g.at.x, pl.o[1] + g.at.y, pl.o[2] },
        .x = pl.x,
        .normal = pl.n,
        .mode = mode,
        .depth = if (mode == .follow or mode == .first_hit) layout.model.measure.mm(1) else null,
        .targets = if (mode == .through) (dvui.currentWindow().arena().dupe(ObjectId, &.{g.id}) catch &.{}) else &.{},
    };
}

fn projectionEql(a: layout.model.Projection, b: layout.model.Projection) bool {
    return a.sketch.obj == b.sketch.obj and std.mem.eql(f64, &a.origin, &b.origin) and std.mem.eql(f64, &a.x, &b.x) and std.mem.eql(f64, &a.normal, &b.normal) and
        a.mode == b.mode and std.meta.eql(a.depth, b.depth) and a.raise == b.raise and std.mem.eql(ObjectId, a.targets, b.targets) and (a.keep == null) == (b.keep == null);
}

/// What projections keep, unless they say otherwise.
pub const kept_colour: layout.model.FabColour = .{ .name = "Kept", .color = .{ .r = 0x3e, .g = 0x8e, .b = 0xc9 } };

/// The projections of generated object `id`'s space (sketches projected
/// into its objects), each its sketch, mode, depth, the face of this
/// object it starts from, whether it passes through this object, whether
/// it keeps what it removes; and one to add.
fn projectionRows(id: ObjectId, gc: *const GenCache) void {
    const g = (doc.state.model.generatedPtr(id) orelse return).*;
    const si = spaceOfGenerated(id) orelse return;
    const m = &doc.state.model;
    const muted = dvui.themeGet().color(.window, .text).opacity(0.6);
    const small: dvui.Options = .{ .padding = .{ .x = 5, .w = 5, .y = 2, .h = 2 }, .margin = .{ .w = 2 }, .font = dvui.Font.theme(.body).larger(-2), .gravity_y = 0.5 };
    dvui.labelNoFmt(@src(), "Projections", .{}, .{ .margin = .{ .y = 10 }, .font = dvui.Font.theme(.heading) });
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 4 } });
        tl.addText("Sketches cast against their plane's normal until they meet a shell, then on as their mode says.", .{ .color_text = .{ .color = muted } });
        tl.deinit();
    }
    const ar = dvui.currentWindow().arena();
    var names: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(ObjectId) = .empty;
    for (m.sketches.items) |it| {
        names.append(ar, doc.state.model.nameOf(it)) catch return;
        ids.append(ar, it.id) catch return;
    }
    const modes = [_][]const u8{ "First hit", "Through", "Single wall", "Follow surface" };
    for (m.spaces.items[si].projections.items, 0..) |p, i| {
        var item = dvui.box(@src(), .{ .dir = .vertical }, .{ .id_extra = i, .expand = .horizontal, .margin = .{ .y = 6 } });
        defer item.deinit();
        var next = p.*;
        var gone = false;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            dvui.labelNoFmt(@src(), doc.state.model.nameOf(p), .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.body).larger(-1), .min_size_content = .{ .w = 80 } });
            var sk: usize = std.mem.indexOfScalar(ObjectId, ids.items, refId(p.sketch)) orelse 0;
            if (dvui.dropdown(@src(), names.items, .{ .choice = &sk }, .{}, .{ .min_size_content = .{ .w = 100 }, .gravity_y = 0.5 })) next.sketch = m.refFor(layout.model.SketchItem, ids.items[sk]);
            if (dvui.button(@src(), "Remove", .{}, small.override(.{ .margin = .{ .x = 6 } }))) gone = true;
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 2 } });
            defer row.deinit();
            for (modes, 0..) |mname, k| {
                const on = @backingInt(p.mode) == k;
                if (dvui.button(@src(), mname, .{}, small.override(.{ .id_extra = k, .style = if (on) .highlight else .control })) and !on) {
                    next.mode = @fromBackingInt(@intCast(k));
                    if (next.mode == .follow and next.depth == null) next.depth = layout.model.measure.mm(1);
                }
            }
        }
        if (p.mode == .first_hit or p.mode == .follow) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 2 } });
            defer row.deinit();
            var depth: f64 = if (p.depth) |x| layout.model.measure.mmOf(x) else 0;
            const te = dvui.textEntryNumber(@src(), f64, .{ .value = &depth, .min = 0, .max = 10000 }, (dvui.Options{ .gravity_y = 0.5 }).min_sizeM(4, 1));
            if (te.enter_pressed and te.value == .Valid) next.depth = if (depth > 0) layout.model.measure.mm(depth) else if (p.mode == .follow) p.depth else null;
            dvui.labelNoFmt(@src(), switch (p.mode) {
                .first_hit => if (p.depth == null) "mm (through the first piece)" else "mm deep from the first shell",
                .follow => "mm along the surface",
                else => "",
            }, .{}, .{ .gravity_y = 0.5 });
            if (p.mode == .follow) {
                var raise = p.raise;
                if (dvui.checkbox(@src(), &raise, "Build out", .{ .gravity_y = 0.5, .margin = .{ .x = 8 } })) next.raise = raise;
            }
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 2 } });
            defer row.deinit();
            if (p.mode == .through) {
                const in = p.targets.len == 0 or std.mem.indexOfScalar(ObjectId, p.targets, id) != null;
                var through = in;
                if (dvui.checkbox(@src(), &through, "Through this object", .{ .gravity_y = 0.5 })) {
                    var ts: std.ArrayList(ObjectId) = .empty;
                    if (p.targets.len == 0) {
                        for (m.spaces.items[si].generated.items) |og| if (og.id != id) ts.append(ar, og.id) catch {};
                    } else for (p.targets) |t| if (t != id) ts.append(ar, t) catch {};
                    if (through) ts.append(ar, id) catch {};
                    next.targets = ts.items;
                }
            }
            var keep = p.keep != null;
            if (dvui.checkbox(@src(), &keep, if (p.mode == .follow and p.raise) "Built in its own colour" else "Keep what it removes", .{ .gravity_y = 0.5, .margin = .{ .x = 8 } })) next.keep = if (keep) kept_colour else null;
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 2 } });
            defer row.deinit();
            dvui.labelNoFmt(@src(), "From this object's", .{}, .{ .gravity_y = 0.5, .color_text = .{ .color = muted }, .margin = .{ .w = 4 } });
            for (ProjectionFace.names, 0..) |fname, k| {
                const f: ProjectionFace = @fromBackingInt(@intCast(k));
                const want = projectionOn(refId(p.sketch), f, g, gc, p.mode);
                const on = std.mem.eql(f64, &want.origin, &p.origin) and std.mem.eql(f64, &want.normal, &p.normal);
                if (dvui.button(@src(), fname, .{}, small.override(.{ .id_extra = k, .style = if (on) .highlight else .control })) and !on) {
                    next.origin = want.origin;
                    next.x = want.x;
                    next.normal = want.normal;
                }
            }
        }
        if (gone) {
            _ = app.act(.removeProjection, .{p.id}) catch app.tell("It could not be removed. ");
            return;
        }
        if (!projectionEql(next, p.*)) {
            _ = app.act(.setProjection, .{ p.id, next }) catch app.tell("It could not be changed. ");
            return;
        }
    }
    if (ids.items.len == 0) {
        dvui.labelNoFmt(@src(), "Draw a sketch to project one into it.", .{}, .{ .color_text = .{ .color = muted } });
    } else if (dvui.button(@src(), "Project a sketch into it", .{}, .{ .margin = .{ .y = 4 } })) {
        // The newest sketch, from the front, through this object.
        _ = app.act(.addProjection, .{ si, projectionOn(ids.items[ids.items.len - 1], .front, g, gc, .through) }) catch app.tell("It could not be projected. ");
    }
}

/// What a generated object is made into, kept for its arguments: the
/// solid, its mesh (in its own frame), the mesh seen from above, its box.
const GenCache = struct {
    args_hash: u64,
    /// What it is shown in (`genColourFor`).
    colour: layout.model.FabColour = gen_colour,
    arena: std.heap.ArenaAllocator,
    solid: ?*occt3d.Solid,
    mesh: occt3d.Mesh,
    top: layout.threemf.Mesh,
    box: geom.Box,
};

pub var gen_cache: std.AutoHashMapUnmanaged(ObjectId, GenCache) = .empty;

pub const gen_colour: layout.model.FabColour = .{ .name = "PLA", .color = .{ .r = 0xd9, .g = 0x8a, .b = 0x4e } };

// Filaments (the owner, 2026-12-08: an extension asks for the material its
// result is shown in, "generally pulled from FDM 3D filament selections",
// kept in a sheet of filament colours and finishes) ------------------------

/// The filaments on offer: the document's own filament sheets (any with
/// a Finish column) first, then the built-in list; worked out again when
/// the document changes, kept in `filament_arena` until then.
var filament_arena: ?std.heap.ArenaAllocator = null;

var filament_rev: u64 = std.math.maxInt(u64);

var filament_gen: u64 = std.math.maxInt(u64);

var filament_list: []const layout.model.FabColour = &.{};

var filament_names: []const []const u8 = &.{};

/// What the filament list holds, hashed: generated objects are made again
/// (their colour and finish) when it changes, not on every edit.
var filament_stamp: u64 = 0;

fn filaments() []const layout.model.FabColour {
    if (filament_rev == doc.state.model.revision and filament_gen == doc.doc_generation) return filament_list;
    if (filament_arena) |*ar| ar.deinit();
    filament_arena = .init(doc.state.gpa);
    const a = filament_arena.?.allocator();
    filament_rev = doc.state.model.revision;
    filament_gen = doc.doc_generation;
    var list: std.ArrayList(layout.model.FabColour) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    const Row = struct {
        fn add(al: std.mem.Allocator, l: *std.ArrayList(layout.model.FabColour), ns: *std.ArrayList([]const u8), name: []const u8, colour_cell: []const u8, gloss: ?f64, metal: ?f64) void {
            for (ns.items) |n| if (std.mem.eql(u8, n, name)) return;
            const v = layout.colour.parse(colour_cell) orelse return;
            const nm = al.dupe(u8, name) catch return;
            l.append(al, .{ .name = nm, .color = v.toSrgb(), .look = .{ .gloss = @floatCast(std.math.clamp(gloss orelse 0.35, 0, 1)), .metallic = @floatCast(std.math.clamp(metal orelse 0, 0, 1)) } }) catch return;
            ns.append(al, nm) catch return;
        }
    };
    // The document's sheets with a Finish column: the user's own spools.
    for (doc.state.model.sheets.items) |sh| {
        var finish: ?usize = null;
        var col: ?usize = null;
        var gloss: ?usize = null;
        var metal: ?usize = null;
        for (0..sh.columnCount()) |ci| { const cn_full = sh.titleCell(ci);
            const cn = layout.model.LegendSheet.stripUnit(cn_full.text());
            if (std.ascii.eqlIgnoreCase(cn, "Finish")) finish = ci;
            if (std.ascii.eqlIgnoreCase(cn, "Gloss")) gloss = ci;
            if (std.ascii.eqlIgnoreCase(cn, "Metallic")) metal = ci;
            if (col == null and sh.measure(ci).kind == .colour) col = ci;
        }
        if (finish == null or col == null) continue;
        for (0..sh.dataRows().len) |r| {
            const cell = struct {
                fn f(s: *const layout.model.LegendSheet, row: usize, i: ?usize) ?[]const u8 {
                    const k = i orelse return null;
                    return s.dataCell(row, k);
                }
            }.f;
            const num = struct {
                fn f(t: ?[]const u8) ?f64 {
                    return std.fmt.parseFloat(f64, std.mem.trim(u8, t orelse return null, " ")) catch null;
                }
            }.f;
            Row.add(a, &list, &names, sh.key(r), cell(sh, r, col) orelse continue, num(cell(sh, r, gloss)), num(cell(sh, r, metal)));
        }
    }
    // (Graven carries no list of its own: the 3D printing filaments
    // extension adds one, the owner 2026-12-11.)
    filament_list = list.items;
    filament_names = names.items;
    var fh = std.hash.Wyhash.init(7);
    for (list.items) |f| {
        fh.update(f.name);
        fh.update(std.mem.asBytes(&f.color));
        fh.update(std.mem.asBytes(&f.look));
    }
    filament_stamp = fh.final();
    return filament_list;
}

/// What an extension's pick of kind `kind` offers (`wasm_widgets.pick_source`).
pub fn pickChoices(kind: []const u8) []const []const u8 {
    if (std.mem.eql(u8, kind, "filament")) {
        _ = filaments();
        return filament_names;
    }
    return &.{};
}

/// The colour generated object `g` is shown in: the filament its
/// appearance parameter names (`x-graven-role: appearance`), else Graven's
/// default.
fn genColourFor(g: layout.model.Generated) layout.model.FabColour {
    const index = wasm_widgets.indexOf(g.extension) orelse return gen_colour;
    const key = wasm_widgets.roleKey(index, g.operation, "appearance") orelse return gen_colour;
    var buf: [8 * 1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const v = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), g.args, .{}) catch return gen_colour;
    if (v != .object) return gen_colour;
    const name = switch (v.object.get(key) orelse return gen_colour) {
        .string => |t| t,
        else => return gen_colour,
    };
    for (filaments()) |f| if (std.mem.eql(u8, f.name, name)) {
        // Its own name, kept, marked as a generated object's colour.
        const nm = gen_names_arena.allocator().dupe(u8, f.name) catch return gen_colour;
        gen_names.append(doc.state.gpa, nm.ptr) catch {};
        return .{ .name = nm, .color = f.color, .look = f.look };
    };
    return gen_colour;
}

var gen_names_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);

pub var gen_names: std.ArrayList([*]const u8) = .empty;

/// Generated object `g` made (its extension run on its arguments), the
/// space's projections cut into it, and meshed (what they keep in their
/// own colour beside it), or as last made while nothing it depends on
/// changed; null when its extension is missing or failed.
pub fn genCache(g: layout.model.Generated) ?*GenCache {
    const si = spaceOfGenerated(g.id) orelse return null;
    const projected = doc.state.model.spaces.items[si].projections.items.len > 0;
    _ = filaments();
    const h = (if (projected) spaceKey(si) else std.hash.Wyhash.hash(0, g.args) ^ std.hash.Wyhash.hash(1, g.operation)) ^ filament_stamp;
    if (gen_cache.getPtr(g.id)) |gc| if (gc.args_hash == h) return if (gc.solid != null) gc else null;
    if (projected) {
        projectSpace(si, h);
        const gc = gen_cache.getPtr(g.id) orelse return null;
        return if (gc.solid != null) gc else null;
    }
    app.dropGenCache(g.id);
    var gc: GenCache = .{ .args_hash = h, .arena = .init(doc.state.gpa), .solid = null, .mesh = .{}, .top = .{ .vertices = &.{}, .triangles = &.{} }, .box = .empty };
    defer gen_cache.put(doc.state.gpa, g.id, gc) catch {};
    const base = genBase(g) orelse return null;
    const s = occt3d.translate(base, .{ 0, 0, 0 }) catch return null;
    if (!genFinish(&gc, s, &.{}, genColourFor(g))) return null;
    gen_cache.put(doc.state.gpa, g.id, gc) catch return null;
    return gen_cache.getPtr(g.id);
}

/// `gc` given solid `s` (its own, in the object's frame) and the pieces
/// projections kept for it (in that frame, each in its colour): meshed,
/// seen from above, boxed. False (and `s` freed) when it fails.
fn genFinish(gc: *GenCache, s: *occt3d.Solid, kept: []const app.KeptPiece, colour: layout.model.FabColour) bool {
    const a = gc.arena.allocator();
    gc.colour = colour;
    gc.mesh = occt3d.meshSolid(a, s, 0.05, colour) catch {
        occt3d.freeSolid(s);
        return false;
    };
    for (kept) |k| {
        const km = occt3d.meshSolid(a, k.solid, 0.05, k.colour) catch continue;
        mesh_jobs.appendMesh(a, km, .{ 0, 0 }, &gc.mesh) catch {};
    }
    const verts = a.alloc([3]f64, gc.mesh.pos.len) catch {
        occt3d.freeSolid(s);
        return false;
    };
    for (verts, gc.mesh.pos) |*d, p| {
        d.* = .{ p[0], p[1], p[2] };
        gc.box = gc.box.join(.{ .x0 = p[0], .y0 = p[1], .x1 = p[0], .y1 = p[1] });
    }
    gc.top = .{ .vertices = verts, .triangles = gc.mesh.tris };
    gc.solid = s;
    return true;
}

/// What each generated object's extension made, kept for its arguments
/// (in its own frame), before any projection.
var gen_base: std.AutoHashMapUnmanaged(ObjectId, struct { hash: u64, solid: ?*occt3d.Solid }) = .empty;

fn genBase(g: layout.model.Generated) ?*occt3d.Solid {
    const h = std.hash.Wyhash.hash(0, g.args) ^ std.hash.Wyhash.hash(1, g.operation);
    if (gen_base.getPtr(g.id)) |b| {
        if (b.hash == h) return b.solid;
        if (b.solid) |s| occt3d.freeSolid(s);
        _ = gen_base.remove(g.id);
    }
    const index = wasm_widgets.indexOf(g.extension);
    const s = if (index) |k| wasm_widgets.solidFor(k, g.operation, g.args) else null;
    gen_base.put(doc.state.gpa, g.id, .{ .hash = h, .solid = s }) catch {};
    return s;
}

pub fn spaceOfGenerated(id: ObjectId) ?usize {
    for (doc.state.model.spaces.items, 0..) |sp, i| for (sp.generated.items) |g| if (g.id == id) return i;
    return null;
}

/// What space `si`'s projected objects depend on, hashed: each generated
/// object's arguments and place, each projection, and its sketch's edges
/// as they stand.
fn spaceKey(si: usize) u64 {
    const rev = doc.state.model.revision;
    const slot = &app.space_keys[si % app.space_keys.len];
    if (slot.si == si and slot.rev == rev) return slot.key;
    var h = std.hash.Wyhash.init(2);
    const sp = doc.state.model.spaces.items[si].*;
    for (sp.generated.items) |g| {
        h.update(std.mem.asBytes(&g.id));
        h.update(g.args);
        h.update(g.operation);
        h.update(std.mem.asBytes(&[2]f64{ g.at.x, g.at.y }));
    }
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    for (sp.projections.items) |p| {
        for ([_][3]f64{ p.origin, p.x, p.normal }) |v| h.update(std.mem.asBytes(&v));
        const d: f64 = if (p.depth) |x| layout.model.measure.mmOf(x) else std.math.inf(f64);
        h.update(std.mem.asBytes(&d));
        h.update(&.{ @backingInt(p.mode), @intFromBool(p.raise), @intFromBool(p.keep != null) });
        if (p.keep) |kc| h.update(std.mem.asBytes(&kc.color));
        h.update(std.mem.sliceAsBytes(p.targets));
        const ski = doc.state.model.sketchIndex(refId(p.sketch)) orelse continue;
        const es = doc.state.model.sketches.items[ski].usedConst().edges(arena.allocator()) catch continue;
        for (es) |e| for ([_]f64{ 0, 0.25, 0.5, 1 }) |t| {
            const q = e.curve.at(t);
            h.update(std.mem.asBytes(&[2]f64{ q.x, q.y }));
        };
    }
    slot.* = .{ .si = si, .rev = rev, .key = h.final() };
    return slot.key;
}

/// Space `si`'s generated objects made again together: each one's solid
/// placed in the space, the space's projections run over them in order
/// (OCCT: each profile until it meets a shell, then by its mode), each
/// result back in its own frame with what the projections kept for it,
/// cached under `key`. A projection that fails is passed over.
fn projectSpace(si: usize, key: u64) void {
    const zparades_occt = wasm_widgets.wasm_geom.zparades_occt;
    const sp = doc.state.model.spaces.items[si].*;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const gens = sp.generated.items;
    // Placed in the space, those that were made.
    var idx: std.ArrayList(usize) = .empty;
    var solids: std.ArrayList(*occt3d.Solid) = .empty;
    for (gens, 0..) |g, i| {
        const b = genBase(g) orelse continue;
        const placed = occt3d.translate(b, .{ g.at.x, g.at.y, 0 }) catch continue;
        idx.append(a, i) catch return;
        solids.append(a, placed) catch return;
    }
    const kept = a.alloc(std.ArrayList(app.KeptPiece), solids.items.len) catch return;
    @memset(kept, .empty);
    for (sp.projections.items) |p| {
        const ski = doc.state.model.sketchIndex(refId(p.sketch)) orelse continue;
        const fs = doc.state.model.sketches.items[ski].usedConst().faces(a) catch continue;
        if (fs.len == 0 or solids.items.len == 0) continue;
        const chosen: ?[]bool = if (p.targets.len == 0) null else blk: {
            const v = a.alloc(bool, solids.items.len) catch return;
            for (v, idx.items) |*d, gi| d.* = std.mem.indexOfScalar(ObjectId, p.targets, gens[gi].id) != null;
            break :blk v;
        };
        const mode: zparades_occt.ProjectMode = switch (p.mode) {
            .first_hit => .first_hit,
            .through => .through,
            .single_wall => .single_wall,
            .follow => .follow,
        };
        const r = zparades_occt.project(a, @ptrCast(solids.items), chosen, .{ .o = p.origin, .x = p.x, .n = p.normal }, fs, mode, if (p.depth) |x| layout.model.measure.mmOf(x) else std.math.inf(f64), p.raise) catch {
            std.log.warn("projection {s} failed", .{doc.state.model.nameOf(p)});
            continue;
        };
        // Each result onto the heap (the old freed), the lists after.
        defer {
            a.free(r.out);
            a.free(r.kept);
        }
        for (solids.items, r.out, r.kept, 0..) |*sol, o, kp, i| {
            const moved = occt3d.newSolid(o) catch continue;
            occt3d.freeSolid(sol.*);
            sol.* = moved;
            if (kp) |piece| {
                if (p.keep) |kc| {
                    const ps = occt3d.newSolid(piece) catch continue;
                    kept[i].append(a, .{ .solid = ps, .colour = kc }) catch occt3d.freeSolid(ps);
                } else {
                    var pc = piece;
                    pc.deinit();
                }
            }
        }
    }
    // Every object of the space under the new key (those not made too).
    for (gens) |g| app.dropGenCache(g.id);
    for (gens) |g| gen_cache.put(doc.state.gpa, g.id, .{ .args_hash = key, .arena = .init(doc.state.gpa), .solid = null, .mesh = .{}, .top = .{ .vertices = &.{}, .triangles = &.{} }, .box = .empty }) catch {};
    for (solids.items, idx.items, 0..) |sol, gi, i| {
        const g = gens[gi];
        const back: [3]f64 = .{ -g.at.x, -g.at.y, 0 };
        const own = occt3d.translate(sol, back) catch null;
        occt3d.freeSolid(sol);
        var pieces: std.ArrayList(app.KeptPiece) = .empty;
        for (kept[i].items) |k| {
            if (occt3d.translate(k.solid, back)) |t| pieces.append(a, .{ .solid = t, .colour = k.colour }) catch occt3d.freeSolid(t) else |_| {}
            occt3d.freeSolid(k.solid);
        }
        defer for (pieces.items) |k| occt3d.freeSolid(k.solid);
        const gc = gen_cache.getPtr(g.id) orelse continue;
        if (own) |o| _ = genFinish(gc, o, pieces.items, genColourFor(g));
    }
}

/// Generated object `g` frozen to a STEP file in the project's exports.
fn extExport(g: layout.model.Generated, gc: *GenCache) void {
    const s = gc.solid orelse return;
    const ar = dvui.currentWindow().arena();
    const dir = std.fs.path.dirname(doc.file_path orelse {
        app.tell("Save the document first: STEP files are written into an exports folder beside it. ");
        return;
    }) orelse ".";
    const folder = std.fmt.allocPrint(ar, "{s}{c}exports", .{ dir, std.fs.path.sep }) catch return;
    std.Io.Dir.cwd().createDirPath(dvui.io, folder) catch {};
    const path = std.fmt.allocPrint(ar, "{s}{c}{s}.step", .{ folder, std.fs.path.sep, doc.state.model.nameOf(g) }) catch return;
    occt3d.writeSolidStep(ar, s, doc.state.model.nameOf(g), .{ 0xd9.0 / 255.0, 0x8a.0 / 255.0, 0x4e.0 / 255.0 }, path) catch {
        app.tell("It could not be written as STEP. ");
        return;
    };
    const msg = std.fmt.allocPrint(ar, "Written: exports/{s}.step. ", .{doc.state.model.nameOf(g)}) catch return;
    app.tell(msg);
}

/// A solid an extension handed over outside a generated object (a module
/// running its own operation): not kept.
pub fn extMade(s: *wasm_widgets.Solid) void {
    occt3d.freeSolid(s);
}

/// A built-in extension's icon: the one its .wasm carries, else one
/// made for it (ext_icon.zig).
pub fn extIcon(i: usize) []const u8 {
    return ext_icon.icon(i) orelse icons.graven(.extensions) orelse dvui.entypo.squared_plus;
}

pub fn extHeard(name: []const u8) void {
    if (app.ext_heard_n == app.ext_heard.len) {
        std.mem.copyForwards([]const u8, app.ext_heard[0 .. app.ext_heard.len - 1], app.ext_heard[1..]);
        app.ext_heard_n -= 1;
    }
    app.ext_heard[app.ext_heard_n] = name;
    app.ext_heard_n += 1;
}
