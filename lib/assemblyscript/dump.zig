//! A tree as text, one node to a line, to compare with asc's
//! (`testdata/asc-trees.mjs` writes the same from asc's own tree).
//!
//!     (tag start end field …)
//!
//! Fields come in `ast.Node.Data`'s order: `-` for null, `[…]` for a list,
//! `"…"` for text, a number for an integer, flags or an enum's place, a
//! float's bits after `f`. `invalid` nodes are left out: asc has none.

const std = @import("std");
const ast = @import("ast.zig");
const Kind = @import("token.zig").Kind;
const Node = ast.Node;
const Writer = std.Io.Writer;

pub fn write(node: *const Node, w: *Writer) Writer.Error!void {
    try writeNode(node, w, 0);
    try w.writeByte('\n');
}

fn writeNode(node: *const Node, w: *Writer, depth: usize) Writer.Error!void {
    if (depth > 0) {
        try w.writeByte('\n');
        try w.splatByteAll(' ', depth);
    }
    try w.print("({t} {d} {d}", .{ node.data, node.range.start, node.range.end });
    switch (node.data) {
        inline else => |data| if (@TypeOf(data) != void) {
            if (@typeInfo(@TypeOf(data)) == .@"struct") {
                inline for (comptime std.meta.fieldNames(@TypeOf(data))) |name| {
                    try w.writeByte(' ');
                    try writeValue(@field(data, name), w, depth);
                }
            } else {
                try w.writeByte(' ');
                try writeValue(data, w, depth);
            }
        },
    }
    try w.writeByte(')');
}

fn writeValue(value: anytype, w: *Writer, depth: usize) Writer.Error!void {
    const T = @TypeOf(value);
    if (T == *Node) return writeNode(value, w, depth + 1);
    if (T == []const u8) return writeText(value, w);
    if (T == ast.Flags) return w.print("{d}", .{@as(u32, @bitCast(value))});
    if (T == Kind) return w.writeAll(@tagName(value));
    switch (@typeInfo(T)) {
        .optional => if (value) |inner| try writeValue(inner, w, depth) else try w.writeByte('-'),
        .pointer => {
            try w.writeByte('[');
            for (value) |item| {
                if (@TypeOf(item) == *Node) if (item.data == .invalid) continue;
                if (@TypeOf(item) != *Node) try w.writeByte(' ');
                try writeValue(item, w, depth);
            }
            try w.writeByte(']');
        },
        .bool => try w.print("{d}", .{@intFromBool(value)}),
        .int => try w.print("{d}", .{value}),
        .float => try w.print("f{x}", .{@as(u64, @bitCast(value))}),
        .@"enum" => try w.print("{d}", .{@backingInt(value)}),
        else => comptime unreachable,
    }
}

fn writeText(text: []const u8, w: *Writer) Writer.Error!void {
    try w.writeByte('"');
    for (text) |c| switch (c) {
        '"', '\\' => try w.print("\\{c}", .{c}),
        0...31, 127...255 => try w.print("\\x{x:0>2}", .{c}),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}
