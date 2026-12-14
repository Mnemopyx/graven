//! Model facets, values attached by ID: the model (`model.zig`) and its
//! actions (`action.zig`).

pub const model = @import("model.zig");
pub const action = @import("action.zig");
/// Structured facets: trees of named nodes, cells named by track IDs.
pub const node = @import("node.zig");
pub const Node = node.Node;
pub const Facet = model.Facet;
pub const Actions = action.Actions;

test {
    _ = model;
    _ = action;
    _ = node;
}
