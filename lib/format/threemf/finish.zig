//! A print's finish (`graven_layout.print_finish`) in each slicer's own
//! words: the settings that go with an object or with a shape in it. The
//! names are from their sources (Bambu Studio 2.9, OrcaSlicer 2.5,
//! PrusaSlicer 2.9), December 2026.

const std = @import("std");
const print_finish = @import("graven_layout").print_finish;
const Reads = @import("write.zig").Reads;

/// What is said of a whole object.
pub const Whole = struct {
    look: print_finish.Look = .{},
    /// mm.
    fuzz_depth: ?f64 = null,
    fuzz_spacing: ?f64 = null,
    /// Some of its triangles are marked fuzzy (`Part.fuzzy`); only those.
    marks: bool = false,
    only_marks: bool = false,
};

/// Writes `w`'s settings.
pub fn object(out: *std.Io.Writer, for_: Reads, w: Whole) !void {
    const kind = "object";
    var l = w.look;
    if (w.only_marks) l.sides = .smooth;
    // (OrcaSlicer passes over marks unless a profile's fuzz is at least
    // "none", which its own are not.)
    if (w.marks and l.sides == .as_set) l.sides = .smooth;
    try look(out, for_, kind, l);
    if (w.fuzz_depth) |x| try number(out, for_, kind, "fuzzy_skin_thickness", x);
    if (w.fuzz_spacing) |x| try number(out, for_, kind, if (for_ == .ranges) "fuzzy_skin_point_dist" else "fuzzy_skin_point_distance", x);
}

/// `l`'s settings of a `kind` ("object", "volume").
pub fn look(out: *std.Io.Writer, for_: Reads, kind: []const u8, l: print_finish.Look) !void {
    const prusa = for_ == .ranges;
    if (l.sides != .as_set) try one(out, for_, kind, "fuzzy_skin", switch (l.sides) {
        .as_set => unreachable,
        .smooth => "none",
        .fuzzy => "external",
        .fuzzy_and_holes => "all",
    });
    if (l.top != .as_set) try one(out, for_, kind, if (prusa) "top_fill_pattern" else "top_surface_pattern", switch (l.top) {
        .as_set => unreachable,
        .monotonic => "monotonic",
        .monotonic_lines => if (prusa) "monotoniclines" else "monotonicline",
        // (Bambu Studio's name; OrcaSlicer takes it for its own.)
        .rectilinear => if (prusa) "rectilinear" else "zig-zag",
        .aligned_rectilinear => "alignedrectilinear",
        .concentric => "concentric",
        .hilbert_curve => "hilbertcurve",
        .archimedean_chords => "archimedeanchords",
        .octagram_spiral => "octagramspiral",
    });
    if (l.ironing == .as_set) return;
    if (prusa) try one(out, for_, kind, "ironing", if (l.ironing == .off) "0" else "1");
    if (prusa and l.ironing == .off) return;
    try one(out, for_, kind, "ironing_type", switch (l.ironing) {
        .as_set => unreachable,
        .off => "no ironing",
        .top => "top",
        .topmost => "topmost",
    });
}

fn number(out: *std.Io.Writer, for_: Reads, kind: []const u8, key: []const u8, x: f64) !void {
    var buf: [32]u8 = undefined;
    try one(out, for_, kind, key, std.fmt.bufPrint(&buf, "{d:.3}", .{x}) catch return);
}

fn one(out: *std.Io.Writer, for_: Reads, kind: []const u8, key: []const u8, value: []const u8) !void {
    switch (for_) {
        .parts => try out.print("<metadata key=\"{s}\" value=\"{s}\"/>\n", .{ key, value }),
        .ranges => try out.print("<metadata type=\"{s}\" key=\"{s}\" value=\"{s}\"/>\n", .{ kind, key, value }),
    }
}
