//! AssemblyScript in, Wasm out.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const convert = @import("convert.zig");
const wasm = @import("wasm.zig");

pub const Note = convert.Note;
pub const Problem = as.Problem;

pub const Compiled = struct {
    /// The source as parsed, for whoever shows it.
    tree: as.Tree,
    /// The parser's, or without any of those the compiler's.
    problems: []const Problem,
    /// The module; null where there are problems.
    wasm: ?[]const u8,
    /// What names stand for and what types expressions have, by node of
    /// the tree: those the compiler reached.
    notes: convert.Notes,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(c: *Compiled) void {
        c.arena.deinit();
        c.tree.deinit();
    }
};

/// Compiles a file of AssemblyScript to a module of its own. `source` must
/// outlive what is given back.
pub fn compile(gpa: Allocator, source: []const u8) Allocator.Error!Compiled {
    var tree = try as.parse(gpa, source, .{});
    errdefer tree.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    if (tree.problems.len > 0) return .{ .tree = tree, .problems = tree.problems, .wasm = null, .notes = .empty, .arena = arena };
    var problems: as.Problems = .{ .gpa = a };
    const made = try convert.convert(a, &tree, &problems);
    if (problems.failed) return error.OutOfMemory;
    const bytes = if (problems.list.items.len == 0) try wasm.programBytes(a, made.program) else null;
    return .{ .tree = tree, .problems = problems.list.items, .wasm = bytes, .notes = made.notes, .arena = arena };
}
