//! AssemblyScript's syntax, read in Zig: the parser of asc, the AssemblyScript
//! compiler, ported (README.md). It depends on nothing else of Graven.
//!
//!     var tree = try assemblyscript.parse(gpa, source, .{});
//!     defer tree.deinit();
//!
//! `Lines` reads statements from text that comes a line at a time.

pub const ast = @import("ast.zig");
pub const diagnostics = @import("diagnostics.zig");
pub const dump = @import("dump.zig");
pub const trivia = @import("trivia.zig");
const parser = @import("parser.zig");
const token = @import("token.zig");

pub const Kind = token.Kind;
pub const Lexer = @import("lexer.zig").Lexer;
pub const Lines = @import("lines.zig").Lines;
pub const Node = ast.Node;
pub const Options = parser.Options;
pub const Place = token.Place;
pub const Problem = diagnostics.Problem;
pub const Problems = diagnostics.Problems;
pub const Token = token.Token;
pub const Tree = @import("tree.zig").Tree;
pub const parse = parser.parse;

test {
    _ = @import("lexer_test.zig");
    _ = @import("parser_test.zig");
}
