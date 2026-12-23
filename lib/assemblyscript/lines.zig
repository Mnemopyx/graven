//! Statements out of text that comes a line at a time, as at a prompt.
//!
//!     var lines: assemblyscript.Lines = .init(gpa, .{});
//!     defer lines.deinit();
//!
//!     try lines.add(line); // its line break included
//!     while (true) switch (try lines.next()) {
//!         .statement => |read| {
//!             var tree = read;
//!             defer tree.deinit();
//!             …
//!         },
//!         .unfinished => break, // the statement goes on: ask for more of it
//!         .nothing => break, // all is read: ask for a new statement
//!     };
//!
//! A statement is complete at the first end of line where it can end: the
//! parser says so, as it alone knows. So `a +` goes on and `a` does not, and
//! what could only have gone on (`else`, or a line starting with `.`) must
//! start on the line before, or be added together with it.
//!
//! A statement with a mistake in it is complete at once, its problems in its
//! tree. Each call reads the open statement again from its start.

const std = @import("std");
const parser = @import("parser.zig");
const Tree = @import("tree.zig").Tree;

pub const Lines = struct {
    gpa: std.mem.Allocator,
    /// `what` is not used: these are statements.
    options: parser.Options,
    /// What is not yet part of a statement returned.
    pending: std.ArrayList(u8) = .empty,
    ended: bool = false,

    pub const Reading = union(enum) {
        /// The caller's to free, its source with it. Together, the sources are all the
        /// text added, less what is pending.
        statement: Tree,
        /// The pending text ends within a statement or a comment.
        unfinished,
        /// No statement is pending, at most white space and comments.
        nothing,
    };

    pub fn init(gpa: std.mem.Allocator, options: parser.Options) Lines {
        return .{ .gpa = gpa, .options = options };
    }

    pub fn deinit(lines: *Lines) void {
        lines.pending.deinit(lines.gpa);
    }

    /// Adds a line or several, whole: where the text ends, a line does.
    pub fn add(lines: *Lines, text: []const u8) std.mem.Allocator.Error!void {
        try lines.pending.appendSlice(lines.gpa, text);
        lines.ended = false;
    }

    /// No more text comes: a statement still open is returned as it is, with
    /// what is missing among its problems.
    pub fn end(lines: *Lines) void {
        lines.ended = true;
    }

    /// Drops what is pending, as when a statement is given up.
    pub fn clear(lines: *Lines) void {
        lines.pending.clearRetainingCapacity();
    }

    pub fn next(lines: *Lines) std.mem.Allocator.Error!Reading {
        const first = try parser.parseFirst(lines.gpa, lines.pending.items, lines.options);
        var tree = first.tree orelse return .nothing;
        if (first.unfinished and !lines.ended) {
            tree.deinit();
            return .unfinished;
        }
        lines.pending.replaceRangeAssumeCapacity(0, tree.source.len, &.{});
        return .{ .statement = tree };
    }
};
