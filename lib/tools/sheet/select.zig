//! Cells chosen by a drag, from the one pressed; and pointed at the same
//! way while a formula is typed.

const sheet = @import("root.zig");

const next = sheet.asks(&.{
    .{ .kind = .cell, .ask = "" },
    .{ .kind = .cell, .ask = "Let go on the last cell. " },
});
const example = [_]sheet.Answer{ .{ .at = .{ .x = 5, .y = 5 }, .cell = .{ 1, 1 } }, .{ .at = .{ .x = 90, .y = 30 }, .cell = .{ 3, 2 } } };

pub const tool: sheet.Tool = .{ .name = "select", .next = next, .make = make, .after = .leave, .held = true, .only_chooses = true, .example = &example };
pub const point: sheet.Tool = .{ .name = "point", .next = next, .make = make, .after = .leave, .held = true, .only_chooses = true, .example = &example };

fn make(m: *sheet.Maker, c: sheet.Answers) sheet.Maker.Error!void {
    const from = c[0].cell;
    const to = c[1].cell;
    m.choose = .{ .row = from[0], .col = from[1], .anchor = if (from[0] == to[0] and from[1] == to[1]) null else to };
}
