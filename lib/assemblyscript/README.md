# AssemblyScript syntax

`graven_assemblyscript`: AssemblyScript's syntax read in Zig, ported from asc 0.28.21 (Mnemopyx, 2026-12-22: asc's source is authoritative for parsing). Syntax only: no types are resolved and no Wasm is made, and extensions still build with asc. It depends on nothing else of Graven.

Its first use is a language server, so all input is kept (Mnemopyx, 2026-12-22): the tokens and the trivia between them put the source together again byte for byte, broken code included. The tree for compiling is a separate design.

| File | Holds |
|---|---|
| `lexer.zig` | `Lexer`, the lexing context: a small value; `next(place, problems)` returns one whole token |
| `token.zig` | `Token`, `Kind`, and `Place` (what the parser says about where it is: `/`, `>` and keywords depend on it) |
| `trivia.zig` | white space and comments between two tokens |
| `diagnostics.zig` | asc's problem numbers and texts |
| `unicode.zig` | identifier characters (Unicode 17) |

**Status:** the lexer is built; the parser and its tree are next.

**Checked against asc** (2026-12-22): token by token (kind, range, value, problems) over 468 files (asc's library, tests and own sources, and Graven's SDK) and 78,000 damaged pieces of them. Three damaged pieces differ: asc reads UTF-16 and can stop halfway through a character past U+FFFF. An unterminated string is reported from its quote; asc reports it from its last escape.

asc's oddities are kept and marked `asc:` in the code. Among them, `/\\/` is an unterminated regular expression, and `/=` is an operator also where a regular expression could start.
