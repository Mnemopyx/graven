//! The sketch tools' examples are of: geometry 3 a level line, (0, 10) to
//! (40, 10), dimensioned; 4 an upright one through it, (20, 0) to (20, 30);
//! 5 a short one beside it, (5, 20) to (12, 20); 6 a circle about (85, 10);
//! from 7 on a square, an object, about (200, 200).

const std = @import("std");
const layout = @import("graven_layout");
const Model = layout.model.Model;

pub fn document(gpa: std.mem.Allocator, h: *layout.history.History) !Model {
    var m: Model = .init(gpa);
    errdefer m.deinit();
    m.has_sheet = false;
    try h.reset(&m);
    const i = try h.do(&m, .addSketchSpace, .{"Sketch1"});
    for ([_]layout.model.SketchEdit{
        .{ .segment = .{ .a = .{ .x = 0, .y = 10 }, .b = .{ .x = 40, .y = 10 } } },
        .{ .segment = .{ .a = .{ .x = 20, .y = 0 }, .b = .{ .x = 20, .y = 30 } } },
        .{ .segment = .{ .a = .{ .x = 5, .y = 20 }, .b = .{ .x = 12, .y = 20 } } },
        .{ .circle = .{ .c = .{ .x = 85, .y = 10 }, .r = 8 } },
        .{ .polygon = .{ .c = .{ .x = 200, .y = 200 }, .corner = .{ .x = 210, .y = 210 }, .sides = 4 } },
        .{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = 3, .role = .start }, .b = .{ .geom = 3, .role = .end }, .value = 40 } } } },
    }) |e| _ = try h.do(&m, .editSketch, .{ i, e });
    return m;
}
