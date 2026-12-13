//! Tables of values attached by ID: the model (`model.zig`) and its
//! actions (`action.zig`).

pub const model = @import("model.zig");
pub const action = @import("action.zig");
pub const Table = model.Table;
pub const Actions = action.Actions;

test {
    _ = model;
    _ = action;
}
