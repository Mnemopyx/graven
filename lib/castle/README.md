# Castle

`graven_castle`: AssemblyScript in, Wasm out (Mnemopyx, 2026-12-24). Design: https://claude.ai/artifact/MS5YoSxon1JS72eZUNxmtL. It imports nothing of Graven but the parser (`../assemblyscript`). Graven's formulas use its back half: they come as a tree of their own (`tree.zig`), which is Graven's business and separate from what follows.

`compile(gpa, source)` gives the module, or the problems; with either, the source's tree and notes of what its names stand for and what types its expressions have.

| File | Holds |
|---|---|
| `compile.zig` | `compile`: parse, convert, write |
| `convert.zig` | the parser's tree to the Wasm-shaped one, in one pass, asc's functions one for one: types, names, asc's rules and problems |
| `types.zig` | the types, and which goes where |
| `flow.zig` | what is known at a place in a function: does it go on, what is assigned, what may have bits above a small type |
| `fold.zig` | values known when compiling |
| `ir.zig`, `wasm.zig` | the Wasm-shaped tree, and it written as a module |

## So far

Functions on numbers: parameters (with initializers, left out by callers in the module or outside), locals, module variables, arithmetic, comparisons, logic, casts, `if`, loops, `switch`, `export`, type aliases. As with asc, a function nothing exports or calls is not looked at.

Everything else is a "Not implemented" problem at its place: classes, strings, arrays, imports, generics, function values, asc's library (`Math` too), `**`, and `%` of floats. asc's warnings are not given.

## Checked against asc

`zig build castle-asc -- <a built assemblyscript package> [programs] [seed]` compiles the same programs with both, and compares problems (number, place, text) and what every exported function returns for many arguments. 2026-12-24, asc 0.28.21: the cases of `bench/castle-asc/cases.txt` and some 1,500 random programs agree, but for what follows.

Where asc gives wrong values and Castle does not (`wamr_test.zig` holds each):

- What a small integer may hold above its type is not followed through `break` and `continue`: `let x: u8 = 1; while (true) { x += 255; if (a) break; x = 0; … } return x;` returns 256.
- Nor through every `return`: only the last counts, so a `u8` function may give its caller 256.
- Nor when the right operand assigns to the left: `x / (x = 2)`.
- `x & -2` counts as fitting any small type: `<u8>(x & -2)` may be negative.
- After a `switch` whose case has a conditional `break` before a `return` or `continue`, the statements that follow are left out.

And where it refuses or misreads what is right:

- `18446744073709551615` as a float is -1.
- `<i32>f(a);` as a statement is an error when `f` has a parameter left out whose initializer is no literal.

Problems name things as the source does (asc: by file and function, `m/f~x`), and a type alias of itself is said to be that.
