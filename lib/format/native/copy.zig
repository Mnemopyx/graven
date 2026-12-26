//! The document copied for a job to work from, as writing it out and
//! reading it back would give, without either (gom4z's `Copier`): the copy
//! shares nothing with the document, so a lane may have it (`lib/jobs`).
//!
//! In two halves, as the event thread has only the first to do: `take`
//! copies what a file would hold of the document as it is now, `open`
//! makes the rest again (what files do not hold), on the job's thread.
//! What is taken can be opened once, or stay as it is and be the start of
//! any number of others (`again`, on any thread: it is only read).

const std = @import("std");
const native = @import("root.zig");
const layout = @import("graven_layout");
const model = layout.model;
const space_list = layout.space_list;
const Allocator = std.mem.Allocator;

pub const Copy = struct {
    /// What a file would hold of it: not a document to use until `open`.
    held: model.Model,

    /// The document as it is now. Its thread's to call; nothing of `m` is
    /// needed after.
    pub fn take(gpa: Allocator, m: *const model.Model) native.Error!Copy {
        try native.freshLogic(m);
        return copyOf(gpa, m);
    }

    /// Another of the same.
    pub fn again(c: *const Copy, gpa: Allocator) native.Error!Copy {
        return copyOf(gpa, &c.held);
    }

    /// The document, the caller's: what it is not opened from stays in
    /// neither (`c` is spent, even on an error).
    pub fn open(c: *Copy) native.Error!model.Model {
        var m = c.held;
        c.* = undefined;
        errdefer m.deinit();
        try native.finishDecoded(&m);
        return m;
    }

    pub fn deinit(c: *Copy) void {
        c.held.deinit();
    }
};

fn copyOf(gpa: Allocator, m: *const model.Model) native.Error!Copy {
    var out: model.Model = .init(gpa);
    errdefer out.deinit();
    copyInto(gpa, m, &out) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    return .{ .held = out };
}

fn copyInto(gpa: Allocator, m: *const model.Model, out: *model.Model) !void {
    const r = space_list.registry();
    const al = out.arena.allocator();
    var c: space_list.gom.Copier = .init(r, al, gpa);
    defer c.deinit();
    // Its lists' items, each an object, in order.
    const s = @typeInfo(model.Model).@"struct";
    inline for (s.field_names) |fname| {
        if (comptime !native.topList(fname)) continue;
        const from = @field(m.*, fname).items;
        const to = &@field(out, fname);
        try to.ensureTotalCapacityPrecise(al, from.len);
        for (from) |item| {
            const T = std.meta.Child(@TypeOf(item));
            to.appendAssumeCapacity(space_list.dataIfOf(T, try c.object(space_list.objectOfData(T, item))).?);
        }
    }
    // Its own fields.
    const from = m.rootFields();
    var to: model.DocumentRoot = undefined;
    try c.value(r.idOf(model.DocumentRoot).?, &from, &to);
    // Entries of kinds this Graven does not know.
    const kept = try al.alloc(model.KeptPart, m.kept_parts.len);
    for (m.kept_parts, kept) |k, *n| n.* = .{ .kind = try al.dupe(u8, k.kind), .id = k.id, .bytes = try al.dupe(u8, k.bytes), .obj = if (k.obj) |o| try c.object(o) else null };
    out.kept_parts = kept;
    try c.finish();
    out.setRootFields(to);
    // And what it does not know in those it has.
    try out.kept.copyFrom(al, &m.kept, &c);
}
