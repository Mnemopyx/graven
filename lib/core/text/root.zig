//! Core text: strings attached by ID: the model (`model.zig`) and its
//! actions (`action.zig`).

pub const model = @import("model.zig");
pub const action = @import("action.zig");
pub const Texts = model.Texts;

test {
    _ = model;
    _ = action;
}
