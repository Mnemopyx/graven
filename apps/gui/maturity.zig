//! Developer mode (the owner, 2026-12-04, after the first testers'
//! session): what is still being designed or built is hidden unless
//! developer mode is on, so testers meet only what is expected to work.
//!
//! One table, `unfinished`, names what is hidden: action names and
//! interface element ids, as prefixes (`tool.pocket` covers the action
//! and its button; `canvas.flow.case-picker` a whole mode's actions). An
//! entry is hidden everywhere it would show: its menu items, ribbon keys
//! and buttons are not drawn, its key bindings match nothing, its action
//! does not run. Nothing else keeps a flag: drawing and key code ask
//! `hidden` with the id they already have.
//!
//! Developer mode is a preference (Tools › Developer mode, saved in the
//! shared config as `tools.developer_mode`), off by default in every
//! build; `GRAVEN_DEV=1` or `--dev` turns it on for a run. The GUI tests
//! run with it on.

const std = @import("std");

pub const Entry = struct {
    /// An action name or element id, or a dotted prefix of them.
    prefix: []const u8,
    /// What it is, for the record (and the Tools menu's tooltip).
    what: []const u8,
};

/// What is unfinished. Confirmed with the owner before a feature moves in
/// or out.
pub const unfinished = [_]Entry{
    // Part Design on the canvas: pad (E), pocket (D, Shift+D).
    .{ .prefix = "tool.pad", .what = "Part Design: pad" },
    .{ .prefix = "tool.pocket", .what = "Part Design: pocket" },
    // The canvas in depth, the 3D viewport beside a 2D one (3).
    .{ .prefix = "view.depth", .what = "Canvas in depth (3D viewport)" },
    // Choosing cases in a flow (Ctrl+Space).
    .{ .prefix = "canvas.flow.choose-case", .what = "Case picker" },
    .{ .prefix = "canvas.flow.case-picker", .what = "Case picker" },
    // Sketch captions and connections.
    .{ .prefix = "sketch.caption", .what = "Sketch captions" },
    .{ .prefix = "caption.add-caption", .what = "Sketch captions" },
    .{ .prefix = "sketch.connect", .what = "Sketch connections" },
    .{ .prefix = "caption.connect", .what = "Sketch connections" },
    // Path divisions.
    .{ .prefix = "sketch.divide", .what = "Path divisions" },
    .{ .prefix = "wire.divide-path", .what = "Path divisions" },
    // The project page's linked files.
    .{ .prefix = "project.add-link", .what = "Linked project files" },
    .{ .prefix = "project.fetch-links", .what = "Linked project files" },
    // Developer tools: never for testers, whatever is finished.
    .{ .prefix = "tools.inspector", .what = "Developer tool: object inspector" },
    // Wasm widgets (WAMR prototype, 5 Dec 2026).
    .{ .prefix = "tools.wasm-widgets", .what = "Wasm widgets (prototype)" },
    // Blade-cutter processes (stage 3 after the first release).
    .{ .prefix = "process.blade", .what = "Blade-cutter processes" },
};

/// Developer mode: unfinished things shown.
pub var on: bool = false;
/// Turned on for this run (`GRAVEN_DEV`, `--dev`): the preference is
/// neither read over it nor written from it.
pub var forced: bool = false;

/// Whether `name` (an action or element id; a menu item's `menu.` before
/// it, a repeat's `#n` after it) is `prefix` or under it.
fn under(name: []const u8, prefix: []const u8) bool {
    if (!std.mem.startsWith(u8, name, prefix)) return false;
    if (name.len == prefix.len) return true;
    return name[prefix.len] == '.' or name[prefix.len] == '#';
}

/// Whether what `name` stands for is unfinished (whatever the mode).
pub fn unfinishedName(name: []const u8) bool {
    const n = if (std.mem.startsWith(u8, name, "menu.")) name["menu.".len..] else name;
    for (unfinished) |e| if (under(n, e.prefix)) return true;
    return false;
}

/// Whether `name` is kept out of sight now.
pub fn hidden(name: []const u8) bool {
    return !on and unfinishedName(name);
}

test "unfinished names" {
    try std.testing.expect(unfinishedName("tool.pad"));
    try std.testing.expect(unfinishedName("menu.view.depth"));
    try std.testing.expect(unfinishedName("canvas.flow.case-picker.pick"));
    try std.testing.expect(unfinishedName("caption.connect#2"));
    try std.testing.expect(!unfinishedName("tool.padding"));
    try std.testing.expect(!unfinishedName("view.zoom-fit"));
    on = true;
    defer on = false;
    try std.testing.expect(!hidden("tool.pad"));
}
