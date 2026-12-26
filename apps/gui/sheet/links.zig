const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const doc = @import("../doc.zig");

/// A box in parent `pi`'s frame, moved into its space (onto the
/// worksheet).
pub fn onSheet(pi: Parent, b: geom.Box) geom.Box {
    const o = app.parentOrigin(pi);
    return .{ .x0 = b.x0 + o.x, .y0 = b.y0 + o.y, .x1 = b.x1 + o.x, .y1 = b.y1 + o.y };
}

/// Whether tile `t` is a key a row of sheet `id` names, or beside one.
pub fn sheetCovers(id: layout.model.ObjectId, t: layout.model.TileId) bool {
    const m = &doc.state.model;
    const si = m.sheetIndex(id) orelse return false;
    if (m.buildOf(id) != null) {
        const made = m.tileConst(t).made orelse return false;
        return layout.model.refId(made.sheet) == id;
    }
    const a = dvui.currentWindow().arena();
    for (0..m.sheets.items[si].dataRows().len) |r| {
        const key = sheetRowKey(si, r) orelse continue;
        var near: std.ArrayList(layout.model.TileId) = .empty;
        m.companions(a, key, &near) catch return false;
        if (std.mem.indexOfScalar(layout.model.TileId, near.items, t) != null) return true;
    }
    return false;
}

/// The key of row `row` of sheet `si`, in its scope.
pub fn sheetRowKey(si: usize, row: usize) ?TileId {
    const id = sheetRowLink(si, row) orelse return null;
    return if (doc.state.model.tileIndex(id) != null) id else null;
}

/// What reads row `row` of sheet `si` (a key, a caption or a track),
/// by its ID: the first binding whose one cell is in that row (a sheet
/// links to nothing itself, Mnemopyx 2026-12-20; what reads it does).
pub fn sheetRowLink(si: usize, row: usize) ?layout.model.ObjectId {
    const m = &doc.state.model;
    const sh = m.sheets.items[si];
    if (row >= sh.dataRows().len) return null;
    for (m.bindings.items, 0..) |b, k| {
        const bc = m.boundCell(k) orelse continue;
        if (bc.sheet != sh.id or bc.row != row + 1) continue;
        switch (b.target) {
            .tile_slot => |ts| return ts.tile,
            .track => |id| {
                // A caption's base: the caption.
                for (m.sketches.items) |it| for (it.captions.items) |sc| if (layout.model.refId(sc.base) == id) return sc.id;
                return id;
            },
            else => {},
        }
    }
    return null;
}

/// The tile and slot the selected cell drives (its key, or a legend
/// beside it with that slot), for the expression line.
pub fn sheetCellTarget() ?app.ExprTarget {
    if (app.activeKind() != .sheet) return null;
    const si = doc.state.model.sheetIndex(doc.sheet_sel.sheet) orelse return null;
    const sh = doc.state.model.sheets.items[si];
    if (doc.sheet_sel.col >= sh.gridCols() or doc.sheet_sel.row == 0) return null;
    const key = sheetRowKey(si, doc.sheet_sel.row - 1) orelse return null;
    const slot = sh.title(doc.sheet_sel.col);
    var near: std.ArrayList(TileId) = .empty;
    doc.state.model.companions(dvui.currentWindow().arena(), key, &near) catch return null;
    for (near.items) |t| if (doc.state.model.tileTrackNamed(t, slot)) |track| return .{ .tile_track = .{ .tile = t, .track = track } };
    return null;
}

/// Names every key of sheet `si`: by its grid place (R1C1, from row 1,
/// column 1), or by its first legend where that is an identifier (a
/// letter, then letters and digits); a name taken gets a number (Enter1).
/// One undo step.
pub fn nameSheetKeys(si: usize, how: enum { position, legend }) void {
    const m = &doc.state.model;
    const id = m.sheets.items[si].id;
    app.import_count += 1;
    const key = app.mergeKey(.{ "name keys", app.import_count });
    var named: usize = 0;
    for (0..m.sheets.items[si].dataRows().len) |r| {
        const tile = sheetRowKey(si, r) orelse continue;
        var nb: [64]u8 = undefined;
        var want: []const u8 = "";
        switch (how) {
            .position => {
                const at = m.gridInstanceOf(tile) orelse continue;
                const inst = m.gridsIn(at.parent)[at.grid].instances.items[at.index];
                want = std.fmt.bufPrint(&nb, "R{d}C{d}", .{ inst.row + 1, inst.col + 1 }) catch continue;
            },
            .legend => {
                const sh = m.sheets.items[si];
                // (After the names it is about to write.)
                for (1..sh.gridCols()) |ci| {
                    const t = std.mem.trim(u8, sh.dataCell(r, ci), " ");
                    if (t.len == 0) continue;
                    if (layout.names.isIdentifier(t)) want = t;
                    break;
                }
                if (want.len == 0) continue;
            },
        }
        // Taken by another key: numbered.
        var nb2: [72]u8 = undefined;
        const name = if (m.findTile(want)) |other| (if (other == tile) want else m.freshName(&nb2, .keys, want)) else want;
        if (std.mem.eql(u8, m.sheets.items[si].key(r), name)) continue;
        _ = app.actM(key, .setSheetCell, .{ id, r, 0, name }) catch continue;
        named += 1;
    }
    var sb: [64]u8 = undefined;
    app.tell(std.fmt.bufPrint(&app.status_name_buf, "{d} key{s} named. ", .{ named, if (named == 1) "" else "s" }) catch "Keys named. ");
    _ = &sb;
}

/// Placed track `t`'s map as it acts on sheet points (its transform is
/// about the parent's own origin), or null for an unmapped track.
pub fn sheetMap(pi: Parent, t: layout.place.PlacedTrack) ?geom.Affine {
    const mx = t.map orelse return null;
    const po = app.parentOrigin(pi);
    return geom.Affine.translate(-po.x, -po.y).then(mx).then(geom.Affine.translate(po.x, po.y));
}
