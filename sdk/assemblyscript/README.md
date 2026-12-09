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
cd sdk/assemblyscript && npm install && npm run build      # 12 KB module
GRAVEN_EXT_WASM=$PWD/build/gridfinity.wasm zig build ext-test   # from the repository root
```

On 2026-12-09 it made the same nine bins as the Zig extension, to the
same volumes, with no handles left over.
