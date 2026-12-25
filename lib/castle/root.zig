//! Castle: the AssemblyScript compiler and its extensions (Mnemopyx,
//! 2026-12-22; design: https://claude.ai/artifact/MS5YoSxon1JS72eZUNxmtL).
//! It imports nothing of Graven but the parser (README.md).
//!
//! AssemblyScript's text is the interface and Wasm the target (Mnemopyx,
//! 2026-12-24): `compile`, for a program of one file or several, and
//! `Session`, for one typed a statement at a time. The parser's
//! tree (`../assemblyscript`) is converted (`convert.zig`) straight to the
//! IR, a small Wasm-shaped tree (`ir.zig`), and that is written as Wasm
//! (`wasm.zig`).
//!
//! Graven's formulas come as a typed tree of their own (`tree.zig`: its
//! rules, and what of it may change), made by whoever parses them. The
//! `Library` lowers trees (`lower.zig`) to the same IR and keeps them, many
//! to a module; the `Engine` and `Host` a program gives it run them.

const ir = @import("ir.zig");
/// What the Wasm calls outside itself: an engine's to import
/// (`wamr.zig`: WAMR).
pub const Import = ir.Import;
pub const tree = @import("tree.zig");
pub const Tree = tree.Tree;
pub const Engine = @import("engine.zig").Engine;
pub const Slot = @import("engine.zig").Slot;
pub const Tag = @import("engine.zig").Tag;
pub const Value = @import("engine.zig").Value;
pub const Host = @import("engine.zig").Host;
pub const Frame = @import("engine.zig").Frame;

pub const compile = @import("compile.zig").compile;
pub const Compiled = @import("compile.zig").Compiled;
pub const Options = @import("compile.zig").Options;
pub const Use = @import("compile.zig").Use;
pub const Runtime = @import("compile.zig").Runtime;
pub const Problem = @import("compile.zig").Problem;
pub const Reader = @import("compile.zig").Reader;
pub const Note = @import("compile.zig").Note;

/// What a source says about itself, for editors.
pub const analysis = @import("analysis.zig");

/// A program written a statement at a time (`prompt.zig` runs it).
pub const Session = @import("session.zig").Session;
/// Values as text.
pub const show = @import("show.zig");

/// What formulas call outside Wasm: an engine's to import.
pub const host = @import("host.zig");

pub const Library = @import("library.zig").Library;

test {
    _ = @import("castle_test.zig");
    _ = @import("compile_test.zig");
    _ = @import("analysis_test.zig");
    _ = Library;
    _ = ir;
    _ = @import("lower.zig");
    _ = @import("wasm.zig");
    _ = tree;
    _ = host;
}
