# Graven geometry in AssemblyScript (prototype)

An investigation (2026-12-09): can AssemblyScript be to Graven's topology
library and OCCT what Python is to build123d? Not an agreed API.

- `graven.ts`: what an operation is given (`Arguments`), and all of zparades'
  script library (https://github.com/Mnemopyx/zparades, `src/script/zparades.ts`,
  imported as "zparades"): `Path` (chained drawing), `Wire`, `Face`,
  `Solid` with `+` fuse, `-` cut, `&` common (build123d's algebra mode),
  each operation a new shape. Handles are released by the collector's
  `__finalize` hook; failures abort with the host's message in Graven's log.
- `extensions/gridfinity-as/`: an extension written over it, to start from:
  `extensions/gridfinity/main.zig` again, with its `extension.toml` and
  `schema.json`. Its operation reads what it is given with `Arguments`.

An extension's directory has a `main.ts` in place of `main.zig`. Castle
(https://github.com/Mnemopyx/castle), our AssemblyScript compiler, makes the module of it
(Mnemopyx, 2026-12-25); Node.js and asc are not needed.

```sh
zig build extensions    # every extension packed: zig-out/extensions/<id>.zip
zig build ext-test-as   # the AssemblyScript Gridfinity run without a window
zig build castle        # the compiler by itself, for a file anywhere:
castle main.ts -o main.wasm --lib <zparades>/src/script --use abort=~lib/zparades/stopped
```

The last names the library's `stopped`, so that a failed check is told in Graven's log. To try the example in
Graven, install `gridfinity-as.zip` in Settings, Extensions.

On 2026-12-25 Castle's module made the same nine bins as asc's and as the Zig
extension's, to the same volumes, with no handles left over, and called the
host with the same values. Optimized (`-O`, as the build does it) it is 29 KB;
asc's with `-O3` is 21 KB.
