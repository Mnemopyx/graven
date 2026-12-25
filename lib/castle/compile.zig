//! AssemblyScript in, Wasm out.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const program = @import("program.zig");
const convert = @import("convert.zig");
const optimize = @import("optimize.zig");
const wasm = @import("wasm.zig");

pub const Note = convert.Note;
pub const Problem = program.Problem;
pub const Reader = program.Reader;
pub const Runtime = program.Runtime;
pub const Use = program.Use;

pub const Options = struct {
    /// What the source is called, without `.ts`: in problems, and to the
    /// host for what it declares without saying from where.
    name: []const u8 = "main",
    /// Gives it the files it imports; null: there are none.
    reader: ?Reader = null,
    /// `assert` checks nothing.
    no_assert: bool = false,
    runtime: Runtime = .incremental,
    /// The host may make objects, hold on to them and let go of them:
    /// `__new`, `__pin`, `__unpin`, `__collect` and `__rtti_base` are
    /// exported.
    export_runtime: bool = false,
    /// What names stand for in every file, in place of asc's own.
    uses: []const Use = &.{},
    /// Faster and smaller (`optimize.zig`), in more time.
    optimize: bool = false,
};

pub const Compiled = struct {
    /// The source first, then the others that were read, with what of asc's
    /// library was used.
    files: []const File,
    /// The parser's, or without any of those the compiler's.
    problems: []const Problem,
    /// The module; null where there are problems.
    wasm: ?[]const u8,
    /// What names stand for and what types expressions have, by node of
    /// the trees: those the compiler reached.
    notes: convert.Notes,
    arena: std.heap.ArenaAllocator,

    pub const File = struct {
        /// As in `Problem.file`.
        name: []const u8,
        /// As parsed, for whoever shows it.
        tree: as.Tree,
    };

    pub fn deinit(c: *Compiled) void {
        for (c.files) |f| {
            var tree = f.tree;
            tree.deinit();
        }
        c.arena.deinit();
    }
};

/// Compiles a file of AssemblyScript, with those it imports, to one module.
/// `source` must outlive what is given back.
pub fn compile(gpa: Allocator, source: []const u8, options: Options) Allocator.Error!Compiled {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    var p: program.Program = .{ .a = a, .gpa = gpa, .reader = options.reader, .no_assert = options.no_assert, .runtime = options.runtime, .uses = options.uses, .resolver = .{ .a = a } };
    errdefer p.deinit();
    var notes: convert.Notes = .empty;
    var bytes: ?[]const u8 = null;
    if (try p.read(options.name, source)) |file| {
        const made = try convert.convert(&p, file, options.export_runtime);
        notes = made.notes;
        if (p.failed) return error.OutOfMemory;
        if (p.problems.items.len == 0) {
            bytes = try wasm.programBytes(a, if (options.optimize) try optimize.program(a, made.program) else made.program);
        }
    }
    const files = try a.alloc(Compiled.File, p.files.count());
    for (p.files.values(), files) |f, *to| to.* = .{ .name = f.name, .tree = f.tree.? };
    return .{ .files = files, .problems = p.problems.items, .wasm = bytes, .notes = notes, .arena = arena };
}
