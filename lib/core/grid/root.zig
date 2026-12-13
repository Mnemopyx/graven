//! Logical grids: the model (`model.zig`) and its actions (`action.zig`).

pub const model = @import("model.zig");
pub const action = @import("action.zig");
pub const Grid = model.Grid;
pub const Actions = action.Actions;
pub const Cell = model.Cell;
pub const Pos = model.Pos;
pub const Box = model.Box;
pub const Range = model.Range;
pub const Axis = model.Axis;

test {
    _ = model;
    _ = action;
}
