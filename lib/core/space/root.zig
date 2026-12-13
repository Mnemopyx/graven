//! Logical spaces: the model (`model.zig`) and its actions (`action.zig`).

pub const model = @import("model.zig");
pub const action = @import("action.zig");
pub const Spaces = model.Spaces;
pub const Actions = action.Actions;

test {
    _ = model;
    _ = action;
}
