//! Wasm widgets (prototype, the owner 2026-12-05): a WebAssembly module
//! drives interface widgets through a small host API, run by WAMR with its
//! Fast JIT (x86-64; the classic interpreter elsewhere). Wasm is how
//! Graven's extensions will run; this is the first look at it.
//!
//! The module is immediate mode, like the GUI itself: Graven calls its
//! exported `frame()` once a frame while the window is open, and it calls
//! the host functions below (import module "graven") to lay out widgets
//! for that frame. Its state lives in its own memory; the host keeps none
//! for it except the open rows.
//!
//!   label(text)                   a line of text
//!   heading(text)                 a heading
//!   button(text) -> i32           1 when pressed this frame
//!   checkbox(text, on) -> i32     the state after this frame
//!   slider(value, min, max) -> f  the value after this frame
//!   swatch(rgba, w, h)            a filled rectangle (rgba 0xRRGGBBAA)
//!   row_begin(), row_end()        widgets side by side between them
//!                                 (a label in a row is a fixed-width column)
//!   gap(h)                        vertical space
//!   log(text)                     a line in Graven's log
//!
//! Strings are (pointer, length) in the module's memory, checked against
//! its bounds (a bad one is ignored). The functions are registered "raw"
//! (rawThunk): see there for the Fast JIT bug that avoids. Widget ids come from the order of calls in a
//! frame, so a module's layout is stable as long as it calls in the same
//! order.

const std = @import("std");
const dvui = @import("dvui");
const c = @import("wamr");
const platform = @import("graven_platform");
pub const wasm_geom = @import("wasm_geom");
const ext_package = @import("ext_package.zig");
const config = @import("graven_config");

pub const Solid = wasm_geom.Solid;

/// An extension (a .zip: ext_package.zig): built in (packed by build.zig
/// and embedded) or installed (a zip in the extensions folder), and how
/// it is running.
pub const Ext = struct {
    /// Its stable name, which generated objects record (extension.toml).
    id: []const u8,
    name: []const u8,
    /// "geometry" (it declares operations; their results are generated
    /// objects) or "widgets" (it draws its own).
    kind: []const u8 = "widgets",
    /// Its own version (`[extension] version`) and what it says it does.
    version: []const u8 = "",
    description: []const u8 = "",
    /// The package (zip) and, within it, its extension.toml and module.
    pkg: []const u8,
    toml: []const u8,
    wasm: []const u8,
    /// Where it was installed from (empty: built in).
    path: []const u8 = "",
    /// Removed in the extension manager: its package deleted; a loaded one
    /// runs on until Graven quits (no unloading yet).
    removed: bool = false,
    /// How long loading it took (module loaded, instantiated, init() run),
    /// in nanoseconds; 0 until it is.
    load_ns: u64 = 0,
    started: bool = false,
    /// Being started (its required extensions first): one that requires
    /// it back is refused, not looped on.
    starting: bool = false,
    failed: ?[]const u8 = null,
    /// What its extension.toml requires (`[requires]`, read once:
    /// `requirements`).
    reqs: ?[]const Requirement = null,
    module: c.wasm_module_t = null,
    inst: c.wasm_module_inst_t = null,
    env: c.wasm_exec_env_t = null,
    frame_fn: c.wasm_function_inst_t = null,
    /// The module's bytes: WAMR keeps pointers into them while loaded.
    bytes: []u8 = &.{},
    /// Its shapes (import module "graven_geom": wasm_geom.zig).
    geom: ?wasm_geom.Host = null,
    /// A running mean of frame()'s time, in nanoseconds.
    mean_ns: f64 = 0,
    calls: u64 = 0,
    /// The operations it declares (`op_schema`), with the values the
    /// panel has for their parameters; none: it draws its own widgets.
    ops: []Operation = &.{},
    /// The last run: how long it took (ns) and what it said.
    run_ns: i96 = 0,
    status: ?[]const u8 = null,
    runs: u32 = 0,
};

/// Another extension one requires (`[requires] <id> = "<least version>"`
/// in its extension.toml): loaded first; missing, older or failing, the
/// requiring one is refused with the reason. Graven checks the id and
/// version only, not who signed the required one (open item: a
/// requirement is no trust in whoever supplied it, the owner 2026-12-11).
pub const Requirement = struct { id: []const u8, version: []const u8 };

/// Extension `x`'s requirements, read from its extension.toml once.
pub fn requirements(x: *Ext) []const Requirement {
    if (x.reqs) |r| return r;
    const a = std.heap.page_allocator;
    var list: std.ArrayList(Requirement) = .empty;
    if (config.toml.parse(a, x.toml, null)) |doc| {
        for (doc.entries.items) |e| if (std.mem.startsWith(u8, e.key, "requires.")) {
            list.append(a, .{ .id = e.key["requires.".len..], .version = if (e.value == .string) e.value.string else "" }) catch {};
        };
    } else |_| {}
    x.reqs = list.items;
    return list.items;
}

/// Dotted version `have` at least `want` (numeric parts compared in
/// order; a missing part is 0; an empty `want` asks for any).
pub fn versionAtLeast(have: []const u8, want: []const u8) bool {
    var h = std.mem.splitScalar(u8, have, '.');
    var w = std.mem.splitScalar(u8, want, '.');
    while (true) {
        const ws = w.next();
        const hs = h.next();
        if (ws == null and hs == null) return true;
        const wn = std.fmt.parseInt(u32, ws orelse "0", 10) catch 0;
        const hn = std.fmt.parseInt(u32, hs orelse "0", 10) catch 0;
        if (hn != wn) return hn > wn;
    }
}

/// Why extension `x` may not start for what it requires (each required
/// one started first); null: it may.
fn requiresProblem(buf: []u8, x: *Ext) ?[]const u8 {
    for (requirements(x)) |r| {
        const k = indexOf(r.id) orelse return std.fmt.bufPrint(buf, "it requires the extension {s}, which is not installed", .{r.id}) catch "a required extension is not installed";
        const y = &exts[k];
        if (y.removed) return std.fmt.bufPrint(buf, "it requires the extension {s}, which was removed", .{r.id}) catch "a required extension was removed";
        if (!versionAtLeast(y.version, r.version)) return std.fmt.bufPrint(buf, "it requires {s} {s} or later; {s} is installed", .{ r.id, r.version, if (y.version.len > 0) y.version else "an unversioned one" }) catch "a required extension is too old";
        if (y.starting) return std.fmt.bufPrint(buf, "it and {s} require each other", .{r.id}) catch "extensions require each other";
        if (!ready(k)) return std.fmt.bufPrint(buf, "it requires the extension {s}, which could not run: {s}", .{ r.id, y.failed orelse "" }) catch "a required extension could not run";
    }
    return null;
}

/// Extension `x`'s required extensions that offer to add what a pick of
/// theirs lists (they export `add_sheets`): Properties offers them when
/// the pick is empty.
fn offerAdd(x: *Ext) void {
    for (requirements(x), 0..) |r, n| {
        const k = indexOf(r.id) orelse continue;
        const y = &exts[k];
        if (!isLoaded(k)) continue;
        const f = c.wasm_runtime_lookup_function(y.inst, "add_sheets") orelse continue;
        var lb: [96]u8 = undefined;
        const label = std.fmt.bufPrint(&lb, "Add {s}", .{y.name}) catch "Add";
        if (dvui.button(@src(), label, .{}, .{ .id_extra = n, .gravity_y = 0.5 })) {
            const was = .{ calling_ext, calling };
            defer calling_ext, calling = was;
            calling_ext = y;
            calling = y.id;
            call_seq +%= 1;
            if (!c.wasm_runtime_call_wasm(y.env, f, 0, null)) fail(y, exception(y));
        }
    }
}

/// A declared operation (the high-level interface, the owner 2026-12-06):
/// its name, title and description, and its parameters, from the JSON
/// schema an MCP tool declares as its `inputSchema`.
pub const Operation = struct {
    name: []const u8,
    title: []const u8,
    description: []const u8,
    params: []Param,
};

/// One of an operation's parameters, as its schema has it, and the value
/// the panel holds for it (a boolean 0 or 1; a choice its index).
pub const Param = struct {
    key: []const u8,
    title: []const u8,
    description: []const u8 = "",
    kind: enum { integer, number, boolean, choice },
    min: f64 = 0,
    max: f64 = 100,
    choices: []const []const u8 = &.{},
    value: f64 = 0,
    /// Its schema's default (where `value` starts).
    default: f64 = 0,
    /// A choice among things the host keeps (`x-graven-pick`: "filament",
    /// a row of a filament sheet), its choices asked of `pick_source`; the
    /// name chosen.
    pick: []const u8 = "",
    picked: [96]u8 = undefined,
    picked_len: usize = 0,
    /// What the host makes of it (`x-graven-role`): "appearance", the
    /// material the result is shown in.
    role: []const u8 = "",

    pub fn pickedName(p: *const Param) []const u8 {
        return p.picked[0..p.picked_len];
    }
    fn setPicked(p: *Param, name: []const u8) void {
        const n = @min(name.len, p.picked.len);
        @memcpy(p.picked[0..n], name[0..n]);
        p.picked_len = n;
    }
};

/// What the host offers for a pick (`Param.pick`): the names, in order.
pub var pick_source: ?*const fn (kind: []const u8) []const []const u8 = null;

/// A pick's choices asked again, the name chosen kept.
fn refreshPick(p: *Param) void {
    if (p.pick.len == 0) return;
    const src = pick_source orelse return;
    p.choices = src(p.pick);
    p.max = @floatFromInt(@max(p.choices.len, 1) - 1);
    p.value = 0;
    for (p.choices, 0..) |ch, k| if (std.mem.eql(u8, ch, p.pickedName())) {
        p.value = @floatFromInt(k);
    };
}

/// The key of operation `op_name`'s parameter whose role is `role`, if
/// any (extension `index`).
pub fn roleKey(index: usize, op_name: []const u8, role: []const u8) ?[]const u8 {
    if (!ready(index)) return null;
    for (exts[index].ops) |o| if (std.mem.eql(u8, o.name, op_name)) {
        for (o.params) |p| if (std.mem.eql(u8, p.role, role)) return p.key;
    };
    return null;
}

/// The built-in extensions (extensions/<id>/, packed by build.zig), then
/// those installed (`loadInstalled`).
const builtins = [_]Ext{ builtin("colour-mixer"), builtin("gridfinity"), builtin("app-probe"), builtin("fasteners"), builtin("filaments") };
pub const max_exts = 64;
var store: [max_exts]Ext = builtins ++ @as([max_exts - builtins.len]Ext, undefined);
pub var exts: []Ext = store[0..builtins.len];

/// Built-in extension `id`: its zip, embedded, its id, name and kind read
/// from its extension.toml when Graven is built (stored entries: slices
/// of the zip).
fn builtin(comptime id: []const u8) Ext {
    const pkg = @embedFile("ext_" ++ id);
    const toml = (ext_package.entry(pkg, ext_package.toml_name) orelse @compileError("extension " ++ id ++ " has no extension.toml")).data;
    const module = ext_package.tomlString(toml, "extension", "module") orelse @compileError("extension " ++ id ++ ": no [extension] module");
    const wasm = (ext_package.entry(pkg, module) orelse @compileError("extension " ++ id ++ " has no " ++ module)).data;
    const tid = ext_package.tomlString(toml, "extension", "id") orelse @compileError("extension " ++ id ++ ": no [extension] id");
    if (!std.mem.eql(u8, tid, id)) @compileError("extension directory " ++ id ++ " holds id " ++ tid);
    return .{
        .id = id,
        .name = ext_package.tomlString(toml, "extension", "name") orelse id,
        .kind = ext_package.tomlString(toml, "extension", "kind") orelse "widgets",
        .version = ext_package.tomlString(toml, "extension", "version") orelse "",
        .description = ext_package.tomlString(toml, "extension", "description") orelse "",
        .pkg = pkg,
        .toml = toml,
        .wasm = wasm,
    };
}

/// An installed package not loaded, and why.
pub const Refused = struct { path: []const u8, why: []const u8 };
pub var refused: std.ArrayList(Refused) = .empty;

/// The installed extensions: every .zip in the extensions folder
/// (`GRAVEN_EXTENSIONS`, else `<data>/extensions`), after the built-ins.
/// One whose id is taken, or that cannot be read, is refused (listed in
/// `refused`, and logged). Once, at start.
pub fn loadInstalled() void {
    const a = std.heap.page_allocator;
    // The built-ins checked as installed ones are: one that fails is
    // marked failed (never started), its reason in Properties.
    for (exts[0..builtins.len]) |*x| if (validate(a, x.toml, x.wasm)) |why| {
        x.started = true;
        fail(x, why);
    };
    const folder = extensionsFolder() orelse return;
    const io = dvui.io;
    var dir = std.Io.Dir.cwd().openDir(io, folder, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".zip")) continue;
        const path = std.fs.path.join(a, &.{ folder, e.name }) catch continue;
        if (installed(a, dir, e.name, path)) |why| {
            refused.append(a, .{ .path = path, .why = why }) catch {};
            std.log.warn("extension {s} not loaded: {s}", .{ path, why });
        }
    }
}

/// Zip `name` in `dir` added to the extensions; why not, if not.
fn installed(a: std.mem.Allocator, dir: std.Io.Dir, name: []const u8, path: []const u8) ?[]const u8 {
    if (exts.len == max_exts) return "too many extensions";
    const pkg = dir.readFileAlloc(dvui.io, name, a, .limited(256 << 20)) catch return "it could not be read";
    const te = ext_package.entry(pkg, ext_package.toml_name) orelse return "it holds no extension.toml";
    const toml = ext_package.read(a, te) catch return "its extension.toml could not be unpacked";
    var doc = config.toml.parse(a, toml, null) catch return "its extension.toml could not be read";
    const str = struct {
        fn get(d: *const config.toml.Doc, key: []const u8) ?[]const u8 {
            const v = d.get(key) orelse return null;
            return if (v == .string) v.string else null;
        }
    };
    const module = str.get(&doc, "extension.module") orelse return "its extension.toml names no [extension] module";
    const me = ext_package.entry(pkg, module) orelse return "it holds no module of the name its extension.toml gives";
    const wasm = ext_package.read(a, me) catch return "its module could not be unpacked";
    const id = str.get(&doc, "extension.id") orelse return "its extension.toml names no [extension] id";
    for (exts) |x| if (std.mem.eql(u8, x.id, id)) return "another extension has its id";
    if (validate(a, toml, wasm)) |why| return why;
    store[exts.len] = .{
        .id = id,
        .name = str.get(&doc, "extension.name") orelse id,
        .kind = str.get(&doc, "extension.kind") orelse "widgets",
        .version = str.get(&doc, "extension.version") orelse "",
        .description = str.get(&doc, "extension.description") orelse "",
        .pkg = pkg,
        .toml = toml,
        .wasm = wasm,
        .path = path,
    };
    exts = store[0 .. exts.len + 1];
    return null;
}

/// The extensions folder: `GRAVEN_EXTENSIONS`, else `<data>/extensions`
/// (kept for the run); null when there is no data folder.
pub fn extensionsFolder() ?[]const u8 {
    const held = struct {
        var path: ?[]const u8 = null;
    };
    if (held.path) |p| return p;
    const a = std.heap.page_allocator;
    held.path = if (platform.env("GRAVEN_EXTENSIONS")) |f| a.dupe(u8, f) catch return null else blk: {
        const d = platform.appDir(a, .data) catch return null;
        break :blk std.fs.path.join(a, &.{ d, "extensions" }) catch return null;
    };
    return held.path;
}

/// Installs the extension packaged in zip `src` (the owner, 2026-12-07:
/// local zips only): copied into the extensions folder as `<id>.zip` and
/// listed, not loaded. Why not, if it was not.
pub fn install(src: []const u8) ?[]const u8 {
    const a = std.heap.page_allocator;
    const io = dvui.io;
    const pkg = std.Io.Dir.cwd().readFileAlloc(io, src, a, .limited(256 << 20)) catch return "the file could not be read";
    defer a.free(pkg);
    const te = ext_package.entry(pkg, ext_package.toml_name) orelse return "it is not an extension: it holds no extension.toml";
    const toml = ext_package.read(a, te) catch return "its extension.toml could not be unpacked";
    var doc = config.toml.parse(a, toml, null) catch return "its extension.toml could not be read";
    defer doc.deinit();
    const idv = doc.get("extension.id") orelse return "its extension.toml names no [extension] id";
    if (idv != .string or idv.string.len == 0) return "its extension.toml names no [extension] id";
    const id = idv.string;
    for (id) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_' or ch == '.')) return "its id has characters a file name cannot hold";
    for (exts) |x| if (std.mem.eql(u8, x.id, id) and !x.removed) {
        return if (x.path.len == 0) "a built-in extension has its id" else "an extension of that id is installed: remove it first";
    };
    const folder = extensionsFolder() orelse return "there is no extensions folder";
    std.Io.Dir.cwd().createDirPath(io, folder) catch return "the extensions folder could not be made";
    var dir = std.Io.Dir.cwd().openDir(io, folder, .{}) catch return "the extensions folder could not be opened";
    defer dir.close(io);
    const name = std.fmt.allocPrint(a, "{s}.zip", .{id}) catch return "out of memory";
    const path = std.fs.path.join(a, &.{ folder, name }) catch return "out of memory";
    dir.writeFile(io, .{ .sub_path = name, .data = pkg }) catch return "it could not be written into the extensions folder";
    if (installed(a, dir, name, path)) |why| {
        dir.deleteFile(io, name) catch {};
        return why;
    }
    return null;
}

/// Removes installed extension `index`: its package deleted from the
/// extensions folder. A loaded one runs on until Graven quits. Built-ins
/// cannot be removed. Why not, if it was not.
pub fn remove(index: usize) ?[]const u8 {
    if (index >= exts.len) return "no such extension";
    const x = &exts[index];
    if (x.path.len == 0) return "a built-in extension cannot be removed";
    if (x.removed) return null;
    std.Io.Dir.cwd().deleteFile(dvui.io, x.path) catch |e| if (e != error.FileNotFound) return "its package could not be deleted";
    x.removed = true;
    return null;
}

/// Deletes refused package `k` (one that could not be loaded) from the
/// extensions folder, and forgets it.
pub fn removeRefused(k: usize) ?[]const u8 {
    if (k >= refused.items.len) return "no such package";
    std.Io.Dir.cwd().deleteFile(dvui.io, refused.items[k].path) catch |e| if (e != error.FileNotFound) return "it could not be deleted";
    _ = refused.orderedRemove(k);
    return null;
}

/// Resource `name` of extension `x` (the file its extension.toml names
/// under `[resources]`), unpacked if it must be (kept for the run); null
/// when it has none.
pub fn resourceOf(x: *const Ext, name: []const u8) ?[]const u8 {
    const a = std.heap.page_allocator;
    var doc = config.toml.parse(a, x.toml, null) catch return null;
    defer doc.deinit();
    var kb: [128]u8 = undefined;
    const key = std.fmt.bufPrint(&kb, "resources.{s}", .{name}) catch return null;
    const v = doc.get(key) orelse return null;
    if (v != .string) return null;
    const e = ext_package.entry(x.pkg, v.string) orelse return null;
    return ext_package.read(a, e) catch null;
}

/// File `path` of extension `id`'s zip (read for the run), or null: for
/// Graven's own use of an extension's files (whether a sheet still
/// matches the file it came from, reloading it, samples and tests).
pub fn extensionFile(id: []const u8, path: []const u8) ?[]const u8 {
    if (!packagePath(path)) return null;
    const k = indexOf(id) orelse return null;
    const e = ext_package.entry(exts[k].pkg, path) orelse return null;
    return ext_package.read(std.heap.page_allocator, e) catch null;
}

/// The one the window shows.
pub var chosen: usize = 0;

/// Whether built-in extension `index` makes geometry (it declares
/// operations; the example ones all do), so its result gets a viewport.
pub fn makesGeometry(index: usize) bool {
    return index < exts.len and std.mem.eql(u8, exts[index].kind, "geometry");
}

/// The operation's arguments as the panel holds them (JSON, in `buf`).
pub fn currentArgs(buf: []u8, index: usize, oi: usize) ?[]const u8 {
    if (!ready(index) or oi >= exts[index].ops.len) return null;
    return argsJson(buf, exts[index].ops[oi]);
}

var runtime_started = false;
var runtime_failed: ?[]const u8 = null;
var mode: c.RunningMode = c.Mode_Interp;
var err_buf: [256]u8 = undefined;

// Per frame: the next id, and the open rows.
var seq: usize = 0;
var rows: [8]*dvui.BoxWidget = undefined;
var depth: usize = 0;
var log_fn: ?*const fn ([]const u8) void = null;
/// A label's width in a row (prototype: one column width for all).
const row_label_width = 96;

fn nextId() usize {
    seq += 1;
    return seq;
}

// The host functions, in plain Zig types: a string is a slice the thunk
// below has checked against the module's memory.

fn hLabel(text: []const u8) void {
    // In a row, a label is a column of its own (a fixed width), so rows
    // of label and slider line up.
    if (depth > 0) {
        dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = nextId(), .gravity_y = 0.5, .min_size_content = .{ .w = row_label_width } });
    } else dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = nextId() });
}

fn hHeading(text: []const u8) void {
    dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = nextId(), .font = dvui.Font.theme(.heading) });
}

fn hButton(text: []const u8) i32 {
    return @intFromBool(dvui.button(@src(), text, .{}, .{ .id_extra = nextId() }));
}

fn hCheckbox(text: []const u8, on: i32) i32 {
    var v = on != 0;
    _ = dvui.checkbox(@src(), &v, text, .{ .id_extra = nextId() });
    return @intFromBool(v);
}

fn hSlider(value: f32, lo: f32, hi: f32) f32 {
    const span = hi - lo;
    if (!(span > 0)) return value;
    var f = std.math.clamp((value - lo) / span, 0, 1);
    _ = dvui.slider(@src(), .{ .fraction = &f }, .{ .id_extra = nextId(), .expand = .horizontal, .min_size_content = .{ .w = 160, .h = 18 } });
    return lo + f * span;
}

fn hSwatch(rgba: u32, w: f32, h: f32) void {
    const col: dvui.Color = .{ .r = @truncate(rgba >> 24), .g = @truncate(rgba >> 16), .b = @truncate(rgba >> 8), .a = @truncate(rgba) };
    var bx = dvui.box(@src(), .{}, .{
        .id_extra = nextId(),
        .min_size_content = .{ .w = @max(w, 1), .h = @max(h, 1) },
        .border = .all(1),
        .color_border = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.25) },
        .corners = .all(4),
        .margin = .all(2),
    });
    bx.data().contentRectScale().r.fill(.all(3 * dvui.windowNaturalScale()), .{ .color = .{ .color = col } });
    bx.deinit();
}

fn hRowBegin() void {
    if (depth == rows.len) return;
    rows[depth] = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = nextId(), .expand = .horizontal });
    depth += 1;
}

fn hRowEnd() void {
    if (depth == 0) return;
    depth -= 1;
    rows[depth].deinit();
}

fn hGap(h: f32) void {
    var bx = dvui.box(@src(), .{}, .{ .id_extra = nextId(), .min_size_content = .{ .w = 1, .h = @max(h, 0) } });
    bx.deinit();
}

fn hLog(text: []const u8) void {
    if (log_fn) |f| f(text);
}

/// A host function as WAMR's "raw" native: its arguments arrive as 64-bit
/// slots, its result goes back in the first. Raw natives go through WAMR's
/// own call path from the Fast JIT; its direct native calls passed a
/// wrong i32 beside f32s (swatch's colour arrived as the bits of its
/// height), so every host function is raw. A []const u8 takes two slots
/// (offset, length), checked against the module's memory; a bad one traps.
fn rawThunk(comptime f: anytype) *const anyopaque {
    const P = @typeInfo(@TypeOf(f)).@"fn".param_types;
    const R = @typeInfo(@TypeOf(f)).@"fn".return_type.?;
    const T = struct {
        fn call(e: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
            const mi = c.wasm_runtime_get_module_inst(e);
            var vals: std.meta.ArgsTuple(@TypeOf(f)) = undefined;
            comptime var slot = 0;
            inline for (P, 0..) |pt, i| {
                switch (pt.?) {
                    []u8 => {
                        const off: u32 = @truncate(args[slot]);
                        const len: u32 = @truncate(args[slot + 1]);
                        slot += 2;
                        if (!c.wasm_runtime_validate_app_addr(mi, off, len)) return;
                        const ptr: [*]u8 = @ptrCast(c.wasm_runtime_addr_app_to_native(mi, off) orelse return);
                        vals[i] = ptr[0..len];
                    },
                    []const u8 => {
                        const off: u32 = @truncate(args[slot]);
                        const len: u32 = @truncate(args[slot + 1]);
                        slot += 2;
                        if (!c.wasm_runtime_validate_app_addr(mi, off, len)) return;
                        const ptr: [*]const u8 = @ptrCast(c.wasm_runtime_addr_app_to_native(mi, off) orelse return);
                        vals[i] = ptr[0..len];
                    },
                    i32 => {
                        vals[i] = @bitCast(@as(u32, @truncate(args[slot])));
                        slot += 1;
                    },
                    u32 => {
                        vals[i] = @truncate(args[slot]);
                        slot += 1;
                    },
                    f32 => {
                        vals[i] = @bitCast(@as(u32, @truncate(args[slot])));
                        slot += 1;
                    },
                    else => @compileError("host function parameter type"),
                }
            }
            const r = @call(.auto, f, vals);
            switch (R) {
                void => {},
                i32 => args[0] = @as(u32, @bitCast(r)),
                f32 => args[0] = @as(u32, @bitCast(r)),
                else => @compileError("host function result type"),
            }
        }
    };
    return @ptrCast(&T.call);
}

fn sym(comptime name: [:0]const u8, comptime f: anytype, comptime sig: [:0]const u8) c.NativeSymbol {
    return .{ .symbol = name.ptr, .func_ptr = @constCast(rawThunk(f)), .signature = sig.ptr, .attachment = null };
}

var natives = [_]c.NativeSymbol{
    sym("label", hLabel, "(ii)"),
    sym("heading", hHeading, "(ii)"),
    sym("button", hButton, "(ii)i"),
    sym("checkbox", hCheckbox, "(iii)i"),
    sym("slider", hSlider, "(fff)f"),
    sym("swatch", hSwatch, "(iff)"),
    sym("row_begin", hRowBegin, "()"),
    sym("row_end", hRowEnd, "()"),
    sym("gap", hGap, "(f)"),
    sym("log", hLog, "(ii)"),
};

// The application (import module "graven_app"; plan "Tutorials as
// extensions", stage 1). Generic calls by name, never one per feature:
//
//   op(name, args) -> status      an op-log action, args a JSON array
//   read(path) -> status          the object at a name path, as JSON
//   ops() -> status               the op-log actions (name, args, reachable)
//   actions(prefix) -> status     the interface's actions (name, key)
//   action(name, arg) -> i32      runs one, as its key would; 1 if it ran
//   events() -> status            since the last call: revision, the
//                                 actions heard (by any route), context
//   reply(buf) -> len             the last call's JSON reply copied into
//                                 buf (as much as fits); its whole length
//   resource(name, buf) -> len    one of its own resources (a file its
//                                 extension.toml names under [resources],
//                                 packed in its zip); -1: none
//   file(path, buf) -> len        any file of its own zip by its path
//                                 there ("sheets/iso.csv"): its code
//                                 decides what to load; -1: none
//   files(prefix) -> status       its zip's file paths starting with
//                                 prefix, a JSON array in the reply
//   import_sheet(name, csv, path) -> status
//                                 a sheet made from CSV text (a header
//                                 row, units in brackets: "Pitch [mm]"),
//                                 ordinary and editable, its source
//                                 recorded as this extension's file
//                                 `path` (ext:<id>@<version>/<path>); the
//                                 reply its ID
//
// Statuses are extapi.Status's (0 ok, 1 unknown, 2 bad arguments, 3
// refused, 4 not reachable). Ops made during one call into the module
// (a frame) are one undo step.

/// What the editor provides for "graven_app" (main.zig sets it).
pub const App = struct {
    op: *const fn (name: []const u8, json: []const u8, key: u64, out: *std.Io.Writer) i32,
    read: *const fn (path: []const u8, out: *std.Io.Writer) i32,
    ops: *const fn (out: *std.Io.Writer) void,
    actions: *const fn (prefix: []const u8, out: *std.Io.Writer) void,
    action: *const fn (name: []const u8, arg: i32) bool,
    events: *const fn (out: *std.Io.Writer) void,
};
pub var app: ?App = null;

/// The last "graven_app" call's reply.
var reply_buf: std.Io.Writer.Allocating = .init(std.heap.page_allocator);
/// Which call into the module this is: the undo merge key's part.
var call_seq: u64 = 0;
/// The module being called (its id keys the merge).
var calling: []const u8 = "";

fn appKey() u64 {
    return std.hash.Wyhash.hash(call_seq, calling);
}

fn aOp(name: []const u8, json: []const u8) i32 {
    reply_buf.clearRetainingCapacity();
    const ap = app orelse return 1;
    return ap.op(name, json, appKey(), &reply_buf.writer);
}

fn aRead(path: []const u8) i32 {
    reply_buf.clearRetainingCapacity();
    const ap = app orelse return 1;
    return ap.read(path, &reply_buf.writer);
}

fn aOps() i32 {
    reply_buf.clearRetainingCapacity();
    const ap = app orelse return 1;
    ap.ops(&reply_buf.writer);
    return 0;
}

fn aActions(prefix: []const u8) i32 {
    reply_buf.clearRetainingCapacity();
    const ap = app orelse return 1;
    ap.actions(prefix, &reply_buf.writer);
    return 0;
}

fn aAction(name: []const u8, arg: i32) i32 {
    const ap = app orelse return 0;
    return @intFromBool(ap.action(name, arg));
}

fn aEvents() i32 {
    reply_buf.clearRetainingCapacity();
    const ap = app orelse return 1;
    ap.events(&reply_buf.writer);
    return 0;
}

/// The extension being called (its resources are read from its module).
var calling_ext: ?*const Ext = null;

/// Its resource `name` (a file of its directory: its section, see
/// ext_package.zig) copied into `buf` (as much as fits); its whole
/// length, or -1 when it has none.
fn aResource(name: []const u8, buf: []u8) i32 {
    const x = calling_ext orelse return -1;
    const data = resourceOf(x, name) orelse return -1;
    const n = @min(data.len, buf.len);
    @memcpy(buf[0..n], data[0..n]);
    return @intCast(data.len);
}

/// A path inside a package: relative, no "..", no backslashes.
fn packagePath(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or std.mem.indexOfScalar(u8, path, '\\') != null) return false;
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |part| if (part.len == 0 or std.mem.eql(u8, part, "..") or std.mem.eql(u8, part, ".")) return false;
    return true;
}

/// Its own file `path` (any entry of its zip) copied into `buf` (as much
/// as fits); its whole length, or -1 when there is none.
fn aFile(path: []const u8, buf: []u8) i32 {
    const x = calling_ext orelse return -1;
    if (!packagePath(path)) return -1;
    const e = ext_package.entry(x.pkg, path) orelse return -1;
    const data = ext_package.read(std.heap.page_allocator, e) catch return -1;
    const n = @min(data.len, buf.len);
    @memcpy(buf[0..n], data[0..n]);
    return @intCast(data.len);
}

/// Its zip's file paths that start with `prefix`, as a JSON array.
fn aFiles(prefix: []const u8) i32 {
    reply_buf.clearRetainingCapacity();
    const x = calling_ext orelse return 1;
    var s: std.json.Stringify = .{ .writer = &reply_buf.writer };
    s.beginArray() catch return 1;
    var it = ext_package.Entries.init(x.pkg) orelse return 1;
    while (it.next()) |e| if (std.mem.startsWith(u8, e.name, prefix)) s.write(e.name) catch return 1;
    s.endArray() catch return 1;
    return 0;
}

/// A sheet from CSV text, through the op-log action `addSheetCsv` (one
/// undo step with the call's other ops), its source this extension's
/// file `path`.
fn aImportSheet(name: []const u8, csv: []const u8, path: []const u8) i32 {
    reply_buf.clearRetainingCapacity();
    const x = calling_ext orelse return 3;
    const ap = app orelse return 1;
    const a = std.heap.page_allocator;
    const source = std.fmt.allocPrint(a, "ext:{s}@{s}/{s}", .{ x.id, x.version, path }) catch return 2;
    defer a.free(source);
    var args: std.Io.Writer.Allocating = .init(a);
    defer args.deinit();
    var s: std.json.Stringify = .{ .writer = &args.writer };
    s.write(.{ name, csv, source }) catch return 2;
    return ap.op("addSheetCsv", args.written(), appKey(), &reply_buf.writer);
}

fn aReply(buf: []u8) i32 {
    const r = reply_buf.written();
    const n = @min(r.len, buf.len);
    @memcpy(buf[0..n], r[0..n]);
    return @intCast(r.len);
}

var app_natives = [_]c.NativeSymbol{
    sym("op", aOp, "(iiii)i"),
    sym("read", aRead, "(ii)i"),
    sym("ops", aOps, "()i"),
    sym("actions", aActions, "(ii)i"),
    sym("action", aAction, "(iii)i"),
    sym("events", aEvents, "()i"),
    sym("reply", aReply, "(ii)i"),
    sym("resource", aResource, "(iiii)i"),
    sym("file", aFile, "(iiii)i"),
    sym("files", aFiles, "(ii)i"),
    sym("import_sheet", aImportSheet, "(iiiiii)i"),
};

/// WAMR started and the host functions registered: once.
fn startRuntime() void {
    runtime_started = true;
    var args = std.mem.zeroes(c.RuntimeInitArgs);
    args.mem_alloc_type = c.Alloc_With_System_Allocator;
    // Fast JIT where WAMR has it (x86-64), else its classic interpreter.
    // GRAVEN_WASM_MODE=interp: the interpreter, to compare.
    const want_interp = if (platform.env("GRAVEN_WASM_MODE")) |v| std.mem.eql(u8, v, "interp") else false;
    mode = if (!want_interp and c.wasm_runtime_is_running_mode_supported(c.Mode_Fast_JIT)) c.Mode_Fast_JIT else c.Mode_Interp;
    args.running_mode = mode;
    if (!c.wasm_runtime_full_init(&args)) {
        runtime_failed = "WAMR did not start";
        return;
    }
    if (!c.wasm_runtime_register_natives_raw("graven", &natives, natives.len) or
        !c.wasm_runtime_register_natives_raw("graven_app", &app_natives, app_natives.len) or
        !wasm_geom.register())
        runtime_failed = "the host functions were not registered";
}

/// The extensions loaded, by index, in the order they were (the ribbon
/// shows their icons in this order): one is loaded when it is chosen, when
/// the auto-load list names it, or when a document's generated object
/// needs it; the rest are only listed.
var load_order: [max_exts]u16 = undefined;
var load_count: usize = 0;

pub fn loaded() []const u16 {
    return load_order[0..load_count];
}

/// Extension `index` loaded and running (not failed).
pub fn isLoaded(index: usize) bool {
    return index < exts.len and exts[index].started and exts[index].failed == null;
}

/// Module `x` loaded and instantiated, its init() run: once.
fn start(x: *Ext) void {
    x.started = true;
    x.starting = true;
    defer x.starting = false;
    var rb: [200]u8 = undefined;
    if (requiresProblem(&rb, x)) |why| return fail(x, why);
    const t0 = std.Io.Clock.awake.now(dvui.io);
    defer x.load_ns = @intCast(@max(0, t0.untilNow(dvui.io, .awake).toNanoseconds()));
    if (!runtime_started) startRuntime();
    if (runtime_failed) |m| return fail(x, m);
    x.bytes = std.heap.page_allocator.dupe(u8, x.wasm) catch return fail(x, "out of memory");
    x.module = c.wasm_runtime_load(x.bytes.ptr, @intCast(x.bytes.len), &err_buf, err_buf.len);
    if (x.module == null) return fail(x, std.mem.sliceTo(&err_buf, 0));
    var ab: [200]u8 = undefined;
    if (apiProblem(&ab, x.toml, x.module)) |why| return fail(x, why);
    x.inst = c.wasm_runtime_instantiate(x.module, 64 * 1024, 0, &err_buf, err_buf.len);
    if (x.inst == null) return fail(x, std.mem.sliceTo(&err_buf, 0));
    x.env = c.wasm_runtime_create_exec_env(x.inst, 64 * 1024);
    if (x.env == null) return fail(x, "no execution environment");
    // Every domain the "wasm" interface exposes, until extensions are
    // granted scopes one by one (blueprint, extension permissions).
    x.geom = wasm_geom.Host.init(std.heap.page_allocator, wasm_geom.interface.exposes) catch return fail(x, "out of memory");
    x.frame_fn = c.wasm_runtime_lookup_function(x.inst, "frame");
    if (schemaOf(x)) |text| {
        x.ops = parseOps(std.heap.page_allocator, text) catch return fail(x, "its operations' schema (schema.json) could not be read");
    }
    if (x.frame_fn == null and x.ops.len == 0) return fail(x, "it has neither a frame() to draw its widgets nor operations in a schema.json");
    calling_ext = x;
    if (c.wasm_runtime_lookup_function(x.inst, "init")) |init_fn| {
        wasm_geom.current = &x.geom.?;
        defer wasm_geom.current = null;
        if (!c.wasm_runtime_call_wasm(x.env, init_fn, 0, null)) return fail(x, exception(x));
    }
    // Loaded: in the order (the ribbon's icons); a failed one is not.
    load_order[load_count] = @intCast(x - &store[0]);
    load_count += 1;
}

/// Why loaded module `x` may not run: a host interface its
/// extension.toml asks for (`[api]`) at a version Graven does not have,
/// or one it imports without naming it there. Null: it may.
fn apiProblem(api_buf: []u8, toml: []const u8, module_: c.wasm_module_t) ?[]const u8 {
    var doc = config.toml.parse(std.heap.page_allocator, toml, null) catch return "its extension.toml could not be read";
    defer doc.deinit();
    for (doc.entries.items) |e| if (std.mem.startsWith(u8, e.key, "api.")) {
        const want = if (e.value == .string) e.value.string else "";
        if (ext_package.apiProblem(api_buf, e.key["api.".len..], want)) |why| return why;
    };
    const n = c.wasm_runtime_get_import_count(module_);
    var k: i32 = 0;
    while (k < n) : (k += 1) {
        var imp: c.wasm_import_t = undefined;
        c.wasm_runtime_get_import_type(module_, k, &imp);
        const module = std.mem.span(imp.module_name);
        var kb: [128]u8 = undefined;
        const key = std.fmt.bufPrint(&kb, "api.{s}", .{module}) catch "";
        if (!doc.has(key)) return std.fmt.bufPrint(api_buf, "it calls {s} without naming it under [api] in its extension.toml", .{module}) catch "undeclared interface";
    }
    return null;
}

/// Extension `x`'s declared operations (its `schema` resource), read by
/// the runtime: the module need not run to say what it offers.
pub fn schemaOf(x: *const Ext) ?[]const u8 {
    return resourceOf(x, "schema");
}

/// `{"operations": [{name, title, description, inputSchema}]}`: the
/// properties of each input schema as parameters (integer, number,
/// boolean, string enum), their defaults as starting values.
pub fn parseOps(a: std.mem.Allocator, text: []const u8) ![]Operation {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, a, text, .{});
    const list = (root.object.get("operations") orelse return error.Schema).array;
    const ops = try a.alloc(Operation, list.items.len);
    for (list.items, ops) |o, *op| {
        const str = struct {
            fn get(v: std.json.Value, key: []const u8, or_else: []const u8) []const u8 {
                if (v != .object) return or_else;
                const s = v.object.get(key) orelse return or_else;
                return if (s == .string) s.string else or_else;
            }
            fn num(v: std.json.Value, key: []const u8) ?f64 {
                const s = v.object.get(key) orelse return null;
                return switch (s) {
                    .integer => |i| @floatFromInt(i),
                    .float => |f| f,
                    .bool => |b| @floatFromInt(@intFromBool(b)),
                    else => null,
                };
            }
        };
        const name = str.get(o, "name", "operation");
        op.* = .{ .name = name, .title = str.get(o, "title", name), .description = str.get(o, "description", ""), .params = &.{} };
        const schema = o.object.get("inputSchema") orelse continue;
        const props = (schema.object.get("properties") orelse continue).object;
        var params: std.ArrayList(Param) = .empty;
        var it = props.iterator();
        while (it.next()) |e| {
            const ps = e.value_ptr.*;
            if (ps != .object) continue;
            const ty = str.get(ps, "type", "");
            var p: Param = .{ .key = e.key_ptr.*, .title = str.get(ps, "title", e.key_ptr.*), .description = str.get(ps, "description", ""), .kind = .number, .pick = str.get(ps, "x-graven-pick", ""), .role = str.get(ps, "x-graven-role", "") };
            if (p.pick.len > 0) {
                p.kind = .choice;
                p.setPicked(str.get(ps, "default", ""));
                refreshPick(&p);
                p.default = p.value;
                try params.append(a, p);
                continue;
            }
            if (ps.object.get("enum")) |en| if (en == .array) {
                var names: std.ArrayList([]const u8) = .empty;
                for (en.array.items) |v| if (v == .string) try names.append(a, v.string);
                p.kind = .choice;
                p.choices = names.items;
                p.max = @floatFromInt(@max(names.items.len, 1) - 1);
                const d = str.get(ps, "default", "");
                for (names.items, 0..) |nm, k| if (std.mem.eql(u8, nm, d)) {
                    p.value = @floatFromInt(k);
                };
            };
            if (p.kind != .choice) {
                if (std.mem.eql(u8, ty, "integer")) p.kind = .integer else if (std.mem.eql(u8, ty, "boolean")) p.kind = .boolean else if (!std.mem.eql(u8, ty, "number")) continue;
                p.min = str.num(ps, "minimum") orelse 0;
                p.max = str.num(ps, "maximum") orelse if (p.kind == .boolean) 1 else p.min + 100;
                p.value = str.num(ps, "default") orelse p.min;
            }
            p.default = p.value;
            try params.append(a, p);
        }
        op.params = params.items;
    }
    return ops;
}

/// Operation `op`'s parameters as the JSON object of its arguments.
fn argsJson(buf: []u8, op: Operation) ?[]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    w.writeByte('{') catch return null;
    for (op.params, 0..) |p, i| {
        if (i > 0) w.writeByte(',') catch return null;
        w.print("\"{s}\":", .{p.key}) catch return null;
        switch (p.kind) {
            .integer => w.print("{d}", .{@as(i64, @intFromFloat(@round(p.value)))}) catch return null,
            .number => w.print("{d}", .{p.value}) catch return null,
            .boolean => w.writeAll(if (p.value != 0) "true" else "false") catch return null,
            .choice => w.print("\"{s}\"", .{if (p.pick.len > 0) p.pickedName() else p.choices[@intFromFloat(p.value)]}) catch return null,
        }
    }
    w.writeByte('}') catch return null;
    return w.buffered();
}

/// What a generated panel's button does when Graven drives it (the
/// operation's result placed as a generated object): its label, and what
/// it is given (the extension, the operation, the arguments as JSON).
pub const Driver = struct {
    label: []const u8,
    run: *const fn (index: usize, op: usize, args: []const u8) void,
};

/// Built-in extension `id`'s index.
pub fn indexOf(id: []const u8) ?usize {
    for (exts, 0..) |x, i| if (std.mem.eql(u8, x.id, id)) return i;
    return null;
}

/// Extension `index` started, its operations read (false: it could not).
pub fn ready(index: usize) bool {
    const x = &exts[index];
    if (!x.started) start(x);
    return x.failed == null;
}

/// Operation `oi` of extension `index`'s parameters set from `args` (a
/// JSON object; what it lacks keeps its value).
pub fn loadArgs(index: usize, oi: usize, args: []const u8) void {
    if (!ready(index) or oi >= exts[index].ops.len) return;
    var buf: [16 * 1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const v = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), args, .{}) catch return;
    if (v != .object) return;
    for (exts[index].ops[oi].params) |*p| {
        const a = v.object.get(p.key) orelse continue;
        switch (a) {
            .integer => |n| p.value = @floatFromInt(n),
            .float => |f| p.value = f,
            .bool => |b| p.value = @floatFromInt(@intFromBool(b)),
            .string => |t| if (p.pick.len > 0) {
                p.setPicked(t);
                refreshPick(p);
            } else for (p.choices, 0..) |ch, k| if (std.mem.eql(u8, ch, t)) {
                p.value = @floatFromInt(k);
            },
            else => {},
        }
    }
}

/// The operation named `op` of extension `index` run on `args` (JSON): the
/// solid it made (the caller's to free), or null.
pub fn solidFor(index: usize, op: []const u8, args: []const u8) ?*Solid {
    if (!ready(index)) return null;
    const x = &exts[index];
    const oi = for (x.ops, 0..) |o, i| {
        if (std.mem.eql(u8, o.name, op)) break i;
    } else return null;
    _ = oi;
    var got: ?*Solid = null;
    const S = struct {
        var into: *?*Solid = undefined;
        fn take(s: *Solid) void {
            into.* = s;
        }
    };
    S.into = &got;
    runArgs(x, args, S.take);
    return got;
}

/// Runs operation `oi` of `x` with the values its parameters have: the
/// arguments written into the module (`op_input`), `op_run` called; a
/// solid it hands over goes to `made`.
fn runOp(x: *Ext, oi: usize, made: *const fn (*Solid) void) void {
    var buf: [2048]u8 = undefined;
    const args = argsJson(&buf, x.ops[oi]) orelse return fail(x, "arguments too long");
    runArgs(x, args, made);
}

/// `x`'s operation run on arguments `args` (JSON); a solid it hands over
/// goes to `made`. (One operation per extension for now: `op_run` takes
/// no name.)
fn runArgs(x: *Ext, args: []const u8, made: *const fn (*Solid) void) void {
    const input_fn = c.wasm_runtime_lookup_function(x.inst, "op_input") orelse return fail(x, "the module exports no op_input()");
    const run_fn = c.wasm_runtime_lookup_function(x.inst, "op_run") orelse return fail(x, "the module exports no op_run()");
    var argv: [1]u32 = .{@intCast(args.len)};
    if (!c.wasm_runtime_call_wasm(x.env, input_fn, 1, &argv)) return fail(x, exception(x));
    const off = argv[0];
    if (off == 0 or !c.wasm_runtime_validate_app_addr(x.inst, off, args.len)) {
        x.status = "It gave no room for the arguments.";
        return;
    }
    const dst: [*]u8 = @ptrCast(c.wasm_runtime_addr_app_to_native(x.inst, off) orelse return);
    @memcpy(dst[0..args.len], args);
    wasm_geom.current = &x.geom.?;
    defer wasm_geom.current = null;
    calling_ext = x;
    argv = .{@intCast(args.len)};
    const t0: std.Io.Timestamp = .now(dvui.io, .awake);
    if (!c.wasm_runtime_call_wasm(x.env, run_fn, 1, &argv)) return fail(x, exception(x));
    x.run_ns = (std.Io.Timestamp.now(dvui.io, .awake)).nanoseconds - t0.nanoseconds;
    x.runs += 1;
    const st: i32 = @bitCast(argv[0]);
    x.status = switch (st) {
        0 => "Made.",
        1 => "The arguments were refused.",
        else => "The geometry could not be made: see the log.",
    };
    if (x.geom.?.take()) |s| made(s);
}

/// Extension `x` failed: why kept (its own copy: WAMR's message buffer is
/// reused) and logged.
fn fail(x: *Ext, msg: []const u8) void {
    x.failed = std.heap.page_allocator.dupe(u8, msg) catch "out of memory";
    std.log.warn("extension {s} failed: {s}", .{ x.id, x.failed.? });
}

/// Why package module `wasm` (its extension.toml `toml`) may not be
/// used, checked when the package is found: WAMR validates the module as
/// it loads it (nothing of it runs), then its interfaces are checked;
/// the module is unloaded again. Null: it passes. The reason is the
/// caller's to keep.
fn validate(a: std.mem.Allocator, toml: []const u8, wasm: []const u8) ?[]const u8 {
    if (!runtime_started) startRuntime();
    if (runtime_failed) |m| return m;
    const bytes = std.heap.page_allocator.dupe(u8, wasm) catch return "out of memory";
    defer std.heap.page_allocator.free(bytes);
    var eb: [256]u8 = @splat(0);
    const m = c.wasm_runtime_load(bytes.ptr, @intCast(bytes.len), &eb, eb.len);
    if (m == null) return std.fmt.allocPrint(a, "its module is not valid Wasm: {s}", .{std.mem.sliceTo(&eb, 0)}) catch "its module is not valid Wasm";
    defer c.wasm_runtime_unload(m);
    var ab: [200]u8 = undefined;
    if (apiProblem(&ab, toml, m)) |why| return a.dupe(u8, why) catch why;
    return null;
}

fn exception(x: *Ext) []const u8 {
    const e = c.wasm_runtime_get_exception(x.inst) orelse return "trapped";
    return std.mem.span(e);
}

pub fn modeName() []const u8 {
    return switch (mode) {
        c.Mode_Fast_JIT => "Fast JIT",
        c.Mode_Interp => "classic interpreter",
        else => "other",
    };
}

/// The window's body: the chosen module's frame, then a line about how
/// it ran. `log` writes to Graven's log; `made` takes a solid the module
/// handed over (it is then the caller's to free).
pub fn body(log: *const fn ([]const u8) void, made: *const fn (*Solid) void) void {
    bodyOf(chosen, log, made, null);
}

/// Extension `index`'s panel (a tab of its own: an extension space's
/// viewport): its declared operations' generated panel, else its frame().
pub fn bodyOf(index: usize, log: *const fn ([]const u8) void, made: *const fn (*Solid) void, driver: ?Driver) void {
    log_fn = log;
    const x = &exts[@min(index, exts.len - 1)];
    if (!x.started) start(x);
    if (x.failed) |msg| {
        dvui.labelNoFmt(@src(), "The Wasm module could not run:", .{}, .{});
        dvui.labelNoFmt(@src(), msg, .{}, .{ .id_extra = 1 });
        return;
    }
    seq = 1000;
    depth = 0;
    if (x.ops.len > 0) return generatedPanel(index, x, made, driver);
    {
        var inner = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer inner.deinit();
        wasm_geom.current = &x.geom.?;
        defer wasm_geom.current = null;
        const t0: std.Io.Timestamp = .now(dvui.io, .awake);
        call_seq +%= 1;
        calling = x.id;
        calling_ext = x;
        const ok = c.wasm_runtime_call_wasm(x.env, x.frame_fn, 0, null);
        const t1: std.Io.Timestamp = .now(dvui.io, .awake);
        // Rows it left open, closed for it.
        while (depth > 0) hRowEnd();
        if (!ok) {
            x.failed = exception(x);
            return;
        }
        if (x.geom.?.take()) |s| made(s);
        x.calls += 1;
        const ns: f64 = @floatFromInt(t1.nanoseconds - t0.nanoseconds);
        x.mean_ns = if (x.calls == 1) ns else x.mean_ns + (ns - x.mean_ns) / @min(@as(f64, @floatFromInt(x.calls)), 60);
    }
    var buf: [160]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "WAMR 2.4.6 · {s} · {d} KB module · frame() {d:.0} µs · {d} shapes held", .{ modeName(), x.wasm.len / 1024, x.mean_ns / 1000, x.geom.?.live() }) catch "";
    dvui.labelNoFmt(@src(), line, .{}, .{ .margin = .{ .y = 10 }, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.55) } });
}

/// The panel Graven makes from an extension's declared operations: per
/// operation its title and description, a row per parameter (a slider for
/// a number, whole steps for an integer, a checkbox, a choice of buttons),
/// and a button running it.
fn generatedPanel(index: usize, x: *Ext, made: *const fn (*Solid) void, driver: ?Driver) void {
    const muted = dvui.themeGet().color(.window, .text).opacity(0.6);
    for (x.ops, 0..) |*op, oi| {
        var sec = dvui.box(@src(), .{ .dir = .vertical }, .{ .id_extra = oi, .expand = .horizontal });
        defer sec.deinit();
        dvui.labelNoFmt(@src(), op.title, .{}, .{ .font = dvui.Font.theme(.heading) });
        if (op.description.len > 0) {
            var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .h = 8 } });
            tl.addText(op.description, .{ .color_text = .{ .color = muted } });
            tl.deinit();
        }
        _ = paramRows(index, op);
        if (dvui.button(@src(), if (driver) |d| d.label else op.title, .{}, .{ .margin = .{ .y = 8 }, .style = .highlight })) {
            if (driver) |d| {
                var buf: [2048]u8 = undefined;
                if (argsJson(&buf, op.*)) |args| d.run(index, oi, args);
            } else runOp(x, oi, made);
        }
    }
    var buf: [200]u8 = undefined;
    const line = if (x.runs > 0)
        std.fmt.bufPrint(&buf, "{s} Run {d} took {d:.0} ms · WAMR 2.4.6, {s} · {d} KB module", .{ x.status orelse "", x.runs, @as(f64, @floatFromInt(x.run_ns)) / 1e6, modeName(), x.wasm.len / 1024 }) catch ""
    else
        std.fmt.bufPrint(&buf, "Panel made from the extension's declared operation · WAMR 2.4.6, {s} · {d} KB module", .{ modeName(), x.wasm.len / 1024 }) catch "";
    dvui.labelNoFmt(@src(), line, .{}, .{ .margin = .{ .y = 6 }, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = muted } });
}

/// Operation `op`'s parameters as rows of widgets (a slider for a number,
/// whole steps for an integer, a checkbox, a choice of buttons); whether
/// one changed this frame.
pub fn paramRows(index: usize, op: *Operation) bool {
    var changed = false;
    // A pick with nothing to choose: under the rows, what the extension's
    // required extensions can add.
    var offer = false;
    defer if (offer and index < exts.len) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 3 } });
        defer row.deinit();
        offerAdd(&exts[index]);
    };
    for (op.params, 0..) |*p, pi| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = pi, .expand = .horizontal, .margin = .{ .y = 3 } });
        defer row.deinit();
        var vb: [64]u8 = undefined;
        const shown = switch (p.kind) {
            .integer => std.fmt.bufPrint(&vb, "{s}  {d}", .{ p.title, @as(i64, @intFromFloat(@round(p.value))) }),
            .number => std.fmt.bufPrint(&vb, "{s}  {d:.2}", .{ p.title, p.value }),
            else => std.fmt.bufPrint(&vb, "{s}", .{p.title}),
        } catch p.title;
        if (p.kind == .boolean) {
            var on = p.value != 0;
            _ = dvui.checkbox(@src(), &on, shown, .{ .gravity_y = 0.5 });
            if ((p.value != 0) != on) changed = true;
            p.value = @floatFromInt(@intFromBool(on));
        } else {
            dvui.labelNoFmt(@src(), shown, .{}, .{ .gravity_y = 0.5, .min_size_content = .{ .w = 120 } });
            if (p.pick.len > 0) {
                // The host's list (a sheet's rows): a pull-down.
                refreshPick(p);
                var k: usize = @intFromFloat(p.value);
                if (p.choices.len > 0 and dvui.dropdown(@src(), p.choices, .{ .choice = &k }, .{}, .{ .expand = .horizontal, .gravity_y = 0.5 })) {
                    p.value = @floatFromInt(k);
                    p.setPicked(p.choices[k]);
                    changed = true;
                }
                // None to pick: what a required extension can add.
                if (p.choices.len == 0) {
                    dvui.labelNoFmt(@src(), "none in the document", .{}, .{ .gravity_y = 0.5, .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) } });
                    offer = true;
                }
                continue;
            }
            switch (p.kind) {
                .choice => for (p.choices, 0..) |ch, k| {
                    const on = @as(usize, @intFromFloat(p.value)) == k;
                    if (dvui.button(@src(), ch, .{}, .{ .id_extra = k, .style = if (on) .highlight else .control })) {
                        p.value = @floatFromInt(k);
                        changed = true;
                    }
                },
                else => {
                    const span = p.max - p.min;
                    var f: f32 = if (span > 0) @floatCast(std.math.clamp((p.value - p.min) / span, 0, 1)) else 0;
                    if (dvui.slider(@src(), .{ .fraction = &f }, .{ .expand = .horizontal, .gravity_y = 0.5, .min_size_content = .{ .w = 160, .h = 18 } })) {
                        p.value = p.min + f * span;
                        if (p.kind == .integer) p.value = @round(p.value);
                    }
                },
            }
        }
        if (p.description.len > 0) dvui.tooltip(@src(), .{ .active_rect = row.data().borderRectScale().r }, "{s}", .{p.description}, .{});
    }
    return changed;
}

/// Extension `index`'s operation `oi`, started (null: none such).
pub fn operation(index: usize, oi: usize) ?*Operation {
    if (index >= exts.len or !ready(index) or oi >= exts[index].ops.len) return null;
    return &exts[index].ops[oi];
}

/// Operation `op`'s parameters back at their schema's defaults.
pub fn resetParams(op: *Operation) void {
    for (op.params) |*p| p.value = p.default;
}
