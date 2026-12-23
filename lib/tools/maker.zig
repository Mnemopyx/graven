//! What a tool makes with: sub-actions done in a copy of the sketch and
//! written down, so that the document can be given the same ones.

const std = @import("std");
const layout = @import("graven_layout");
const tools = @import("root.zig");
const copies = @import("copies.zig");
const skl = tools.skl;
const Point = tools.Point;
const SketchEdit = tools.SketchEdit;

pub const Maker = struct {
    /// The copy, with everything made so far.
    sketch: *skl.Sketch,
    /// Holds what is made, as long as it is wanted.
    a: std.mem.Allocator,
    /// New geometry is construction geometry.
    construction: bool = false,
    /// What was chosen when the tool was used.
    chosen: []const skl.GeomId = &.{},
    edits: std.ArrayList(SketchEdit) = .empty,
    cuts: std.ArrayList(layout.model.SketchCut) = .empty,
    /// Geometry the tool drew, which linked copies are made of.
    drawn: std.ArrayList(skl.GeomId) = .empty,
    /// Pieces of the sketch as it was that go, for the preview.
    gone: std.ArrayList(skl.pieces.Found) = .empty,
    /// What the last sub-action returned.
    out: u32 = 0,
    /// What solving found, over all the sub-actions.
    found: @FieldType(skl.Sketch, "last") = .{},
    /// Why it was refused; what is said when it is done. Each constant, or
    /// from `a`.
    why: []const u8 = "",
    note: []const u8 = "",

    pub const Error = error{ Refused, Canceled, OutOfMemory };

    /// Does sub-action `e`: what it made (geometry's or a constraint's
    /// ID). One that can't be done refuses the whole run.
    pub fn do(m: *Maker, e: SketchEdit) Error!u32 {
        m.out = layout.model.Model.applySketchStep(m.sketch, m.a, m.a, e, &m.cuts) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.OutOfMemory => return error.OutOfMemory,
            else => return m.refuse(reason(err)),
        };
        const l = m.sketch.last;
        if (l.whatGave().len > 0 or l.turned_over or l.no_room) m.found = l;
        try m.edits.append(m.a, e);
        return m.out;
    }

    /// `do`, for the geometry that the tool is for: what is drawn.
    pub fn draw(m: *Maker, e: SketchEdit) Error!skl.GeomId {
        const g = try m.do(e);
        try m.drawn.append(m.a, g);
        return g;
    }

    /// Nothing is made, for this reason; the tool goes on waiting for the
    /// same answer.
    pub fn refuse(m: *Maker, why: []const u8) error{Refused} {
        m.why = why;
        return error.Refused;
    }

    /// Point `own` of what was drawn held on what answer `c` landed on.
    pub fn join(m: *Maker, own: skl.PointRef, c: tools.Answer) Error!void {
        switch (c.on) {
            .nothing => {},
            .point => |q| if (q.geom != own.geom) {
                _ = try m.do(.{ .constrain = .{ .kind = .{ .coincident = .{ own, q } } } });
            },
            .curve => |g| if (g != own.geom) {
                _ = try m.do(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = own, .on = g } } } });
            },
            .crossing => |x| {
                const p = try m.do(.{ .crossing = x });
                _ = try m.do(.{ .constrain = .{ .kind = .{ .coincident = .{ own, .{ .geom = p, .role = .point } } } } });
            },
        }
    }
};

/// Why a sub-action could not be done.
pub fn reason(err: anyerror) []const u8 {
    return switch (err) {
        error.NotConstruction => "Infinite lines and rays are construction only. ",
        error.WrongKind, error.NoSuchPoint => "That constraint does not fit what is selected. ",
        error.Sealed => "Part of an object: change it in its properties, or constrain it to geometry outside it. ",
        else => "That change could not be made. ",
    };
}
