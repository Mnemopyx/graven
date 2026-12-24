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

## The same as asc, mistakes included

asc is the one main AssemblyScript compiler, so what it does is what is right: Castle starts out bug-for-bug compatible (Mnemopyx, 2026-12-24). Where asc looks wrong, copy it; do not correct it. Some of what is copied:

- What a small integer may hold above its type is not followed through `break` and `continue`: `let x: u8 = 1; while (true) { x += 255; if (a) break; x = 0; … } return x;` returns 256. Nor through every `return` (only the last counts), nor when the right operand assigns to the left (`x / (x = 2)`); and `x & -2` counts as fitting any small type.
- After a `switch` whose case has a conditional `break` before a `return` or `continue`, the statements that follow are left out. If that leaves a function with the `switch` alone and it wants a value, the function traps.
- `18446744073709551615` as a float is -1.
- `<i32>f(a);` as a statement is an error when `f` has a parameter left out whose initializer is no literal.
- After an operand of `&&`, `||` or `?:` that does not go with the other, a `return` further on is not seen: a second problem says the function must return a value.
- A condition is worked out when compiling only up to 50 deep.

## Checked against asc

`zig build castle-asc -- <a built assemblyscript package> [programs] [seed]` compiles the same programs with both, and compares problems (number, place, text) and what every exported function returns for many arguments. 2026-12-24, asc 0.28.21: the cases of `bench/castle-asc/cases.txt` and 3,200 random programs agree. What still differs:

- Where asc makes a module and then refuses it itself ("validate error": a `switch` as above with statements before it), Castle gives a module.
- Problems name things as the source does (asc: by file and function, `m/f~x`).
- A type used as a value is one problem; asc gives two.
