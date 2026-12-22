//! What parsing gives: the tree, every token, and the problems.

const std = @import("std");
const ast = @import("ast.zig");
const trivia = @import("trivia.zig");
const Token = @import("token.zig").Token;
const Problem = @import("diagnostics.zig").Problem;

pub const Tree = struct {
    /// The caller's; names in the tree are slices of it.
    source: []const u8,
    root: *ast.Node,
    /// All of them, in order, invalid characters too. With the trivia
    /// between them (`triviaBefore`) they are the source, byte for byte.
    tokens: []const Token,
    /// In the order found.
    problems: []const Problem,
    /// The source ended too soon: nothing was wrong until its end, and more
    /// text could complete it.
    unfinished: bool,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(tree: *Tree) void {
        tree.arena.deinit();
    }

    /// The tokens within a range, as of a node.
    pub fn tokensIn(tree: *const Tree, range: ast.Range) []const Token {
        const from = tree.firstFrom(range.start);
        var to = from;
        while (to < tree.tokens.len and tree.tokens[to].end <= range.end) to += 1;
        return tree.tokens[from..to];
    }

    /// The index of the first token that starts at `position` or after it.
    pub fn firstFrom(tree: *const Tree, position: u32) usize {
        return std.sort.lowerBound(Token, tree.tokens, position, struct {
            fn order(at: u32, token: Token) std.math.Order {
                return std.math.order(at, token.start);
            }
        }.order);
    }

    /// The white space and comments before a token; those at the end of the
    /// source for `tokens.len`.
    pub fn triviaBefore(tree: *const Tree, index: usize) trivia.Iterator {
        return .{
            .source = tree.source,
            .pos = if (index == 0) 0 else tree.tokens[index - 1].end,
            .end = if (index < tree.tokens.len) tree.tokens[index].start else @intCast(tree.source.len),
        };
    }
};
