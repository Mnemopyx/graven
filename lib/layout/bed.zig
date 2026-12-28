//! Bed layout (plan 9, the owner 2026-12-06: Graven lays the copies out,
//! not the slicer): 3D pieces' copies set out on a printer's bed in
//! rows, as many to a plate as fit, a plate holding no more colours than
//! the printer has filament slots; a piece turned a quarter where only
//! that fits.
//!
//! Plates are in the bed's frame: mm, origin at the bed's front left
//! corner, y back. Pure geometry: what the pieces are is the caller's.

const std = @import("std");
const geom = @import("graven_geom");
const Allocator = std.mem.Allocator;
const Box = geom.Box;

/// A piece to lay out: its footprint (mm) and the colours it prints in
/// (the caller's numbering; a token with printed text has two).
pub const Item = struct { w: f64, h: f64, colours: []const u32 };

/// A piece on a plate: its footprint as placed, and how far it is turned
/// (0 or 90 degrees, anticlockwise).
pub const Spot = struct { item: usize, box: Box, turn: f64 = 0 };

pub const Plate = struct {
    spots: []const Spot,
    /// The colours it prints, in the order they first appear.
    colours: []const u32,
};

pub const Settings = struct {
    /// The bed: across, deep, mm.
    w: f64 = 256,
    d: f64 = 256,
    /// Kept clear round the bed's edge, and between pieces, mm.
    margin: f64 = 5,
    spacing: f64 = 5,
    /// Colours a plate may use (the printer's filament slots); 0: any.
    slots: u32 = 4,
};

/// `items` laid out on plates by `s`, in order: each row filled left to
/// right, rows from the front; a new plate when the bed is full or the
/// next item would bring in a colour past the slots. Items that fit no
/// bed (either way round), or use more colours than the slots, are
/// skipped (their indices returned).
pub fn layout(a: Allocator, s: Settings, items: []const Item) Allocator.Error!struct { plates: []const Plate, skipped: []const usize } {
    var plates: std.ArrayList(Plate) = .empty;
    var skipped: std.ArrayList(usize) = .empty;
    var spots: std.ArrayList(Spot) = .empty;
    var colours: std.ArrayList(u32) = .empty;
    const x0 = s.margin;
    const y0 = s.margin;
    const x1 = s.w - s.margin;
    const y1 = s.d - s.margin;
    var x = x0;
    var y = y0;
    var row_h: f64 = 0;
    for (items, 0..) |it, i| {
        if (s.slots > 0 and distinct(it.colours) > s.slots) {
            try skipped.append(a, i);
            continue;
        }
        const fits_flat = it.w <= x1 - x0 and it.h <= y1 - y0;
        const fits_turned = it.h <= x1 - x0 and it.w <= y1 - y0;
        if (!fits_flat and !fits_turned) {
            try skipped.append(a, i);
            continue;
        }
        // Wider than deep turned only where it must be.
        const turn = !fits_flat;
        const w = if (turn) it.h else it.w;
        const h = if (turn) it.w else it.h;
        // Its colours: a new plate if they would be too many.
        var added: u32 = 0;
        for (it.colours, 0..) |c, k| {
            if (std.mem.indexOfScalar(u32, colours.items, c) == null and std.mem.indexOfScalar(u32, it.colours[0..k], c) == null) added += 1;
        }
        var new_plate = s.slots > 0 and colours.items.len + added > s.slots;
        if (!new_plate and x + w > x1 + 1e-9) {
            // The next row.
            x = x0;
            y += row_h + s.spacing;
            row_h = 0;
        }
        if (!new_plate and y + h > y1 + 1e-9) new_plate = true;
        if (new_plate and spots.items.len > 0) {
            try plates.append(a, .{ .spots = try spots.toOwnedSlice(a), .colours = try colours.toOwnedSlice(a) });
            x = x0;
            y = y0;
            row_h = 0;
        }
        try spots.append(a, .{ .item = i, .box = .{ .x0 = x, .y0 = y, .x1 = x + w, .y1 = y + h }, .turn = if (turn) 90 else 0 });
        for (it.colours) |c| if (std.mem.indexOfScalar(u32, colours.items, c) == null) try colours.append(a, c);
        x += w + s.spacing;
        row_h = @max(row_h, h);
    }
    if (spots.items.len > 0) try plates.append(a, .{ .spots = try spots.toOwnedSlice(a), .colours = try colours.toOwnedSlice(a) });
    return .{ .plates = plates.items, .skipped = skipped.items };
}

/// A bed with parts standing on it where they are laid out: its box, which
/// parts (the caller's numbering), how far they were moved to be on it, and
/// whether they fit.
pub const Stand = struct { bed: Box, items: []const usize, by: geom.Point = .{ .x = 0, .y = 0 }, fits: bool = true };

/// Parts lying at `boxes` stood on beds `s` big, moved as little as can be:
/// those next to each other in order share a bed while it holds them as
/// they lie, the bed centred under them. A bed that would overlap one
/// before it (or one of `taken`) stands to the right of them all, its parts
/// moved with it. A part bigger than the bed has one to itself, and does
/// not fit.
pub fn stand(a: Allocator, s: Settings, boxes: []const Box, taken: []const Box) Allocator.Error![]const Stand {
    var out: std.ArrayList(Stand) = .empty;
    const w = s.w - 2 * s.margin;
    const d = s.d - 2 * s.margin;
    const gap = 0.12 * s.w;
    var i: usize = 0;
    while (i < boxes.len) {
        var items: std.ArrayList(usize) = .empty;
        var all = boxes[i];
        try items.append(a, i);
        i += 1;
        while (i < boxes.len) : (i += 1) {
            const more = all.join(boxes[i]);
            if (more.width() > w or more.height() > d) break;
            all = more;
            try items.append(a, i);
        }
        const cx = (all.x0 + all.x1) / 2;
        const cy = (all.y0 + all.y1) / 2;
        var bed: Box = .{ .x0 = cx - s.w / 2, .y0 = cy - s.d / 2, .x1 = cx + s.w / 2, .y1 = cy + s.d / 2 };
        var right = -std.math.inf(f64);
        var front: f64 = bed.y0;
        var clash = false;
        for (taken) |t| {
            clash = clash or overlap(t, bed);
            right = @max(right, t.x1);
        }
        for (out.items, 0..) |t, k| {
            clash = clash or overlap(t.bed, bed);
            right = @max(right, t.bed.x1);
            if (k == 0) front = t.bed.y0;
        }
        var by: geom.Point = .{ .x = 0, .y = 0 };
        if (clash) {
            by = .{ .x = right + gap - bed.x0, .y = front - bed.y0 };
            bed = .{ .x0 = bed.x0 + by.x, .y0 = bed.y0 + by.y, .x1 = bed.x1 + by.x, .y1 = bed.y1 + by.y };
        }
        try out.append(a, .{ .bed = bed, .items = items.items, .by = by, .fits = all.width() <= s.w and all.height() <= s.d });
    }
    return out.items;
}

fn overlap(x: Box, y: Box) bool {
    return x.x0 < y.x1 and x.x1 > y.x0 and x.y0 < y.y1 and x.y1 > y.y0;
}

test "parts stood on beds where they lie: together while they fit, apart when beds would overlap" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const s: Settings = .{ .w = 100, .d = 100, .margin = 5 };
    const boxes = [_]Box{
        .{ .x0 = 0, .y0 = 0, .x1 = 40, .y1 = 40 },
        .{ .x0 = 50, .y0 = 0, .x1 = 90, .y1 = 40 },
        .{ .x0 = 100, .y0 = 0, .x1 = 140, .y1 = 40 },
        .{ .x0 = 0, .y0 = 500, .x1 = 140, .y1 = 520 },
    };
    const got = try stand(arena.allocator(), s, &boxes, &.{});
    try testing.expectEqual(3, got.len);
    try testing.expectEqualSlices(usize, &.{ 0, 1 }, got[0].items);
    try testing.expectEqual(0, got[0].by.x);
    try testing.expectApproxEqAbs(-5, got[0].bed.x0, 1e-9);
    // The next bed clear of the first, its part with it.
    try testing.expectApproxEqAbs(95 + 12, got[1].bed.x0, 1e-9);
    try testing.expect(got[1].by.x > 0 and got[1].fits);
    try testing.expect(!got[2].fits);
}

fn distinct(cs: []const u32) usize {
    var n: usize = 0;
    for (cs, 0..) |c, k| {
        if (std.mem.indexOfScalar(u32, cs[0..k], c) == null) n += 1;
    }
    return n;
}

const testing = std.testing;

test "a bed: rows of copies, a new plate when full" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var items: [10]Item = undefined;
    for (&items) |*it| it.* = .{ .w = 30, .h = 30, .colours = &.{0} };
    // 90 mm usable: two to a row, two rows to a plate.
    const got = try layout(a, .{ .w = 100, .d = 100 }, &items);
    try testing.expectEqual(3, got.plates.len);
    try testing.expectEqual(4, got.plates[0].spots.len);
    try testing.expectEqual(2, got.plates[2].spots.len);
    try testing.expectApproxEqAbs(40, got.plates[0].spots[1].box.x0, 1e-9);
    try testing.expectApproxEqAbs(40, got.plates[0].spots[2].box.y0, 1e-9);
}

test "a bed: a plate holds no more colours than the slots; too big turned or skipped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const items = [_]Item{
        .{ .w = 10, .h = 10, .colours = &.{0} },
        .{ .w = 10, .h = 10, .colours = &.{0} },
        .{ .w = 10, .h = 10, .colours = &.{1} },
        .{ .w = 10, .h = 10, .colours = &.{ 1, 2 } },
        .{ .w = 150, .h = 20, .colours = &.{1} },
        .{ .w = 150, .h = 150, .colours = &.{1} },
    };
    const got = try layout(a, .{ .w = 100, .d = 200, .slots = 1 }, &items);
    try testing.expectEqual(2, got.plates.len);
    try testing.expectEqual(2, got.plates[0].spots.len);
    try testing.expectEqualSlices(u32, &.{1}, got.plates[1].colours);
    // The long one turned to fit; two colours and the big one skipped.
    try testing.expectEqual(90, got.plates[1].spots[1].turn);
    try testing.expectEqualSlices(usize, &.{ 3, 5 }, got.skipped);
}
