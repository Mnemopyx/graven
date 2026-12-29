//! Holes for fasteners (Mnemopyx, 2026-12-29: a hole tool that takes a 2D
//! circle for the clearance of a screw would "definitely be an extension").
//! The screw and its fit are the tool's settings; the size is the fastener
//! sheet's, and stays linked to it. On a circle, the screw its size is for
//! is suggested, never put in by itself.

const std = @import("std");

const graven = struct {
    extern "graven_tool" fn action(n: [*]const u8, nl: usize, j: [*]const u8, jl: usize) i32;
    extern "graven_tool" fn query(n: [*]const u8, nl: usize, j: [*]const u8, jl: usize) i32;
    extern "graven_tool" fn reply(b: [*]u8, bl: usize) i32;
    extern "graven_tool" fn refuse(p: [*]const u8, l: usize) void;
    extern "graven_tool" fn choose(p: [*]const u8, l: usize) i32;
    extern "graven_tool" fn remember(p: [*]const u8, l: usize) void;
    extern "graven_tool" fn note(p: [*]const u8, l: usize) void;
    extern "graven_tool" fn suggest(t: [*]const u8, tl: usize, s: [*]const u8, sl: usize) void;
    extern "graven_tool" fn table(p: [*]const u8, l: usize) i32;
    extern "graven_tool" fn sheet(n: [*]const u8, nl: usize, p: [*]const u8, pl: usize) i32;
};

const Point = struct { x: f64, y: f64 };
const Circle = struct { at: Point, diameter: f64, drilled: bool };
const Fit = enum { Close, Normal, Loose };

/// What it is given: the answer (`x-graven-ask`: "place") and the settings.
const Given = struct {
    memory: []const u8 = "",
    final: bool,
    place: struct {
        panel: ?struct { id: std.json.Value, index: u32, at: Point, circle: ?Circle, face: std.json.Value },
    },
    screw: []const u8,
    fit: Fit,
};

/// The holes being made: the sketch whose points they are at, and what for.
const Holes = struct { sketch: std.json.Value, screw: []const u8, fit: Fit };

/// The sheets screws are in: what one is called in a document, and its file.
const sources = [_]struct { name: []const u8, path: []const u8 }{
    .{ .name = "ISO metric coarse", .path = "fasteners/sheets/iso-metric-coarse.csv" },
    .{ .name = "Unified inch", .path = "fasteners/sheets/unified-inch.csv" },
};

const Table = struct {
    columns: []const []const u8,
    rows: []const Row,

    const Row = struct { name: []const u8, mm: []const ?f64, cells: []const []const u8 };

    fn column(t: Table, name: []const u8) ?usize {
        for (t.columns, 0..) |c, k| if (std.ascii.eqlIgnoreCase(c, name)) return k;
        return null;
    }
    fn size(t: Table, row: Row, name: []const u8) ?f64 {
        return row.mm[t.column(name) orelse return null];
    }
};

fn columnOf(fit: Fit) []const u8 {
    return switch (fit) {
        .Close => "Clearance close",
        .Normal => "Clearance normal",
        .Loose => "Clearance loose",
    };
}

var memory: [1024 * 1024]u8 = undefined;
var fba: std.heap.FixedBufferAllocator = .init(&memory);
const a = fba.allocator();

export fn op_input(len: usize) ?[*]u8 {
    return (a.alloc(u8, len) catch return null).ptr;
}

export fn op_run(len: usize) i32 {
    // (`op_input`'s was the first allocation.)
    make(memory[0..len]) catch |e| {
        const why = switch (e) {
            error.NoPanel => "Fastener holes: click on a panel (a shape is made one with P). ",
            error.Taken => "There is a hole there already. ",
            error.TooWide => too_wide,
            else => "The hole was not made. ",
        };
        graven.refuse(why.ptr, why.len);
    };
    return 0;
}

var too_wide: []const u8 = "";

fn make(text: []const u8) !void {
    const given = try std.json.parseFromSliceLeaky(Given, a, text, .{ .ignore_unknown_fields = true });
    // (A preview off a panel shows nothing, and says nothing.)
    const panel = given.place.panel orelse return if (given.final) error.NoPanel else {};

    var tables: [sources.len]Table = undefined;
    for (sources, &tables) |s, *t| {
        if (graven.table(s.path.ptr, s.path.len) != 0) return error.NotMade;
        t.* = try answer(Table);
    }
    const from, const row = for (tables, 0..) |t, k| {
        const r = for (t.rows) |r| {
            if (std.mem.eql(u8, r.name, given.screw)) break r;
        } else continue;
        break .{ k, r };
    } else return error.NotMade;
    const size = tables[from].size(row, columnOf(given.fit)) orelse return error.NotMade;

    // On a circle some screw goes through, the hole is in its middle.
    var at = panel.at;
    if (panel.circle) |c| {
        if (c.drilled) return if (given.final) error.Taken else {};
        const best = screwFor(&tables, from, c.diameter);
        if (best != null or c.diameter <= size + 0.01) at = c.at;
        const fits = @abs(c.diameter - size) <= slack(c.diameter);
        if (best) |b| if (!fits) {
            const says = try std.fmt.allocPrint(a, "Circle of {d} mm: {s}, {s} ({d} mm)", .{ rounded(c.diameter), b.row.name, b.how, rounded(b.size) });
            const set = try json(.{ .screw = b.row.name, .fit = b.fit });
            graven.suggest(says.ptr, says.len, set.ptr, set.len);
        };
        // Nothing would be cut.
        if (best != null and c.diameter > size + slack(c.diameter)) {
            if (!given.final) return;
            too_wide = try std.fmt.allocPrint(a, "The circle is {d} mm, wider than the hole for {s} ({d} mm). Take what is suggested (S), or choose another screw. ", .{ rounded(c.diameter), given.screw, rounded(size) });
            return error.TooWide;
        }
    }

    // More of the holes being made.
    if (std.json.parseFromSliceLeaky(Holes, a, given.memory, .{ .allocate = .alloc_always })) |holes| more: {
        if (!std.mem.eql(u8, holes.screw, given.screw) or holes.fit != given.fit) break :more;
        const layer = try ask(?struct { panel: u32, layer: u32 }, "holeLayer", holes.sketch);
        if (layer == null or layer.?.panel != panel.index) break :more;
        for (try ask([]const Point, "holePlaces", holes.sketch)) |p|
            if (std.math.hypot(p.x - at.x, p.y - at.y) < 1e-3) return if (given.final) error.Taken else {};
        const sketch = (try ask(?u32, "sketchIndex", holes.sketch)).?;
        try do(void, "editSketch", .{ sketch, .{ .point = .{ .at = at } } });
        return chosen(panel.index, holes);
    } else |_| {}

    // The size is the sheet's cell, by name where a name can be written.
    const source = sources[from];
    if (graven.sheet(source.name.ptr, source.name.len, source.path.ptr, source.path.len) != 0) return error.NotMade;
    const sheet = nameOf(try answer([]const u8));
    const row_name = nameOf(row.name);
    const formula = if (std.ascii.isDigit(row_name[0])) blk: {
        if (graven.table(source.path.ptr, source.path.len) != 0) return error.NotMade;
        const t = try answer(Table);
        const col = t.column(columnOf(given.fit)) orelse return error.NotMade;
        const r = for (t.rows) |r| {
            if (std.mem.eql(u8, r.name, given.screw)) break r;
        } else return error.NotMade;
        if (r.cells.len == 0 or r.cells[col].len == 0) return error.NotMade;
        break :blk try std.fmt.allocPrint(a, "={s}.{s}", .{ sheet, r.cells[col] });
    } else try std.fmt.allocPrint(a, "={s}.{s}.{s}", .{ sheet, row_name, nameOf(columnOf(given.fit)) });

    const sketch = try do(u32, "newSketch", .{});
    try do(void, "setSketchSupport", .{ sketch, .{ .panel = panel.id, .face = panel.face } });
    // The panel's outline, to place them against.
    try do(void, "drawSupport", .{sketch});
    try do(void, "editSketch", .{ sketch, .{ .point = .{ .at = at } } });
    const id = (try ask(?std.json.Value, "sketchId", sketch)).?;
    try do(void, "addFabLayer", .{ panel.index, .{
        .name = try std.fmt.allocPrint(a, "{s} clearance", .{given.screw}),
        .source = .{ .holes = .{ .sketch = id } },
        .on = panel.face,
        .op = .{ .subtract = struct {}{} },
    } });
    try do(void, "typeHoleSize", .{ id, "diameter", formula });
    chosen(panel.index, .{ .sketch = id, .screw = given.screw, .fit = given.fit });
    const says = try std.fmt.allocPrint(a, "{s} {s}, {d} mm: linked to the sheet {s}. ", .{ given.screw, described(given.fit), rounded(size), source.name });
    graven.note(says.ptr, says.len);
}

const Match = struct { row: Table.Row, fit: Fit, size: f64, how: []const u8 };

/// How far a circle may be from a screw's size and still be meant for it.
fn slack(d: f64) f64 {
    return @max(0.15, 0.02 * d);
}

/// The screw a circle of `d` mm is for: the nearest clearance, a normal fit
/// before a close or a loose one, a table's own size (drawn as the screw is)
/// after those, and the kind of screw in use before the other.
fn screwFor(tables: []const Table, using: usize, d: f64) ?Match {
    var best: ?Match = null;
    var least: f64 = std.math.inf(f64);
    for (tables, 0..) |t, k| for (t.rows) |r| for ([_]struct { col: []const u8, fit: Fit, how: []const u8, late: f64 }{
        .{ .col = "Clearance normal", .fit = .Normal, .how = "normal fit", .late = 0 },
        .{ .col = "Clearance close", .fit = .Close, .how = "close fit", .late = 0.01 },
        .{ .col = "Diameter", .fit = .Normal, .how = "the screw's own size; its normal fit", .late = 0.02 },
        .{ .col = "Clearance loose", .fit = .Loose, .how = "loose fit", .late = 0.03 },
    }) |c| {
        const v = t.size(r, c.col) orelse continue;
        const off = @abs(v - d);
        if (off > slack(d)) continue;
        const cost = off + c.late + @as(f64, if (k == using) 0 else 0.1);
        if (cost >= least) continue;
        least = cost;
        best = .{ .row = r, .fit = c.fit, .how = c.how, .size = t.size(r, columnOf(c.fit)) orelse continue };
    };
    return best;
}

fn described(fit: Fit) []const u8 {
    return switch (fit) {
        .Close => "close fit",
        .Normal => "normal fit",
        .Loose => "loose fit",
    };
}

fn rounded(v: f64) f64 {
    return @round(v * 100) / 100;
}

/// `text` as a part of a formula's name: `_` for what one cannot hold.
fn nameOf(text: []const u8) []const u8 {
    const out = a.dupe(u8, text) catch return text;
    for (out) |*c| if (!std.ascii.isAlphanumeric(c.*)) {
        c.* = '_';
    };
    return out;
}

/// The holes are what is chosen after, and what the next click adds to.
fn chosen(panel: u32, holes: Holes) void {
    const what = json(.{ .holes = .{ .panel = panel, .sketch = holes.sketch } }) catch return;
    _ = graven.choose(what.ptr, what.len);
    const keep = json(holes) catch return;
    graven.remember(keep.ptr, keep.len);
}

fn json(value: anytype) ![]const u8 {
    return std.json.Stringify.valueAlloc(a, value, .{});
}

/// An action of the document's, and what it returns.
fn do(comptime R: type, name: []const u8, args: anytype) !R {
    const text = try json(args);
    if (graven.action(name.ptr, name.len, text.ptr, text.len) != 0) return error.NotMade;
    return if (R == void) {} else answer(R);
}

/// What the document answers of an object, by its ID (`sketchId`: by
/// its index).
fn ask(comptime R: type, name: []const u8, of: anytype) !R {
    const text = try json(of);
    if (graven.query(name.ptr, name.len, text.ptr, text.len) != 0) return error.NotMade;
    return answer(R);
}

fn answer(comptime R: type) !R {
    var first: [1]u8 = undefined;
    const n: usize = @intCast(graven.reply(&first, first.len));
    const text = try a.alloc(u8, n);
    _ = graven.reply(text.ptr, n);
    return std.json.parseFromSliceLeaky(R, a, text, .{});
}
