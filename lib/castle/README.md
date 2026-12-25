# Castle

`graven_castle`: AssemblyScript in, Wasm out (Mnemopyx, 2026-12-24). Design: https://claude.ai/artifact/MS5YoSxon1JS72eZUNxmtL. It imports nothing of Graven but the parser (`../assemblyscript`). Graven's formulas use its back half: they come as a tree of their own (`tree.zig`), which is Graven's business and separate from what follows.

`compile(gpa, source, options)` gives the module, or the problems; with either, the trees of the files read and notes of what its names stand for and what types its expressions have.

| File | Holds |
|---|---|
| `compile.zig` | `compile`: parse, convert, write |
| `program.zig` | the files, by way of the `Reader` that `options` names, and what each declares, imports and exports |
| `resolve.zig` | asc's resolver: what a name or an expression stands for, and of what type; classes and functions made for given type arguments |
| `class.zig` | a class made so: its fields' places, methods, operators, what it extends and implements |
| `std/` | asc's own library, unchanged ([NOTICE](std/NOTICE.md)) |
| `builtins.zig` | what asc's compiler does itself: `clz`, `load`, `memory.fill` … |
| `convert.zig` | the parser's tree to the Wasm-shaped one, in one pass, asc's functions one for one: types, names, asc's rules and problems |
| `objects.zig` | classes, strings and arrays as they lie in memory: constructors, literals, templates, functions as values, which method answers |
| `stack.zig` | the stack in memory where the collector finds what functions hold |
| `session.zig`, `show.zig` | a program written a statement at a time, and values as text |
| `prompt.zig` | the same run by WAMR (in `graven_castle_wamr`) |
| `types.zig` | the types, and which goes where |
| `flow.zig` | what is known at a place in a function: does it go on, what is assigned, what may have bits above a small type |
| `fold.zig` | values known when compiling |
| `optimize.zig` | with `Options.optimize`: the same program, faster and smaller |
| `ir.zig`, `wasm.zig` | the Wasm-shaped tree, and it written as a module |

## Optimized

`Options.optimize` (`-O` at the command line; Graven's extensions are built with it) puts small functions, and larger ones called from one place, in where they are called, then takes out what is known, never used or never reached. It is for WAMR's Fast JIT, which does none of that; loops are left as they are. The module does what it did, the memory it leaves included: `castle-asc` runs every program both ways.

On the seven small programs of the trial of 2026-12-22, in WAMR's Fast JIT (2026-12-25), it is as fast as asc's `-O`: 1.0 to about 4.5 times as fast as without. Their module is 16.8 KB (20.3 without, asc's 14.9).

## So far

The language as asc has it, but for what is listed below. As with asc, a function nothing exports or calls is not looked at.

- **Classes:** fields, constructors, accessors, `static`, operators, inheritance, `abstract`, interfaces, `instanceof`, casts, `@unmanaged`, object literals.
- **Generics:** functions, classes, type aliases, with their arguments given or found from the call.
- **Enums**, with their names as strings.
- **Functions as values**, without closures (asc has none).
- **asc's library:** `String`, templates, `Array`, `StaticArray`, `Map`, `Set`, typed arrays, `ArrayBuffer`, `DataView`, `Date`, `console`, `Error`, `process` and the rest. It is asc's own code, compiled where a program uses it.
- **`throw` and `assert`** stop the program by way of `env.abort(message, file, line, column)`, as with asc.

- **Several files:** `import` and `export` in all their forms, one module made of them. The host hands over their text (`Reader`); paths are looked up as asc does.
- **Namespaces**, and `@inline`, `@lazy`, `@global`.
- **The host's functions and variables:** `declare function log(x: f64): void`, from the module named after the file, or as `@external("module", "name")` says. The module exports its `memory`, as asc's do.
- **Names that stand for something else** (`Options.uses`, asc's `--use`): `abort=graven/graven_abort` has a program tell a function of its own what went wrong.
- **`Math`, `Mathf`, `**`, and `%` of floats:** asc's own code, compiled from its library where a program uses it, so the results are asc's to the last bit. `Math.random` asks the host for a seed (`env.seed`), and `JSMath` is the host's.
- **Built-in functions on numbers and memory:** `sizeof`, `isInteger`, `clz`, `select`, `reinterpret`, `load`, `store`, `memory.size`, `grow`, `copy`, `fill`, `data` and the like, and `i32.load8_u` and the like.

Objects are where asc puts them, headers, type numbers and all, so what reads a module's memory (asc's loader, `__rtti_base`) can read these.

**Memory** is looked after by one of asc's own runtimes (`Options.runtime`):

- `incremental`, the usual one: objects nothing points to are freed, a little at a time as the program makes others. What a function holds is on a stack of 32 KB in memory (`stack.zig`); a program that calls too deep for it stops with "stack overflow".
- `minimal`: the same, but only when `__collect()` is called, and then what a running function holds is freed too unless it is `__pin`ned.
- `stub`: nothing is freed.

A host that makes objects or keeps them needs `Options.export_runtime`: `__new`, `__pin`, `__unpin`, `__collect` and `__rtti_base` are exported.

"Not implemented" at its place: SIMD (`v128`), threads (`atomic`), references of the host's (`externref`). asc's warnings are not given.

## At a prompt

`zig build castle` makes `castle`, which asks for AssemblyScript and runs each statement when its last line is there (`apps/castle`; a program uses `Prompt` of `graven_castle_wamr`):

```
> let a = [1, 2]
> function add(n: i32): i32[] {
…   a.push(n); return a;
… }
> add(3)
[1, 2, 3]
```

There is no interpreter of AssemblyScript: `Session` compiles each statement to a small module of its own, with copies of the earlier functions it uses. Variables are at places in memory, not Wasm globals, in the one memory that all the modules share, with all objects in it, collector's state included. WAMR shares it as between threads: its build has `WASM_ENABLE_SHARED_MEMORY`, each module declares its memory shared, and is made ready by a function that is WAMR's own, not in its API (`wasm_runtime_instantiate_internal`, 2.4.6: look again when its version changes), with the module that has the memory (`Session.memory`) as parent. WAMR leaves such a module's data unwritten, so `Prompt` writes it. A small statement takes about 2 ms in a release build (2026-12-25), however much is in memory.

- **A line** is edited with linenoise's keys, as Graven's text is, and Up brings back the lines before, also of earlier runs (`../line`; `castle --help` lists the keys). Each line of a longer statement is one of its own there. Ctrl+C gives up what is typed and the statement that is open.
- **A value** is written as text, without the program's `toString`: `P { x: 3.0 }`.
- **A name declared again** hides the earlier one, namespaces too (they are not merged). Functions called from then on see the new one; one held as a value (`let f = sum`), and objects of an earlier class, stay as they were.
- **A function is looked at when it is called**, as with asc, so it may name what is declared later, and its mistakes show then, with its own text.
- **A mistake** leaves the program as it was: the compiler takes in the earlier statements again, without running them (some 0.1 ms each).
- **A statement that stops** (`throw`, an index out of range, too deep a stack) keeps what it did by then, but declares nothing.
- **The host** has `console.log` and its kin, `trace`, `Date.now`, `performance.now` and the seed of `Math.random`.
- A statement ends at the first line end where it can: `else`, or a line that starts with a point, must begin on the line before.
- Variables, texts and the stack have the memory's first megabyte; a session that needs more is told so.
- An endless loop is ended only with the program (Ctrl+C).

## The same as asc, mistakes included

asc is the one main AssemblyScript compiler, so what it does is what is right: Castle starts out bug-for-bug compatible (Mnemopyx, 2026-12-24). Where asc looks wrong, copy it; do not correct it. Some of what is copied:

- What a small integer may hold above its type is not followed through `break` and `continue`: `let x: u8 = 1; while (true) { x += 255; if (a) break; x = 0; … } return x;` returns 256. Nor through every `return` (only the last counts), nor when the right operand assigns to the left (`x / (x = 2)`); and `x & -2` counts as fitting any small type.
- After a `switch` whose case has a conditional `break` before a `return` or `continue`, the statements that follow are left out. If that leaves a function with the `switch` alone and it wants a value, the function traps.
- `18446744073709551615` as a float is -1.
- `<i32>f(a);` as a statement is an error when `f` has a parameter left out whose initializer is no literal.
- After an operand of `&&`, `||` or `?:` that does not go with the other, a `return` further on is not seen: a second problem says the function must return a value.
- A condition is worked out when compiling only up to 50 deep.

## Checked against asc

`zig build castle-asc -- <a built assemblyscript package> [programs] [seed]` compiles the same programs with both, and compares problems (number, place, text), what every exported function returns for many arguments, what the modules call of the same host, and the whole of their memory. With asc 0.28.21 (2026-12-25) these agree: the 640 cases of `bench/castle-asc/cases.txt`, with the collector and without, every function of `Math` and `Mathf` over thousands of values, random programs, and the programs asc itself is tested with (its repository's `tests/compiler`, but those that want other options, and four that never end or name what Castle lacks). What still differs: Castle's modules are compared as they come and optimized.

- Where asc makes a module and then refuses it itself ("validate error": a `switch` as above with statements before it), Castle gives a module.
- A mistake in a function inlined twice is told once (asc: twice).
- Which function a problem names for a parameter that is a constant, where asc met it first by way of the function it makes for missing arguments (`f@varargs`): 4 of 800 random programs.
- A type used as a value is one problem; asc gives two.
