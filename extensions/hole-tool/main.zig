//! Graven's Hole tool as an extension (lib/tools/canvas/hole.zig, step for
//! step): the example of a tool to copy. What it asks is in schema.json;
//! here is only what it makes of the answer. Called for the preview and for
//! the result alike, each time from nothing but what it is given.

const std = @import("std");

const graven = struct {
    extern "graven_tool" fn action(n: [*]const u8, nl: usize, j: [*]const u8, jl: usize) i32;
    extern "graven_tool" fn query(n: [*]const u8, nl: usize, j: [*]const u8, jl: usize) i32;
    extern "graven_tool" fn reply(b: [*]u8, bl: usize) i32;
    extern "graven_tool" fn refuse(p: [*]const u8, l: usize) void;
    extern "graven_tool" fn choose(p: [*]const u8, l: usize) i32;
    extern "graven_tool" fn remember(p: [*]const u8, l: usize) void;
};

const Point = struct { x: f64, y: f64 };

/// What it is given (`x-graven-ask`: "place").
const Given = struct {
    memory: []const u8 = "",
    place: struct {
        panel: ?struct { id: std.json.Value, index: u32, at: Point, face: std.json.Value },
    },
};

/// The holes being made: the sketch whose points they are at.
const Holes = struct { sketch: std.json.Value };

var memory: [256 * 1024]u8 = undefined;
var fba: std.heap.FixedBufferAllocator = .init(&memory);
const a = fba.allocator();

export fn op_input(len: usize) ?[*]u8 {
    return (a.alloc(u8, len) catch return null).ptr;
}

export fn op_run(len: usize) i32 {
    // (`op_input`'s was the first allocation.)
    make(memory[0..len]) catch |e| {
        const why = switch (e) {
            error.NoPanel => "Holes: click on a panel (a shape is made one with P). ",
            error.Taken => "There is a hole there already. ",
            else => "The hole was not made. ",
        };
        graven.refuse(why.ptr, why.len);
    };
    return 0;
}

fn make(text: []const u8) !void {
    const given = try std.json.parseFromSliceLeaky(Given, a, text, .{ .ignore_unknown_fields = true });
    const panel = given.place.panel orelse return error.NoPanel;

    // More of the holes being made.
    if (std.json.parseFromSliceLeaky(Holes, a, given.memory, .{ .allocate = .alloc_always })) |holes| {
        const layer = try ask(?struct { panel: u32, layer: u32 }, "holeLayer", holes.sketch);
        if (layer) |l| if (l.panel == panel.index) {
            for (try ask([]const Point, "holePlaces", holes.sketch)) |p|
                if (std.math.hypot(p.x - panel.at.x, p.y - panel.at.y) < 1e-3) return error.Taken;
            const sketch = (try ask(?u32, "sketchIndex", holes.sketch)).?;
            _ = try do(void, "editSketch", .{ sketch, .{ .point = .{ .at = panel.at } } });
            return chosen(panel.index, holes.sketch);
        };
    } else |_| {}

    const sketch = try do(u32, "newSketch", .{});
    try do(void, "setSketchSupport", .{ sketch, .{ .panel = panel.id, .face = panel.face } });
    // The panel's outline, to place them against.
    try do(void, "drawSupport", .{sketch});
    try do(void, "editSketch", .{ sketch, .{ .point = .{ .at = panel.at } } });
    const id = (try ask(?std.json.Value, "sketchId", sketch)).?;
    try do(void, "addFabLayer", .{ panel.index, .{
        .name = "Hole1",
        .source = .{ .holes = .{ .sketch = id } },
        .on = panel.face,
        .op = .{ .subtract = struct {}{} },
    } });
    chosen(panel.index, id);
}

/// The holes are what is chosen after, and what the next click adds to.
fn chosen(panel: u32, sketch: std.json.Value) void {
    const what = json(.{ .holes = .{ .panel = panel, .sketch = sketch } }) catch return;
    _ = graven.choose(what.ptr, what.len);
    const keep = json(Holes{ .sketch = sketch }) catch return;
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
