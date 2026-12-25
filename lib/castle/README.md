# Castle

`graven_castle`: AssemblyScript in, Wasm out (Mnemopyx, 2026-12-24). Design: https://claude.ai/artifact/MS5YoSxon1JS72eZUNxmtL. It imports nothing of Graven but the parser (`../assemblyscript`). Graven's formulas use its back half: they come as a tree of their own (`tree.zig`), which is Graven's business and separate from what follows.

`compile(gpa, source, options)` gives the module, or the problems; with either, the trees of the files read and notes of what its names stand for and what types its expressions have.

| File | Holds |
|---|---|
| `compile.zig` | `compile`: parse, convert, write |
| `program.zig` | the files, by way of the `Reader` that `options` names, and what each declares, imports and exports |
| `std/` | the part of asc's own library that is used, unchanged ([NOTICE](std/NOTICE.md)) |
| `builtins.zig` | what asc's compiler does itself: `clz`, `load`, `memory.fill` … |
| `convert.zig` | the parser's tree to the Wasm-shaped one, in one pass, asc's functions one for one: types, names, asc's rules and problems |
| `types.zig` | the types, and which goes where |
| `flow.zig` | what is known at a place in a function: does it go on, what is assigned, what may have bits above a small type |
| `fold.zig` | values known when compiling |
| `ir.zig`, `wasm.zig` | the Wasm-shaped tree, and it written as a module |

## So far

Functions on numbers: parameters (with initializers, left out by callers in the module or outside), locals, module variables, arithmetic, comparisons, logic, casts, `if`, loops, `switch`, type aliases. As with asc, a function nothing exports or calls is not looked at.

- **Several files:** `import` and `export` in all their forms, one module made of them. The host hands over their text (`Reader`); paths are looked up as asc does.
- **Namespaces**, and `@inline`, `@lazy`, `@global`.
- **The host's functions and variables:** `declare function log(x: f64): void`, from the module named after the file, or as `@external("module", "name")` says. The module exports its `memory`, as asc's do.
- **`Math`, `Mathf`, `**`, and `%` of floats:** asc's own code, compiled from its library where a program uses it, so the results are asc's to the last bit. `Math.random` asks the host for a seed (`env.seed`), and `JSMath` is the host's.
- **Built-in functions on numbers and memory:** `sizeof`, `isInteger`, `clz`, `select`, `reinterpret`, `load`, `store`, `memory.size`, `grow`, `copy`, `fill`, `data` and the like, and `i32.load8_u` and the like.

Everything else is a "Not implemented" problem at its place: classes, enums, strings, arrays, generics, function values, the rest of asc's library, and `assert` with something to say (`no_assert` leaves assertions out). asc's warnings are not given.

## The same as asc, mistakes included

asc is the one main AssemblyScript compiler, so what it does is what is right: Castle starts out bug-for-bug compatible (Mnemopyx, 2026-12-24). Where asc looks wrong, copy it; do not correct it. Some of what is copied:

- What a small integer may hold above its type is not followed through `break` and `continue`: `let x: u8 = 1; while (true) { x += 255; if (a) break; x = 0; … } return x;` returns 256. Nor through every `return` (only the last counts), nor when the right operand assigns to the left (`x / (x = 2)`); and `x & -2` counts as fitting any small type.
- After a `switch` whose case has a conditional `break` before a `return` or `continue`, the statements that follow are left out. If that leaves a function with the `switch` alone and it wants a value, the function traps.
- `18446744073709551615` as a float is -1.
- `<i32>f(a);` as a statement is an error when `f` has a parameter left out whose initializer is no literal.
- After an operand of `&&`, `||` or `?:` that does not go with the other, a `return` further on is not seen: a second problem says the function must return a value.
- A condition is worked out when compiling only up to 50 deep.

## Checked against asc

`zig build castle-asc -- <a built assemblyscript package> [programs] [seed]` compiles the same programs with both, and compares problems (number, place, text) and what every exported function returns for many arguments. It gives both modules the same host and compares what they call there, and what they leave in memory. 2026-12-25, asc 0.28.21: the 533 cases of `bench/castle-asc/cases.txt`, every function of `Math` and `Mathf` over thousands of values, and 2,000 random programs, some in two files, agree. What still differs:

- Where asc makes a module and then refuses it itself ("validate error": a `switch` as above with statements before it), Castle gives a module.
- Problems name things as the source does (asc: by file and function, `m/f~x`; and so a mistake in a function inlined twice is told twice).
- A type used as a value is one problem; asc gives two.
