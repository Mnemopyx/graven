# AssemblyScript syntax

`graven_assemblyscript`: AssemblyScript's syntax read in Zig, ported from asc 0.28.21 (Mnemopyx, 2026-12-22: asc's source is authoritative for parsing). Syntax only: types are worked out and Wasm is made by Castle (`../castle`), so far for functions on numbers, and extensions still build with asc. It depends on nothing else of Graven.

Its first use is a language server, so all input is kept (Mnemopyx, 2026-12-22): the tokens and the trivia between them put the source together again byte for byte, broken code included.

| File | Holds |
|---|---|
| `lexer.zig` | `Lexer`, the lexing context: a small value; `next(place, problems)` returns one whole token |
| `token.zig` | `Token`, `Kind`, and `Place` (what the parser says about where it is: `/`, `>` and keywords depend on it) |
| `parser.zig` | `parse(gpa, source, options)`: a file, one statement or one expression; asc's functions one for one |
| `ast.zig`, `tree.zig` | the nodes, as asc's; `Tree`, with every token and problem and whether the source ended too soon |
| `lines.zig` | `Lines`: statements out of text that comes a line at a time |
| `dump.zig` | a tree as text, to compare |
| `testdata/` | asc's parser tests with asc's own trees, and `asc-trees.mjs`, which writes those |
| `trivia.zig` | white space and comments between two tokens |
| `diagnostics.zig` | asc's problem numbers and texts |
| `unicode.zig` | identifier characters (Unicode 17) |

## A line at a time

For a prompt (Mnemopyx, 2026-12-22). `Lines.add` takes a line; `Lines.next` then gives each statement completed, `unfinished` when one goes on over the line's end, or `nothing`. The parser decides which, as only the grammar tells. Under it, a `Lexer` with `lines` set returns at the end of each line too (`.end_of_line`); the parser itself reads without it.

- A statement is complete at the first line end where it can end. So an `else`, or a line starting with `.` or an operator, belongs to the statement before only when both are added together (as pasted text is).
- A statement with a mistake in it is complete at once, with its problems.
- The open statement is read again from its start with each line, at about 20 MB a second: nothing to notice at a prompt, but slow for whole files of long classes. Use `parse` for those.

## Checked against asc

2026-12-22, over 468 files (asc's library, tests and own sources, and Graven's SDK) and damaged pieces of them:

- **Tokens** (kind, range, value, problems): the files are the same, and all but 3 of 78,000 pieces.
- **Trees and problems:** the files are the same, and all but 70 of 23,488 pieces. The rest have a damaged regular expression, template or surrogate escape in them.
- Every text is put together again byte for byte from its tree.
- **Lines:** of 707 correct texts under 12 KB, 701 fed line by line give the statements `parse` does; the 6 others go on where they could have ended.

Known differences: problems may come in another order; an unterminated string is reported from its quote (asc: from its last escape); what is reported at the end of the source is at its end (asc: at the last space or token); asc reads UTF-16 and can stop halfway through a character past U+FFFF; a regular expression ends at its line's end also after an error; nesting stops at 500 deep.

asc's oddities are kept and marked `asc:` in the code. Among them, `/\\/` is an unterminated regular expression, and `/=` is an operator also where a regular expression could start.

To write asc's trees again: `node testdata/asc-trees.mjs <assemblyscript package> testdata/asc/*.ts`.
