# Graven geometry in AssemblyScript (prototype)

An investigation (2026-12-09): can AssemblyScript be to Graven's topology
library and OCCT what Python is to build123d? Not an agreed API.

- `graven.ts`: classes over the `graven_geom` host imports
  (`bridge/occt/wasm_geom.zig`): `Path` (chained drawing), `Wire`, `Face`,
  `Solid` with `+` fuse, `-` cut, `&` common (build123d's algebra mode),
  each operation a new shape. Handles are released by the collector's
  `__finalize` hook; failures abort with the host's message in Graven's log.
- `examples/gridfinity.ts`: `extensions/gridfinity/main.zig` written again
  over it (same `make` export).

```sh
zig build ext-test-as   # compiles it, then runs it through the headless host
```

The build brings its own toolchain (the owner, 2026-12-09): Node.js 26.15.0
for the host and asc 0.28.21 with Binaryen and long, pinned as lazy
packages in `build.zig.zon` (`assemblyScriptWasm` in `build.zig`), so
neither npm nor a system Node.js is used. The module lands in
`zig-out/extensions/gridfinity-as.wasm`; `ext-test <file.wasm>` runs any
module exporting Gridfinity's `make`.

On 2026-12-09 it made the same nine bins as the Zig extension, to the
same volumes, with no handles left over.
