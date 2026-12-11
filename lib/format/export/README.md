# export: Graven's export file (.gxf)

The owner, 2026-12-11: `.gxf` is Graven's export type. Unlike the native `.graven` file (`../native`), which holds a file's records and its action log but no OCCT 3D geometry (zparades makes that again on opening), a `.gxf` holds the records **and full 3D geometry**. A reader then needs neither Graven nor zparades to get a part's 3D model.

Status: the format's identity (`root.zig`, `info`) is here. The container, the geometry encoding (B-rep or meshes per part, units, frames) and load/store are not built yet. Decide them before writing any `.gxf`.
