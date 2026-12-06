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
const wasm_geom = @import("wasm_geom");

pub const Solid = wasm_geom.Solid;

/// A module Graven carries built in (built for wasm32-freestanding by
/// build.zig and embedded), and how it is running.
pub const Ext = struct {
    name: []const u8,
    wasm: []const u8,
    started: bool = false,
    failed: ?[]const u8 = null,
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
};

/// The built-in modules: the colour mixer (widgets only) and the example
/// extension, a Gridfinity bin generator (widgets and geometry).
pub var exts = [_]Ext{
    .{ .name = "Colour mixer", .wasm = @embedFile("wasm_sample") },
    .{ .name = "Gridfinity bin", .wasm = @embedFile("wasm_gridfinity") },
};
/// The one the window shows.
pub var chosen: usize = 0;

pub var open = false;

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
    if (!c.wasm_runtime_register_natives_raw("graven", &natives, natives.len) or !wasm_geom.register())
        runtime_failed = "the host functions were not registered";
}

/// Module `x` loaded and instantiated, its init() run: once.
fn start(x: *Ext) void {
    x.started = true;
    if (!runtime_started) startRuntime();
    if (runtime_failed) |m| return fail(x, m);
    x.bytes = std.heap.page_allocator.dupe(u8, x.wasm) catch return fail(x, "out of memory");
    x.module = c.wasm_runtime_load(x.bytes.ptr, @intCast(x.bytes.len), &err_buf, err_buf.len);
    if (x.module == null) return fail(x, std.mem.sliceTo(&err_buf, 0));
    x.inst = c.wasm_runtime_instantiate(x.module, 64 * 1024, 0, &err_buf, err_buf.len);
    if (x.inst == null) return fail(x, std.mem.sliceTo(&err_buf, 0));
    x.env = c.wasm_runtime_create_exec_env(x.inst, 64 * 1024);
    if (x.env == null) return fail(x, "no execution environment");
    x.geom = .init(std.heap.page_allocator);
    x.frame_fn = c.wasm_runtime_lookup_function(x.inst, "frame");
    if (x.frame_fn == null) return fail(x, "the module exports no frame()");
    if (c.wasm_runtime_lookup_function(x.inst, "init")) |init_fn| {
        wasm_geom.current = &x.geom.?;
        defer wasm_geom.current = null;
        if (!c.wasm_runtime_call_wasm(x.env, init_fn, 0, null)) return fail(x, exception(x));
    }
}

fn fail(x: *Ext, msg: []const u8) void {
    x.failed = msg;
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
    log_fn = log;
    const x = &exts[@min(chosen, exts.len - 1)];
    if (!x.started) start(x);
    if (x.failed) |msg| {
        dvui.labelNoFmt(@src(), "The Wasm module could not run:", .{}, .{});
        dvui.labelNoFmt(@src(), msg, .{}, .{ .id_extra = 1 });
        return;
    }
    seq = 1000;
    depth = 0;
    {
        var inner = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer inner.deinit();
        wasm_geom.current = &x.geom.?;
        defer wasm_geom.current = null;
        const t0: std.Io.Timestamp = .now(dvui.io, .awake);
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
