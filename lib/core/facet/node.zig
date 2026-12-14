//! A structured facet: a tree of named nodes with typed attributes, an
//! ordered list of children and text, attached to an object (Mnemopyx,
//! 2026-12-14: what is in facets "needs to have the flexibility of XML for
//! properties, but it doesn't have to be XML"). Its first use: what an
//! imported file holds that Graven does not yet handle (conditional
//! formats, validations, links, comments, filters, print setup, tables),
//! kept on the sheet so export writes it back.
//!
//! Core knows nothing of what the names mean. What it does know is
//! references: an attribute may name cells by the IDs of their rows and
//! columns (`Area`), so one generic pass keeps every facet in step with
//! rows and columns inserted, removed and moved, whatever the facet is.
//!
//! The tree is a flat list in document order, each node's `depth` one
//! more than its parent's (no pointers, so it is plain data: the file
//! format writes it by reflection and an edit's inverse copies it whole).
//! An attribute may repeat (a list of ranges is several `area`s of one
//! name).

const std = @import("std");
const Id = @import("../id.zig").Id;

pub const Node = struct {
    depth: u16 = 0,
    name: []const u8,
    attrs: []const Attr = &.{},
    text: []const u8 = "",

    /// Its first attribute named `name`.
    pub fn get(n: Node, name: []const u8) ?Value {
        for (n.attrs) |at| if (std.mem.eql(u8, at.name, name)) return at.value;
        return null;
    }
};

pub const Attr = struct { name: []const u8, value: Value };

pub const Value = union(enum) {
    text: []const u8,
    number: f64,
    flag: bool,
    /// Cells by position (0-based; `rows` or `cols` 0: to the end), as a
    /// file gives them; an object turns them into `area` once its rows
    /// and columns have IDs, and keeps them so only past those.
    place: Place,
    /// Cells by the IDs of their rows and columns: `a` the first corner
    /// (row, column), `b` the last; `.none` rows: whole columns, `.none`
    /// columns: whole rows.
    area: Area,
};

pub const Place = struct { row: u32 = 0, col: u32 = 0, rows: u32 = 0, cols: u32 = 0 };

pub const Area = struct {
    a: [2]Id = .{ .none, .none },
    b: [2]Id = .{ .none, .none },
};

/// The children of the node at `i` in `nodes`: the indices after it, up to
/// the next node no deeper than it.
pub fn end(nodes: []const Node, i: usize) usize {
    var j = i + 1;
    while (j < nodes.len and nodes[j].depth > nodes[i].depth) j += 1;
    return j;
}

test "facet nodes: children end at the next node no deeper" {
    const nodes = [_]Node{
        .{ .name = "conditionalFormatting", .attrs = &.{.{ .name = "sqref", .value = .{ .place = .{ .row = 1, .col = 1, .rows = 3, .cols = 1 } } }} },
        .{ .depth = 1, .name = "cfRule", .attrs = &.{.{ .name = "type", .value = .{ .text = "cellIs" } }} },
        .{ .depth = 2, .name = "formula", .text = "5" },
        .{ .name = "hyperlinks" },
    };
    try std.testing.expectEqual(@as(usize, 3), end(&nodes, 0));
    try std.testing.expectEqual(@as(usize, 3), end(&nodes, 1));
    try std.testing.expectEqualStrings("cellIs", nodes[1].get("type").?.text);
}
