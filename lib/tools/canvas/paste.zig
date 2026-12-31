//! What was copied, pasted (Mnemopyx, 2026-12-31): it follows the pointer by
//! the point it was taken by until it is clicked down, copies or, once cut,
//! the things themselves. A pasted group is one more of the tile it and its
//! original then are, until exploded; what no tile can hold is copied by
//! itself (`Model.pasteObjects`).

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const constrain = layout.constrain;
const refId = layout.model.refId;
const ObjectId = canvas.ObjectId;

pub const tool: canvas.Tool = .{
    .name = "paste",
    .next = canvas.asks(&.{.{ .kind = .place, .ask = "Click where it goes. " }}),
    .make = make,
    .after = .leave,
    .pastes = true,
    .example = &.{.{ .at = .{ .x = 60, .y = 45 } }},
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const ids = m.chosen;
    if (ids.len == 0) return m.refuse("Nothing is copied yet: choose something and copy it first. ");
    const o = &m.options;
    const at = c[0].at;
    const by: canvas.Point = .{ .x = at.x - o.taken.x, .y = at.y - o.taken.y };
    const r = try why(m, m.do(.pasteObjects, .{ ids, o.space, faceUnder(m, ids, at), by, o.cut }));
    const a = m.doc.arena.allocator();
    m.choose = .{ .pasted = .{ .ids = r.ids, .of = r.of, .at = at } };
    var note: std.ArrayList(u8) = .empty;
    try note.appendSlice(a, if (o.cut) "Moved. " else if (r.linked > 0)
        "Pasted: the group and its copy are two of one tile now. Explode gives a copy its own elements. "
    else
        "Pasted. ");
    if (r.unlinked > 0) try note.appendSlice(a, "A group with panels or shapes in it, or not all on one panel, cannot be a tile yet: its copy is by itself. ");
    if (r.dropped > 0) try note.print(a, "{d} constraint{s} {s} what stayed {s} left out. ", .{
        r.dropped,
        if (r.dropped == 1) "" else "s",
        if (o.cut or r.linked == 0) "to" else "on the group or to",
        if (r.dropped == 1) "was" else "were",
    });
    m.note = note.items;
}

fn why(m: *canvas.Maker, r: anytype) @TypeOf(r) {
    return r catch |e| {
        if (e == error.Refused) for (m.chosen) |id| {
            const t = m.doc.turnable(id) orelse continue;
            if (t.on != .none and m.doc.panelIndex(id) == null) return m.refuse("Line art and tiles go on a panel: click over one. ");
        };
        return e;
    };
}

/// The face at `p` for `ids` to go on: the one they were on, if that is
/// there, or the last drawn that holds things. None of them, nor on them.
fn faceUnder(m: *canvas.Maker, ids: []const ObjectId, p: canvas.Point) ObjectId {
    const d = m.doc;
    if (m.options.space >= d.spaces.items.len) return .none;
    const space = d.spaces.items[m.options.space].id;
    var found: ObjectId = .none;
    faces: for (d.panels.items, 0..) |pn, k| {
        if (!pn.content.holds or refId(pn.space) != space) continue;
        const b = pn.box(.{ .x = 0, .y = 0 });
        const q = d.inFace(k, p);
        if (q.x < b.x0 or q.x > b.x1 or q.y < b.y0 or q.y > b.y1) continue;
        for (ids) |id| if (d.holdsObject(id, pn.id)) continue :faces;
        for (ids) |id| if (onto(d, id) == pn.id) return pn.id;
        found = pn.id;
    }
    return found;
}

/// The face `id`, or what is in it, is on.
fn onto(d: *const canvas.Model, id: ObjectId) ObjectId {
    if (d.group(id)) |g| return if (g.members.items.len > 0) onto(d, g.members.items[0].id()) else .none;
    return (d.turnable(id) orelse return .none).on;
}
