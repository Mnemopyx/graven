//! Castle: the AssemblyScript compiler and its extensions (Mnemopyx,
//! 2026-12-22; design: https://claude.ai/artifact/MS5YoSxon1JS72eZUNxmtL).
//! It imports nothing of Graven.
//!
//! Stages 1 and 2, built: sheets' formulas. Castle's public interface is
//! the typed tree (`tree.zig`: its rules, and what of it may change), the
//! `Library` that compiles trees and keeps them, many to a module, and
//! the `Engine` and `Host` a program gives it to run them with. Whoever
//! parses the source makes the tree; Castle sees no source text.
//!
//! Inside, the tree is lowered (`lower.zig`) into a small Wasm-shaped IR
//! (`ir.zig`), and that is written as Wasm (`wasm.zig`).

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
/// What formulas call outside Wasm: an engine's to import.
pub const host = @import("host.zig");

pub const Library = @import("library.zig").Library;

test {
    _ = @import("castle_test.zig");
    _ = Library;
    _ = ir;
    _ = @import("lower.zig");
    _ = @import("wasm.zig");
    _ = tree;
    _ = host;
}
