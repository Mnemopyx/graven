//! What lies between two tokens: white space and comments, in order. Asked
//! for by range, not stored, since the source holds it.

const std = @import("std");
const unicode = @import("unicode.zig");

pub const Trivia = struct {
    kind: Kind,
    start: u32,
    end: u32,

    pub const Kind = enum {
        white_space,
        /// `// …`, without its line break.
        line_comment,
        /// `/// …`: a directive in TypeScript.
        triple_comment,
        block_comment,
        byte_order_mark,
        /// `#! …` on the first line.
        shebang,
        /// Not white space or a comment. Never in the text between two
        /// tokens as the lexer gives them.
        other,
    };

    pub fn slice(trivia: Trivia, source: []const u8) []const u8 {
        return source[trivia.start..trivia.end];
    }
};

/// Reads the trivia in `source[pos..end]`.
pub const Iterator = struct {
    source: []const u8,
    pos: u32,
    end: u32,

    pub fn next(it: *Iterator) ?Trivia {
        if (it.pos >= it.end) return null;
        const start = it.pos;
        const rest = it.source[start..it.end];
        const kind: Trivia.Kind, const len: usize = blk: {
            if (start == 0 and std.mem.startsWith(u8, rest, "\u{FEFF}")) break :blk .{ .byte_order_mark, 3 };
            if (std.mem.startsWith(u8, rest, "#!") and (start == 0 or
                (start == 3 and std.mem.startsWith(u8, it.source, "\u{FEFF}")))) break :blk .{ .shebang, line(rest) };
            if (std.mem.startsWith(u8, rest, "///")) break :blk .{ .triple_comment, line(rest) };
            if (std.mem.startsWith(u8, rest, "//")) break :blk .{ .line_comment, line(rest) };
            if (std.mem.startsWith(u8, rest, "/*")) {
                const close = std.mem.indexOfPos(u8, rest, 2, "*/");
                break :blk .{ .block_comment, if (close) |at| at + 2 else rest.len };
            }
            var n: usize = 0;
            while (n < rest.len) {
                const size = std.unicode.utf8ByteSequenceLength(rest[n]) catch break;
                if (n + size > rest.len) break;
                const c = std.unicode.utf8Decode(rest[n..][0..size]) catch break;
                if (!unicode.isWhiteSpace(c) and c != '\n' and c != '\r') break;
                if (start == 0 and n == 0 and c == 0xFEFF) break;
                n += size;
            }
            if (n > 0) break :blk .{ .white_space, n };
            break :blk .{ .other, 1 };
        };
        it.pos += @intCast(len);
        return .{ .kind = kind, .start = start, .end = it.pos };
    }

    fn line(text: []const u8) usize {
        return std.mem.indexOfScalar(u8, text, '\n') orelse text.len;
    }
};
