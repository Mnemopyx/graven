//! The example documents, as files: each opens, and lays out as it
//! should. These are the checks the samples' code had, kept for the files
//! that replace it.

const std = @import("std");
const layout = @import("graven_layout");

const testing = std.testing;

const Opened = layout.history.Opened;

fn open(bytes: []const u8) !Opened {
    return layout.history.openFile(testing.allocator, bytes);
}

fn close(o: *Opened) void {
    o.model.deinit();
    o.history.deinit();
}

/// An example with its sheets inside it (2026-12-16: no projects; the
/// sheets came back into the examples' own files).
const WithBook = struct {
    part: Opened,

    fn open(part: []const u8) !*WithBook {
        const w = try testing.allocator.create(WithBook);
        errdefer testing.allocator.destroy(w);
        w.part = try layout.history.openFile(testing.allocator, part);
        try w.part.model.syncSheets();
        return w;
    }

    fn close(w: *WithBook) void {
        w.part.model.deinit();
        w.part.history.deinit();
        testing.allocator.destroy(w);
    }
};

fn panelNamed(m: *const layout.Model, name: []const u8) !usize {
    for (m.panels.items, 0..) |p, i| if (std.mem.eql(u8, m.nameOf(p), name)) return i;
    return error.TestUnexpectedResult;
}

test "the PC keyboard: 104 keys in 22.5 × 6.5 u, nothing overflowing, its legends one a slot" {
    var o = try open(@embedFile("pc-keyboard.gnf"));
    defer close(&o);
    const m = &o.model;
    const p = try panelNamed(m, "PC keyboard (ANSI 104)");
    var labels: layout.Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    var placed = try layout.solve(testing.allocator, m, .{ .panel = p }, &labels);
    defer placed.deinit();
    try testing.expectEqual(104, placed.tiles.len);
    for (placed.issues) |i| try testing.expect(i.kind != .row_overflow and i.kind != .tile_size);
    const pitch = 19.05;
    try testing.expectApproxEqAbs(22.5 * pitch, placed.bounds.width(), 1e-9);
    try testing.expectApproxEqAbs(6.5 * pitch, placed.bounds.height(), 1e-9);
    // Its legends' faces named, so it sets the same wherever it is opened.
    for (m.styles.items) |st| {
        if (!std.mem.startsWith(u8, m.nameOf(st), "legend")) continue;
        try testing.expectEqualStrings("Inter", st.face("text").?.family);
    }
    // No style left over that nothing uses, one legend sheet, one plan.
    for (m.styles.items) |st| try testing.expect(!std.mem.eql(u8, m.nameOf(st), "Label"));
    try testing.expectEqual(1, m.sheets.items.len);
    try testing.expectEqual(1, m.plans.items.len);
    // Its keycaps: eight 3D references standing up along y, one for each
    // size the key prototype comes in.
    try testing.expectEqual(8, m.references3d.items.len);
    for (m.references3d.items) |ref| try testing.expectEqual(.y, ref.up);
    var key: ?usize = null;
    for (m.prototypes.items, 0..) |pt, i| if (std.mem.eql(u8, m.nameOf(pt), "key")) {
        key = i;
    };
    try testing.expectEqual(9, m.prototypes.items[key.?].solids.len);
    // A legend sheet made over the panel (each row is a flow of its own):
    // a column a slot.
    const id = try m.makeSheet("Keyboard legends", m.panels.items[p].id);
    const sh = m.sheets.items[m.sheetIndex(id).?].*;
    try testing.expectEqual(105, sh.gridRows());
    try testing.expectEqualStrings("top", sh.colName(1));
    try testing.expectEqualStrings("bottom", sh.colName(2));
    try testing.expectEqualStrings("words", sh.colName(3));
}

test "the HP-15C: 39 keys and holes at 11.43 mm, ENTER over two rows, gold legends and CLEAR, fabrication layers" {
    const wb = try WithBook.open(@embedFile("hp15c.gnf"));
    defer wb.close();
    const m = &wb.part.model;
    const plate = try panelNamed(m, "HP-15C plate");
    const keys = try panelNamed(m, "HP-15C keys");
    const pg = m.panels.items[plate].content.grids.items[0];
    const kg = m.panels.items[keys].content.grids.items[0];
    try testing.expectEqual(39, kg.instances.items.len);
    var holes: usize = 0;
    for (pg.instances.items) |inst| {
        if (layout.model.refId(inst.stamp) == pg.stamps.items[0].id) holes += 1;
    }
    try testing.expectEqual(39, holes);
    const caps = kg.stamps.items[0].id;
    const a = m.instanceBox(.{ .panel = keys }, 0, m.instanceAt(.{ .panel = keys }, 0, caps, 3, 0).?).?;
    const z = m.instanceBox(.{ .panel = keys }, 0, m.instanceAt(.{ .panel = keys }, 0, caps, 4, 0).?).?;
    try testing.expectApproxEqAbs(11.43, (z.x0 + z.x1) / 2 - (a.x0 + a.x1) / 2, 1e-9);
    const enter = m.instanceBox(.{ .panel = keys }, 0, m.instanceAt(.{ .panel = keys }, 0, caps, 5, 3).?).?;
    try testing.expectApproxEqAbs(7.0 + 12.7, enter.height(), 1e-9);
    // Plate: black, holes cut, gold inlaid (the CLEAR bracket too); keys:
    // black, f gold and g blue, white and blue legends, f and g's dark.
    try testing.expectEqual(4, m.panels.items[plate].part.fab.layers.len);
    try testing.expectEqualStrings("CLEAR bracket", m.panels.items[plate].part.fab.layers[3].source.ink);
    const kl = m.panels.items[keys].part.fab.layers;
    try testing.expectEqual(6, kl.len);
    for ([_]u32{ 1, 2 }, [_][]const u8{ "gold", "blue" }) |col, colour| {
        const t = kg.instances.items[m.instanceAt(.{ .panel = keys }, 0, caps, col, 3).?].tile;
        try testing.expectEqual(m.prototypeOf(layout.model.refId(t)).id, layout.model.refId(kl[col].source.prototype));
        try testing.expectEqualStrings(colour, kl[col].op.add.name);
    }
    // The gold layer takes every label on the plate: the f legends and CLEAR.
    try testing.expectEqualStrings("", m.panels.items[plate].part.fab.layers[2].source.text);
    // Both made with the one 0.2 mm FDM profile the file keeps.
    try testing.expectEqual(1, m.processes.items.len);
    for ([_]usize{ plate, keys }) |p| {
        const pr = m.processOf(p).?;
        try testing.expectEqualStrings("Generic FDM, 0.2 mm nozzle", pr.name);
        try testing.expectEqual(0.2, layout.model.measure.mmOf(pr.params.fdm.nozzle));
        try testing.expectEqual(@as(?f64, 0.1), pr.limits().layer);
    }
    // Its legends from a worksheet, a row a grid point (K1 to K40):
    // each tile reads it by its point's number (2026-12-12), so a key and
    // the gold legend above it on the plate share a row, and ENTER (on
    // row 3, over row 4) takes its first point's.
    // The worksheet lives in the example itself.
    try testing.expectEqual(1, m.sheets.items.len);
    const enter_t = kg.instances.items[m.instanceAt(.{ .panel = keys }, 0, caps, 5, 3).?].tile;
    try testing.expectEqual(@as(u32, 26), m.tileSequence(layout.model.refId(enter_t)).?.n);
    for (pg.instances.items) |inst| {
        if (layout.model.refId(inst.stamp) != pg.stamps.items[1].id) continue;
        const key_t = kg.instances.items[m.instanceAt(.{ .panel = keys }, 0, caps, inst.col, inst.row).?].tile;
        try testing.expectEqual(m.tileSequence(layout.model.refId(key_t)).?.n, m.tileSequence(layout.model.refId(inst.tile)).?.n);
        const c = m.sequenceCellOf(layout.model.refId(inst.tile), m.tileTrackNamed(layout.model.refId(inst.tile), "f").?).?;
        try testing.expectEqual(inst.row * 10 + inst.col + 1, c.row);
    }
    // A legend sheet made over the keys: a row a key, white, blue and gold.
    const id = try m.makeSheet("Legends", kg.id);
    const sh = m.sheets.items[m.sheetIndex(id).?].*;
    try testing.expectEqual(40, sh.gridRows());
    try testing.expectEqualStrings("$\\sqrt{x}$", sh.gridCell(1, 1));
    try testing.expectEqualStrings("A", sh.gridCell(1, 3));
    var labels: layout.Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    for ([_]usize{ plate, keys }) |p| {
        var placed = try layout.solve(testing.allocator, m, .{ .panel = p }, &labels);
        defer placed.deinit();
        for (placed.issues) |i| try testing.expect(i.kind != .row_overflow);
    }
}

test "a key sized outside the key prototype's rules is flagged, not refused" {
    var o = try open(@embedFile("pc-keyboard.gnf"));
    defer close(&o);
    const m = &o.model;
    const p = try panelNamed(m, "PC keyboard (ANSI 104)");
    var labels: layout.Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    // K38 is Tab, 1.5 u wide.
    const tab = m.findTile("K38").?;
    for ([_]struct { w: f64, flagged: bool }{ .{ .w = 1.3, .flagged = true }, .{ .w = 1.25, .flagged = false } }) |c| {
        try m.setTileSize(tab, c.w, 1);
        var placed = try layout.solve(testing.allocator, m, .{ .panel = p }, &labels);
        defer placed.deinit();
        var flagged = false;
        for (placed.issues) |i| if (i.kind == .tile_size) {
            try testing.expectEqual(tab, i.tile.?);
            flagged = true;
        };
        try testing.expectEqual(c.flagged, flagged);
    }
}

test "the keyboard saved and read back lays out and exports exactly the same" {
    const gpa = testing.allocator;
    var o = try open(@embedFile("pc-keyboard.gnf"));
    defer close(&o);
    const m = &o.model;
    const p = try panelNamed(m, "PC keyboard (ANSI 104)");
    const bytes = try layout.native.encode(gpa, m);
    defer gpa.free(bytes);
    var back = try layout.native.decode(gpa, bytes);
    defer back.deinit();
    var labels: layout.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var a = try layout.solve(gpa, m, .{ .panel = p }, &labels);
    defer a.deinit();
    var labels2: layout.Labels = .init(gpa, &.{});
    defer labels2.deinit();
    var b = try layout.solve(gpa, &back, .{ .panel = p }, &labels2);
    defer b.deinit();
    try testing.expectEqual(a.tiles.len, b.tiles.len);
    const svg_a = try layout.output.panelSvg(gpa, &a, &.{}, .{});
    defer gpa.free(svg_a);
    const svg_b = try layout.output.panelSvg(gpa, &b, &.{}, .{});
    defer gpa.free(svg_b);
    try testing.expectEqualStrings(svg_a, svg_b);
}

// Manufacturing plans -----------------------------------------------------------

const manufacture = layout.model.manufacture;

test "the HP-15C opens with its fabrication as a plan: both panels, of PLA, one print in the layers' colours, nothing to warn of" {
    var o = try open(@embedFile("hp15c.gnf"));
    defer close(&o);
    const m = &o.model;
    try testing.expectEqual(1, m.plans.items.len);
    const plan = m.activePlan().?.*;
    try testing.expectEqual(2, plan.parts.len);
    try testing.expectEqual(1, plan.operations.len);
    try testing.expectEqual(10, plan.operations[0].targets.len);
    const mat = m.materials.items[m.materialIndex(layout.model.refId(plan.parts[0].material)).?].material;
    try testing.expectEqualStrings("PLA", mat.name);
    const plate = try panelNamed(m, "HP-15C plate");
    try testing.expectEqualStrings("gold", m.planColour(plate, "Gold legends").?.name);
    try testing.expectEqual(@as(?manufacture.Finish, null), m.planColour(plate, "Key holes"));
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(0, (try manufacture.warnings(arena.allocator(), m, plan)).len);
}

test "a plan's colour is what the part is made in; one the process cannot give is flagged; undone" {
    var o = try open(@embedFile("hp15c.gnf"));
    defer close(&o);
    const m = &o.model;
    const h = &o.history;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const plate = try panelNamed(m, "HP-15C plate");
    const plan = m.activePlan().?.*;
    // The plate printed in PLA's grey instead of black (its own layer
    // needs no glyphs, so no faces are loaded here).
    var next = plan;
    const ops = try a.dupe(manufacture.Operation, plan.operations);
    const ts = try a.dupe(manufacture.Target, ops[0].targets);
    for (ts) |*t| if (std.mem.eql(u8, t.layer, "Plate")) {
        t.colour = .{ .name = "grey", .color = .{ .r = 0x80, .g = 0x80, .b = 0x80 } };
    };
    ops[0].targets = ts;
    next.operations = ops;
    try h.do(m, .setPlan, .{ plan.id, next });
    var labels: layout.Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    var placed = try layout.solve(testing.allocator, m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    const steps = (try layout.fab.plan(a, m, plate, &placed, &.{})).steps;
    var grey = false;
    for (steps) |st| switch (st.op) {
        .add => |c| if (std.mem.eql(u8, c.name, "grey")) {
            grey = true;
        },
        .subtract => {},
    };
    try testing.expect(grey);
    try testing.expectEqual(0, (try manufacture.warnings(a, m, m.activePlan().?.*)).len);
    // Purple: not a filament this material comes in.
    for (ts) |*t| if (std.mem.eql(u8, t.layer, "Plate")) {
        t.colour = .{ .name = "purple", .color = .{ .r = 0x80, .g = 0x20, .b = 0x80 } };
    };
    try h.do(m, .setPlan, .{ plan.id, next });
    const w = try manufacture.warnings(a, m, m.activePlan().?.*);
    try testing.expectEqual(1, w.len);
    try testing.expectEqual(.colour_unavailable, w[0].kind);
    // Undone twice: black again.
    _ = try h.undo(m);
    _ = try h.undo(m);
    try testing.expectEqualStrings("black", m.planColour(plate, "Plate").?.name);
}

test "an aluminium plate waterjet cut, then engraved: unsuited and doubtful orders flagged, never refused" {
    var o = try open(@embedFile("hp15c.gnf"));
    defer close(&o);
    const m = &o.model;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const plate_id = m.panels.items[try panelNamed(m, "HP-15C plate")].id;
    const alu = try m.addMaterial(manufacture.libraryMaterial("Aluminium 5052, black anodised").?);
    const jet = try m.addProcess(layout.model.process.builtin("Generic waterjet").?);
    const laser = try m.addProcess(layout.model.process.builtin("Generic CO2 laser cutter").?);
    const engraver = try m.addProcess(layout.model.process.builtin("Generic laser engraver").?);
    const bare: manufacture.Finish = .{ .name = "bare aluminium", .color = .{ .r = 0xc8, .g = 0xcc, .b = 0xd0 } };
    const id = try m.addPlan(.{
        .name = "Production",
        .parts = &.{.{ .panel = m.refFor(layout.model.Face, plate_id), .material = m.refFor(layout.model.manufacture.DocMaterial, alu) }},
        .operations = &.{
            .{ .name = "Cut", .process = m.refFor(layout.model.Process, jet), .targets = &.{ .{ .panel = m.refFor(layout.model.Face, plate_id), .layer = "Plate" }, .{ .panel = m.refFor(layout.model.Face, plate_id), .layer = "Key holes" } } },
            .{ .name = "Engrave", .process = m.refFor(layout.model.Process, engraver), .targets = &.{ .{ .panel = m.refFor(layout.model.Face, plate_id), .layer = "Gold legends", .colour = bare }, .{ .panel = m.refFor(layout.model.Face, plate_id), .layer = "CLEAR bracket", .colour = bare } } },
            .{ .name = "Trim", .process = m.refFor(layout.model.Process, laser), .targets = &.{.{ .panel = m.refFor(layout.model.Face, plate_id), .layer = "Plate" }} },
        },
    });
    const pl = m.plans.items[m.planIndex(id).?].*;
    const w = try manufacture.warnings(a, m, pl);
    var after_cut = false;
    var unsuited = false;
    for (w) |x| switch (x.kind) {
        .mark_after_cut => after_cut = true,
        .unsuited => unsuited = x.operation.? == 2,
        else => return error.TestUnexpectedResult,
    };
    try testing.expect(after_cut and unsuited);
    // The first plan stays the active one; a process or material in use
    // cannot be removed.
    try testing.expect(layout.model.refId(m.active_plan) != id);
    try testing.expectError(error.ProcessInUse, m.removeProcess(jet));
    try testing.expectError(error.MaterialInUse, m.removeMaterial(alu));
    try m.removePlan(id);
    try m.removeProcess(jet);
    try m.removeMaterial(alu);
}

test "plans and materials are saved and read back as they were, not upgraded again" {
    const gpa = testing.allocator;
    var o = try open(@embedFile("hp15c.gnf"));
    defer close(&o);
    const m = &o.model;
    const bytes = try layout.native.encode(gpa, m);
    defer gpa.free(bytes);
    var back = try layout.native.decode(gpa, bytes);
    defer back.deinit();
    try testing.expectEqual(1, back.plans.items.len);
    try testing.expectEqual(1, back.materials.items.len);
    try testing.expectEqual(layout.model.refId(m.active_plan), layout.model.refId(back.active_plan));
    try testing.expect(back.active_plan.obj() != null);
    try testing.expectEqualStrings(m.plans.items[0].operations[0].targets[2].layer, back.plans.items[0].operations[0].targets[2].layer);
}

test "an operation checked on its own: the plate waterjet cut, its outline and holes only, a kerf path round each" {
    var o = try open(@embedFile("hp15c.gnf"));
    defer close(&o);
    const m = &o.model;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const plate = try panelNamed(m, "HP-15C plate");
    const id = m.panels.items[plate].id;
    var labels: layout.Labels = .init(testing.allocator, &.{});
    defer labels.deinit();
    var placed = try layout.solve(testing.allocator, m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    const jet = layout.model.process.builtin("Generic waterjet").?;
    const r = try layout.check.runWith(a, m, plate, &placed, &.{}, null, .{
        .profile = jet,
        .targets = &.{ .{ .panel = m.refFor(layout.model.Face, id), .layer = "Plate" }, .{ .panel = m.refFor(layout.model.Face, id), .layer = "Key holes" } },
    });
    // One cut round the plate, one inside each of its 39 holes, a kerf wide.
    try testing.expectEqual(40, r.paths.len);
    for (r.paths) |p| {
        try testing.expectEqual(0.9, p.width);
        try testing.expectEqualStrings("kerf", p.colour.name);
    }
    // The plate's outline cut outside it: its path's box is half a kerf
    // bigger all round.
    var widest: f64 = 0;
    for (r.paths) |p| {
        var b = layout.geom.Box.empty;
        for (p.points) |q| b = b.addPoint(q);
        widest = @max(widest, b.width());
    }
    try testing.expectApproxEqAbs(128 + 0.9, widest, 0.01);
    // Only cutting: no depths judged, no colours counted.
    for (r.findings) |f| try testing.expect(f.kind != .depth and f.kind != .colours);
}

test "the keyboard is six tracks, one a row, laid out in advance, each its own flow" {
    const gpa = testing.allocator;
    const wb = try WithBook.open(@embedFile("pc-keyboard.gnf"));
    defer wb.close();
    const m = &wb.part.model;
    const p = try panelNamed(m, "PC keyboard (ANSI 104)");
    const regions = m.panels.items[p].content.regions.items;
    try testing.expectEqual(6, regions.len);
    for (regions, 1..) |r, k| {
        var nb: [8]u8 = undefined;
        try testing.expectEqual(layout.model.TileRegion.Kind.track, r.kind);
        try testing.expectEqualStrings(try std.fmt.bufPrint(&nb, "Row{d}", .{k}), m.nameOf(r));
        // A flow of its own: rows do not wrap into one another.
        for (regions[0 .. k - 1]) |q| try testing.expect(!r.flow.eql(q.flow));
        try testing.expectEqualStrings(try std.fmt.bufPrint(&nb, "row {d}", .{k}), m.trackFlow(.{ .panel = p }, k - 1).?.name);
    }
    // Its keys by name, within their row, K1 to K104 across the panel;
    // numbered the same, the rows numbering on through each other, so the
    // key prototype's tracks read the legends worksheet (a row a key, from
    // row 2) by number (2026-12-12).
    try testing.expect(m.resolve("\"PC keyboard (ANSI 104)\".Row6.K104") != null);
    try testing.expect(m.resolve("\"PC keyboard (ANSI 104)\".Row1.K1") != null);
    try testing.expectEqual(1, m.sheets.items.len);
    for (1..105) |n| {
        var kb: [8]u8 = undefined;
        const t = m.findTile(try std.fmt.bufPrint(&kb, "K{d}", .{n})).?;
        try testing.expectEqual(@as(u32, @intCast(n)), m.tileSequence(t).?.n);
        const c = m.sequenceCellOf(t, m.tileTrackNamed(t, "top").?).?;
        try testing.expectEqual(@as(u32, @intCast(n)), c.row);
        try testing.expectEqual(@as(u32, 1), c.col);
    }
    var labels: layout.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var b = try layout.solve(gpa, m, .{ .panel = p }, &labels);
    defer b.deinit();
    try testing.expectEqual(104, b.tiles.len);
    // A row a track: each segment in a track of its own.
    try testing.expectEqual(6, b.tracks.len);
    for (b.tracks, 0..) |t, k| {
        try testing.expectEqual(k, t.member);
        try testing.expectEqual(0, t.local);
    }
    for (b.issues) |i| try testing.expect(i.kind != .row_overflow and i.kind != .tile_size and i.kind != .unsupported_direction and i.kind != .past_soft_area);
}

test "a track at an angle placement cannot set yet is flagged, and placed as the nearest axis" {
    const gpa = testing.allocator;
    var o = try open(@embedFile("pc-keyboard.gnf"));
    defer close(&o);
    const m = &o.model;
    const p = try panelNamed(m, "PC keyboard (ANSI 104)");
    m.panels.items[p].content.regions.items[0].direction = -15;
    var labels: layout.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var placed = try layout.solve(gpa, m, .{ .panel = p }, &labels);
    defer placed.deinit();
    try testing.expectEqual(104, placed.tiles.len);
    var flagged = false;
    for (placed.issues) |i| flagged = flagged or i.kind == .unsupported_direction;
    try testing.expect(flagged);
}

test "sheet edits in the examples' sheets are undone by their inverse edits" {
    const History = layout.history;
    const Edit = layout.model.sheet_block_.Edit;
    for ([_][]const u8{ @embedFile("hp15c.gnf"), @embedFile("pc-keyboard.gnf") }) |bytes| {
        var o = try open(bytes);
        defer close(&o);
        const m = &o.model;
        const h = &o.history;
        // The sheet the keys read their legends from.
        const sh = m.sheets.items[0].id;
        const blocks = [_][]const Edit{
            &.{.{ .cell = .{ .row = 1, .col = 1, .text = "Q" } }},
            &.{.{ .insert_row = .{ .at = 2, .name = "" } }},
            &.{.{ .remove_column = .{ .col = 2 } }},
        };
        var hashes: [blocks.len]u64 = undefined;
        for (blocks, &hashes) |b, *hs| {
            hs.* = try History.modelHash(testing.allocator, m);
            try h.do(m, .applySheetBlock, .{ sh, b });
        }
        var i = blocks.len;
        while (i > 0) {
            i -= 1;
            try testing.expect(try h.undo(m));
            try testing.expectEqual(hashes[i], try History.modelHash(testing.allocator, m));
        }
        // Each by its inverse edits: none replayed the log.
        try testing.expectEqual(@as(u32, blocks.len), h.inverse_undos);
        try testing.expectEqual(@as(u32, 0), h.replayed_undos);
    }
}

test "the examples' shapes keep their parameters, and through a save: a panel is sized by its w and h" {
    // (Lost once, on 2026-12-21, when the examples were saved by a build
    // between two forms of a composite's parameters.)
    const files = [_][]const u8{ "hp15c", "pc-keyboard", "eurorack" };
    for (files) |name| {
        errdefer std.debug.print("example: {s}\n", .{name});
        var buf: [64]u8 = undefined;
        const bytes = try std.Io.Dir.cwd().readFileAlloc(testing.io, try std.fmt.bufPrint(&buf, "examples/{s}.gnf", .{name}), testing.allocator, .unlimited);
        defer testing.allocator.free(bytes);
        var o = try open(bytes);
        defer close(&o);
        try sized(&o.model);
        const saved = try layout.history.archiveBytes(&o.history, &o.model, testing.allocator);
        defer testing.allocator.free(saved);
        var again = try open(saved);
        defer close(&again);
        try sized(&again.model);
    }
}

fn sized(m: *const layout.Model) !void {
    var n: usize = 0;
    for (m.panels.items) |p| if (p.construction) |*c| for (c.groups.list.items) |*g| {
        n += try hasSize(g);
    };
    for (m.sketches.items) |it| for (it.sketch.groups.list.items) |*g| {
        n += try hasSize(g);
    };
    try testing.expect(n > 0);
}

/// 1 for a rectangle or a round-rect, which has a width and a height.
fn hasSize(g: anytype) !usize {
    if (g.removed or !(std.mem.eql(u8, g.typeName(), "rect") or std.mem.eql(u8, g.typeName(), "round-rect"))) return 0;
    try testing.expect(g.paramNamed("w") != null and g.paramNamed("h") != null);
    return 1;
}

test "the HP-15C's keys stay where they are when the plate whose array they follow is deleted" {
    var o = try open(@embedFile("hp15c.gnf"));
    defer close(&o);
    const m = &o.model;
    const h = &o.history;
    const Boxes = struct {
        fn of(x: *const layout.Model) ![39]layout.geom.Box {
            var out: [39]layout.geom.Box = undefined;
            const at: layout.model.Parent = .{ .panel = try panelNamed(x, "HP-15C keys") };
            for (&out, 0..) |*b, i| b.* = x.instanceBox(at, 0, i).?;
            return out;
        }
    };
    const before = try Boxes.of(m);
    try h.do(m, .removePanel, .{try panelNamed(m, "HP-15C plate")});
    try testing.expectEqual(before, try Boxes.of(m));
    const kg = m.panels.items[try panelNamed(m, "HP-15C keys")].content.grids.items[0];
    try testing.expect(kg.link.obj() == null);
    // Undone, they follow it again.
    _ = try h.undo(m);
    try testing.expectEqual(before, try Boxes.of(m));
    const back = m.panels.items[try panelNamed(m, "HP-15C keys")].content.grids.items[0];
    try testing.expect(back.link.obj() != null);
}

/// Fields hidden from the type table, as if this were an older Graven
/// whose types lack them.
const Older = struct {
    const gom = layout.space_list.gom;
    /// The program's table, a constant: a copy stands in for it meanwhile.
    table: *const gom.model.Table,

    /// One field in `n` of every struct saved: those `k` falls on. Not
    /// those in a type's own form for files, which its `fromFile` needs
    /// whole.
    fn hide(a: std.mem.Allocator, k: usize, n: usize) !Older {
        const r = layout.space_list.registry();
        const o: Older = .{ .table = r.base };
        const copy = try a.create(gom.model.Table);
        copy.* = r.base.*;
        const infos = try a.dupe(gom.model.Info, copy.infos);
        for (infos) |*inf| if (inf.type == .@"struct") {
            inf.type.@"struct".fields = try a.dupe(gom.model.Field, inf.type.@"struct".fields);
        };
        copy.infos = infos;
        r.base = copy;
        var forms: std.AutoHashMapUnmanaged(gom.TypeId, void) = .empty;
        for (infos) |inf| if (inf.codec) |c| try within(a, c.file, &forms);
        for (infos, 0..) |*inf, t| {
            if (inf.type != .@"struct" or inf.type.@"struct".list or forms.contains(@enumFromInt(t))) continue;
            for (@constCast(inf.type.@"struct".fields), 0..) |*f, i| {
                if (f.notes.unsaved or (i + t) % n != k) continue;
                f.name = "(a newer Graven's)";
                f.notes.unsaved = true;
            }
        }
        return o;
    }

    fn within(a: std.mem.Allocator, t: gom.TypeId, out: *std.AutoHashMapUnmanaged(gom.TypeId, void)) !void {
        if (t == .none or (try out.getOrPut(a, t)).found_existing) return;
        const inf = layout.space_list.registry().get(t).?;
        if (inf.codec) |c| try within(a, c.file, out);
        switch (inf.type) {
            .@"struct" => |s| for (s.fields) |f| try within(a, f.type, out),
            .@"union" => |u| for (u.fields) |f| try within(a, f.type, out),
            .optional => |x| try within(a, x.child, out),
            .array => |x| try within(a, x.child, out),
            .pointer => |x| try within(a, x.child, out),
            else => {},
        }
    }

    fn show(o: *const Older) void {
        layout.space_list.registry().base = o.table;
    }
};

/// A document's entries read and written as an older Graven would, one
/// that has them as objects and no more to do with them.
fn throughOlder(a: std.mem.Allocator, parts: []const layout.native.Part) ![]layout.native.PartIn {
    const sl = layout.space_list;
    var types = try sl.readTypes(a, parts[0].bytes);
    var later: sl.Later = .{};
    var kept: sl.Kept = .{};
    const out = try a.alloc(layout.native.PartIn, parts.len);
    const trees = try a.alloc(sl.gom.serial.Tree, parts.len);
    for (parts[1..], trees[1..]) |p, *t| t.* = try sl.readObject(a, p.bytes, &types, &later, &kept);
    try later.resolve(&.{});
    var outside: sl.Outside = .{};
    var listed: std.AutoHashMapUnmanaged(sl.Obj, void) = .empty;
    var it = later.objects.iterator();
    while (it.next()) |e| try listed.put(a, e.value_ptr.*, {});
    kept.markListed(&listed);
    // Numbered otherwise than they were.
    var n: u32 = 100;
    for (trees[1..]) |t| for (t.objects) |o| if (listed.contains(o)) {
        if (o.eql(t.roots[0])) try outside.put(a, o, n) else try outside.putWithin(a, o, n, t.roots[0]);
        n += 1;
    };
    var table: sl.gom.serial.binary.TypeTable = .{};
    for (parts[1..], trees[1..], out[1..]) |p, t, *o| o.* = .{ .kind = p.kind, .id = p.id, .bytes = try sl.writeObject(a, t.roots[0], &table, &outside, &kept) };
    out[0] = .{ .kind = "types", .bytes = try sl.writeTypes(a, &table) };
    return out;
}

test "an example saved by a Graven older by any fifth of its fields: nothing lost" {
    const gpa = testing.allocator;
    inline for (.{ "eurorack.gnf", "hp15c.gnf" }) |name| {
        var o = try open(@embedFile(name));
        defer close(&o);
        const whole = try layout.native.encode(gpa, &o.model);
        defer gpa.free(whole);
        for (0..5) |k| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            const parts = try layout.native.encodeParts(a, &o.model);
            const back = blk: {
                var older: Older = try .hide(a, k, 5);
                defer older.show();
                break :blk try throughOlder(a, parts);
            };
            var m = try layout.native.decodeParts(gpa, back);
            defer m.deinit();
            try testing.expect(m.kept.isEmpty());
            const again = try layout.native.encode(gpa, &m);
            defer gpa.free(again);
            try testing.expectEqualSlices(u8, whole, again);
        }
    }
}

test "the examples hold nothing this Graven does not know" {
    // A field taken out of a type is named in its `_gone`, or files keep
    // it for ever, as a newer Graven's would be.
    inline for (.{ "eurorack.gnf", "hex-tiles.gnf", "hp15c.gnf", "pc-keyboard.gnf" }) |name| {
        var o = try open(@embedFile(name));
        defer close(&o);
        try testing.expect(o.model.kept.isEmpty());
        try testing.expectEqual(0, o.model.kept_parts.len);
    }
}

test "every feature example and starter opens, holds nothing unknown, and is the same saved and read back" {
    const gpa = testing.allocator;
    const io = testing.io;
    for ([_][]const u8{ "examples/features", "examples/starters" }) |folder| {
        var dir = try std.Io.Dir.cwd().openDir(io, folder, .{ .iterate = true });
        defer dir.close(io);
        var files: usize = 0;
        var it = dir.iterate();
        while (try it.next(io)) |e| {
            if (!std.mem.endsWith(u8, e.name, ".gnf")) continue;
            files += 1;
            errdefer std.debug.print("example: {s}/{s}\n", .{ folder, e.name });
            const bytes = try dir.readFileAlloc(io, e.name, gpa, .unlimited);
            defer gpa.free(bytes);
            var o = try open(bytes);
            defer close(&o);
            // (`unhandled` is there for what this Graven does not know.)
            if (!std.mem.eql(u8, e.name, "unhandled.gnf")) {
                try testing.expect(o.model.kept.isEmpty());
                try testing.expectEqual(0, o.model.kept_parts.len);
            }
            const whole = try layout.native.encode(gpa, &o.model);
            defer gpa.free(whole);
            const saved = try layout.history.archiveBytes(&o.history, &o.model, gpa);
            defer gpa.free(saved);
            var again = try open(saved);
            defer close(&again);
            const back = try layout.native.encode(gpa, &again.model);
            defer gpa.free(back);
            try testing.expectEqualSlices(u8, whole, back);
        }
        try testing.expect(files > 0);
    }
}

test {
    _ = @import("reactive_test.zig");
}
