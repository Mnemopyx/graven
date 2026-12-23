//! Formulas run as Wasm in a program: compiled by Castle (lib/castle) and
//! run by WAMR, on the thread that calls `compile` (elsewhere zliveval
//! runs them). The GUI and the command-line tools start it the same way.

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const castle_wamr = @import("graven_castle_wamr");
const platform = @import("graven_platform");
const compiled = @import("graven_layout").model.sheet_react_.compiled_;

/// From here on, formulas run as Wasm. `start`: starts WAMR when the
/// first formula needs it, for a program that runs other Wasm too; null:
/// started here. GRAVEN_CASTLE=0: every formula by zliveval, to compare.
pub fn compile(start: ?castle_wamr.Start) void {
    if (platform.env("GRAVEN_CASTLE")) |v| if (std.mem.eql(u8, v, "0")) return;
    if (compiled.library != null) return;
    runner = .init(start orelse startAlone);
    library = castle.Library.init(std.heap.page_allocator, runner.engine()) catch return;
    compiled.library = &library;
}

var runner: castle_wamr.Runner = undefined;
var library: castle.Library = undefined;

/// WAMR's mode: its Fast JIT where it has one (x86-64), else its classic
/// interpreter. GRAVEN_WASM_MODE=interp: the interpreter, to compare.
pub fn wasmMode() c.RunningMode {
    if (platform.env("GRAVEN_WASM_MODE")) |v| if (std.mem.eql(u8, v, "interp")) return c.Mode_Interp;
    return if (c.wasm_runtime_is_running_mode_supported(c.Mode_Fast_JIT)) c.Mode_Fast_JIT else c.Mode_Interp;
}

fn startAlone() bool {
    var args = std.mem.zeroes(c.RuntimeInitArgs);
    args.mem_alloc_type = c.Alloc_With_System_Allocator;
    args.running_mode = wasmMode();
    return c.wasm_runtime_full_init(&args);
}
