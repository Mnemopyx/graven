//! Castle: the AssemblyScript compiler and its extensions (Mnemopyx,
//! 2026-12-22; design: https://claude.ai/artifact/MS5YoSxon1JS72eZUNxmtL).
//! It imports nothing of Graven.
//!
//! Stages 1 and 2, built: sheets' formulas. A formula's typed tree (`tree.zig`),
//! made by whoever parsed it, is lowered (`lower.zig`) into a small
//! Wasm-shaped IR (`ir.zig`), and that is written as Wasm (`wasm.zig`).
//! `Library` keeps the formulas compiled so far, many to a module; an
//! `Engine` (`wamr.zig`: WAMR) loads and runs them.

pub const ir = @import("ir.zig");
pub const lower = @import("lower.zig");
pub const wasm = @import("wasm.zig");
pub const tree = @import("tree.zig");
pub const Tree = tree.Tree;
pub const Engine = @import("engine.zig").Engine;
pub const Slot = @import("engine.zig").Slot;
pub const Tag = @import("engine.zig").Tag;
pub const Value = @import("engine.zig").Value;
pub const Host = @import("engine.zig").Host;
pub const Frame = @import("engine.zig").Frame;
/// What formulas call outside Wasm: an engine's to import.
pub const host = @import("host.zig");

pub const Library = @import("library.zig").Library;

test {
    _ = @import("castle_test.zig");
    _ = Library;
    _ = ir;
    _ = lower;
    _ = wasm;
    _ = tree;
    _ = host;
}
