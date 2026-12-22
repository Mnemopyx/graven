//! AssemblyScript's syntax, read in Zig: the parser of asc, the AssemblyScript
//! compiler, ported (README.md). It depends on nothing else of Graven.
pub const trivia = @import("trivia.zig");
pub const diagnostics = @import("diagnostics.zig");
pub const Problem = diagnostics.Problem;
pub const Problems = diagnostics.Problems;
const token = @import("token.zig");
pub const Token = token.Token;
pub const Kind = token.Kind;
pub const Place = token.Place;
pub const Lexer = @import("lexer.zig").Lexer;

test {
    _ = @import("lexer.zig");
}
